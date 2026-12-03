import Foundation

enum QueueTimeline {
    static let backRestartsAfterMs: Int64 = 10_000

    static func asQueueEntry(_ song: Song, tier: QueueTier) -> Song {
        var copy = song
        copy.queueTier = tier
        if copy.queueEntryId == nil {
            copy.queueEntryId = UUID().uuidString
        }
        return copy
    }

    static func autoplaySectionStart(in timeline: [Song], currentIndex: Int) -> Int {
        let after = max(0, min(currentIndex + 1, timeline.count))
        return (after..<timeline.count).first(where: { timeline[$0].fromAutoplay }) ?? timeline.count
    }

    static func insertPlayNext(_ song: Song, into timeline: inout [Song], currentIndex: Int) {
        let entry = asQueueEntry(song, tier: .userQueue)
        let insertAt = min(max(0, currentIndex + 1), timeline.count)
        timeline.insert(entry, at: insertAt)
    }

    static func appendToUserQueue(_ song: Song, into timeline: inout [Song], currentIndex: Int) {
        let entry = asQueueEntry(song, tier: .userQueue)
        let afterCurrent = max(0, min(currentIndex + 1, timeline.count))
        let insertAt = (afterCurrent..<timeline.count).first(where: { timeline[$0].queueTier != .userQueue }) ?? timeline.count
        timeline.insert(entry, at: insertAt)
    }

    static func extendAutoplay(existing: [Song], candidates: [Song], limit: Int = 20) -> [Song] {
        var taken = existing
        var perArtist: [String: Int] = [:]
        var out: [Song] = []
        for candidate in candidates where !candidate.isVideo {
            if out.count >= limit { break }
            if taken.contains(where: { $0.isSameTrackAs(candidate) || $0.videoId == candidate.videoId }) {
                continue
            }
            let artistKey = candidate.artist.lowercased().trimmingCharacters(in: .whitespaces)
            let count = perArtist[artistKey] ?? 0
            if count >= 2 { continue }
            perArtist[artistKey] = count + 1
            let entry = asQueueEntry(candidate, tier: .autoplay)
            taken.append(entry)
            out.append(entry)
        }
        return out
    }
}
