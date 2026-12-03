import Foundation

enum LrcParser {
    static func parse(_ raw: String) -> [LyricLine] {
        let enhanced = parseEnhanced(raw)
        if !enhanced.isEmpty { return withBackgroundVocals(enhanced) }

        let pattern = #"^\[(\d{1,3}):(\d{2})(?:[.:](\d{2,3}))?\](.*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var lines: [LyricLine] = []
        for rawLine in raw.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            guard let match = regex.firstMatch(in: trimmed, range: range) else { continue }
            let m = Int64((trimmed as NSString).substring(with: match.range(at: 1))) ?? 0
            let s = Int64((trimmed as NSString).substring(with: match.range(at: 2))) ?? 0
            let fracStr = match.range(at: 3).location != NSNotFound ? (trimmed as NSString).substring(with: match.range(at: 3)) : "0"
            let ms = parseFraction(fracStr)
            let text = (trimmed as NSString).substring(with: match.range(at: 4)).trimmingCharacters(in: .whitespaces)
            let timeMs = (m * 60 + s) * 1000 + ms
            if !text.isEmpty {
                lines.append(LyricLine(timeMs: timeMs, text: text))
            }
        }
        return withBackgroundVocals(lines.sorted { $0.timeMs < $1.timeMs })
    }

    static func parseEnhanced(_ raw: String) -> [LyricLine] {
        let lineRegex = try? NSRegularExpression(pattern: #"^\[(\d{1,3}):(\d{2})[.:](\d{2,3})\](.*)$"#)
        let wordRegex = try? NSRegularExpression(pattern: #"<(\d{1,3}):(\d{2})[.:](\d{2,3})>([^<]*)"#)
        guard let lineRegex, let wordRegex else { return [] }

        var rows: [(timeMs: Int64, words: [(Int64, String)])] = []
        for rawLine in raw.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            guard let m = lineRegex.firstMatch(in: trimmed, range: range) else { continue }
            let ns = trimmed as NSString
            let min = Int64(ns.substring(with: m.range(at: 1))) ?? 0
            let sec = Int64(ns.substring(with: m.range(at: 2))) ?? 0
            let ms = parseFraction(ns.substring(with: m.range(at: 3)))
            let lineMs = (min * 60 + sec) * 1000 + ms
            let body = ns.substring(with: m.range(at: 4))
            let wordMatches = wordRegex.matches(in: body, range: NSRange(body.startIndex..., in: body))
            var wList: [(Int64, String)] = []
            for wm in wordMatches {
                let bns = body as NSString
                let wMin = Int64(bns.substring(with: wm.range(at: 1))) ?? 0
                let wSec = Int64(bns.substring(with: wm.range(at: 2))) ?? 0
                let wMs = parseFraction(bns.substring(with: wm.range(at: 3)))
                let wTime = (wMin * 60 + wSec) * 1000 + wMs
                let wText = bns.substring(with: wm.range(at: 4))
                wList.append((wTime, wText))
            }
            if !wList.isEmpty {
                rows.append((lineMs, wList))
            }
        }
        guard !rows.isEmpty else { return [] }
        rows.sort { $0.timeMs < $1.timeMs }

        return rows.enumerated().map { idx, row in
            let nextLineMs = idx + 1 < rows.count ? rows[idx + 1].timeMs : row.timeMs + 4000
            let words: [LyricWord] = row.words.enumerated().map { wIdx, w in
                let end = wIdx + 1 < row.words.count ? row.words[wIdx + 1].0 : nextLineMs
                return LyricWord(startMs: w.0, endMs: max(w.0, end), text: w.1)
            }
            let fullText = words.map(\.text).joined().trimmingCharacters(in: .whitespaces)
            return LyricLine(timeMs: row.timeMs, endMs: nextLineMs, text: fullText, words: words)
        }
    }

    static func withBackgroundVocals(_ lines: [LyricLine]) -> [LyricLine] {
        lines.map { line in
            guard line.background == nil, !line.isGap else { return line }
            let trimmed = line.text.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasSuffix(")"), let openIdx = trimmed.lastIndex(of: "("), openIdx > trimmed.startIndex else {
                return line
            }
            let lead = String(trimmed[..<openIdx]).trimmingCharacters(in: .whitespaces)
            let bgText = String(trimmed[openIdx...])
            guard !lead.isEmpty else { return line }
            var copy = line
            copy = LyricLine(
                timeMs: line.timeMs,
                endMs: line.endMs,
                text: lead,
                words: line.words,
                background: BackgroundLyricLine(timeMs: line.timeMs, endMs: line.endMs, text: bgText),
                alignment: line.alignment,
                agent: line.agent,
                isGap: line.isGap
            )
            return copy
        }
    }

    static func toLrc(_ lines: [LyricLine]) -> String {
        guard !lines.isEmpty else { return "" }
        if !lines.contains(where: { $0.timeMs > 0 }) {
            return lines.map { $0.flattened() }.joined(separator: "\n")
        }
        return lines.sorted { $0.timeMs < $1.timeMs }.map { line in
            let totalSec = line.timeMs / 1000
            let min = totalSec / 60
            let sec = totalSec % 60
            let cs = (line.timeMs % 1000) / 10
            return String(format: "[%02d:%02d.%02d]%@", min, sec, cs, line.flattened())
        }.joined(separator: "\n")
    }

    private static func parseFraction(_ raw: String) -> Int64 {
        let val = Int64(raw) ?? 0
        return raw.count == 2 ? val * 10 : val
    }
}
