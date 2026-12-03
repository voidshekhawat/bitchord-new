import Foundation

@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    @Published var downloadedSongs: [Song] = []
    @Published var activeDownloads: Set<String> = []

    private let folderUrl: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("BitChordDownloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private let indexKey = "bitchord_downloaded_songs_v1"

    init() {
        loadIndex()
    }

    func isDownloaded(_ videoId: String) -> Bool {
        downloadedSongs.contains { $0.videoId == videoId }
    }

    func localAudioUrl(for videoId: String) -> URL? {
        let url = folderUrl.appendingPathComponent("\(videoId).m4a")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func download(_ song: Song) async {
        guard !activeDownloads.contains(song.videoId), !isDownloaded(song.videoId) else { return }
        activeDownloads.insert(song.videoId)
        defer { activeDownloads.remove(song.videoId) }

        do {
            let stream = try await StreamResolver.shared.resolve(videoId: song.videoId, title: song.title, artist: song.artist)
            var req = URLRequest(url: stream.url)
            for (k, v) in stream.headers { req.setValue(v, forHTTPHeaderField: k) }
            let (tempUrl, _) = try await URLSession.shared.download(for: req)
            let dest = folderUrl.appendingPathComponent("\(song.videoId).m4a")
            if FileManager.default.fileExists(atPath: dest.path) {
                try? FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.moveItem(at: tempUrl, to: dest)

            if let lyrics = await LyricsRepository.shared.fetchLyrics(for: song) {
                let lrc = LrcParser.toLrc(lyrics.lines)
                let lrcDest = folderUrl.appendingPathComponent("\(song.videoId).lrc")
                try? lrc.write(to: lrcDest, atomically: true, encoding: .utf8)
            }

            var saved = song
            saved.localPath = dest.path
            saved.downloadFormat = "\(stream.kbps) kbps"
            downloadedSongs.insert(saved, at: 0)
            saveIndex()
        } catch {
            // Download failed silently; user can retry
        }
    }

    func remove(_ videoId: String) {
        let dest = folderUrl.appendingPathComponent("\(videoId).m4a")
        try? FileManager.default.removeItem(at: dest)
        downloadedSongs.removeAll { $0.videoId == videoId }
        saveIndex()
    }

    private func loadIndex() {
        guard let data = UserDefaults.standard.data(forKey: indexKey),
              let decoded = try? JSONDecoder().decode([Song].self, from: data) else { return }
        downloadedSongs = decoded
    }

    private func saveIndex() {
        if let data = try? JSONEncoder().encode(downloadedSongs) {
            UserDefaults.standard.set(data, forKey: indexKey)
        }
    }
}
