import Foundation

@MainActor
final class YtMusicRepository: ObservableObject {
    static let shared = YtMusicRepository()

    @Published var likedVideoIds: Set<String> = []
    @Published var likedSongs: [Song] = []
    @Published var libraryPage: LibraryPage?
    @Published var isLoadingLibrary: Bool = false
    private let localLikesKey = "bitchord_local_liked_songs_v1"
    private let unlikedIdsKey = "bitchord_unliked_ids_v1"
    private var unlikedVideoIds: Set<String> = []
    @Published var isSignedIn: Bool = false
    @Published var account: Account?
    @Published var channels: [AccountChannel] = []

    init() {
        if let data = UserDefaults.standard.data(forKey: localLikesKey),
           let decoded = try? JSONDecoder().decode([Song].self, from: data) {
            self.likedSongs = decoded
            self.likedVideoIds = Set(decoded.map(\.videoId))
        }
        if let unliked = UserDefaults.standard.array(forKey: unlikedIdsKey) as? [String] {
            self.unlikedVideoIds = Set(unliked)
        }
    }

    var combinedLikedSongs: [Song] {
        let remote = (libraryPage?.likedSongs ?? []).filter { !unlikedVideoIds.contains($0.videoId) }
        var seen = Set(likedSongs.map(\.videoId))
        return likedSongs + remote.filter { seen.insert($0.videoId).inserted }
    }

    func fetchHome(continuation: String? = nil) async throws -> HomeFeed {
        let json = try await InnertubeClient.shared.browse(browseId: "FEmusic_home", continuation: continuation)
        return InnertubeParser.parseHome(json)
    }

    func fetchExplore() async throws -> (shelves: [HomeShelf], moods: [MoodGenreSection]) {
        async let exploreRaw = InnertubeClient.shared.browse(browseId: "FEmusic_explore")
        async let moodsRaw = InnertubeClient.shared.browse(browseId: "FEmusic_moods_and_genres")
        let (eJson, mJson) = try await (exploreRaw, moodsRaw)
        return (InnertubeParser.parseHome(eJson).shelves, InnertubeParser.parseMoodAndGenres(mJson))
    }

    func search(query: String, filter: SearchFilter, continuation: String? = nil) async throws -> (rows: [SearchResult], continuation: String?) {
        let anonymous = !filter.requiresAuth
        let json = try await InnertubeClient.shared.search(
            query: query,
            params: filter.params,
            continuation: continuation,
            anonymous: anonymous
        )
        return InnertubeParser.parseSearch(json)
    }

    func searchSuggestions(input: String) async throws -> [String] {
        guard !input.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        let json = try await InnertubeClient.shared.searchSuggestions(input: input)
        return InnertubeParser.parseSearchSuggestions(json)
    }

    func fetchDetail(browseId: String, params: String? = nil, continuation: String? = nil) async throws -> DetailPage {
        let json = try await InnertubeClient.shared.browse(browseId: browseId, params: params, continuation: continuation)
        return InnertubeParser.parseDetailPage(json, browseId: browseId)
    }

    func fetchLibrary() async throws -> LibraryPage {
        async let likedRaw = try? InnertubeClient.shared.browse(browseId: "FEmusic_liked_videos")
        async let playlistsRaw = try? InnertubeClient.shared.browse(browseId: "FEmusic_liked_playlists")
        async let albumsRaw = try? InnertubeClient.shared.browse(browseId: "FEmusic_liked_albums")
        let (likedJson, playlistsJson, albumsJson) = await (likedRaw, playlistsRaw, albumsRaw)

        var liked: [Song]
        if let likedJson {
            let firstPage = InnertubeParser.parseDetailPage(likedJson, browseId: "FEmusic_liked_videos")
            var collected = firstPage.songs
            var seen = Set(collected.map(\.videoId))
            var continuation = firstPage.continuation
            var usedTokens = Set<String>()
            var pageCount = 0

            while let token = continuation, !token.isEmpty, pageCount < 15, usedTokens.insert(token).inserted {
                pageCount += 1
                guard let nextJson = try? await InnertubeClient.shared.browse(browseId: "FEmusic_liked_videos", continuation: token) else {
                    break
                }
                let nextPage = InnertubeParser.parseDetailPage(nextJson, browseId: "FEmusic_liked_videos")
                let fresh = nextPage.songs.filter { seen.insert($0.videoId).inserted }
                if fresh.isEmpty { break }
                collected.append(contentsOf: fresh)
                continuation = nextPage.continuation
            }

            liked = collected.filter { !unlikedVideoIds.contains($0.videoId) }
            for s in liked { likedVideoIds.insert(s.videoId) }
        } else {
            liked = (libraryPage?.likedSongs ?? []).filter { !unlikedVideoIds.contains($0.videoId) }
        }

        var shelves: [HomeShelf] = []
        if let playlistsJson,
           let p = InnertubeParser.parseLibraryPage(playlistsJson).shelves.first,
           !p.items.isEmpty {
            shelves.append(HomeShelf(title: "Playlists", items: p.items))
        } else if let existingPlaylists = libraryPage?.shelves.first(where: { $0.title == "Playlists" }) {
            shelves.append(existingPlaylists)
        }

        if let albumsJson,
           let a = InnertubeParser.parseLibraryPage(albumsJson).shelves.first,
           !a.items.isEmpty {
            shelves.append(HomeShelf(title: "Albums", items: a.items))
        } else if let existingAlbums = libraryPage?.shelves.first(where: { $0.title == "Albums" }) {
            shelves.append(existingAlbums)
        }

        return LibraryPage(likedSongs: liked, librarySongs: [], shelves: shelves)
    }

    func loadLibrary(force: Bool = false) async {
        guard isSignedIn else {
            libraryPage = nil
            return
        }
        if !force && (isLoadingLibrary || libraryPage != nil) { return }
        isLoadingLibrary = true
        defer { isLoadingLibrary = false }
        if let page = try? await fetchLibrary(), !page.isEmpty {
            self.libraryPage = page
        }
    }

    func fetchWatchQueue(videoId: String?, playlistId: String? = nil, params: String? = nil) async throws -> [Song] {
        let json = try await InnertubeClient.shared.next(videoId: videoId, playlistId: playlistId, params: params)
        return InnertubeParser.parseWatchQueue(json)
    }

    func toggleLike(song: Song) async {
        let wasLiked = likedVideoIds.contains(song.videoId)
        if wasLiked {
            likedVideoIds.remove(song.videoId)
            likedSongs.removeAll { $0.videoId == song.videoId }
            unlikedVideoIds.insert(song.videoId)
            libraryPage?.likedSongs.removeAll { $0.videoId == song.videoId }
        } else {
            unlikedVideoIds.remove(song.videoId)
            likedVideoIds.insert(song.videoId)
            likedSongs.removeAll { $0.videoId == song.videoId }
            likedSongs.insert(song, at: 0)
        }
        UserDefaults.standard.set(Array(unlikedVideoIds), forKey: unlikedIdsKey)
        if let data = try? JSONEncoder().encode(likedSongs) {
            UserDefaults.standard.set(data, forKey: localLikesKey)
        }
        if isSignedIn {
            try? await InnertubeClient.shared.rate(videoId: song.videoId, status: wasLiked ? .indifferent : .like)
        }
    }

    func refreshAccount() async {
        let signedIn = await InnertubeClient.shared.isSignedIn
        isSignedIn = signedIn
        guard signedIn else {
            account = nil
            channels = []
            libraryPage = nil
            return
        }
        if let menu = try? await InnertubeClient.shared.accountMenu() {
            account = InnertubeParser.parseAccount(menu)
        }
        if let list = try? await InnertubeClient.shared.accountsList() {
            channels = InnertubeParser.parseAccountChannels(list)
        }
    }
}


// MARK: - Spotify-Style Recommendation Engine

enum MixTheme: String, Codable, Hashable, Sendable {
    case dailyMix
    case discoverWeekly
    case onRepeat
    case artistMix
}

struct PersonalizedMix: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let badge: String
    let theme: MixTheme
    let songs: [Song]
}

private struct ListeningSignal: Codable, Sendable {
    var song: Song
    var playCount: Int = 0
    var completionCount: Int = 0
    var skipCount: Int = 0
    var lastPlayedAt: Date = Date()

    var affinityScore: Double {
        let base = Double(playCount) * 2.0 + Double(completionCount) * 3.0 - Double(skipCount) * 2.0
        let ageDays = max(0, Date().timeIntervalSince(lastPlayedAt) / 86400.0)
        let recencyBoost = max(0.25, 1.5 - ageDays * 0.08)
        return max(0.1, base * recencyBoost)
    }
}

@MainActor
final class RecommendationEngine: ObservableObject {
    static let shared = RecommendationEngine()

    @Published var mixes: [PersonalizedMix] = []
    @Published var recentHistory: [Song] = []
    @Published var isGeneratingMixes: Bool = false

    private let signalsKey = "bitchord_rec_signals_v1"
    private let historyKey = "bitchord_rec_history_v1"
    private let mixesCacheKey = "bitchord_rec_mixes_v1"
    private let mixesUpdatedKey = "bitchord_rec_mixes_ts_v1"

    private var signals: [String: ListeningSignal] = [:]
    private var lastMixRefresh: Date?

    init() {
        if let data = UserDefaults.standard.data(forKey: signalsKey),
           let decoded = try? JSONDecoder().decode([String: ListeningSignal].self, from: data) {
            self.signals = decoded
        }
        if let data = UserDefaults.standard.data(forKey: historyKey),
           let decoded = try? JSONDecoder().decode([Song].self, from: data) {
            self.recentHistory = decoded
        }
        if let data = UserDefaults.standard.data(forKey: mixesCacheKey),
           let decoded = try? JSONDecoder().decode([PersonalizedMix].self, from: data) {
            self.mixes = decoded
        }
        if let ts = UserDefaults.standard.object(forKey: mixesUpdatedKey) as? Date {
            self.lastMixRefresh = ts
        }
    }

    func recordPlay(_ song: Song) {
        var sig = signals[song.videoId] ?? ListeningSignal(song: song)
        sig.song = song
        sig.playCount += 1
        sig.lastPlayedAt = Date()
        signals[song.videoId] = sig

        recentHistory.removeAll { $0.videoId == song.videoId }
        recentHistory.insert(song, at: 0)
        if recentHistory.count > 40 {
            recentHistory = Array(recentHistory.prefix(40))
        }
        persistSignals()
    }

    func recordCompletion(_ song: Song) {
        var sig = signals[song.videoId] ?? ListeningSignal(song: song)
        sig.song = song
        sig.completionCount += 1
        sig.lastPlayedAt = Date()
        signals[song.videoId] = sig
        persistSignals()
    }

    func recordSkip(_ song: Song) {
        var sig = signals[song.videoId] ?? ListeningSignal(song: song)
        sig.song = song
        sig.skipCount += 1
        signals[song.videoId] = sig
        persistSignals()
    }

    func rankCandidates(_ candidates: [Song], excluding: Set<String> = []) -> [Song] {
        let artistScores = computeArtistAffinity()
        let recentIds = Set(recentHistory.prefix(8).map(\.videoId))
        var seen = excluding
        var scored: [(song: Song, score: Double)] = []

        for s in candidates {
            guard seen.insert(s.videoId).inserted else { continue }
            var score = 1.0
            let key = normalizeArtist(s.artist)
            if let aScore = artistScores[key] {
                score += min(aScore * 0.4, 8.0)
            }
            if let sig = signals[s.videoId] {
                score -= Double(sig.skipCount) * 2.5
                if sig.completionCount > 0 { score += 1.2 }
            }
            if recentIds.contains(s.videoId) {
                score -= 3.0
            }
            if YtMusicRepository.shared.likedVideoIds.contains(s.videoId) {
                score += 1.5
            }
            scored.append((s, score))
        }

        return scored.sorted { $0.score > $1.score }.map(\.song)
    }

    func buildRadio(for seed: Song) async -> [Song] {
        let raw = (try? await YtMusicRepository.shared.fetchWatchQueue(videoId: seed.videoId)) ?? []
        let ranked = rankCandidates(raw, excluding: [seed.videoId])
        return [seed] + Array(ranked.prefix(25))
    }

    func queueRecommendations(basedOn queue: [Song], excluding: Set<String>) async -> [Song] {
        let seeds = Array(queue.prefix(2))
        guard !seeds.isEmpty else { return [] }
        var pool: [Song] = []
        for s in seeds {
            if let related = try? await YtMusicRepository.shared.fetchWatchQueue(videoId: s.videoId) {
                pool.append(contentsOf: related)
            }
        }
        let ranked = rankCandidates(pool, excluding: excluding)
        return Array(ranked.prefix(8))
    }

    func refreshMixes(force: Bool = false) async {
        if isGeneratingMixes { return }
        if !force, let last = lastMixRefresh, !mixes.isEmpty, Date().timeIntervalSince(last) < 1800 {
            return
        }

        let seeds = gatherSeedSongs()
        guard !seeds.isEmpty else { return }

        isGeneratingMixes = true
        defer { isGeneratingMixes = false }

        var candidatePool: [Song] = []
        for seed in seeds.prefix(3) {
            if let radio = try? await YtMusicRepository.shared.fetchWatchQueue(videoId: seed.videoId) {
                candidatePool.append(contentsOf: radio)
            }
        }

        let knownIds = Set(
            recentHistory.map(\.videoId)
            + YtMusicRepository.shared.combinedLikedSongs.map(\.videoId)
            + DownloadManager.shared.downloadedSongs.map(\.videoId)
        )

        var built: [PersonalizedMix] = []

        // 1. Daily Mix 1 (blend of radio discoveries + familiar taste)
        let dailyTracks = rankCandidates(candidatePool + seeds)
        if !dailyTracks.isEmpty {
            let topArtists = Array(Set(dailyTracks.prefix(6).map(\.artist).filter { !$0.isEmpty })).prefix(3).joined(separator: ", ")
            built.append(PersonalizedMix(
                id: "daily_mix_1",
                title: "Daily Mix 1",
                subtitle: topArtists.isEmpty ? "Tailored to your listening" : topArtists,
                badge: "MADE FOR YOU",
                theme: .dailyMix,
                songs: Array(dailyTracks.prefix(25))
            ))
        }

        // 2. Discover Weekly (strictly unheard tracks)
        let freshTracks = rankCandidates(candidatePool, excluding: knownIds)
        if !freshTracks.isEmpty {
            built.append(PersonalizedMix(
                id: "discover_weekly",
                title: "Discover Weekly",
                subtitle: "Fresh picks you haven't played yet",
                badge: "DISCOVER",
                theme: .discoverWeekly,
                songs: Array(freshTracks.prefix(20))
            ))
        }

        // 3. On Repeat (highest-affinity replayed / liked songs)
        let repeatCandidates = signals.values
            .sorted { $0.affinityScore > $1.affinityScore }
            .map(\.song)
        let repeatSongs = repeatCandidates.isEmpty ? Array(YtMusicRepository.shared.combinedLikedSongs.prefix(20)) : Array(repeatCandidates.prefix(20))
        if repeatSongs.count >= 3 {
            built.append(PersonalizedMix(
                id: "on_repeat",
                title: "On Repeat",
                subtitle: "Songs you keep coming back to",
                badge: "ON REPEAT",
                theme: .onRepeat,
                songs: repeatSongs
            ))
        }

        // 4. Because You Listen to [Top Artist]
        if let topArtist = topPreferredArtist(), let artistSeed = seeds.first(where: { normalizeArtist($0.artist) == normalizeArtist(topArtist) }) ?? seeds.first {
            var artistPool = (try? await YtMusicRepository.shared.fetchWatchQueue(videoId: artistSeed.videoId)) ?? []
            if let searchRes = try? await YtMusicRepository.shared.search(query: topArtist, filter: .songs) {
                for row in searchRes.rows {
                    if case .track(let s) = row { artistPool.append(s) }
                    else if case .topTrack(let s) = row { artistPool.append(s) }
                }
            }
            let artistMixSongs = rankCandidates(artistPool)
            if !artistMixSongs.isEmpty {
                built.append(PersonalizedMix(
                    id: "artist_mix_\(normalizeArtist(topArtist))",
                    title: "\(topArtist) Mix",
                    subtitle: "Based on your listens to \(topArtist)",
                    badge: "ARTIST MIX",
                    theme: .artistMix,
                    songs: Array(artistMixSongs.prefix(20))
                ))
            }
        }

        if !built.isEmpty {
            self.mixes = built
            self.lastMixRefresh = Date()
            UserDefaults.standard.set(self.lastMixRefresh, forKey: mixesUpdatedKey)
            if let data = try? JSONEncoder().encode(built) {
                UserDefaults.standard.set(data, forKey: mixesCacheKey)
            }
        }
    }

    private func gatherSeedSongs() -> [Song] {
        var seeds: [Song] = []
        var seen = Set<String>()
        let topSignals = signals.values.sorted { $0.affinityScore > $1.affinityScore }.map(\.song)
        let liked = YtMusicRepository.shared.combinedLikedSongs
        let downloaded = DownloadManager.shared.downloadedSongs
        let imported = SpotifyImportStore.shared.playlists.flatMap(\.songs)

        for s in topSignals + recentHistory + liked + downloaded + imported {
            if seen.insert(s.videoId).inserted {
                seeds.append(s)
            }
        }
        return seeds
    }

    private func computeArtistAffinity() -> [String: Double] {
        var scores: [String: Double] = [:]
        for sig in signals.values {
            let key = normalizeArtist(sig.song.artist)
            guard !key.isEmpty else { continue }
            scores[key, default: 0] += sig.affinityScore
        }
        for s in YtMusicRepository.shared.combinedLikedSongs {
            let key = normalizeArtist(s.artist)
            guard !key.isEmpty else { continue }
            scores[key, default: 0] += 3.0
        }
        for s in DownloadManager.shared.downloadedSongs {
            let key = normalizeArtist(s.artist)
            guard !key.isEmpty else { continue }
            scores[key, default: 0] += 2.0
        }
        return scores
    }

    private func topPreferredArtist() -> String? {
        let scores = computeArtistAffinity()
        guard let bestKey = scores.max(by: { $0.value < $1.value })?.key else { return nil }
        for s in recentHistory + YtMusicRepository.shared.combinedLikedSongs + DownloadManager.shared.downloadedSongs {
            if normalizeArtist(s.artist) == bestKey {
                return s.artist.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? s.artist
            }
        }
        return nil
    }

    private func normalizeArtist(_ raw: String) -> String {
        (raw.components(separatedBy: ",").first ?? raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private func persistSignals() {
        if signals.count > 250 {
            let trimmed = signals.values
                .sorted { $0.lastPlayedAt > $1.lastPlayedAt }
                .prefix(250)
            signals = Dictionary(uniqueKeysWithValues: trimmed.map { ($0.song.videoId, $0) })
        }
        if let data = try? JSONEncoder().encode(signals) {
            UserDefaults.standard.set(data, forKey: signalsKey)
        }
        if let data = try? JSONEncoder().encode(recentHistory) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
    }
}
