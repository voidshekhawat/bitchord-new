import Foundation

struct ResolvedStream: Sendable {
    let videoId: String
    let url: URL
    let headers: [String: String]
    let kbps: Int
    let mimeType: String
    let loudnessDb: Double?
    let clientName: String
    let isLossless: Bool
    var diagnostics: String = ""
}

actor StreamResolver {
    static let shared = StreamResolver()

    private struct PlayerProfile {
        let name: String
        let clientName: String
        let clientVersion: String
        let clientId: String
        let userAgent: String
        let origin: String?
        let osName: String?
        let osVersion: String?
        let deviceModel: String?
        let isEmbedded: Bool
        let preferHls: Bool
        let isWeb: Bool
        let needsSignatureTimestamp: Bool
        let useCookies: Bool
    }

    private let profiles: [PlayerProfile] = [
        PlayerProfile(
            name: "MWEB",
            clientName: "MWEB",
            clientVersion: "2.20250101.01.00",
            clientId: "2",
            userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            origin: "https://www.youtube.com",
            osName: nil,
            osVersion: nil,
            deviceModel: nil,
            isEmbedded: false,
            preferHls: false,
            isWeb: true,
            needsSignatureTimestamp: true,
            useCookies: true
        ),
        PlayerProfile(
            name: "TVHTML5_SIMPLY_EMBEDDED_PLAYER",
            clientName: "TVHTML5_SIMPLY_EMBEDDED_PLAYER",
            clientVersion: "2.0",
            clientId: "85",
            userAgent: "Mozilla/5.0 (SMART-TV; Linux; Tizen 6.0) AppleWebKit/537.36 (KHTML, like Gecko) SamsungBrowser/4.0 Chrome/76.0.3809.109 TV Safari/537.36",
            origin: "https://www.youtube.com",
            osName: nil,
            osVersion: nil,
            deviceModel: nil,
            isEmbedded: true,
            preferHls: false,
            isWeb: true,
            needsSignatureTimestamp: true,
            useCookies: false
        ),
        PlayerProfile(
            name: "ANDROID_VR",
            clientName: "ANDROID_VR",
            clientVersion: "1.65.10",
            clientId: "28",
            userAgent: "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
            origin: nil,
            osName: "Android",
            osVersion: "12L",
            deviceModel: "Quest 3",
            isEmbedded: false,
            preferHls: false,
            isWeb: false,
            needsSignatureTimestamp: false,
            useCookies: false
        ),
        PlayerProfile(
            name: "WEB",
            clientName: "WEB",
            clientVersion: "2.20250101.01.00",
            clientId: "1",
            userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
            origin: "https://www.youtube.com",
            osName: nil,
            osVersion: nil,
            deviceModel: nil,
            isEmbedded: false,
            preferHls: false,
            isWeb: true,
            needsSignatureTimestamp: true,
            useCookies: true
        ),
        PlayerProfile(
            name: "WEB_REMIX",
            clientName: "WEB_REMIX",
            clientVersion: "1.20250101.01.00",
            clientId: "67",
            userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
            origin: "https://music.youtube.com",
            osName: nil,
            osVersion: nil,
            deviceModel: nil,
            isEmbedded: false,
            preferHls: false,
            isWeb: true,
            needsSignatureTimestamp: true,
            useCookies: true
        ),
        PlayerProfile(
            name: "ANDROID",
            clientName: "ANDROID",
            clientVersion: "20.10.38",
            clientId: "3",
            userAgent: "com.google.android.youtube/20.10.38 (Linux; U; Android 14; en_US; Pixel 8) gzip",
            origin: nil,
            osName: "Android",
            osVersion: "14",
            deviceModel: "Pixel 8",
            isEmbedded: false,
            preferHls: false,
            isWeb: false,
            needsSignatureTimestamp: false,
            useCookies: false
        ),
        PlayerProfile(
            name: "IOS_HLS",
            clientName: "IOS",
            clientVersion: "21.29.1",
            clientId: "5",
            userAgent: "com.google.ios.youtube/21.29.1 (iPhone16,2; U; CPU iOS 18_5 like Mac OS X;)",
            origin: nil,
            osName: "iOS",
            osVersion: "18.5.0.22F76",
            deviceModel: "iPhone16,2",
            isEmbedded: false,
            preferHls: true,
            isWeb: false,
            needsSignatureTimestamp: false,
            useCookies: false
        )
    ]

    private var cache: [String: (stream: ResolvedStream, expiresAt: Date)] = [:]
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 12
        return URLSession(configuration: cfg)
    }()

    func resolve(videoId: String, title: String = "", artist: String = "", maxKbps: Int = Int.max) async throws -> ResolvedStream {
        if let cached = cache[videoId], cached.expiresAt > Date() {
            return cached.stream
        }

        if let mod = await ModuleSourceRunner.shared.resolveStream(title: title, artist: artist, videoId: videoId),
           let modUrl = URL(string: mod.url) {
            let stream = ResolvedStream(
                videoId: videoId,
                url: modUrl,
                headers: mod.headers,
                kbps: mod.kbps,
                mimeType: mod.mimeType,
                loudnessDb: nil,
                clientName: "Module",
                isLossless: mod.quality.uppercased().contains("LOSSLESS")
            )
            cache[videoId] = (stream, Date().addingTimeInterval(1800))
            return stream
        }

        var diagnostics: [String] = []
        var openingFallback: ResolvedStream?

        for profile in profiles {
            do {
                let (stream, status) = try await fetchPlayerStream(videoId: videoId, profile: profile, maxKbps: maxKbps)
                guard let stream else {
                    diagnostics.append("\(profile.name): \(status)")
                    continue
                }
                if await probeStream(stream, deepBoundary: true) {
                    let nStat = await YouTubePlayerJS.shared.lastNStatus()
                    var out = stream
                    out.diagnostics = diagnostics.isEmpty ? "Primary (\(nStat))" : "\(nStat); " + diagnostics.joined(separator: "; ")
                    cache[videoId] = (out, Date().addingTimeInterval(3600))
                    return out
                }
                if openingFallback == nil, await probeStream(stream, deepBoundary: false) {
                    openingFallback = stream
                }
                diagnostics.append("\(profile.name): 403 past 2M")
            } catch {
                let nsErr = error as NSError
                if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorNotConnectedToInternet {
                    throw NSError(domain: "StreamResolver", code: NSURLErrorNotConnectedToInternet, userInfo: [
                        NSLocalizedDescriptionKey: "You're offline. Only downloaded songs can be played without an internet connection."
                    ])
                }
                diagnostics.append("\(profile.name): \(error.localizedDescription)")
            }
        }

        if var fb = openingFallback {
            fb = ResolvedStream(videoId: fb.videoId, url: fb.url, headers: fb.headers, kbps: fb.kbps, mimeType: fb.mimeType, loudnessDb: fb.loudnessDb, clientName: fb.clientName, isLossless: fb.isLossless, diagnostics: diagnostics.joined(separator: "; "))
            cache[videoId] = (fb, Date().addingTimeInterval(600))
            return fb
        }

        throw NSError(domain: "StreamResolver", code: -1, userInfo: [
            NSLocalizedDescriptionKey: "Playback failed (\(diagnostics.joined(separator: "; ")))"
        ])
    }

    func clearCache() {
        cache.removeAll()
    }

    private func fetchAndroidVisitorId(profile: PlayerProfile) async -> String? {
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/visitor_id") else { return nil }
        let body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": profile.clientName,
                    "clientVersion": profile.clientVersion
                ]
            ]
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.assumesHTTP3Capable = false
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(profile.userAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, _) = try? await session.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rc = json["responseContext"] as? [String: Any],
              let vd = rc["visitorData"] as? String else { return nil }
        return vd
    }

    private func fetchPlayerStream(videoId: String, profile: PlayerProfile, maxKbps: Int) async throws -> (ResolvedStream?, String) {
        let host = profile.clientName == "WEB_REMIX" ? "https://music.youtube.com" : "https://www.youtube.com"
        guard let url = URL(string: "\(host)/youtubei/v1/player?prettyPrint=false") else {
            return (nil, "bad url")
        }
        let vd = profile.isWeb ? nil : await fetchAndroidVisitorId(profile: profile)
        var client: [String: Any] = [
            "clientName": profile.clientName,
            "clientVersion": profile.clientVersion,
            "hl": LocaleTags.ytHl(LocaleTags.systemTag()),
            "gl": LocaleTags.ytGl(LocaleTags.systemTag())
        ]
        if let vd { client["visitorData"] = vd }
        if let osName = profile.osName { client["osName"] = osName }
        if let osVersion = profile.osVersion { client["osVersion"] = osVersion }
        if let deviceModel = profile.deviceModel { client["deviceModel"] = deviceModel }

        var context: [String: Any] = ["client": client]
        if profile.isEmbedded {
            context["thirdParty"] = ["embedUrl": "https://www.youtube.com/watch?v=\(videoId)"]
        }

        var body: [String: Any] = [
            "context": context,
            "videoId": videoId,
            "cpn": generateCpn(),
            "contentCheckOk": true,
            "racyCheckOk": true
        ]
        if profile.isWeb {
            var contentPlayback: [String: Any] = ["html5Preference": "HTML5_PREF_WANTS"]
            if profile.needsSignatureTimestamp, let sts = await YouTubePlayerJS.shared.signatureTimestamp(videoId: videoId) {
                contentPlayback["signatureTimestamp"] = sts
            }
            body["playbackContext"] = ["contentPlaybackContext": contentPlayback]
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.assumesHTTP3Capable = false
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(profile.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(profile.clientId, forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue(profile.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        if let origin = profile.origin {
            req.setValue(origin, forHTTPHeaderField: "Origin")
            req.setValue("\(origin)/", forHTTPHeaderField: "Referer")
        }
        if profile.useCookies, let cookie = await InnertubeClient.shared.cookie, !cookie.isEmpty {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        if let vd { req.setValue(vd, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, _) = try await session.data(for: req)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, "invalid json")
        }
        let playStatus = ((json["playabilityStatus"] as? [String: Any])?["status"] as? String) ?? "UNKNOWN"
        guard let streamingData = json["streamingData"] as? [String: Any] else {
            return (nil, playStatus)
        }

        let audioConfig = (json["playerConfig"] as? [String: Any])?["audioConfig"] as? [String: Any]
        let loudnessDb = audioConfig?["loudnessDb"] as? Double

        if profile.preferHls,
           let hlsStr = streamingData["hlsManifestUrl"] as? String,
           let hlsUrl = URL(string: hlsStr) {
            return (ResolvedStream(
                videoId: videoId,
                url: hlsUrl,
                headers: ["User-Agent": profile.userAgent],
                kbps: 128,
                mimeType: "application/x-mpegURL",
                loudnessDb: loudnessDb,
                clientName: profile.name,
                isLossless: false
            ), "OK")
        }

        let adaptive = streamingData["adaptiveFormats"] as? [[String: Any]] ?? []
        let progressive = streamingData["formats"] as? [[String: Any]] ?? []
        let hasSabr = streamingData["serverAbrStreamingUrl"] != nil

        let audioMp4All = adaptive.filter {
            (($0["mimeType"] as? String) ?? "").contains("audio/mp4")
        }
        let m4aFormats = audioMp4All.filter {
            ($0["url"] as? String) != nil || ($0["signatureCipher"] as? String) != nil || ($0["cipher"] as? String) != nil
        }
        let candidates: [[String: Any]] = !m4aFormats.isEmpty ? m4aFormats : progressive.filter {
            ($0["url"] as? String) != nil || ($0["signatureCipher"] as? String) != nil || ($0["cipher"] as? String) != nil
        }

        let sorted = candidates.sorted { a, b in
            let aBitrate = ((a["bitrate"] as? Int) ?? 0) / 1000
            let bBitrate = ((b["bitrate"] as? Int) ?? 0) / 1000
            return aBitrate > bBitrate
        }

        if let chosen = sorted.first(where: { ((($0["bitrate"] as? Int) ?? 0) / 1000) <= maxKbps }) ?? sorted.last {
            let rawUrl = chosen["url"] as? String
            let cipher = (chosen["signatureCipher"] as? String) ?? (chosen["cipher"] as? String)
            if let mediaUrl = await YouTubePlayerJS.shared.deobfuscateUrl(rawUrl: rawUrl, signatureCipher: cipher, videoId: videoId) {
                var mediaHeaders = ["User-Agent": profile.userAgent]
                if let origin = profile.origin {
                    mediaHeaders["Origin"] = origin
                    mediaHeaders["Referer"] = "\(origin)/"
                }
                let kbps = ((chosen["bitrate"] as? Int) ?? 128_000) / 1000
                let mime = (chosen["mimeType"] as? String) ?? "audio/mp4"
                return (ResolvedStream(
                    videoId: videoId,
                    url: mediaUrl,
                    headers: mediaHeaders,
                    kbps: kbps,
                    mimeType: mime,
                    loudnessDb: loudnessDb,
                    clientName: profile.name,
                    isLossless: false
                ), "OK")
            } else {
                let jsStat = await YouTubePlayerJS.shared.lastStatus()
                return (nil, "cipher-fail(\(playStatus),raw=\(rawUrl != nil),sig=\(cipher != nil),js=\(jsStat))")
            }
        }

        if let hlsStr = streamingData["hlsManifestUrl"] as? String, let hlsUrl = URL(string: hlsStr) {
            return (ResolvedStream(
                videoId: videoId,
                url: hlsUrl,
                headers: ["User-Agent": profile.userAgent],
                kbps: 128,
                mimeType: "application/x-mpegURL",
                loudnessDb: loudnessDb,
                clientName: profile.name,
                isLossless: false
            ), "OK")
        }

        return (nil, "no-m4a(\(playStatus),ad=\(adaptive.count),m4a=\(audioMp4All.count),prog=\(progressive.count),sabr=\(hasSabr))")
    }

    private func probeStream(_ stream: ResolvedStream, deepBoundary: Bool) async -> Bool {
        if stream.mimeType.contains("mpegURL") {
            var req = URLRequest(url: stream.url)
            req.assumesHTTP3Capable = false
            for (k, v) in stream.headers { req.setValue(v, forHTTPHeaderField: k) }
            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let m3u8 = String(data: data, encoding: .utf8) else { return false }
            if !deepBoundary { return true }
            let subUrls = m3u8.components(separatedBy: .newlines).filter { $0.hasPrefix("https://") }
            guard let targetStr = subUrls.last, let targetUrl = URL(string: targetStr) else { return false }
            var subReq = URLRequest(url: targetUrl)
            subReq.assumesHTTP3Capable = false
            for (k, v) in stream.headers { subReq.setValue(v, forHTTPHeaderField: k) }
            guard let (_, subResp) = try? await session.data(for: subReq),
                  let subHttp = subResp as? HTTPURLResponse else { return false }
            return (200...299).contains(subHttp.statusCode)
        }

        let comps = URLComponents(url: stream.url, resolvingAgainstBaseURL: false)
        let clen = comps?.queryItems?.first(where: { $0.name == "clen" })?.value.flatMap(Int64.init)
        let boundary: Int64 = 2_097_152
        let start: Int64 = (deepBoundary && (clen ?? 0) > (boundary + 16_384)) ? boundary : 0
        let end = start + 16_383

        var req = URLRequest(url: stream.url)
        req.httpMethod = "GET"
        req.assumesHTTP3Capable = false
        req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
        for (k, v) in stream.headers { req.setValue(v, forHTTPHeaderField: k) }
        if let (data, resp) = try? await session.data(for: req),
           let http = resp as? HTTPURLResponse,
           (200...299).contains(http.statusCode),
           let contentType = http.value(forHTTPHeaderField: "Content-Type"),
           (contentType.hasPrefix("audio/") || contentType.hasPrefix("video/")),
           !data.isEmpty {
            return true
        }
        return false
    }

    private func generateCpn() -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        return String((0..<16).map { _ in chars.randomElement()! })
    }
}
