import Foundation

struct LyricWord: Hashable, Codable, Sendable {
    let startMs: Int64
    let endMs: Int64
    let text: String
}

enum LyricAlignment: String, Codable, Sendable {
    case leading
    case trailing
}

struct BackgroundLyricLine: Hashable, Codable, Sendable {
    let timeMs: Int64
    var endMs: Int64? = nil
    let text: String
    var words: [LyricWord] = []

    func flattened() -> String {
        if words.isEmpty { return text }
        let joined = words.map(\.text).joined()
        if !joined.contains(where: { $0.isWhitespace }) && words.count > 1 {
            return words.map(\.text).joined(separator: " ")
        }
        return joined
    }
}

struct LyricLine: Identifiable, Hashable, Codable, Sendable {
    var id: String { "\(timeMs)-\(text.prefix(16))" }
    let timeMs: Int64
    var endMs: Int64? = nil
    let text: String
    var words: [LyricWord] = []
    var background: BackgroundLyricLine? = nil
    var alignment: LyricAlignment = .leading
    var agent: String? = nil
    var isGap: Bool = false

    func flattened() -> String {
        if words.isEmpty { return text }
        let joined = words.map(\.text).joined()
        if !joined.contains(where: { $0.isWhitespace }) && words.count > 1 {
            return words.map(\.text).joined(separator: " ")
        }
        return joined
    }
}

enum LyricsSource: String, CaseIterable, Identifiable, Codable, Sendable {
    case betterLyrics = "BetterLyrics"
    case biniLyrics = "BiniLyrics"
    case lrcRed = "lrc.red"
    case lrclib = "LRCLIB"
    case kugou = "KuGou"
    case youtubeMusic = "YouTube Music"
    case genius = "Genius"

    var id: String { rawValue }
}

struct LyricsResult: Sendable {
    let source: LyricsSource
    let lines: [LyricLine]
    var isSynced: Bool { lines.contains { $0.timeMs > 0 } }
    var hasWordSync: Bool { lines.contains { !$0.words.isEmpty } }
}
