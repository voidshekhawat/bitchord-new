import Foundation
import JavaScriptCore
import UIKit
import WebKit

enum ModuleSourceKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case httpEndpoint = "HTTP / Addon URL"
    case jsModule = "JS Module"
    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "HTTP JSON Endpoint", "HTTP / Addon URL", "BitChord Addon":
            self = .httpEndpoint
        case "JS Module":
            self = .jsModule
        default:
            self = .httpEndpoint
        }
    }
}

struct ModuleSourceConfig: Identifiable, Codable, Hashable, Sendable {
    var id: String { name }
    let name: String
    var kind: ModuleSourceKind = .httpEndpoint
    var endpointTemplate: String = ""
    var script: String = ""
    var headersJSON: String = ""
    var isEnabled: Bool = true
}

struct ModuleStreamResult: Sendable {
    let url: String
    let quality: String
    let mimeType: String
    let kbps: Int
    let headers: [String: String]
}

actor ModuleSourceRunner {
    static let shared = ModuleSourceRunner()

    private let sourcesKey = "bitchord_lossless_sources_v1"
    private let preferKey = "bitchord_prefer_lossless_v1"

    private var sources: [ModuleSourceConfig] = []
    private var preferLossless: Bool = true

    private let browserUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.httpCookieStorage = HTTPCookieStorage.shared
        cfg.httpCookieAcceptPolicy = .always
        cfg.httpShouldSetCookies = true
        return URLSession(configuration: cfg)
    }()

    init() {
        if let data = UserDefaults.standard.data(forKey: sourcesKey),
           let decoded = try? JSONDecoder().decode([ModuleSourceConfig].self, from: data) {
            self.sources = decoded
        }
        if UserDefaults.standard.object(forKey: preferKey) != nil {
            self.preferLossless = UserDefaults.standard.bool(forKey: preferKey)
        }
    }

    func getSources() -> [ModuleSourceConfig] {
        sources
    }

    func isPreferLossless() -> Bool {
        preferLossless
    }

    func setPreferLossless(_ enabled: Bool) {
        preferLossless = enabled
        UserDefaults.standard.set(enabled, forKey: preferKey)
    }

    func configure(sources: [ModuleSourceConfig]) {
        self.sources = sources
        if let data = try? JSONEncoder().encode(sources) {
            UserDefaults.standard.set(data, forKey: sourcesKey)
        }
    }

    func upsert(_ source: ModuleSourceConfig) {
        var next = sources
        next.removeAll { $0.name.caseInsensitiveCompare(source.name) == .orderedSame }
        next.append(source)
        configure(sources: next)
    }

    func remove(name: String) {
        var next = sources
        next.removeAll { $0.name == name }
        configure(sources: next)
    }

    func setEnabled(name: String, enabled: Bool) {
        var next = sources
        if let idx = next.firstIndex(where: { $0.name == name }) {
            next[idx].isEnabled = enabled
            configure(sources: next)
        }
    }

    func resolveStream(title: String, artist: String, videoId: String) async -> ModuleStreamResult? {
        guard preferLossless else { return nil }
        for source in sources where source.isEnabled {
            if let result = try? await resolveWithSource(source, title: title, artist: artist, videoId: videoId) {
                return result
            }
        }
        return nil
    }

    func testSource(_ source: ModuleSourceConfig, title: String, artist: String, videoId: String) async throws -> ModuleStreamResult {
        try await resolveWithSource(source, title: title, artist: artist, videoId: videoId)
    }

    private func resolveWithSource(_ source: ModuleSourceConfig, title: String, artist: String, videoId: String) async throws -> ModuleStreamResult {
        switch source.kind {
        case .httpEndpoint:
            let trimmed = source.endpointTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.contains("{title}") || trimmed.contains("{artist}") || trimmed.contains("{videoId}") || trimmed.contains("{query}") {
                return try await evaluateHTTP(source: source, title: title, artist: artist, videoId: videoId)
            } else {
                return try await evaluateBitChordAddon(source: source, baseInput: trimmed, title: title, artist: artist)
            }
        case .jsModule:
            if let res = evaluateJS(source: source, title: title, artist: artist, videoId: videoId) {
                return res
            }
            throw NSError(domain: "ModuleSourceRunner", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "JS resolveStream() returned no stream URL."
            ])
        }
    }

    // MARK: - BitChord / SoundFean Addon Protocol (/manifest.json -> /search -> /stream/{id})

    private func normalizeAddonBase(_ raw: String) -> String {
        var base = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.lowercased().hasSuffix("/manifest.json") {
            base = String(base.dropLast("/manifest.json".count))
        }
        while base.hasSuffix("/") {
            base.removeLast()
        }
        return base
    }

    private func evaluateBitChordAddon(source: ModuleSourceConfig, baseInput: String, title: String, artist: String) async throws -> ModuleStreamResult {
        let base = normalizeAddonBase(baseInput)
        guard let baseURL = URL(string: base), baseURL.scheme?.hasPrefix("http") == true else {
            throw NSError(domain: "ModuleSourceRunner", code: -2, userInfo: [
                NSLocalizedDescriptionKey: "Invalid addon URL."
            ])
        }

        let customHeaders = parseCustomHeaders(source.headersJSON)
        let cleanTitle = cleanTrackComponent(title)
        let cleanArtist = cleanTrackComponent(artist)
        var searchQuery = [cleanTitle, cleanArtist]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if searchQuery.count > 120 {
            searchQuery = String(searchQuery.prefix(120)).trimmingCharacters(in: .whitespaces)
        }

        // 1. Search addon (/search?query=... first, fallback to /search?q=...)
        var tracks: [[String: Any]] = []
        var lastSearchError: Error?

        for param in ["query", "q"] {
            guard var comps = URLComponents(string: "\(base)/search") else { continue }
            comps.queryItems = [URLQueryItem(name: param, value: searchQuery)]
            guard let searchURL = comps.url else { continue }

            do {
                let (_, jsonObj) = try await fetchJSONObject(url: searchURL, customHeaders: customHeaders)
                lastSearchError = nil
                let parsed = extractTrackList(from: jsonObj)
                if !parsed.isEmpty {
                    tracks = parsed
                    break
                } else if let dict = jsonObj as? [String: Any] {
                    let keys = dict.keys.sorted().joined(separator: ", ")
                    lastSearchError = NSError(domain: "ModuleSourceRunner", code: -5, userInfo: [
                        NSLocalizedDescriptionKey: "Addon /search?\(param)= returned 0 tracks (keys: \(keys))."
                    ])
                }
            } catch {
                lastSearchError = error
            }
        }

        if tracks.isEmpty {
            if let lastSearchError {
                throw lastSearchError
            }
            throw NSError(domain: "ModuleSourceRunner", code: -5, userInfo: [
                NSLocalizedDescriptionKey: "Addon /search returned no matching tracks for '\(searchQuery)'."
            ])
        }

        let bestTrack = pickBestTrack(from: tracks, targetTitle: cleanTitle, targetArtist: cleanArtist)

        // Some addons may include a direct stream URL on the search item
        if let direct = extractStreamResult(from: bestTrack, baseURL: baseURL, customHeaders: customHeaders) {
            return direct
        }

        guard let trackId = extractTrackId(from: bestTrack) else {
            let keys = bestTrack.keys.sorted().joined(separator: ", ")
            throw NSError(domain: "ModuleSourceRunner", code: -6, userInfo: [
                NSLocalizedDescriptionKey: "Matched track missing 'id' field (keys: \(keys))."
            ])
        }

        let encId = trackId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? trackId
        let streamCandidates = [
            "\(base)/stream/\(encId)?quality=lossless",
            "\(base)/stream/\(encId)"
        ]

        var lastStreamError: Error?
        for candidate in streamCandidates {
            guard let streamURL = URL(string: candidate) else { continue }
            do {
                let (_, jsonObj) = try await fetchJSONObject(url: streamURL, customHeaders: customHeaders)
                if let dict = jsonObj as? [String: Any],
                   let result = extractStreamResult(from: dict, baseURL: baseURL, customHeaders: customHeaders) {
                    return result
                }
                if let dict = jsonObj as? [String: Any] {
                    let keys = dict.keys.sorted().joined(separator: ", ")
                    lastStreamError = NSError(domain: "ModuleSourceRunner", code: -4, userInfo: [
                        NSLocalizedDescriptionKey: "Addon /stream response missing 'url' (keys: \(keys))."
                    ])
                }
            } catch {
                lastStreamError = error
            }
        }

        throw lastStreamError ?? NSError(domain: "ModuleSourceRunner", code: -4, userInfo: [
            NSLocalizedDescriptionKey: "Addon /stream/\(trackId) did not return a playable stream URL."
        ])
    }

    private func fetchJSONObject(url: URL, customHeaders: [String: String]) async throws -> (HTTPURLResponse?, Any) {
        var req = URLRequest(url: url)
        req.assumesHTTP3Capable = false
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        for (k, v) in customHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }

        let (data, resp) = try await session.data(for: req)
        let http = resp as? HTTPURLResponse
        let bodyPreview = String(data: data.prefix(240), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if let http, !(200...299).contains(http.statusCode) {
            let looksLikeHTML = bodyPreview.lowercased().contains("<html") || bodyPreview.lowercased().contains("<!doctype")
            if (http.statusCode == 403 || http.statusCode == 503) && looksLikeHTML && customHeaders.isEmpty {
                // Cloudflare / WAF challenge fallback via WKWebView
                if let webData = try? await CloudflareWebFetcher.shared.fetchJSONData(url: url, userAgent: browserUserAgent),
                   let webObj = try? JSONSerialization.jsonObject(with: webData) {
                    return (nil, webObj)
                }
                throw NSError(domain: "ModuleSourceRunner", code: http.statusCode, userInfo: [
                    NSLocalizedDescriptionKey: "Blocked by Cloudflare/WAF (HTTP \(http.statusCode))."
                ])
            }

            let suffix = bodyPreview.isEmpty ? "" : " (\(bodyPreview.prefix(160)))"
            throw NSError(domain: "ModuleSourceRunner", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "Addon \(url.lastPathComponent) returned HTTP \(http.statusCode)\(suffix)."
            ])
        }

        guard let obj = try? JSONSerialization.jsonObject(with: data) else {
            throw NSError(domain: "ModuleSourceRunner", code: -3, userInfo: [
                NSLocalizedDescriptionKey: "Addon \(url.lastPathComponent) did not return valid JSON."
            ])
        }
        return (http, obj)
    }

    private func extractTrackList(from obj: Any) -> [[String: Any]] {
        if let arr = obj as? [[String: Any]] {
            return arr
        }
        guard let dict = obj as? [String: Any] else { return [] }
        for key in ["results", "tracks", "items", "songs", "hits", "list"] {
            if let arr = dict[key] as? [[String: Any]], !arr.isEmpty {
                return arr
            }
            if let nested = dict[key] as? [String: Any] {
                let inner = extractTrackList(from: nested)
                if !inner.isEmpty { return inner }
            }
        }
        if let dataArr = dict["data"] as? [[String: Any]] {
            return dataArr
        }
        if let dataDict = dict["data"] as? [String: Any] {
            return extractTrackList(from: dataDict)
        }
        return []
    }

    private func extractTrackId(from dict: [String: Any]) -> String? {
        for key in ["id", "trackId", "track_id", "songId", "song_id"] {
            if let str = dict[key] as? String, !str.isEmpty {
                return str
            }
            if let num = dict[key] as? Int {
                return String(num)
            }
            if let num = dict[key] as? Int64 {
                return String(num)
            }
        }
        return nil
    }

    private func pickBestTrack(from tracks: [[String: Any]], targetTitle: String, targetArtist: String) -> [String: Any] {
        let normTargetTitle = targetTitle.lowercased()
        let normTargetArtist = targetArtist.lowercased()

        var best = tracks[0]
        var bestScore = Int.min

        for item in tracks {
            let itemTitle = ((item["title"] as? String) ?? (item["name"] as? String) ?? (item["trackTitle"] as? String) ?? "").lowercased()
            let itemArtist = extractArtistString(from: item).lowercased()

            var score = 0
            if itemTitle == normTargetTitle {
                score += 100
            } else if !normTargetTitle.isEmpty && (itemTitle.contains(normTargetTitle) || normTargetTitle.contains(itemTitle)) {
                score += 50
            }

            if !normTargetArtist.isEmpty {
                if itemArtist == normTargetArtist {
                    score += 60
                } else if itemArtist.contains(normTargetArtist) || normTargetArtist.contains(itemArtist) {
                    score += 30
                } else {
                    let firstTargetArtist = normTargetArtist.split(separator: ",").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
                    if !firstTargetArtist.isEmpty && itemArtist.contains(firstTargetArtist) {
                        score += 20
                    }
                }
            }

            if score > bestScore {
                bestScore = score
                best = item
            }
        }
        return best
    }

    private func extractArtistString(from item: [String: Any]) -> String {
        if let s = item["artist"] as? String { return s }
        if let s = item["artistName"] as? String { return s }
        if let s = item["artists"] as? String { return s }
        if let arr = item["artists"] as? [String] { return arr.joined(separator: ", ") }
        if let arr = item["artists"] as? [[String: Any]] {
            return arr.compactMap { $0["name"] as? String }.joined(separator: ", ")
        }
        if let artistObj = item["artist"] as? [String: Any], let name = artistObj["name"] as? String {
            return name
        }
        if let performer = item["performer"] as? [String: Any], let name = performer["name"] as? String {
            return name
        }
        return ""
    }

    private func cleanTrackComponent(_ text: String) -> String {
        let stripped = text
            .replacingOccurrences(of: #"\s*[\(\[].*?(official|video|audio|lyric|remaster|visualizer).*?[\)\]]"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : stripped
    }

    private func extractStreamResult(from dict: [String: Any], baseURL: URL, customHeaders: [String: String]) -> ModuleStreamResult? {
        let dataPayload = (dict["data"] as? [String: Any]) ?? dict
        let streamEntry = (dataPayload["streams"] as? [[String: Any]])?.first
        let candidateDict = streamEntry ?? dataPayload

        var rawStreamUrl: String?
        for key in ["streamUrl", "streamURL", "url", "stream", "audioUrl", "audio_url", "file", "link"] {
            if let s = candidateDict[key] as? String, !s.isEmpty {
                rawStreamUrl = s
                break
            }
        }

        guard let rawUrl = rawStreamUrl else { return nil }
        let resolvedUrl: String
        if rawUrl.hasPrefix("http://") || rawUrl.hasPrefix("https://") {
            resolvedUrl = rawUrl
        } else if let abs = URL(string: rawUrl, relativeTo: baseURL)?.absoluteString, abs.hasPrefix("http") {
            resolvedUrl = abs
        } else {
            return nil
        }

        let quality = (candidateDict["quality"] as? String)
            ?? (candidateDict["format"] as? String)
            ?? (candidateDict["label"] as? String)
            ?? "LOSSLESS"

        let explicitMime = (candidateDict["mimeType"] as? String)
            ?? (candidateDict["mime_type"] as? String)
            ?? (candidateDict["mime"] as? String)
            ?? (candidateDict["contentType"] as? String)

        let codecHint = ((candidateDict["codec"] as? String)
            ?? (candidateDict["container"] as? String)
            ?? quality).lowercased()

        let mimeType: String
        if let explicitMime, !explicitMime.isEmpty {
            mimeType = explicitMime
        } else if codecHint.contains("mp3") {
            mimeType = "audio/mpeg"
        } else if codecHint.contains("alac") || codecHint.contains("aac") || codecHint.contains("m4a") {
            mimeType = "audio/mp4"
        } else if codecHint.contains("wav") {
            mimeType = "audio/wav"
        } else {
            mimeType = "audio/flac"
        }

        let kbps: Int
        if let k = candidateDict["kbps"] as? Int {
            kbps = k
        } else if let b = candidateDict["bitrate"] as? Int {
            kbps = b > 10000 ? b / 1000 : b
        } else if quality.lowercased().contains("hi") || quality.lowercased().contains("24") {
            kbps = 2116
        } else {
            kbps = 1411
        }

        var mergedHeaders = customHeaders
        if let respHeaders = candidateDict["headers"] as? [String: String] {
            for (k, v) in respHeaders {
                mergedHeaders[k] = v
            }
        }

        return ModuleStreamResult(
            url: resolvedUrl,
            quality: quality.uppercased(),
            mimeType: mimeType,
            kbps: kbps,
            headers: mergedHeaders
        )
    }

    // MARK: - Single-URL Template Endpoint

    private func evaluateHTTP(source: ModuleSourceConfig, title: String, artist: String, videoId: String) async throws -> ModuleStreamResult {
        let encTitle = title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? title
        let encArtist = artist.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? artist
        let encId = videoId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? videoId
        let encQuery = "\(title) \(artist)".trimmingCharacters(in: .whitespaces)
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""

        let rawUrl = source.endpointTemplate
            .replacingOccurrences(of: "{title}", with: encTitle)
            .replacingOccurrences(of: "{artist}", with: encArtist)
            .replacingOccurrences(of: "{videoId}", with: encId)
            .replacingOccurrences(of: "{query}", with: encQuery)

        guard let url = URL(string: rawUrl), url.scheme?.hasPrefix("http") == true else {
            throw NSError(domain: "ModuleSourceRunner", code: -2, userInfo: [
                NSLocalizedDescriptionKey: "Invalid endpoint URL template."
            ])
        }

        let customHeaders = parseCustomHeaders(source.headersJSON)
        let (_, jsonObj) = try await fetchJSONObject(url: url, customHeaders: customHeaders)

        guard let json = jsonObj as? [String: Any],
              let result = extractStreamResult(from: json, baseURL: url, customHeaders: customHeaders) else {
            throw NSError(domain: "ModuleSourceRunner", code: -4, userInfo: [
                NSLocalizedDescriptionKey: "JSON response missing 'url' field."
            ])
        }
        return result
    }

    private func parseCustomHeaders(_ headersJSON: String) -> [String: String] {
        let trimmed = headersJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
            return [:]
        }
        return dict
    }

    private func evaluateJS(source: ModuleSourceConfig, title: String, artist: String, videoId: String) -> ModuleStreamResult? {
        guard let ctx = JSContext() else { return nil }
        ctx.evaluateScript(source.script)
        guard let fn = ctx.objectForKeyedSubscript("resolveStream"), !fn.isUndefined else { return nil }
        let res = fn.call(withArguments: [["title": title, "artist": artist, "videoId": videoId]])
        guard let dict = res?.toDictionary() as? [String: Any],
              let url = dict["url"] as? String,
              url.hasPrefix("http") else { return nil }
        return ModuleStreamResult(
            url: url,
            quality: (dict["quality"] as? String) ?? "LOSSLESS",
            mimeType: (dict["mimeType"] as? String) ?? "audio/flac",
            kbps: (dict["kbps"] as? Int) ?? 1411,
            headers: (dict["headers"] as? [String: String]) ?? [:]
        )
    }
}

// MARK: - Cloudflare / WAF WKWebView Fallback

@MainActor
private final class CloudflareWebFetcher: NSObject, WKNavigationDelegate {
    static let shared = CloudflareWebFetcher()

    private var webView: WKWebView?
    private var continuation: CheckedContinuation<Data, Error>?
    private var pollTimer: Timer?
    private var timeoutTimer: Timer?

    func fetchJSONData(url: URL, userAgent: String) async throws -> Data {
        cleanup()
        return try await withCheckedThrowingContinuation { cont in
            self.continuation = cont

            let cfg = WKWebViewConfiguration()
            cfg.websiteDataStore = .default()
            let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: cfg)
            wv.customUserAgent = userAgent
            wv.navigationDelegate = self
            wv.alpha = 0.01
            wv.isUserInteractionEnabled = false

            if let windowScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
               let keyWindow = windowScene.windows.first(where: { $0.isKeyWindow }) ?? windowScene.windows.first {
                keyWindow.addSubview(wv)
            }

            self.webView = wv
            wv.load(URLRequest(url: url))

            self.pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.checkForJSON()
                }
            }
            self.timeoutTimer = Timer.scheduledTimer(withTimeInterval: 10.0, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    self?.finish(with: .failure(NSError(domain: "CloudflareWebFetcher", code: 403, userInfo: [
                        NSLocalizedDescriptionKey: "Timed out waiting for Cloudflare challenge."
                    ])))
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        checkForJSON()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(with: .failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(with: .failure(error))
    }

    private func checkForJSON() {
        guard let webView, continuation != nil else { return }
        webView.evaluateJavaScript("document.body ? document.body.innerText : ''") { [weak self] value, _ in
            Task { @MainActor in
                guard let self, let text = value as? String else { return }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.hasPrefix("{") || trimmed.hasPrefix("["),
                      let data = trimmed.data(using: .utf8),
                      (try? JSONSerialization.jsonObject(with: data)) != nil else {
                    return
                }
                WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                    for cookie in cookies {
                        HTTPCookieStorage.shared.setCookie(cookie)
                    }
                    Task { @MainActor in
                        self.finish(with: .success(data))
                    }
                }
            }
        }
    }

    private func finish(with result: Result<Data, Error>) {
        guard let cont = continuation else { return }
        continuation = nil
        cleanup()
        cont.resume(with: result)
    }

    private func cleanup() {
        pollTimer?.invalidate()
        pollTimer = nil
        timeoutTimer?.invalidate()
        timeoutTimer = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.removeFromSuperview()
        webView = nil
    }
}
