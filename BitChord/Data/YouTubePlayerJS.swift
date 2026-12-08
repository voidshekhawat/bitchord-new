import Foundation
import WebKit
import CryptoKit

/// Solves YouTube `signatureCipher` (`s`) and `n`-throttling parameters using
/// YouTube's live `base.js` + community `player_configs.json` registries
/// (ZemerTeam/zemer-cipher & MetrolistGroup/faraday) inside a sandboxed `WKWebView`.
actor YouTubePlayerJS {
    static let shared = YouTubePlayerJS()

    private struct PlayerConfigEntry: Codable {
        let sig: String
        let nClass: String
        let sts: Int
        let aliases: [String]?
    }

    private struct PlayerConfigFile: Codable {
        let schemaVersion: Int?
        let players: [String: PlayerConfigEntry]
    }

    private struct PlayerScript {
        let playerUrl: String
        let playerHash: String
        let sts: Int
        let isReady: Bool
        let status: String
    }

    private static let configUrls = [
        "https://raw.githubusercontent.com/ZemerTeam/zemer-cipher/master/library/src/main/assets/player_configs.json",
        "https://raw.githubusercontent.com/MetrolistGroup/faraday/master/registry/player_configs.json"
    ]
    private static let configCacheKey = "bitchord.player_configs.json"
    private static let configCacheTimeKey = "bitchord.player_configs.ts"

    private var cached: PlayerScript?
    private var cachedConfigs: [String: PlayerConfigEntry]?
    private var lastCallErr: String = "none"
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        return URLSession(configuration: cfg)
    }()

    func signatureTimestamp(videoId: String? = nil) async -> Int? {
        await ensurePlayerScript(videoId: videoId)?.sts
    }

    func lastStatus() -> String {
        let base = cached?.status ?? "unloaded"
        return lastCallErr == "none" ? base : "\(base),\(lastCallErr)"
    }

    func deobfuscateUrl(rawUrl: String?, signatureCipher: String?, videoId: String? = nil) async -> URL? {
        let script = await ensurePlayerScript(videoId: videoId)

        let workingUrlString: String
        if let rawUrl, !rawUrl.isEmpty {
            workingUrlString = rawUrl
        } else if let signatureCipher {
            let params = parseQueryString(signatureCipher)
            guard let baseUrl = params["url"], let s = params["s"] else {
                lastCallErr = "bad-cipher-params"
                return nil
            }
            let sp = params["sp"] ?? "signature"
            guard let script, script.isReady else {
                lastCallErr = "script-not-ready"
                return nil
            }
            guard let sig = await solveSignature(s) else {
                return nil
            }
            let sep = baseUrl.contains("?") ? "&" : "?"
            let encodedSig = sig.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? sig
            workingUrlString = "\(baseUrl)\(sep)\(sp)=\(encodedSig)"
        } else {
            return nil
        }

        guard var comps = URLComponents(string: workingUrlString) else {
            return URL(string: workingUrlString)
        }
        if let script,
           script.isReady,
           let items = comps.queryItems,
           let nIdx = items.firstIndex(where: { $0.name == "n" }),
           let nVal = items[nIdx].value,
           let solvedN = await solveN(nVal) {
            var updated = items
            updated[nIdx] = URLQueryItem(name: "n", value: solvedN)
            comps.queryItems = updated
        }
        return comps.url ?? URL(string: workingUrlString)
    }

    private func ensurePlayerScript(videoId: String?) async -> PlayerScript? {
        if let cached, cached.isReady { return cached }

        var jsUrlStr: String?
        var stsFromPage: Int?

        if let videoId, let embedUrl = URL(string: "https://www.youtube.com/embed/\(videoId)") {
            var req = URLRequest(url: embedUrl)
            req.assumesHTTP3Capable = false
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
            if let (data, _) = try? await session.data(for: req),
               let html = String(data: data, encoding: .utf8) {
                if let path = firstMatch(#""jsUrl"\s*:\s*"([^"]+base\.js)""#, in: html) {
                    let clean = path.replacingOccurrences(of: "\\/", with: "/")
                    jsUrlStr = clean.hasPrefix("http") ? clean : "https://www.youtube.com\(clean)"
                }
                if let stsStr = firstMatch(#""STS"\s*:\s*(\d+)"#, in: html) {
                    stsFromPage = Int(stsStr)
                }
            }
        }

        if jsUrlStr == nil, let iframeUrl = URL(string: "https://www.youtube.com/iframe_api") {
            var req = URLRequest(url: iframeUrl)
            req.assumesHTTP3Capable = false
            if let (apiData, _) = try? await session.data(for: req),
               let apiStr = String(data: apiData, encoding: .utf8),
               let playerId = firstMatch(#"player\\?/([a-zA-Z0-9_-]{6,12})\\?/"#, in: apiStr) {
                jsUrlStr = "https://www.youtube.com/s/player/\(playerId)/player_ias.vflset/en_US/base.js"
            }
        }

        guard let finalJsUrlStr = jsUrlStr, let jsUrl = URL(string: finalJsUrlStr) else {
            cached = PlayerScript(playerUrl: "", playerHash: "", sts: 20073, isReady: false, status: "no-jsUrl")
            return cached
        }

        let playerHash = firstMatch(#"/s/player/([a-zA-Z0-9_-]{6,16})/"#, in: finalJsUrlStr) ?? "unknown"

        var jsReq = URLRequest(url: jsUrl)
        jsReq.assumesHTTP3Capable = false
        guard let (jsData, _) = try? await session.data(for: jsReq),
              let js = String(data: jsData, encoding: .utf8) else {
            cached = PlayerScript(playerUrl: finalJsUrlStr, playerHash: playerHash, sts: 20073, isReady: false, status: "js-download-failed")
            return cached
        }

        let md5Digest = Insecure.MD5.hash(data: jsData.prefix(10_000))
        let md5Prefix = md5Digest.prefix(4).map { String(format: "%02x", $0) }.joined()
        let stsFallback = stsFromPage ?? Int(firstMatch(#"signatureTimestamp:(\d+)"#, in: js) ?? "") ?? 20073

        var entry = await lookupConfig(playerHash: playerHash, aliasHash: md5Prefix, forceRefresh: false)
        if entry == nil {
            entry = await lookupConfig(playerHash: playerHash, aliasHash: md5Prefix, forceRefresh: true)
        }

        guard let config = entry else {
            cached = PlayerScript(playerUrl: finalJsUrlStr, playerHash: playerHash, sts: stsFallback, isReady: false, status: "no-config(\(playerHash))")
            return cached
        }

        guard isValidSigExpr(config.sig), isValidIdentifier(config.nClass) else {
            cached = PlayerScript(playerUrl: finalJsUrlStr, playerHash: playerHash, sts: config.sts, isReady: false, status: "bad-config(\(playerHash))")
            return cached
        }

        guard let injected = injectBridge(into: js, sigExpr: config.sig, nClass: config.nClass) else {
            cached = PlayerScript(playerUrl: finalJsUrlStr, playerHash: playerHash, sts: config.sts, isReady: false, status: "no-iife-end(\(playerHash))")
            return cached
        }

        let (ok, evalErr) = await CipherWebRunner.shared.load(script: injected)
        let built = PlayerScript(
            playerUrl: finalJsUrlStr,
            playerHash: playerHash,
            sts: config.sts,
            isReady: ok,
            status: ok ? "ok(\(playerHash))" : "webview-eval-err(\(playerHash):\(evalErr ?? "false"))"
        )
        self.cached = built
        return built
    }

    private func lookupConfig(playerHash: String, aliasHash: String, forceRefresh: Bool) async -> PlayerConfigEntry? {
        let players = await loadPlayerConfigs(forceRefresh: forceRefresh)
        if let direct = players[playerHash] ?? players[aliasHash] {
            return direct
        }
        for (_, entry) in players {
            if let aliases = entry.aliases, (aliases.contains(playerHash) || aliases.contains(aliasHash)) {
                return entry
            }
        }
        return nil
    }

    private func loadPlayerConfigs(forceRefresh: Bool) async -> [String: PlayerConfigEntry] {
        if !forceRefresh, let cachedConfigs, !cachedConfigs.isEmpty {
            return cachedConfigs
        }

        let defaults = UserDefaults.standard
        if !forceRefresh,
           let cachedData = defaults.data(forKey: Self.configCacheKey),
           let ts = defaults.object(forKey: Self.configCacheTimeKey) as? Double,
           Date().timeIntervalSince1970 - ts < 6 * 3600,
           let parsed = try? JSONDecoder().decode(PlayerConfigFile.self, from: cachedData) {
            cachedConfigs = parsed.players
            return parsed.players
        }

        var merged: [String: PlayerConfigEntry] = [:]
        for urlStr in Self.configUrls {
            guard let url = URL(string: urlStr) else { continue }
            var req = URLRequest(url: url)
            req.assumesHTTP3Capable = false
            req.cachePolicy = .reloadIgnoringLocalCacheData
            if let (data, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let parsed = try? JSONDecoder().decode(PlayerConfigFile.self, from: data) {
                for (k, v) in parsed.players where merged[k] == nil {
                    merged[k] = v
                }
            }
        }

        if !merged.isEmpty {
            cachedConfigs = merged
            let file = PlayerConfigFile(schemaVersion: 1, players: merged)
            if let encoded = try? JSONEncoder().encode(file) {
                defaults.set(encoded, forKey: Self.configCacheKey)
                defaults.set(Date().timeIntervalSince1970, forKey: Self.configCacheTimeKey)
            }
            return merged
        }

        if let cachedData = defaults.data(forKey: Self.configCacheKey),
           let parsed = try? JSONDecoder().decode(PlayerConfigFile.self, from: cachedData) {
            cachedConfigs = parsed.players
            return parsed.players
        }
        return [:]
    }

    private func injectBridge(into js: String, sigExpr: String, nClass: String) -> String? {
        let bridge = """
        ;window._bcSig=function(INPUT){try{return 'OK:'+String(\(sigExpr));}catch(e){return 'ERR:'+(e&&e.message?e.message:String(e));}};window._bcN=function(i){var u='https://x.googlevideo.com/videoplayback?n='+encodeURIComponent(i);try{return 'OK:'+String((new \(nClass)(u,true)).get('n'));}catch(e){try{return 'OK:'+String((new g.\(nClass)(u,true)).get('n'));}catch(e2){return 'ERR:'+(e2&&e2.message?e2.message:String(e2));}}};
        """
        let markers = ["})(_yt_player)", "})(this._yt_player)", "})(_yt_player,", "})("]
        let tailStart = js.index(js.endIndex, offsetBy: -min(js.count, 4096))
        for marker in markers {
            if let range = js.range(of: marker, options: .backwards, range: tailStart..<js.endIndex) {
                var out = js
                out.insert(contentsOf: bridge, at: range.lowerBound)
                return out
            }
        }
        return nil
    }

    private func isValidSigExpr(_ expr: String) -> Bool {
        guard expr.contains("INPUT"),
              !expr.contains(";"),
              !expr.contains("{"),
              !expr.contains("}") else { return false }
        return expr.range(of: #"^[a-zA-Z0-9_$]+\([^()]*INPUT[^()]*\)$"#, options: .regularExpression) != nil
    }

    private func isValidIdentifier(_ ident: String) -> Bool {
        ident.range(of: #"^[a-zA-Z0-9_$]+$"#, options: .regularExpression) != nil
    }

    private func solveSignature(_ s: String) async -> String? {
        let (out, err) = await CipherWebRunner.shared.callSig(s)
        if let out, out.hasPrefix("OK:") {
            lastCallErr = "none"
            let val = String(out.dropFirst(3))
            return val.isEmpty || val == "undefined" ? nil : val
        }
        if let out, out.hasPrefix("ERR:") {
            lastCallErr = "sig-js:\(out.dropFirst(4))"
            return nil
        }
        lastCallErr = "sig-err:\(err ?? "nil")"
        return nil
    }

    private func solveN(_ n: String) async -> String? {
        let (out, _) = await CipherWebRunner.shared.callN(n)
        if let out, out.hasPrefix("OK:") {
            let val = String(out.dropFirst(3))
            if !val.isEmpty, val != "undefined", !val.hasPrefix("enhanced_except") {
                return val
            }
        }
        return nil
    }

    private func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              match.range(at: 1).location != NSNotFound else { return nil }
        return (text as NSString).substring(with: match.range(at: 1))
    }

    private func parseQueryString(_ query: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2 {
                let k = String(parts[0]).removingPercentEncoding ?? String(parts[0])
                let v = String(parts[1]).removingPercentEncoding ?? String(parts[1])
                out[k] = v
            }
        }
        return out
    }
}

@MainActor
private final class CipherWebRunner: NSObject, WKNavigationDelegate {
    static let shared = CipherWebRunner()

    private var webView: WKWebView?
    private var loadContinuation: CheckedContinuation<Void, Never>?
    private var isScriptLoaded = false

    private func ensureWebView() async {
        if let webView, !webView.isLoading { return }
        let config = WKWebViewConfiguration()
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = self
        self.webView = wv
        await withCheckedContinuation { cont in
            self.loadContinuation = cont
            wv.loadHTMLString("<!DOCTYPE html><html><head></head><body></body></html>", baseURL: URL(string: "https://www.youtube.com"))
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadContinuation?.resume()
        loadContinuation = nil
    }

    func load(script: String) async -> (Bool, String?) {
        await ensureWebView()
        guard let webView else { return (false, "no-wv") }
        let evalScript = "\(script);\ntypeof window._bcSig === 'function' && typeof window._bcN === 'function';"
        do {
            let result = try await webView.evaluateJavaScript(evalScript)
            let ok = (result as? Bool) ?? ((result as? NSNumber)?.boolValue ?? false)
            isScriptLoaded = ok
            return (ok, nil)
        } catch {
            isScriptLoaded = false
            return (false, formatJsError(error))
        }
    }

    func callSig(_ s: String) async -> (String?, String?) {
        guard isScriptLoaded, let webView, let lit = jsonStringLiteral(s) else { return (nil, "not-loaded") }
        do {
            let res = try await webView.evaluateJavaScript("window._bcSig(\(lit));") as? String
            if let res, !res.isEmpty, res != "undefined" {
                return (res, nil)
            }
            return (nil, "empty-res")
        } catch {
            return (nil, formatJsError(error))
        }
    }

    func callN(_ n: String) async -> (String?, String?) {
        guard isScriptLoaded, let webView, let lit = jsonStringLiteral(n) else { return (nil, "not-loaded") }
        do {
            let res = try await webView.evaluateJavaScript("window._bcN(\(lit));") as? String
            if let res, !res.isEmpty, res != "undefined" {
                return (res, nil)
            }
            return (nil, "empty-res")
        } catch {
            return (nil, formatJsError(error))
        }
    }

    private func formatJsError(_ error: Error) -> String {
        let ns = error as NSError
        if let msg = ns.userInfo["WKJavaScriptExceptionMessage"] as? String, !msg.isEmpty {
            return msg
        }
        return error.localizedDescription
    }

    private func jsonStringLiteral(_ value: String) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let arr = String(data: data, encoding: .utf8),
              arr.count >= 2 else { return nil }
        return String(arr.dropFirst().dropLast())
    }
}
