import Foundation

@MainActor
final class LyricsRepository: ObservableObject {
    static let shared = LyricsRepository()

    private var cache: [String: LyricsResult] = [:]

    func fetchLyrics(for song: Song, durationMsOverride: Int64 = 0, preferredSource: LyricsSource? = nil) async -> LyricsResult? {
        if preferredSource == nil, let cached = cache[song.videoId] {
            return cached
        }
        let durationMs = song.durationMillis > 0 ? song.durationMillis : durationMsOverride
        let order: [LyricsSource] = preferredSource.map { [$0] }
            ?? [.betterLyrics, .biniLyrics, .lrcRed, .lrclib, .youtubeMusic]

        var plainFallback: LyricsResult?
        for source in order {
            let lines: [LyricLine]?
            switch source {
            case .betterLyrics:
                lines = await LyricsProviders.fetchBetterLyrics(title: song.title, artist: song.artist, durationMs: durationMs)
            case .biniLyrics:
                lines = await LyricsProviders.fetchBiniLyrics(title: song.title, artist: song.artist, durationMs: durationMs)
            case .lrcRed:
                lines = await LyricsProviders.fetchLrcRed(title: song.title, artist: song.artist, durationMs: durationMs)
            case .lrclib:
                lines = await LyricsProviders.fetchLrcLib(title: song.title, artist: song.artist, durationMs: durationMs)
            case .youtubeMusic:
                lines = await LyricsProviders.fetchYouTubeMusic(videoId: song.videoId)
            default:
                lines = nil
            }
            if let lines, !lines.isEmpty {
                let res = LyricsResult(source: source, lines: lines)
                if res.isSynced {
                    cache[song.videoId] = res
                    return res
                } else if plainFallback == nil {
                    plainFallback = res
                }
            }
        }
        if let plainFallback {
            cache[song.videoId] = plainFallback
        }
        return plainFallback
    }
}
