import Foundation

struct WatchTarget: Hashable, Codable, Sendable {
    let playlistId: String
    var videoId: String? = nil
    var params: String? = nil
}

enum TopPickKind: String, Codable, Sendable {
    case latestRelease = "LATEST_RELEASE"
    case personalStation = "PERSONAL_STATION"
    case mood = "MOOD"
    case artistAndSimilar = "ARTIST_AND_SIMILAR"
    case featuredArtist = "FEATURED_ARTIST"
    case newReleaseMix = "NEW_RELEASE_MIX"
    case discoveryStation = "DISCOVERY_STATION"
}

enum TopPickMood: String, CaseIterable, Identifiable, Codable, Sendable {
    case energy, relax, feelingBlue, feelGood, focus, heartbreak, love
    case afterHours, aloneTime, chill, commuting, eatingCooking, evening
    case fitness, gaming, home, morning, motivation, outdoors, party
    case sleep, social, sports, summertime, holiday, weekend, wellbeing, work

    var id: String { rawValue }
    static let categoryBrowseId = "FEmusic_moods_and_genres_category"

    var isCoreMood: Bool {
        switch self {
        case .energy, .relax, .feelingBlue, .feelGood, .focus, .heartbreak, .love:
            return true
        default:
            return false
        }
    }

    var title: String {
        switch self {
        case .energy: return "Energy"
        case .relax: return "Relax"
        case .feelingBlue: return "Feeling Blue"
        case .feelGood: return "Feel Good"
        case .focus: return "Focus"
        case .heartbreak: return "Heartbreak"
        case .love: return "Love"
        case .afterHours: return "After Hours"
        case .aloneTime: return "Alone Time"
        case .chill: return "Chill"
        case .commuting: return "Commuting"
        case .eatingCooking: return "Eating & Cooking"
        case .evening: return "Evening"
        case .fitness: return "Fitness"
        case .gaming: return "Gaming"
        case .home: return "Home"
        case .morning: return "Morning"
        case .motivation: return "Motivation"
        case .outdoors: return "Outdoors"
        case .party: return "Party"
        case .sleep: return "Sleep"
        case .social: return "Social"
        case .sports: return "Sports"
        case .summertime: return "Summertime Sounds"
        case .holiday: return "Holiday"
        case .weekend: return "Weekend"
        case .wellbeing: return "Wellbeing"
        case .work: return "Work"
        }
    }

    var params: String {
        switch self {
        case .energy, .motivation, .sports: return "ggMPOg1uX2lRZUZiMnNrQnJW"
        case .relax, .afterHours, .aloneTime, .chill, .eatingCooking, .evening, .home, .wellbeing:
            return "ggMPOg1uX1JOQWZFeDByc2Jm"
        case .feelingBlue, .heartbreak: return "ggMPOg1uX0JLQ0gySWZKZVY1"
        case .feelGood, .morning, .summertime, .holiday: return "ggMPOg1uXzZQbDB5eThLRTQ3"
        case .focus, .work: return "ggMPOg1uX0NvNGNhWThMYWRh"
        case .love: return "ggMPOg1uX0FzQ2FhZWtUY211"
        case .commuting: return "ggMPOg1uX044Z2o5WERLckpU"
        case .fitness, .outdoors: return "ggMPOg1uX09LWkhnTjRGRUJh"
        case .gaming: return "ggMPOg1uX3NmUVV4Vzl3WGQ0"
        case .party, .social, .weekend: return "ggMPOg1uX0pmQ0s2V0JRclZs"
        case .sleep: return "ggMPOg1uX1MxaFQ3Z0JMZkN4"
        }
    }
}

struct TopPick: Identifiable, Hashable, Codable, Sendable {
    var id: String { "\(kind.rawValue)|\(title)|\(browseId ?? watch?.playlistId ?? "")" }
    let kind: TopPickKind
    var title: String = ""
    var subtitle: String = ""
    var artistName: String? = nil
    var artistBrowseId: String? = nil
    var images: [String] = []
    var browseId: String? = nil
    var watch: WatchTarget? = nil
    var mood: TopPickMood? = nil
}
