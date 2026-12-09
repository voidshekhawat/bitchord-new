import Foundation
import WebKit
import CryptoKit

/// Solves YouTube `signatureCipher` (`s`) and `n`-throttling parameters using
/// YouTube's live `base.js` + community `player_configs.json` registries
/// (ZemerTeam/zemer-cipher & MetrolistGroup/faraday) inside a sandboxed `WKWebView`.
actor YouTubePlayerJS {
    static let shared = YouTubePlayerJS()

    private struct PlayerConfigEntry: Codable, Equatable {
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
        let sigSnippet: String
    }

    private static let configUrls = [
        "https://raw.githubusercontent.com/ZemerTeam/zemer-cipher/master/library/src/main/assets/player_configs.json",
        "https://raw.githubusercontent.com/MetrolistGroup/faraday/master/registry/player_configs.json"
    ]

    private var cached: PlayerScript?
    private var lastCallErr: String = "none"
    private var lastNStat: String = "n=none"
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

    func lastNStatus() -> String {
        lastNStat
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
            guard let sig = await solveSignature(s, snippet: script.sigSnippet) else {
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
        if let items = comps.queryItems,
           let nIdx = items.firstIndex(where: { $0.name == "n" }),
           let nVal = items[nIdx].value {
            if let script, script.isReady, let solvedN = await solveN(nVal) {
                lastNStat = (solvedN == nVal) ? "n=same" : "n=ok"
                var updated = items
                updated[nIdx] = URLQueryItem(name: "n", value: solvedN)
                comps.queryItems = updated
            }
        } else {
            lastNStat = "n=absent"
        }
        return comps.url ?? URL(string: workingUrlString)
    }

    private func ensurePlayerScript(videoId: String?) async -> PlayerScript? {
        if let cached, cached.isReady { return cached }

        var jsUrlStr: String?
        var stsFromPage: Int?

        if let iframeUrl = URL(string: "https://www.youtube.com/iframe_api") {
            var req = URLRequest(url: iframeUrl)
            req.assumesHTTP3Capable = false
            if let (apiData, _) = try? await session.data(for: req),
               let apiStr = String(data: apiData, encoding: .utf8),
               let playerId = firstMatch(#"player\\?/([a-zA-Z0-9_-]{6,12})\\?/"#, in: apiStr) {
                jsUrlStr = "https://www.youtube.com/s/player/\(playerId)/player_ias.vflset/en_US/base.js"
            }
        }

        if jsUrlStr == nil, let videoId, let embedUrl = URL(string: "https://www.youtube.com/embed/\(videoId)") {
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

        guard let finalJsUrlStr = jsUrlStr, let jsUrl = URL(string: finalJsUrlStr) else {
            cached = PlayerScript(playerUrl: "", playerHash: "", sts: 20073, isReady: false, status: "no-jsUrl", sigSnippet: "")
            return cached
        }

        let playerHash = firstMatch(#"/s/player/([a-zA-Z0-9_-]{6,16})/"#, in: finalJsUrlStr) ?? "unknown"

        var jsReq = URLRequest(url: jsUrl)
        jsReq.assumesHTTP3Capable = false
        guard let (jsData, _) = try? await session.data(for: jsReq),
              let js = String(data: jsData, encoding: .utf8) else {
            cached = PlayerScript(playerUrl: finalJsUrlStr, playerHash: playerHash, sts: 20073, isReady: false, status: "js-download-failed", sigSnippet: "")
            return cached
        }

        let md5Digest = Insecure.MD5.hash(data: jsData.prefix(10_000))
        let md5Prefix = md5Digest.prefix(4).map { String(format: "%02x", $0) }.joined()
        let stsFallback = stsFromPage ?? Int(firstMatch(#"signatureTimestamp:(\d+)"#, in: js) ?? "") ?? 20073

        let configs = await lookupConfigs(playerHash: playerHash, aliasHash: md5Prefix)
        guard let config = configs.first else {
            cached = PlayerScript(playerUrl: finalJsUrlStr, playerHash: playerHash, sts: stsFallback, isReady: false, status: "no-config(\(playerHash))", sigSnippet: "")
            return cached
        }

        for candidate in configs {
            guard isValidSigExpr(candidate.sig), isValidIdentifier(candidate.nClass) else { continue }
            guard let injected = injectBridge(into: js, sigExpr: candidate.sig, nClass: candidate.nClass) else {
                cached = PlayerScript(playerUrl: finalJsUrlStr, playerHash: playerHash, sts: candidate.sts, isReady: false, status: "no-iife-end(\(playerHash))", sigSnippet: "")
                return cached
            }

            let (ok, evalErr) = await CipherWebRunner.shared.load(script: injected)
            if ok {
                let sigFn = String(candidate.sig.prefix(while: { $0 != "(" }))
                let snippet = findSigSnippet(fnName: sigFn, in: js)
                let built = PlayerScript(
                    playerUrl: finalJsUrlStr,
                    playerHash: playerHash,
                    sts: candidate.sts,
                    isReady: true,
                    status: "ok(\(playerHash))",
                    sigSnippet: snippet
                )
                self.cached = built
                return built
            } else {
                cached = PlayerScript(playerUrl: finalJsUrlStr, playerHash: playerHash, sts: candidate.sts, isReady: false, status: "webview-eval-err(\(playerHash):\(evalErr ?? "false"))", sigSnippet: "")
            }
        }

        return cached ?? PlayerScript(playerUrl: finalJsUrlStr, playerHash: playerHash, sts: config.sts, isReady: false, status: "bad-config(\(playerHash))", sigSnippet: "")
    }

    private func lookupConfigs(playerHash: String, aliasHash: String) async -> [PlayerConfigEntry] {
        var found: [PlayerConfigEntry] = []
        for urlStr in Self.configUrls {
            guard let url = URL(string: urlStr) else { continue }
            var req = URLRequest(url: url)
            req.assumesHTTP3Capable = false
            req.cachePolicy = .reloadIgnoringLocalCacheData
            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let parsed = try? JSONDecoder().decode(PlayerConfigFile.self, from: data) else { continue }

            if let direct = parsed.players[playerHash] ?? parsed.players[aliasHash] {
                if !found.contains(direct) { found.append(direct) }
            }
            for (_, entry) in parsed.players {
                if let aliases = entry.aliases, (aliases.contains(playerHash) || aliases.contains(aliasHash)) {
                    if !found.contains(entry) { found.append(entry) }
                }
            }
        }
        return found
    }

    private func injectBridge(into js: String, sigExpr: String, nClass: String) -> String? {
        let bridge = """
        ;window._bcSig=function(INPUT){try{return 'OK:'+String(\(sigExpr));}catch(e){return 'ERR:'+(e&&e.message?e.message:String(e));}};window._bcN=function(i){var u='https://x.googlevideo.com/videoplayback?n='+encodeURIComponent(i);try{return 'OK:'+String(\(nClass)(u,true).get('n'));}catch(e0){try{return 'OK:'+String((new \(nClass)(u,true)).get('n'));}catch(e){try{return 'OK:'+String((new g.\(nClass)(u,true)).get('n'));}catch(e2){return 'ERR:'+(e2&&e2.message?e2.message:String(e2));}}}};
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

    private func findSigSnippet(fnName: String, in js: String) -> String {
        let pat = "\(NSRegularExpression.escapedPattern(for: fnName))=function"
        if let r = js.range(of: pat, options: .regularExpression) {
            let end = js.index(r.lowerBound, offsetBy: min(45, js.distance(from: r.lowerBound, to: js.endIndex)))
            return String(js[r.lowerBound..<end])
        }
        let pat2 = "[,;\\s]\(NSRegularExpression.escapedPattern(for: fnName))="
        if let r = js.range(of: pat2, options: .regularExpression) {
            let end = js.index(r.lowerBound, offsetBy: min(45, js.distance(from: r.lowerBound, to: js.endIndex)))
            return String(js[r.lowerBound..<end])
        }
        return "not-found:\(fnName)"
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

    private func solveSignature(_ s: String, snippet: String) async -> String? {
        let (out, err) = await CipherWebRunner.shared.callSig(s)
        if let out, out.hasPrefix("OK:") {
            lastCallErr = "none"
            let val = String(out.dropFirst(3))
            return val.isEmpty || val == "undefined" ? nil : val
        }
        if let out, out.hasPrefix("ERR:") {
            lastCallErr = "sig-js:\(out.dropFirst(4))|\(snippet)"
            return nil
        }
        lastCallErr = "sig-err:\(err ?? "nil")|\(snippet)"
        return nil
    }

    private func solveN(_ n: String) async -> String? {
        let (out, err) = await CipherWebRunner.shared.callN(n)
        if let out, out.hasPrefix("OK:") {
            let val = String(out.dropFirst(3))
            if !val.isEmpty, val != "undefined", !val.hasPrefix("enhanced_except") {
                return val
            }
            lastNStat = "n=bad:\(val)"
            return nil
        }
        if let out, out.hasPrefix("ERR:") {
            lastNStat = "n=js:\(out.dropFirst(4))"
            return nil
        }
        lastNStat = "n=err:\(err ?? "nil")"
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
            let html = """
            <!DOCTYPE html><html><head><script>
            window.ytcfg = window.ytcfg || { data_: {}, get: function(k,d){ return this.data_[k] !== undefined ? this.data_[k] : d; }, set: function(k,v){ this.data_[k]=v; } };
            window.yt = window.yt || {};
            window.ytPlayer = window.ytPlayer || {};
            </script></head><body></body></html>
            """
            wv.loadHTMLString(html, baseURL: URL(string: "https://www.youtube.com"))
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadContinuation?.resume()
        loadContinuation = nil
    }

    func load(script: String) async -> (Bool, String?) {
        await ensureWebView()
        guard let webView, let lit = jsonStringLiteral(script) else { return (false, "no-wv") }
        let injectTag = """
        (function(){
            var s = document.createElement('script');
            s.textContent = \(lit);
            document.head.appendChild(s);
            return typeof window._bcSig === 'function' && typeof window._bcN === 'function';
        })();
        """
        do {
            let result = try await webView.evaluateJavaScript(injectTag)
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
