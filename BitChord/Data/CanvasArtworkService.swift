import Foundation

struct CanvasArtwork: Sendable {
    let url: URL
    let title: String?
    let artist: String?
}

enum CanvasArtworkService {
    private static let endpoint = URL(string: "https://api-partner.spotify.com/pathfinder/v2/query")!
    private static let knownCanvasHash = "575138ab27cd5c1b3e54da54d0a7cc8d85485402de26340c2145f0f6bb5e7a9f"

    static func fetchSpotifyCanvas(trackUri: String, bearerToken: String) async -> CanvasArtwork? {
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")

        let payload: [String: Any] = [
            "operationName": "canvas",
            "variables": ["trackUri": trackUri],
            "extensions": ["persistedQuery": ["version": 1, "sha256Hash": knownCanvasHash]]
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = json["data"] as? [String: Any],
              let union = dataObj["trackUnion"] as? [String: Any],
              let canvas = union["canvas"] as? [String: Any],
              let urlStr = canvas["url"] as? String,
              let url = URL(string: urlStr) else { return nil }
        return CanvasArtwork(url: url, title: nil, artist: nil)
    }
}
