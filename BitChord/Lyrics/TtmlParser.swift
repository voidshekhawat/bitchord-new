import Foundation

final class TtmlParser: NSObject, XMLParserDelegate {
    private var lines: [LyricLine] = []
    private var currentPBeginMs: Int64 = 0
    private var currentPEndMs: Int64?
    private var currentAgent: String?
    private var currentWords: [LyricWord] = []
    private var currentBgWords: [LyricWord] = []
    private var currentTextBuffer = ""
    private var pendingSpace = false
    private var inP = false
    private var inSpan = false
    private var inBgSpan = false
    private var spanBeginMs: Int64 = 0
    private var spanEndMs: Int64 = 0

    static func parse(_ xmlString: String) -> [LyricLine] {
        guard let data = xmlString.data(using: .utf8) else { return [] }
        let parser = TtmlParser()
        let xml = XMLParser(data: data)
        xml.delegate = parser
        xml.parse()
        return assignDuets(parser.lines.sorted { $0.timeMs < $1.timeMs })
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if local == "p" {
            inP = true
            currentPBeginMs = Self.parseTime(attributeDict["begin"]) ?? 0
            currentPEndMs = Self.parseTime(attributeDict["end"])
            currentAgent = attributeDict["ttm:agent"]
            currentWords = []
            currentBgWords = []
            currentTextBuffer = ""
            pendingSpace = false
        } else if local == "span", inP {
            if attributeDict["ttm:role"] == "x-bg" {
                inBgSpan = true
                currentTextBuffer = ""
            } else {
                let hadInterSpanSpace = currentTextBuffer.contains(where: { $0.isWhitespace })
                inSpan = true
                spanBeginMs = Self.parseTime(attributeDict["begin"]) ?? currentPBeginMs
                spanEndMs = Self.parseTime(attributeDict["end"]) ?? currentPEndMs ?? spanBeginMs
                pendingSpace = hadInterSpanSpace
                currentTextBuffer = ""
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inP { currentTextBuffer += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if local == "span", inP {
            if inSpan {
                let prefix = pendingSpace ? " " : ""
                let word = LyricWord(startMs: spanBeginMs, endMs: max(spanBeginMs, spanEndMs), text: prefix + currentTextBuffer)
                if inBgSpan {
                    currentBgWords.append(word)
                } else {
                    currentWords.append(word)
                }
                inSpan = false
                pendingSpace = false
                currentTextBuffer = ""
            } else if inBgSpan {
                inBgSpan = false
                currentTextBuffer = ""
            }
        } else if local == "p", inP {
            inP = false
            let leadText = currentWords.isEmpty
                ? currentTextBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                : currentWords.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            let bgLine: BackgroundLyricLine? = currentBgWords.isEmpty ? nil : BackgroundLyricLine(
                timeMs: currentBgWords.first?.startMs ?? currentPBeginMs,
                endMs: currentBgWords.last?.endMs,
                text: currentBgWords.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines),
                words: currentBgWords
            )
            if !leadText.isEmpty {
                lines.append(LyricLine(
                    timeMs: currentPBeginMs,
                    endMs: currentPEndMs,
                    text: leadText,
                    words: currentWords,
                    background: bgLine,
                    agent: currentAgent
                ))
            }
        }
    }

    private static func parseTime(_ raw: String?) -> Int64? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.hasSuffix("s") {
            let sec = Double(raw.dropLast()) ?? 0
            return Int64(sec * 1000)
        }
        let parts = raw.split(separator: ":")
        if parts.count == 3 {
            let h = Double(parts[0]) ?? 0
            let m = Double(parts[1]) ?? 0
            let s = Double(parts[2]) ?? 0
            return Int64((h * 3600 + m * 60 + s) * 1000)
        } else if parts.count == 2 {
            let m = Double(parts[0]) ?? 0
            let s = Double(parts[1]) ?? 0
            return Int64((m * 60 + s) * 1000)
        } else if let s = Double(raw) {
            return Int64(s * 1000)
        }
        return nil
    }

    private static func assignDuets(_ lines: [LyricLine]) -> [LyricLine] {
        var lastAgent: String?
        var trailing = false
        var out = lines.map { line -> LyricLine in
            var copy = line
            if let agent = line.agent, agent != "v1000" {
                if let prev = lastAgent, prev != agent { trailing.toggle() }
                lastAgent = agent
                copy.alignment = trailing ? .trailing : .leading
            } else {
                copy.alignment = .leading
            }
            return copy
        }
        let rightCount = out.filter { $0.alignment == .trailing }.count
        if !out.isEmpty && Float(rightCount) / Float(out.count) > 0.85 {
            out = out.map {
                var c = $0
                c.alignment = (c.alignment == .trailing) ? .leading : .trailing
                return c
            }
        }
        return out
    }
}
