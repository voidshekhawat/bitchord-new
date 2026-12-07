import Foundation
import JavaScriptCore

/// Fetches YouTube's live player `base.js` and solves `signatureCipher` (`s`) and
/// `n`-throttling parameters in Apple's `JavaScriptCore` (`JSContext`) using balanced-brace
/// function extraction.
actor YouTubePlayerJS {
    static let shared = YouTubePlayerJS()

    private struct PlayerScript {
        let playerUrl: String
        let sts: Int
        let sigFnName: String?
        let sigHelperCode: String?
        let nFnName: String?
        let nCode: String?
        let status: String
    }

    private var cached: PlayerScript?
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        return URLSession(configuration: cfg)
    }()

    func signatureTimestamp(videoId: String? = nil) async -> Int? {
        await ensurePlayerScript(videoId: videoId)?.sts
    }

    func lastStatus() -> String {
        cached?.status ?? "unloaded"
    }

    func deobfuscateUrl(rawUrl: String?, signatureCipher: String?, videoId: String? = nil) async -> URL? {
        let script = await ensurePlayerScript(videoId: videoId)

        let workingUrlString: String
        if let rawUrl, !rawUrl.isEmpty {
            workingUrlString = rawUrl
        } else if let signatureCipher {
            let params = parseQueryString(signatureCipher)
            guard let baseUrl = params["url"], let s = params["s"] else { return nil }
            let sp = params["sp"] ?? "signature"
            guard let script, let sig = solveSignature(s, using: script) else { return nil }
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
           let items = comps.queryItems,
           let nIdx = items.firstIndex(where: { $0.name == "n" }),
           let nVal = items[nIdx].value,
           let solvedN = solveN(nVal, using: script) {
            var updated = items
            updated[nIdx] = URLQueryItem(name: "n", value: solvedN)
            comps.queryItems = updated
        }
        return comps.url ?? URL(string: workingUrlString)
    }

    private func ensurePlayerScript(videoId: String?) async -> PlayerScript? {
        if let cached { return cached }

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
            cached = PlayerScript(playerUrl: "", sts: 20073, sigFnName: nil, sigHelperCode: nil, nFnName: nil, nCode: nil, status: "no-jsUrl")
            return cached
        }
        var jsReq = URLRequest(url: jsUrl)
        jsReq.assumesHTTP3Capable = false
        guard let (jsData, _) = try? await session.data(for: jsReq),
              let js = String(data: jsData, encoding: .utf8) else {
            cached = PlayerScript(playerUrl: finalJsUrlStr, sts: 20073, sigFnName: nil, sigHelperCode: nil, nFnName: nil, nCode: nil, status: "js-download-failed")
            return cached
        }

        let sts = stsFromPage ?? Int(firstMatch(#"signatureTimestamp:(\d+)"#, in: js) ?? "") ?? 20073
        let (sigName, sigCode, sigErr) = extractSigSolver(from: js)
        let (nName, nCode) = extractNSolver(from: js)
        let status = sigName != nil ? "sig-ok" : sigErr

        let built = PlayerScript(
            playerUrl: finalJsUrlStr,
            sts: sts,
            sigFnName: sigName,
            sigHelperCode: sigCode,
            nFnName: nName,
            nCode: nCode,
            status: status
        )
        self.cached = built
        return built
    }

    private func solveSignature(_ s: String, using script: PlayerScript) -> String? {
        guard let fnName = script.sigFnName, let code = script.sigHelperCode,
              let ctx = JSContext() else { return nil }
        ctx.evaluateScript(code)
        guard let fn = ctx.objectForKeyedSubscript(fnName), !fn.isUndefined else { return nil }
        let out = fn.call(withArguments: [s])?.toString()
        return (out?.isEmpty == false && out != "undefined") ? out : nil
    }

    private func solveN(_ n: String, using script: PlayerScript) -> String? {
        guard let fnName = script.nFnName, let code = script.nCode,
              let ctx = JSContext() else { return nil }
        ctx.evaluateScript(code)
        guard let fn = ctx.objectForKeyedSubscript(fnName), !fn.isUndefined else { return nil }
        let out = fn.call(withArguments: [n])?.toString()
        if let out, !out.isEmpty, out != "undefined", !out.hasPrefix("enhanced_except") {
            return out
        }
        return nil
    }

    private func extractSigSolver(from js: String) -> (String?, String?, String) {
        let patterns = [
            #"([a-zA-Z0-9_$]+)=function\(([a-zA-Z0-9_$]+)\)\{\2=\2\.split\([^)]*\);([a-zA-Z0-9_$]+)(?:\.[a-zA-Z0-9_$]+|\[[^\]]+\])\(\2,\d+\);"#,
            #"function\s+([a-zA-Z0-9_$]+)\(([a-zA-Z0-9_$]+)\)\{\2=\2\.split\([^)]*\);([a-zA-Z0-9_$]+)(?:\.[a-zA-Z0-9_$]+|\[[^\]]+\])\(\2,\d+\);"#
        ]
        for sigPattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: sigPattern),
                  let match = regex.firstMatch(in: js, range: NSRange(js.startIndex..., in: js)) else { continue }
            let ns = js as NSString
            let fnName = ns.substring(with: match.range(at: 1))
            let helperName = ns.substring(with: match.range(at: 3))

            guard let fnBody = extractBalancedBraces(in: js, startingAt: match.range.location) else {
                return (nil, nil, "no-fn-braces")
            }

            let escapedHelper = NSRegularExpression.escapedPattern(for: helperName)
            let hPat = "(?:var\\s+|[,;\\n])\(escapedHelper)=\\{"
            guard let hRegex = try? NSRegularExpression(pattern: hPat),
                  let hMatch = hRegex.firstMatch(in: js, range: NSRange(js.startIndex..., in: js)) else {
                return (nil, nil, "no-helper(\(helperName))")
            }
            var hStart = hMatch.range.location
            let lead = ns.substring(with: NSRange(location: hStart, length: 1))
            if lead == "," || lead == ";" || lead == "\n" { hStart += 1 }

            guard let helperObj = extractBalancedBraces(in: js, startingAt: hStart) else {
                return (nil, nil, "no-helper-braces")
            }

            let hPrefix = helperObj.hasPrefix("var ") ? "" : "var "
            let fPrefix = fnBody.hasPrefix("function") || fnBody.hasPrefix("var ") ? "" : "var "
            return (fnName, "\(hPrefix)\(helperObj);\n\(fPrefix)\(fnBody);", "ok")
        }
        return (nil, nil, "no-sig-pattern")
    }

    private func extractNSolver(from js: String) -> (String?, String?) {
        let namePattern = #"\.get\("n"\)\)&&\(b=([a-zA-Z0-9_$]+)(?:\[(\d+)\])?\(b\)"#
        guard let regex = try? NSRegularExpression(pattern: namePattern),
              let match = regex.firstMatch(in: js, range: NSRange(js.startIndex..., in: js)) else {
            return (nil, nil)
        }
        let ns = js as NSString
        var targetName = ns.substring(with: match.range(at: 1))
        if match.range(at: 2).location != NSNotFound,
           let idx = Int(ns.substring(with: match.range(at: 2))) {
            let arrPat = "(?:var\\s+|[,;\\n])\(NSRegularExpression.escapedPattern(for: targetName))=\\[([^\\]]+)\\]"
            if let arrStr = firstMatch(arrPat, in: js) {
                let items = arrStr.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                if idx < items.count { targetName = items[idx] }
            }
        }
        let escaped = NSRegularExpression.escapedPattern(for: targetName)
        let fnHeadPat = "(?:var\\s+|[,;\\n])?\(escaped)=function\\([a-zA-Z0-9_$]+\\)\\{"
        guard let hRegex = try? NSRegularExpression(pattern: fnHeadPat),
              let hMatch = hRegex.firstMatch(in: js, range: NSRange(js.startIndex..., in: js)) else {
            return (nil, nil)
        }
        var fStart = hMatch.range.location
        let lead = (js as NSString).substring(with: NSRange(location: fStart, length: 1))
        if lead == "," || lead == ";" || lead == "\n" { fStart += 1 }
        guard let fnBody = extractBalancedBraces(in: js, startingAt: fStart) else {
            return (nil, nil)
        }
        let prefix = fnBody.hasPrefix("var ") || fnBody.hasPrefix("function") ? "" : "var "
        return (targetName, "\(prefix)\(fnBody);")
    }

    private func extractBalancedBraces(in text: String, startingAt utf16Offset: Int) -> String? {
        let ns = text as NSString
        let len = ns.length
        var i = utf16Offset
        while i < len && ns.character(at: i) != 123 { i += 1 }
        guard i < len else { return nil }
        var depth = 0
        var inSingle = false
        var inDouble = false
        var escaped = false
        while i < len {
            let ch = ns.character(at: i)
            if escaped { escaped = false }
            else if ch == 92 { escaped = true }
            else if ch == 39 && !inDouble { inSingle.toggle() }
            else if ch == 34 && !inSingle { inDouble.toggle() }
            else if !inSingle && !inDouble {
                if ch == 123 { depth += 1 }
                else if ch == 125 {
                    depth -= 1
                    if depth == 0 {
                        return ns.substring(with: NSRange(location: utf16Offset, length: i - utf16Offset + 1))
                    }
                }
            }
            i += 1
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
