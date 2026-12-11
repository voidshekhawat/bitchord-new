import Foundation
import JavaScriptCore

enum ModuleSourceKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case httpEndpoint = "HTTP JSON Endpoint"
    case jsModule = "JS Module"
    var id: String { rawValue }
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

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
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
            return try await evaluateHTTP(source: source, title: title, artist: artist, videoId: videoId)
        case .jsModule:
            if let res = evaluateJS(source: source, title: title, artist: artist, videoId: videoId) {
                return res
            }
            throw NSError(domain: "ModuleSourceRunner", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "JS resolveStream() returned no stream URL."
            ])
        }
    }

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

        var req = URLRequest(url: url)
        req.assumesHTTP3Capable = false
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if !source.headersJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let hData = source.headersJSON.data(using: .utf8),
           let hDict = try? JSONSerialization.jsonObject(with: hData) as? [String: String] {
            for (k, v) in hDict {
                req.setValue(v, forHTTPHeaderField: k)
            }
        }

        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "ModuleSourceRunner", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "Endpoint returned HTTP \(http.statusCode)."
            ])
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "ModuleSourceRunner", code: -3, userInfo: [
                NSLocalizedDescriptionKey: "Endpoint did not return valid JSON."
            ])
        }

        let payload = (json["data"] as? [String: Any]) ?? json
        guard let streamUrl = (payload["url"] as? String) ?? (payload["streamUrl"] as? String),
              streamUrl.hasPrefix("http") else {
            throw NSError(domain: "ModuleSourceRunner", code: -4, userInfo: [
                NSLocalizedDescriptionKey: "JSON response missing 'url' field."
            ])
        }

        return ModuleStreamResult(
            url: streamUrl,
            quality: (payload["quality"] as? String) ?? "LOSSLESS",
            mimeType: (payload["mimeType"] as? String) ?? "audio/flac",
            kbps: (payload["kbps"] as? Int) ?? 1411,
            headers: (payload["headers"] as? [String: String]) ?? [:]
        )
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
