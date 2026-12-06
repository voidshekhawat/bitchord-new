import SwiftUI

struct ImportedPlaylist: Identifiable, Codable, Hashable, Sendable {
    var id: String
    let title: String
    let songs: [Song]
    let importedAt: Date
}

@MainActor
final class SpotifyImportStore: ObservableObject {
    static let shared = SpotifyImportStore()

    @Published var playlists: [ImportedPlaylist] = []
    private let key = "bitchord_spotify_imports_v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([ImportedPlaylist].self, from: data) {
            playlists = decoded
        }
    }

    func save(_ playlist: ImportedPlaylist) {
        playlists.removeAll { $0.id == playlist.id }
        playlists.insert(playlist, at: 0)
        if let data = try? JSONEncoder().encode(playlists) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func remove(id: String) {
        playlists.removeAll { $0.id == id }
        if let data = try? JSONEncoder().encode(playlists) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

struct SpotifyImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var repo: YtMusicRepository

    @State private var playlistUrl = ""
    @State private var isImporting = false
    @State private var statusText = ""
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://open.spotify.com/playlist/...", text: $playlistUrl)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("Spotify Playlist Link")
                } footer: {
                    Text("Paste a public Spotify playlist link to match its tracks on YouTube Music and save it to your Library.")
                }

                if isImporting {
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text(statusText.isEmpty ? "Reading Spotify playlist…" : statusText)
                                .font(.subheadline)
                        }
                    }
                }

                if let errorText {
                    Section {
                        Text(errorText).foregroundStyle(.red).font(.subheadline)
                    }
                }

                Section {
                    Button {
                        Task { await startImport() }
                    } label: {
                        Text("Import Playlist")
                            .frame(maxWidth: .infinity)
                            .fontWeight(.semibold)
                    }
                    .disabled(isImporting || playlistUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("Import from Spotify")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func startImport() async {
        errorText = nil
        isImporting = true
        defer { isImporting = false }

        guard let playlistId = extractPlaylistId(from: playlistUrl) else {
            errorText = "Enter a valid Spotify playlist link (open.spotify.com/playlist/...)."
            return
        }

        do {
            statusText = "Fetching Spotify tracks…"
            let (title, tracks) = try await fetchSpotifyTracks(playlistId: playlistId)
            guard !tracks.isEmpty else {
                errorText = "No tracks found. Make sure the Spotify playlist is public."
                return
            }

            var matched: [Song] = []
            for (idx, t) in tracks.enumerated() {
                statusText = "Matching \(idx + 1)/\(tracks.count): \(t.title)"
                if let res = try? await repo.search(query: "\(t.title) \(t.artist)", filter: .songs) {
                    for row in res.rows {
                        if case .track(let s) = row {
                            matched.append(s)
                            break
                        } else if case .topTrack(let s) = row {
                            matched.append(s)
                            break
                        }
                    }
                }
            }

            guard !matched.isEmpty else {
                errorText = "Could not match any tracks on YouTube Music."
                return
            }

            let imported = ImportedPlaylist(id: playlistId, title: title, songs: matched, importedAt: Date())
            SpotifyImportStore.shared.save(imported)

            if repo.isSignedIn,
               let ytId = try? await InnertubeClient.shared.createPlaylist(title: title, description: "Imported from Spotify") {
                try? await InnertubeClient.shared.addToPlaylist(playlistId: ytId, videoIds: matched.map(\.videoId))
            }

            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func extractPlaylistId(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("spotify:playlist:") {
            return String(trimmed.dropFirst("spotify:playlist:".count))
        }
        guard let url = URL(string: trimmed),
              let idx = url.pathComponents.firstIndex(of: "playlist"),
              idx + 1 < url.pathComponents.count else { return nil }
        return url.pathComponents[idx + 1]
    }

    private func fetchSpotifyTracks(playlistId: String) async throws -> (String, [(title: String, artist: String)]) {
        let url = URL(string: "https://open.spotify.com/embed/playlist/\(playlistId)")!
        var req = URLRequest(url: url)
        req.assumesHTTP3Capable = false
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let html = String(data: data, encoding: .utf8) else { throw URLError(.cannotDecodeContentData) }

        let marker = "<script id=\"__NEXT_DATA__\" type=\"application/json\">"
        guard let startRange = html.range(of: marker),
              let endRange = html.range(of: "</script>", range: startRange.upperBound..<html.endIndex) else {
            throw NSError(domain: "SpotifyImport", code: -1, userInfo: [NSLocalizedDescriptionKey: "Could not read playlist metadata from Spotify."])
        }
        let jsonStr = String(html[startRange.upperBound..<endRange.lowerBound])
        guard let jsonData = jsonStr.data(using: .utf8),
              let root = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let props = root["props"] as? [String: Any],
              let pageProps = props["pageProps"] as? [String: Any],
              let state = pageProps["state"] as? [String: Any],
              let dataObj = state["data"] as? [String: Any],
              let entity = dataObj["entity"] as? [String: Any] else {
            throw NSError(domain: "SpotifyImport", code: -2, userInfo: [NSLocalizedDescriptionKey: "Unexpected Spotify response format."])
        }

        let title = (entity["name"] as? String) ?? "Spotify Playlist"
        let trackList = entity["trackList"] as? [[String: Any]] ?? []
        let tracks = trackList.compactMap { item -> (String, String)? in
            guard let t = item["title"] as? String else { return nil }
            let a = (item["subtitle"] as? String) ?? ""
            return (t, a)
        }
        return (title, tracks)
    }
}
