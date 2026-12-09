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
