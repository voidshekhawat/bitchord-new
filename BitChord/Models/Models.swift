import Foundation

// MARK: - Queue & Track Identity

enum QueueTier: String, Codable, Sendable {
    case userQueue = "USER_QUEUE"
    case context = "CONTEXT"
    case autoplay = "AUTOPLAY"
}

struct QueueEntryIdentity: Hashable, Codable, Sendable {
    let mediaId: String
    let queueEntryId: String?
    let occurrence: Int
}

struct ArtistRef: Hashable, Codable, Sendable {
    let name: String
    let browseId: String?

    init(name: String, browseId: String? = nil) {
        self.name = name
        self.browseId = browseId
    }
}

enum PlaybackSourceType: String, Codable, Sendable {
    case home = "HOME"
    case search = "SEARCH"
    case history = "HISTORY"
    case replay = "REPLAY"
    case explore = "EXPLORE"
    case browse = "BROWSE"
    case sharedLink = "SHARED_LINK"
    case queue = "QUEUE"
}

// MARK: - Song

struct Song: Identifiable, Hashable, Codable, Sendable {
    var id: String { queueEntryId ?? "\(videoId)@\(setVideoId ?? "")" }

    let videoId: String
    let title: String
    let artist: String
    var thumbnailUrl: String?
    var durationText: String? = nil
    var artistId: String? = nil
    var artists: [ArtistRef] = []
    var albumId: String? = nil
    var albumName: String? = nil
    var isVideo: Bool = false
    var isVideoOrigin: Bool = false
    var setVideoId: String? = nil
    var queueTier: QueueTier = .context
    var queueEntryId: String? = nil
    var radioName: String? = nil
    var localUri: String? = nil
    var downloadFormat: String? = nil
    var localPath: String? = nil
    var trackNumber: Int? = nil
    var sourceQuality: String? = nil
    var sourceHiRes: Bool = false
    var isExplicit: Bool? = nil
    var playbackSource: String? = nil
    var playbackSourceType: PlaybackSourceType? = nil
    var playbackSourceId: String? = nil
    var feedbackToken: String? = nil

    var fromAutoplay: Bool { queueTier == .autoplay }
    var isMatchPending: Bool { videoId.hasPrefix("sp:") }
    var isMatchMissing: Bool { videoId.hasPrefix("sp-miss:") }
    var isUnresolvedSpotify: Bool { isMatchPending || isMatchMissing }

    func artworkAt(_ px: Int) -> String? {
        if let url = thumbnailUrl, !url.isEmpty {
            return url.artworkAt(px)
        }
        if !videoId.isEmpty && !isUnresolvedSpotify {
            return "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"
        }
        return nil
    }

    var durationMillis: Int64 {
        durationText?.durationMillis ?? 0
    }

    func isSameTrackAs(_ other: Song?) -> Bool {
        guard let other else { return false }
        return title == other.title && artist == other.artist
    }
}

enum ArtSize {
    static let row = 160
    static let card = 480
    static let header = 720
    static let notification = 544
    static let player = 1200
}

extension String {
    var durationMillis: Int64 {
        let parts = trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":")
            .compactMap { Int64($0.trimmingCharacters(in: .whitespaces)) }
        let seconds: Int64
        switch parts.count {
        case 2: seconds = parts[0] * 60 + parts[1]
        case 3: seconds = parts[0] * 3600 + parts[1] * 60 + parts[2]
        default: return 0
        }
        return max(0, seconds * 1000)
    }

    func artworkAt(_ px: Int) -> String? {
        var result = self
        if result.hasPrefix("//") {
            result = "https:" + result
        }
        if let regex = try? NSRegularExpression(pattern: #"w\d+-h\d+"#) {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "w\(px)-h\(px)")
        }
        if result.contains("ggpht.com") || result.contains("googleusercontent.com") {
            if let regex = try? NSRegularExpression(pattern: #"=s\d+"#) {
                let range = NSRange(result.startIndex..., in: result)
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "=s\(px)")
            }
        }
        return result
    }
}

// MARK: - Browse & Search

enum BrowseType: String, Codable, Sendable {
    case album = "ALBUM"
    case artist = "ARTIST"
    case playlist = "PLAYLIST"
    case other = "OTHER"
}

struct BrowseItem: Identifiable, Hashable, Codable, Sendable {
    var id: String { browseId }
    let browseId: String
    let title: String
    let subtitle: String
    let thumbnailUrl: String?
    let type: BrowseType
}

enum SearchResult: Identifiable, Hashable, Sendable {
    case topTrack(Song)
    case track(Song)
    case browse(BrowseItem)

    var id: String {
        switch self {
        case .topTrack(let s): return "top:\(s.videoId)"
        case .track(let s): return "track:\(s.id)"
        case .browse(let b): return "browse:\(b.browseId)"
        }
    }
}

enum SearchFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case songs = "Songs"
    case videos = "Videos"
    case albums = "Albums"
    case artists = "Artists"
    case playlists = "Playlists"
    case library = "Library"

    var id: String { rawValue }

    var params: String? {
        switch self {
        case .all: return nil
        case .songs: return "EgWKAQIIAWoKEAkQChAFEAMQBA=="
        case .videos: return "EgWKAQIQAWoKEAkQChAFEAMQBA=="
        case .albums: return "EgWKAQIYAWoKEAkQChAFEAMQBA=="
        case .artists: return "EgWKAQIgAWoKEAkQChAFEAMQBA=="
        case .playlists: return "EgWKAQIoAWoKEAkQChAFEAMQBA=="
        case .library: return "agIYBA=="
        }
    }

    var requiresAuth: Bool { self == .library }
}

// MARK: - Home, Explore, Library & Detail

struct ShelfItem: Identifiable, Hashable, Codable, Sendable {
    var id: String { "\(videoId ?? "")|\(browseId ?? "")|\(title)" }
    let title: String
    let subtitle: String
    let thumbnailUrl: String?
    let videoId: String?
    let browseId: String?
    var isVideo: Bool = false
}

enum ShelfLayout: String, Codable, Sendable {
    case cards = "CARDS"
    case list = "LIST"
    case video = "VIDEO"
}

struct HomeShelf: Identifiable, Hashable, Codable, Sendable {
    var id: String { "\(title)|\(moreBrowseId ?? "")" }
    let title: String
    let items: [ShelfItem]
    var subtitle: String = ""
    var moreBrowseId: String? = nil
    var moreParams: String? = nil
    var layout: ShelfLayout = .cards
}

struct HomeFeed: Sendable {
    let shelves: [HomeShelf]
    let continuation: String?
}

struct MoodGenre: Identifiable, Hashable, Codable, Sendable {
    var id: String { "\(browseId)|\(params ?? "")|\(title)" }
    let title: String
    let browseId: String
    let params: String?
    var thumbnailUrl: String? = nil
    var stripeColor: Int64? = nil
}

struct MoodGenreSection: Identifiable, Hashable, Codable, Sendable {
    var id: String { title }
    let title: String
    let items: [MoodGenre]
}

struct LibraryState: Hashable, Codable, Sendable {
    let playlistId: String
    let saved: Bool
}

struct SubscriptionState: Hashable, Codable, Sendable {
    let channelId: String
    let subscribed: Bool
}

struct DetailPage: Sendable {
    let browseId: String
    let title: String
    let subtitle: String
    let thumbnailUrl: String?
    let songs: [Song]
    var type: BrowseType = .other
    var continuation: String? = nil
    var sections: [HomeShelf] = []
    var suggestedSongs: [Song] = []
    var library: LibraryState? = nil
    var description: String? = nil
    var subscriberCountText: String? = nil
    var monthlyListenerCount: String? = nil
    var subscription: SubscriptionState? = nil
}

struct ArtistPage: Sendable {
    let songs: [Song]
    let moreSongsBrowseId: String?
    let sections: [HomeShelf]
    var thumbnailUrl: String? = nil
    var name: String? = nil
    var description: String? = nil
    var subscriberCountText: String? = nil
    var monthlyListenerCount: String? = nil
    var subscription: SubscriptionState? = nil
    var radio: WatchTarget? = nil
    var shuffle: WatchTarget? = nil
}

struct LibraryPage: Sendable {
    var likedSongs: [Song]
    let librarySongs: [Song]
    let shelves: [HomeShelf]
    var likedContinuation: String? = nil

    var isEmpty: Bool {
        likedSongs.isEmpty && librarySongs.isEmpty && shelves.isEmpty
    }
}

// MARK: - Account & Playlists

struct Account: Hashable, Codable, Sendable {
    let name: String
    let email: String
    let thumbnailUrl: String?
}

struct AccountChannel: Identifiable, Hashable, Codable, Sendable {
    var id: String { pageId ?? dataSyncId ?? name }
    let name: String
    let subtitle: String
    let thumbnailUrl: String?
    let pageId: String?
    let dataSyncId: String?
    let activeOnWeb: Bool
}

enum LikeStatus: String, Codable, Sendable {
    case like = "LIKE"
    case dislike = "DISLIKE"
    case indifferent = "INDIFFERENT"
}

enum PlaylistPrivacy: String, CaseIterable, Identifiable, Codable, Sendable {
    case `private` = "PRIVATE"
    case unlisted = "UNLISTED"
    case `public` = "PUBLIC"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .private: return "Private"
        case .unlisted: return "Unlisted"
        case .public: return "Public"
        }
    }
}

struct UserPlaylist: Identifiable, Hashable, Codable, Sendable {
    var id: String { playlistId }
    let playlistId: String
    let title: String
    let subtitle: String
    let thumbnailUrl: String?
    var browseId: String { "VL\(playlistId)" }
}

struct SongMenu: Sendable {
    let likeStatus: LikeStatus?
    let inLibrary: Bool
    let addToLibraryToken: String?
    let removeFromLibraryToken: String?
}

struct VersionTimeMap: Sendable {
    struct Segment: Sendable {
        let fromStartMs: Int64
        let toStartMs: Int64
        let durationMs: Int64
    }

    let segments: [Segment]

    func map(positionMs: Int64) -> Int64 {
        for segment in segments {
            if positionMs < segment.fromStartMs { return segment.toStartMs }
            let into = positionMs - segment.fromStartMs
            if into < segment.durationMs { return segment.toStartMs + into }
        }
        guard let last = segments.last else { return positionMs }
        return last.toStartMs + last.durationMs
    }

    func inverted() -> VersionTimeMap {
        VersionTimeMap(segments: segments.map {
            Segment(fromStartMs: $0.toStartMs, toStartMs: $0.fromStartMs, durationMs: $0.durationMs)
        }.sorted { $0.fromStartMs < $1.fromStartMs })
    }
}

struct VersionPair: Sendable {
    let song: Song
    let timeMap: VersionTimeMap?
}
