import Foundation
import JavaScriptCore

struct ModuleSourceConfig: Identifiable, Codable, Hashable, Sendable {
    var id: String { name }
    let name: String
    var script: String
    var isEnabled: Bool = true
}

struct ModuleStreamResult: Sendable {
    let url: String
    let quality: String
    let mimeType: String
    let kbps: Int
    let headers: [String: String]
}

final class ModuleSourceRunner: @unchecked Sendable {
    static let shared = ModuleSourceRunner()

    private let lock = NSLock()
    private var sources: [ModuleSourceConfig] = []

    func configure(sources: [ModuleSourceConfig]) {
        lock.lock()
        self.sources = sources
        lock.unlock()
    }

    func resolveStream(title: String, artist: String, videoId: String) async -> ModuleStreamResult? {
        lock.lock()
        let active = sources.filter(\.isEnabled)
        lock.unlock()

        for source in active {
            if let result = evaluate(source: source, title: title, artist: artist, videoId: videoId) {
                return result
            }
        }
        return nil
    }

    private func evaluate(source: ModuleSourceConfig, title: String, artist: String, videoId: String) -> ModuleStreamResult? {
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
