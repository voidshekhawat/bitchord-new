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
}

actor StreamResolver {
    static let shared = StreamResolver()

    private struct PlayerProfile {
        let name: String
        let clientName: String
        let clientVersion: String
        let clientId: String
        let userAgent: String
        let osName: String?
        let osVersion: String?
        let deviceModel: String?
    }

    private let profiles: [PlayerProfile] = [
        PlayerProfile(
            name: "IOS",
            clientName: "IOS",
            clientVersion: "21.29.1",
            clientId: "5",
            userAgent: "com.google.ios.youtube/21.29.1 (iPhone16,2; U; CPU iOS 18_5 like Mac OS X;)",
            osName: "iOS",
            osVersion: "18.5.0.22F76",
            deviceModel: "iPhone16,2"
        ),
        PlayerProfile(
            name: "ANDROID_VR",
            clientName: "ANDROID_VR",
            clientVersion: "1.65.10",
            clientId: "28",
            userAgent: "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
            osName: "Android",
            osVersion: "12L",
            deviceModel: "Quest 3"
        ),
        PlayerProfile(
            name: "ANDROID_MUSIC",
            clientName: "ANDROID_MUSIC",
            clientVersion: "8.39.42",
            clientId: "21",
            userAgent: "com.google.android.apps.youtube.music/8.39.42 (Linux; U; Android 15; en_US; Pixel 9 Pro; Build/AP4A.250205.002) gzip",
            osName: "Android",
            osVersion: "15",
            deviceModel: "Pixel 9 Pro"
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

        let visitor = await InnertubeClient.shared.ensureVisitorData()
        for profile in profiles {
            if let stream = try? await fetchPlayerStream(videoId: videoId, profile: profile, visitorData: visitor, maxKbps: maxKbps) {
                cache[videoId] = (stream, Date().addingTimeInterval(3600))
                return stream
            }
        }

        throw NSError(domain: "StreamResolver", code: -1, userInfo: [
            NSLocalizedDescriptionKey: "Unable to resolve playable audio stream for \(videoId)"
        ])
    }

    func clearCache() {
        cache.removeAll()
    }

    private func fetchPlayerStream(videoId: String, profile: PlayerProfile, visitorData: String?, maxKbps: Int) async throws -> ResolvedStream? {
        guard let url = URL(string: "https://music.youtube.com/youtubei/v1/player?prettyPrint=false") else { return nil }
        var client: [String: Any] = [
            "clientName": profile.clientName,
            "clientVersion": profile.clientVersion,
            "hl": LocaleTags.ytHl(LocaleTags.systemTag()),
            "gl": LocaleTags.ytGl(LocaleTags.systemTag())
        ]
        if let visitorData { client["visitorData"] = visitorData }
        if let osName = profile.osName { client["osName"] = osName }
        if let osVersion = profile.osVersion { client["osVersion"] = osVersion }
        if let deviceModel = profile.deviceModel { client["deviceModel"] = deviceModel }

        let body: [String: Any] = [
            "context": ["client": client],
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(profile.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(profile.clientId, forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue(profile.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        if let visitorData { req.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, _) = try await session.data(for: req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let streamingData = json["streamingData"] as? [String: Any] else { return nil }

        let audioConfig = ((json["playerConfig"] as? [String: Any])?["audioConfig"] as? [String: Any])
        let loudnessDb = audioConfig?["loudnessDb"] as? Double

        let adaptive = streamingData["adaptiveFormats"] as? [[String: Any]] ?? []
        let audioFormats = adaptive.filter {
            ($0["mimeType"] as? String)?.hasPrefix("audio/") == true && ($0["url"] as? String) != nil
        }

        let sorted = audioFormats.sorted { a, b in
            let aMime = (a["mimeType"] as? String) ?? ""
            let bMime = (b["mimeType"] as? String) ?? ""
            let aM4a = aMime.contains("mp4a")
            let bM4a = bMime.contains("mp4a")
            if aM4a != bM4a { return aM4a }
            let aBitrate = ((a["bitrate"] as? Int) ?? 0) / 1000
            let bBitrate = ((b["bitrate"] as? Int) ?? 0) / 1000
            return aBitrate > bBitrate
        }

        let underCeiling = sorted.first { ((($0["bitrate"] as? Int) ?? 0) / 1000) <= maxKbps } ?? sorted.last
        guard let chosen = underCeiling,
              let urlStr = chosen["url"] as? String,
              let mediaUrl = URL(string: urlStr) else {
            if let hlsStr = streamingData["hlsManifestUrl"] as? String, let hlsUrl = URL(string: hlsStr) {
                return ResolvedStream(
                    videoId: videoId,
                    url: hlsUrl,
                    headers: ["User-Agent": profile.userAgent],
                    kbps: 128,
                    mimeType: "application/x-mpegURL",
                    loudnessDb: loudnessDb,
                    clientName: profile.name,
                    isLossless: false
                )
            }
            return nil
        }

        let kbps = ((chosen["bitrate"] as? Int) ?? 128_000) / 1000
        let mime = (chosen["mimeType"] as? String) ?? "audio/mp4"
        return ResolvedStream(
            videoId: videoId,
            url: mediaUrl,
            headers: ["User-Agent": profile.userAgent],
            kbps: kbps,
            mimeType: mime,
            loudnessDb: loudnessDb,
            clientName: profile.name,
            isLossless: false
        )
    }
}
