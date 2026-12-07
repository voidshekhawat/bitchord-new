import Foundation

enum LyricsProviders {
    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        return URLSession(configuration: cfg)
    }()

    static func cleanTitle(_ title: String) -> String {
        var s = title
        let patterns = [
            #"\s*[\(\[](?:official\s*(?:music\s*)?video|lyric\s*video|audio|hd|4k|hq|visualizer|from\s+[^\)\]]+)[\)\]]"#,
            #"\s*\|\s*.*$"#
        ]
        for p in patterns {
            if let regex = try? NSRegularExpression(pattern: p, options: .caseInsensitive) {
                s = regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func getText(_ url: URL, userAgent: String = "BitChord/1.10.1 (iOS)") async -> String? {
        var req = URLRequest(url: url)
        req.assumesHTTP3Capable = false
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func parseProviderPayload(_ body: String) -> [LyricLine]? {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<") {
            let parsed = TtmlParser.parse(trimmed)
            return parsed.isEmpty ? nil : parsed
        }
        if let data = trimmed.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let ttml = json["ttml"] as? String, !ttml.isEmpty {
                let parsed = TtmlParser.parse(ttml)
                if !parsed.isEmpty { return parsed }
            }
            if let lrc = json["lyrics"] as? String, !lrc.isEmpty {
                if lrc.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") {
                    let parsed = TtmlParser.parse(lrc)
                    if !parsed.isEmpty { return parsed }
                } else {
                    let parsed = LrcParser.parse(lrc)
                    if !parsed.isEmpty { return parsed }
                }
            }
        }
        let lrcFallback = LrcParser.parse(trimmed)
        return lrcFallback.isEmpty ? nil : lrcFallback
    }

    // 1. BetterLyrics (https://lyrics-api.boidu.dev/getLyrics)
    static func fetchBetterLyrics(title: String, artist: String, durationMs: Int64) async -> [LyricLine]? {
        var comps = URLComponents(string: "https://lyrics-api.boidu.dev/getLyrics")!
        var items = [
            URLQueryItem(name: "s", value: cleanTitle(title)),
            URLQueryItem(name: "a", value: artist)
        ]
        let seconds = durationMs / 1000
        if seconds > 0 { items.append(URLQueryItem(name: "d", value: String(seconds))) }
        comps.queryItems = items
        guard let url = comps.url, let body = await getText(url) else { return nil }
        return parseProviderPayload(body)
    }

    // 2. BiniLyrics (https://lyrics-api.binimum.org/)
    static func fetchBiniLyrics(title: String, artist: String, durationMs: Int64) async -> [LyricLine]? {
        var comps = URLComponents(string: "https://lyrics-api.binimum.org/")!
        var items = [
            URLQueryItem(name: "track", value: cleanTitle(title)),
            URLQueryItem(name: "artist", value: artist)
        ]
        let seconds = durationMs / 1000
        if seconds > 0 { items.append(URLQueryItem(name: "duration", value: String(seconds))) }
        comps.queryItems = items
        guard let url = comps.url,
              let body = await getText(url),
              let data = body.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let first = results.first,
              let lyricsUrlStr = first["lyricsUrl"] as? String,
              let lyricsUrl = URL(string: lyricsUrlStr),
              let ttml = await getText(lyricsUrl) else { return nil }
        return parseProviderPayload(ttml)
    }

    // 3. lrc.red (https://lrc.red/search.json)
    static func fetchLrcRed(title: String, artist: String, durationMs: Int64) async -> [LyricLine]? {
        var comps = URLComponents(string: "https://lrc.red/search.json")!
        comps.queryItems = [URLQueryItem(name: "q", value: "\(cleanTitle(title)) \(artist)")]
        guard let url = comps.url,
              let body = await getText(url),
              let data = body.data(using: .utf8),
              let hits = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let isrc = hits.first?["isrc"] as? String,
              !isrc.isEmpty,
              let ttmlUrl = URL(string: "https://lrc.red/s/\(isrc).ttml"),
              let ttml = await getText(ttmlUrl) else { return nil }
        return parseProviderPayload(ttml)
    }

    // 4. LRCLIB (https://lrclib.net/api)
    static func fetchLrcLib(title: String, artist: String, durationMs: Int64) async -> [LyricLine]? {
        let cleaned = cleanTitle(title)
        let seconds = durationMs / 1000
        if seconds > 0 {
            var comps = URLComponents(string: "https://lrclib.net/api/get")!
            comps.queryItems = [
                URLQueryItem(name: "track_name", value: cleaned),
                URLQueryItem(name: "artist_name", value: artist),
                URLQueryItem(name: "duration", value: String(seconds))
            ]
            if let url = comps.url,
               let body = await getText(url, userAgent: "BitChord (https://github.com/kushagrasinghx/BitChord)"),
               let lines = parseLrcLibObject(body) {
                return lines
            }
        }

        var search = URLComponents(string: "https://lrclib.net/api/search")!
        search.queryItems = [URLQueryItem(name: "q", value: "\(cleaned) \(artist)")]
        guard let sUrl = search.url,
              let body = await getText(sUrl, userAgent: "BitChord (https://github.com/kushagrasinghx/BitChord)"),
              let data = body.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }

        for item in list {
            if let synced = item["syncedLyrics"] as? String, !synced.isEmpty {
                let parsed = LrcParser.parse(synced)
                if !parsed.isEmpty { return parsed }
            }
        }
        if let plain = list.first?["plainLyrics"] as? String, !plain.isEmpty {
            return plain.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .map { LyricLine(timeMs: 0, text: $0) }
        }
        return nil
    }

    private static func parseLrcLibObject(_ body: String) -> [LyricLine]? {
        guard let data = body.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let synced = json["syncedLyrics"] as? String, !synced.isEmpty {
            let parsed = LrcParser.parse(synced)
            if !parsed.isEmpty { return parsed }
        }
        if let plain = json["plainLyrics"] as? String, !plain.isEmpty {
            return plain.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .map { LyricLine(timeMs: 0, text: $0) }
        }
        return nil
    }

    // 5. YouTube Music timedLyricsModel
    static func fetchYouTubeMusic(videoId: String) async -> [LyricLine]? {
        guard let nextJson = try? await InnertubeClient.shared.next(videoId: videoId) else { return nil }
        let tabs = InnertubeParser.collectRenderers(nextJson, named: "tabRenderer")
        var lyricsBrowseId: String?
        for tab in tabs {
            if let title = tab["title"] as? String, title.lowercased().contains("lyric"),
               let endpoint = (tab["endpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any],
               let bid = endpoint["browseId"] as? String {
                lyricsBrowseId = bid
                break
            }
        }
        guard let bid = lyricsBrowseId,
              let browse = try? await InnertubeClient.shared.browseMobile(browseId: bid) else { return nil }
        let timedModels = InnertubeParser.collectRenderers(browse, named: "timedLyricsModel")
        if let model = timedModels.first,
           let lyricsData = (model["lyricsData"] as? [String: Any])?["timedLyricsData"] as? [[String: Any]] {
            let lines = lyricsData.compactMap { entry -> LyricLine? in
                guard let text = entry["lyricLine"] as? String, !text.isEmpty,
                      let cue = entry["cueRange"] as? [String: Any],
                      let startStr = cue["startTimeMilliseconds"] as? String,
                      let startMs = Int64(startStr) else { return nil }
                let endMs = (cue["endTimeMilliseconds"] as? String).flatMap(Int64.init)
                return LyricLine(timeMs: startMs, endMs: endMs, text: text)
            }
            if !lines.isEmpty { return lines }
        }
        return nil
    }
}
