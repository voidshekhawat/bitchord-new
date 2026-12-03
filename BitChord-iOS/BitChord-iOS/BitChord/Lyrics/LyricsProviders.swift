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

    // 1. BetterLyrics (Apple TTML)
    static func fetchBetterLyrics(title: String, artist: String, durationMs: Int64) async -> [LyricLine]? {
        var comps = URLComponents(string: "https://lyrics-api.boidu.dev/getLyrics")!
        comps.queryItems = [
            URLQueryItem(name: "s", value: cleanTitle(title)),
            URLQueryItem(name: "a", value: artist),
            URLQueryItem(name: "d", value: String(max(0, durationMs / 1000)))
        ]
        guard let url = comps.url,
              let (data, _) = try? await session.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ttml = json["ttml"] as? String else { return nil }
        let parsed = TtmlParser.parse(ttml)
        return parsed.isEmpty ? nil : parsed
    }

    // 2. BiniLyrics (ISRC / Apple TTML)
    static func fetchBiniLyrics(title: String, artist: String, durationMs: Int64) async -> [LyricLine]? {
        var comps = URLComponents(string: "https://lyrics.binimum.org/search")!
        comps.queryItems = [
            URLQueryItem(name: "title", value: cleanTitle(title)),
            URLQueryItem(name: "artist", value: artist),
            URLQueryItem(name: "duration", value: String(max(0, durationMs / 1000)))
        ]
        guard let url = comps.url,
              let (data, _) = try? await session.data(from: url),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let first = arr.first,
              let lyricsUrlStr = first["lyricsUrl"] as? String,
              let lyricsUrl = URL(string: lyricsUrlStr),
              let (ttmlData, _) = try? await session.data(from: lyricsUrl),
              let ttml = String(data: ttmlData, encoding: .utf8) else { return nil }
        let parsed = TtmlParser.parse(ttml)
        return parsed.isEmpty ? nil : parsed
    }

    // 3. LRCLIB
    static func fetchLrcLib(title: String, artist: String, durationMs: Int64) async -> [LyricLine]? {
        let cleaned = cleanTitle(title)
        var comps = URLComponents(string: "https://lrclib.net/api/get")!
        comps.queryItems = [
            URLQueryItem(name: "track_name", value: cleaned),
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "duration", value: String(max(1, durationMs / 1000)))
        ]
        if let url = comps.url, let lines = await requestLrcLib(url: url) {
            return lines
        }
        var search = URLComponents(string: "https://lrclib.net/api/search")!
        search.queryItems = [URLQueryItem(name: "q", value: "\(cleaned) \(artist)")]
        guard let sUrl = search.url,
              let (data, _) = try? await session.data(from: sUrl),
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

    private static func requestLrcLib(url: URL) async -> [LyricLine]? {
        var req = URLRequest(url: url)
        req.setValue("BitChord (https://github.com/kushagrasinghx/BitChord)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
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

    // 4. YouTube Music timedLyricsModel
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
