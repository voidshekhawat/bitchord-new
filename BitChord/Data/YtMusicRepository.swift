import Foundation

@MainActor
final class YtMusicRepository: ObservableObject {
    static let shared = YtMusicRepository()

    @Published var likedVideoIds: Set<String> = []
    @Published var likedSongs: [Song] = []
    private let localLikesKey = "bitchord_local_liked_songs_v1"
    @Published var isSignedIn: Bool = false
    @Published var account: Account?
    @Published var channels: [AccountChannel] = []

    init() {
        if let data = UserDefaults.standard.data(forKey: localLikesKey),
           let decoded = try? JSONDecoder().decode([Song].self, from: data) {
            self.likedSongs = decoded
            self.likedVideoIds = Set(decoded.map(\.videoId))
        }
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
        async let likedRaw = InnertubeClient.shared.browse(browseId: "FEmusic_liked_videos")
        async let playlistsRaw = InnertubeClient.shared.browse(browseId: "FEmusic_liked_playlists")
        async let albumsRaw = InnertubeClient.shared.browse(browseId: "FEmusic_liked_albums")
        let (likedJson, playlistsJson, albumsJson) = try await (likedRaw, playlistsRaw, albumsRaw)
        let liked = InnertubeParser.parseDetailPage(likedJson, browseId: "FEmusic_liked_videos").songs
        for s in liked { likedVideoIds.insert(s.videoId) }
        var shelves: [HomeShelf] = []
        let pShelf = InnertubeParser.parseLibraryPage(playlistsJson).shelves
        let aShelf = InnertubeParser.parseLibraryPage(albumsJson).shelves
        if let p = pShelf.first { shelves.append(HomeShelf(title: "Playlists", items: p.items)) }
        if let a = aShelf.first { shelves.append(HomeShelf(title: "Albums", items: a.items)) }
        return LibraryPage(likedSongs: liked, librarySongs: [], shelves: shelves)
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
        } else {
            likedVideoIds.insert(song.videoId)
            likedSongs.removeAll { $0.videoId == song.videoId }
            likedSongs.insert(song, at: 0)
        }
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
