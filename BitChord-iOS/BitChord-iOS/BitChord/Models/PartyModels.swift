import Foundation

struct PartyTrack: Identifiable, Codable, Hashable, Sendable {
    var id: String { videoId }
    let videoId: String
    var title: String = ""
    var artist: String = ""
    var thumbnailUrl: String? = nil
    var durationMs: Int64? = nil
    var fromAutoplay: Bool = false
}

struct PartyMember: Identifiable, Codable, Hashable, Sendable {
    var id: String { memberId }
    let memberId: String
    var userId: String = ""
    var displayName: String = ""
    var avatarUrl: String? = nil
    var isHost: Bool = false
    var connected: Bool = false
    var joinedAtMs: Int64 = 0
    var lastSeenMs: Int64 = 0
}

struct PartyPlayback: Codable, Hashable, Sendable {
    var seq: Int64 = 0
    var track: PartyTrack? = nil
    var queueSeq: Int64 = 0
    var queueLength: Int = 0
    var queueIndex: Int = -1
    var isPlaying: Bool = false
    var positionMs: Int64 = 0
    var anchorMs: Int64 = 0
    var effectivePositionMs: Int64 = 0
    var updatedBy: String? = nil
    var startedBy: String? = nil
    var startedByName: String? = nil
    var autoplayEnabled: Bool = false
    var updatedAtMs: Int64 = 0
}

struct PartyQueue: Codable, Hashable, Sendable {
    var seq: Int64 = 0
    var index: Int = -1
    var items: [PartyTrack] = []
}

struct PartySnapshot: Codable, Hashable, Sendable {
    var code: String = ""
    var createdAtMs: Int64 = 0
    var maxMembers: Int = 5
    var hostOnlyControl: Bool = false
    var members: [PartyMember] = []
    var playback: PartyPlayback = PartyPlayback()
    var queue: PartyQueue = PartyQueue()
    var serverMs: Int64 = 0
}

struct PartyMembership: Codable, Sendable {
    let code: String
    let token: String
    let you: PartyMember
    let party: PartySnapshot
    var serverMs: Int64 = 0
}

struct JoinRequest: Codable, Sendable {
    let userId: String
    let deviceId: String
    let displayName: String
    var avatarUrl: String? = nil
    var maxMembers: Int? = nil
    var autoplayEnabled: Bool? = nil
}

func partyQueueIndexOf(queue: PartyQueue, playback: PartyPlayback, videoId: String?) -> Int {
    guard let videoId else { return -1 }
    let items = queue.items
    let hint = playback.queueSeq == queue.seq ? playback.queueIndex : queue.index
    if hint >= 0 && hint < items.count && items[hint].videoId == videoId {
        return hint
    }
    var best = -1
    var bestDistance = Int.max
    for i in items.indices where items[i].videoId == videoId {
        let distance = i >= hint ? (i - hint) : (hint - i) * 2 + 1
        if distance < bestDistance {
            best = i
            bestDistance = distance
        }
    }
    return best
}
