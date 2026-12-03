import CryptoKit
import Foundation

actor InnertubeClient {
    static let shared = InnertubeClient()

    private let musicBase = "https://music.youtube.com/youtubei/v1"
    private let musicOrigin = "https://music.youtube.com"
    private let youtubeOrigin = "https://www.youtube.com"
    private let webRemixClientId = "67"
    private var webRemixVersion = "1.20250101.01.00"
    private let androidMusicClientId = "21"
    private let androidMusicVersion = "7.21.50"

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 30
        return URLSession(configuration: cfg)
    }()

    var cookie: String? {
        didSet {
            if oldValue != cookie {
                visitorData = nil
                selectedPageId = nil
                selectedDataSyncId = nil
                KeychainStore.set(cookie, forKey: "ytm_cookie")
            }
        }
    }

    private(set) var visitorData: String?
    private(set) var selectedPageId: String?
    private(set) var selectedDataSyncId: String?

    init() {
        self.cookie = KeychainStore.get("ytm_cookie")
    }

    var isSignedIn: Bool {
        guard let cookie, !cookie.isEmpty else { return false }
        return extractCookieValue("SAPISID", from: cookie) != nil ||
            extractCookieValue("__Secure-3PAPISID", from: cookie) != nil
    }

    func selectChannel(pageId: String?, dataSyncId: String?) {
        selectedPageId = pageId
        selectedDataSyncId = Self.normalizeDataSyncId(dataSyncId)
    }

    static func normalizeDataSyncId(_ raw: String?) -> String? {
        guard let value = raw, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if !value.contains("||") { return value }
        let after = value.components(separatedBy: "||").dropFirst().joined(separator: "||")
        if !after.isEmpty { return after }
        let before = value.components(separatedBy: "||").first ?? ""
        return before.isEmpty ? nil : before
    }

    func ensureVisitorData(refresh: Bool = false) async -> String? {
        if !refresh, let visitorData { return visitorData }
        if let fetched = await fetchVisitorData() {
            visitorData = fetched
            return fetched
        }
        return visitorData
    }

    private func fetchVisitorData() async -> String? {
        guard let url = URL(string: "\(musicBase)/visitor_id") else { return nil }
        let body: [String: Any] = ["context": webRemixContext(visitor: nil)]
        guard let data = try? await postJSON(url: url, body: body, authenticated: false) else { return nil }
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let rc = root["responseContext"] as? [String: Any],
           let vd = rc["visitorData"] as? String {
            return vd
        }
        return nil
    }

    // MARK: - Endpoints

    func browse(browseId: String, params: String? = nil, continuation: String? = nil) async throws -> [String: Any] {
        let vd = await ensureVisitorData()
        var payload: [String: Any] = ["context": webRemixContext(visitor: vd)]
        if let continuation {
            var comps = URLComponents(string: "\(musicBase)/browse")!
            comps.queryItems = [URLQueryItem(name: "continuation", value: continuation)]
            return try await postMusic(url: comps.url!, payload: payload)
        }
        payload["browseId"] = browseId
        if let params { payload["params"] = params }
        return try await postMusic(url: URL(string: "\(musicBase)/browse")!, payload: payload)
    }

    func browseMobile(browseId: String, params: String? = nil) async throws -> [String: Any] {
        var payload: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "ANDROID_MUSIC",
                    "clientVersion": androidMusicVersion,
                    "hl": LocaleTags.ytHl(LocaleTags.systemTag()),
                    "gl": LocaleTags.ytGl(LocaleTags.systemTag()),
                    "osName": "Android",
                    "osVersion": "15",
                    "androidSdkVersion": 35
                ]
            ],
            "browseId": browseId
        ]
        if let params { payload["params"] = params }
        let url = URL(string: "\(musicBase)/browse")!
        return try await postMusic(url: url, payload: payload, clientId: androidMusicClientId, clientVersion: androidMusicVersion)
    }

    func search(query: String, params: String? = nil, continuation: String? = nil, anonymous: Bool = true) async throws -> [String: Any] {
        let vd = await ensureVisitorData()
        let payload: [String: Any]
        if let continuation {
            var comps = URLComponents(string: "\(musicBase)/search")!
            comps.queryItems = [URLQueryItem(name: "continuation", value: continuation)]
            payload = ["context": webRemixContext(visitor: vd)]
            return try await postMusic(url: comps.url!, payload: payload, authenticated: !anonymous)
        }
        var body: [String: Any] = [
            "context": webRemixContext(visitor: vd),
            "query": query
        ]
        if let params { body["params"] = params }
        return try await postMusic(url: URL(string: "\(musicBase)/search")!, payload: body, authenticated: !anonymous)
    }

    func searchSuggestions(input: String) async throws -> [String: Any] {
        let vd = await ensureVisitorData()
        let body: [String: Any] = [
            "context": webRemixContext(visitor: vd),
            "input": input
        ]
        return try await postMusic(url: URL(string: "\(musicBase)/music/get_search_suggestions")!, payload: body)
    }

    func next(videoId: String? = nil, playlistId: String? = nil, params: String? = nil, continuation: String? = nil) async throws -> [String: Any] {
        let vd = await ensureVisitorData()
        var body: [String: Any] = [
            "context": webRemixContext(visitor: vd),
            "enablePersistentPlaylistPanel": true,
            "isAudioOnly": true
        ]
        if let videoId { body["videoId"] = videoId }
        if let playlistId { body["playlistId"] = playlistId }
        if let params { body["params"] = params }
        if let continuation { body["continuation"] = continuation }
        return try await postMusic(url: URL(string: "\(musicBase)/next")!, payload: body)
    }

    func accountMenu() async throws -> [String: Any] {
        let body: [String: Any] = ["context": webRemixContext(visitor: await ensureVisitorData())]
        return try await postMusic(url: URL(string: "\(musicBase)/account/account_menu")!, payload: body)
    }

    func accountsList() async throws -> [String: Any] {
        let body: [String: Any] = ["context": webRemixContext(visitor: await ensureVisitorData())]
        return try await postMusic(url: URL(string: "\(musicBase)/account/accounts_list")!, payload: body)
    }

    func rate(videoId: String, status: LikeStatus) async throws {
        let endpoint: String
        switch status {
        case .like: endpoint = "like/like"
        case .dislike: endpoint = "like/dislike"
        case .indifferent: endpoint = "like/removelike"
        }
        let body: [String: Any] = [
            "context": webRemixContext(visitor: await ensureVisitorData()),
            "target": ["videoId": videoId]
        ]
        _ = try await postMusic(url: URL(string: "\(musicBase)/\(endpoint)")!, payload: body)
    }

    func ratePlaylist(playlistId: String, saved: Bool) async throws {
        let endpoint = saved ? "like/like" : "like/removelike"
        let body: [String: Any] = [
            "context": webRemixContext(visitor: await ensureVisitorData()),
            "target": ["playlistId": playlistId]
        ]
        _ = try await postMusic(url: URL(string: "\(musicBase)/\(endpoint)")!, payload: body)
    }

    func setSubscribed(channelId: String, subscribed: Bool) async throws {
        let endpoint = subscribed ? "subscription/subscribe" : "subscription/unsubscribe"
        let body: [String: Any] = [
            "context": webRemixContext(visitor: await ensureVisitorData()),
            "channelIds": [channelId]
        ]
        _ = try await postMusic(url: URL(string: "\(musicBase)/\(endpoint)")!, payload: body)
    }

    func createPlaylist(title: String, description: String = "", privacy: PlaylistPrivacy = .private, videoIds: [String] = []) async throws -> String? {
        var body: [String: Any] = [
            "context": webRemixContext(visitor: await ensureVisitorData()),
            "title": title,
            "description": description,
            "privacyStatus": privacy.rawValue
        ]
        if !videoIds.isEmpty { body["videoIds"] = videoIds }
        let res = try await postMusic(url: URL(string: "\(musicBase)/playlist/create")!, payload: body)
        return res["playlistId"] as? String
    }

    func addToPlaylist(playlistId: String, videoIds: [String]) async throws {
        let actions: [[String: Any]] = videoIds.map { ["action": "ACTION_ADD_VIDEO", "addedVideoId": $0] }
        let body: [String: Any] = [
            "context": webRemixContext(visitor: await ensureVisitorData()),
            "playlistId": playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId,
            "actions": actions
        ]
        _ = try await postMusic(url: URL(string: "\(musicBase)/browse/edit_playlist")!, payload: body)
    }

    func removeFromPlaylist(playlistId: String, entries: [(videoId: String, setVideoId: String)]) async throws {
        let actions: [[String: Any]] = entries.map {
            ["action": "ACTION_REMOVE_VIDEO", "removedVideoId": $0.videoId, "setVideoId": $0.setVideoId]
        }
        let body: [String: Any] = [
            "context": webRemixContext(visitor: await ensureVisitorData()),
            "playlistId": playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId,
            "actions": actions
        ]
        _ = try await postMusic(url: URL(string: "\(musicBase)/browse/edit_playlist")!, payload: body)
    }

    // MARK: - HTTP & Signing

    private func webRemixContext(visitor: String?) -> [String: Any] {
        let tag = LocaleTags.systemTag()
        var client: [String: Any] = [
            "clientName": "WEB_REMIX",
            "clientVersion": webRemixVersion,
            "hl": LocaleTags.ytHl(tag),
            "gl": LocaleTags.ytGl(tag)
        ]
        if let visitor { client["visitorData"] = visitor }
        var user: [String: Any] = ["lockedSafetyMode": false]
        if let selectedDataSyncId { user["onBehalfOfUser"] = selectedDataSyncId }
        return ["client": client, "user": user]
    }

    private func postMusic(
        url: URL,
        payload: [String: Any],
        authenticated: Bool = true,
        clientId: String? = nil,
        clientVersion: String? = nil
    ) async throws -> [String: Any] {
        let data = try await postJSON(
            url: url,
            body: payload,
            authenticated: authenticated,
            clientId: clientId ?? webRemixClientId,
            clientVersion: clientVersion ?? webRemixVersion
        )
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        return json
    }

    func postJSON(
        url: URL,
        body: [String: Any],
        authenticated: Bool = true,
        clientId: String = "67",
        clientVersion: String = "1.20250101.01.00",
        extraHeaders: [String: String] = [:]
    ) async throws -> Data {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.assumesHTTP3Capable = false
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(musicOrigin, forHTTPHeaderField: "Origin")
        req.setValue("\(musicOrigin)/", forHTTPHeaderField: "Referer")
        req.setValue(clientId, forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue(clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        req.setValue(LocaleTags.acceptLanguage(LocaleTags.systemTag()), forHTTPHeaderField: "Accept-Language")
        if let vd = visitorData {
            req.setValue(vd, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }
        if authenticated, let cookie, !cookie.isEmpty {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
            if let sapisidHash = sapisidAuthorization(cookie: cookie, origin: musicOrigin) {
                req.setValue(sapisidHash, forHTTPHeaderField: "Authorization")
            }
            if let selectedPageId {
                req.setValue(selectedPageId, forHTTPHeaderField: "X-Goog-PageId")
            }
            req.setValue("0", forHTTPHeaderField: "X-Goog-AuthUser")
        }
        for (k, v) in extraHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw NSError(domain: "Innertube", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"
            ])
        }
        return data
    }

    private func sapisidAuthorization(cookie: String, origin: String) -> String? {
        guard let sapisid = extractCookieValue("SAPISID", from: cookie)
                ?? extractCookieValue("__Secure-3PAPISID", from: cookie)
                ?? extractCookieValue("__Secure-1PAPISID", from: cookie) else {
            return nil
        }
        let timestamp = Int(Date().timeIntervalSince1970)
        let input = "\(timestamp) \(sapisid) \(origin)"
        let digest = Insecure.SHA1.hash(data: Data(input.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "SAPISIDHASH \(timestamp)_\(hex)"
    }

    private func extractCookieValue(_ name: String, from cookieHeader: String) -> String? {
        for part in cookieHeader.split(separator: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("\(name)=") {
                return String(trimmed.dropFirst(name.count + 1))
            }
        }
        return nil
    }
}
