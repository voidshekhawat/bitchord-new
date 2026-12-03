import Foundation

final class ServerClock: @unchecked Sendable {
    private struct Sample {
        let offsetMs: Int64
        let roundTripMs: Int64
        let takenAtMs: Int64
    }

    private let lock = NSLock()
    private var samples: [Sample] = []
    private(set) var offsetMs: Int64?
    private(set) var roundTripMs: Int64 = 0

    var synced: Bool { offsetMs != nil }

    func nowMs() -> Int64 {
        Int64(ProcessInfo.processInfo.systemUptime * 1000.0)
    }

    func record(sentAtLocalMs: Int64, serverMs: Int64, receivedAtLocalMs: Int64) {
        lock.lock()
        defer { lock.unlock() }
        let rtt = max(0, receivedAtLocalMs - sentAtLocalMs)
        let midpoint = sentAtLocalMs + rtt / 2
        samples.append(Sample(offsetMs: serverMs - midpoint, roundTripMs: rtt, takenAtMs: receivedAtLocalMs))
        if samples.count > 12 { samples.removeFirst() }

        let cutoff = receivedAtLocalMs - 120_000
        let usable = samples.filter { $0.takenAtMs >= cutoff }
        let pool = usable.isEmpty ? samples : usable
        if let best = pool.min(by: { $0.roundTripMs < $1.roundTripMs }) {
            offsetMs = best.offsetMs
            roundTripMs = best.roundTripMs
        }
    }

    func serverNowMs() -> Int64? {
        lock.lock()
        defer { lock.unlock() }
        return offsetMs.map { nowMs() + $0 }
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        samples.removeAll()
        offsetMs = nil
        roundTripMs = 0
    }
}
