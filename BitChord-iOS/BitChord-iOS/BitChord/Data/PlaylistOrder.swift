import Foundation

struct PlaylistMove: Sendable {
    let setVideoId: String
    let before: String?
}

func playlistMoves(current: [String], target: [String]) -> [PlaylistMove] {
    guard current != target,
          current.count == target.count,
          Set(current) == Set(target),
          Set(current).count == current.count else { return [] }

    var position: [String: Int] = [:]
    for (idx, id) in current.enumerated() { position[id] = idx }
    let mapped = target.compactMap { position[$0] }
    let stayIndices = Set(longestIncreasingRun(mapped))
    let stay = Set(stayIndices.map { target[$0] })

    var moves: [PlaylistMove] = []
    for idx in target.indices.reversed() {
        let id = target[idx]
        if stay.contains(id) { continue }
        let before = (idx + 1 < target.count) ? target[idx + 1] : nil
        moves.append(PlaylistMove(setVideoId: id, before: before))
    }
    return moves
}

private func longestIncreasingRun(_ values: [Int]) -> [Int] {
    guard !values.isEmpty else { return [] }
    var tails = [Int](repeating: 0, count: values.count)
    var previous = [Int](repeating: -1, count: values.count)
    var length = 0
    for i in values.indices {
        var low = 0, high = length
        while low < high {
            let mid = (low + high) / 2
            if values[tails[mid]] < values[i] { low = mid + 1 } else { high = mid }
        }
        if low > 0 { previous[i] = tails[low - 1] }
        tails[low] = i
        if low == length { length += 1 }
    }
    var run: [Int] = []
    var at = tails[length - 1]
    while at >= 0 {
        run.append(at)
        at = previous[at]
    }
    return run.reversed()
}
