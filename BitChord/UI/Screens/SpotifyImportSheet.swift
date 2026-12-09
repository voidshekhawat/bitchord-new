import Security
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WebKit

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

private enum SpotifyImportMode: String, CaseIterable, Identifiable {
    case link = "Playlist Link"
    case csvOrText = "CSV / Track List"
    var id: String { rawValue }
}

struct SpotifyImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var repo: YtMusicRepository

    @State private var mode: SpotifyImportMode = .link
    @State private var playlistUrl = ""
    @State private var customPlaylistTitle = ""
    @State private var rawTrackText = ""
    @State private var showFileImporter = false
    @State private var isImporting = false
    @State private var statusText = ""
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Source", selection: $mode) {
                        ForEach(SpotifyImportMode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: mode) { _, _ in errorText = nil }
                }

                if mode == .link {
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
                } else {
                    Section {
                        TextField("Playlist Title (optional)", text: $customPlaylistTitle)
                        Button {
                            showFileImporter = true
                        } label: {
                            Label("Import Exportify CSV File", systemImage: "doc.badge.plus")
                        }
                        TextEditor(text: $rawTrackText)
                            .frame(minHeight: 140)
                            .font(.system(.footnote, design: .monospaced))
                            .autocorrectionDisabled()
                    } header: {
                        Text("Exportify CSV or Track List")
                    } footer: {
                        Text("Export a CSV from exportify.net or paste tracks one per line (\"Song Title - Artist\"). Useful if your network blocks open.spotify.com.")
                    }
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
                    .disabled(isImporting || !canImport)
                }
            }
            .navigationTitle("Import from Spotify")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.commaSeparatedText, .plainText]
            ) { result in
                switch result {
                case .success(let url):
                    let needsSecurity = url.startAccessingSecurityScopedResource()
                    defer { if needsSecurity { url.stopAccessingSecurityScopedResource() } }
                    if let content = try? String(contentsOf: url, encoding: .utf8) {
                        rawTrackText = content
                        if customPlaylistTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            customPlaylistTitle = url.deletingPathExtension().lastPathComponent
                                .replacingOccurrences(of: "_", with: " ")
                        }
                        errorText = nil
                    } else {
                        errorText = "Could not read the selected file."
                    }
                case .failure(let err):
                    errorText = err.localizedDescription
                }
            }
        }
    }

    private var canImport: Bool {
        switch mode {
        case .link:
            return !playlistUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .csvOrText:
            return !rawTrackText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func startImport() async {
        errorText = nil
        isImporting = true
        defer { isImporting = false }

        do {
            let playlistId: String
            let title: String
            let tracks: [(title: String, artist: String)]

            if mode == .link {
                guard let id = extractPlaylistId(from: playlistUrl) else {
                    errorText = "Enter a valid Spotify playlist link (open.spotify.com/playlist/...)."
                    return
                }
                playlistId = id
                statusText = "Fetching Spotify tracks…"
                (title, tracks) = try await fetchSpotifyTracks(playlistId: id)
            } else {
                playlistId = "csv_\(UUID().uuidString)"
                let cleanTitle = customPlaylistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                title = cleanTitle.isEmpty ? "Imported Playlist" : cleanTitle
                tracks = parseCSVOrTextTracks(rawTrackText)
            }

            guard !tracks.isEmpty else {
                errorText = mode == .link
                    ? "No tracks found. Make sure the Spotify playlist is public."
                    : "No tracks found in the pasted text or CSV."
                return
            }

            var matched: [Song] = []
            for (idx, t) in tracks.enumerated() {
                statusText = "Matching \(idx + 1)/\(tracks.count): \(t.title)"
                let q = t.artist.isEmpty ? t.title : "\(t.title) \(t.artist)"
                if let res = try? await repo.search(query: q, filter: .songs) {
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
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain && (nsErr.code == NSURLErrorSecureConnectionFailed || nsErr.code == NSURLErrorNetworkConnectionLost) {
                errorText = "Could not reach open.spotify.com (\(error.localizedDescription)). Try switching Wi-Fi/mobile data, or use the \"CSV / Track List\" tab above with exportify.net."
            } else {
                errorText = error.localizedDescription
            }
        }
    }

    private func extractPlaylistId(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("spotify:playlist:") {
            let id = String(trimmed.dropFirst("spotify:playlist:".count))
                .split(separator: "?").first.map(String.init) ?? ""
            return id.isEmpty ? nil : id
        }
        let normalized = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: normalized),
              let idx = url.pathComponents.firstIndex(of: "playlist"),
              idx + 1 < url.pathComponents.count else { return nil }
        let id = url.pathComponents[idx + 1].trimmingCharacters(in: .whitespacesAndNewlines)
        return id.isEmpty ? nil : id
    }

    private func parseCSVOrTextTracks(_ input: String) -> [(title: String, artist: String)] {
        let lines = input
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return [] }

        let firstCols = parseCSVRow(lines[0]).map { $0.lowercased() }
        if firstCols.count >= 2 && (firstCols.contains(where: { $0.contains("track") || $0.contains("title") || $0.contains("name") })) {
            let titleIdx = firstCols.firstIndex(where: { $0 == "track name" || $0 == "title" || $0 == "song" }) ?? 1
            let artistIdx = firstCols.firstIndex(where: { $0.contains("artist") }) ?? 3
            return lines.dropFirst().compactMap { line in
                let cols = parseCSVRow(line)
                guard titleIdx < cols.count else { return nil }
                let title = cols[titleIdx].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { return nil }
                let artist = artistIdx < cols.count ? cols[artistIdx].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                return (title, artist)
            }
        }

        return lines.compactMap { line in
            if let sep = line.range(of: " - ") {
                let title = String(line[..<sep.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let artist = String(line[sep.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                return title.isEmpty ? nil : (title, artist)
            }
            return (line, "")
        }
    }

    private func parseCSVRow(_ line: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        var iter = line.makeIterator()
        while let ch = iter.next() {
            if ch == "\"" {
                inQuotes.toggle()
            } else if ch == "," && !inQuotes {
                result.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        result.append(current)
        return result
    }

    private func fetchSpotifyTracks(playlistId: String) async throws -> (String, [(title: String, artist: String)]) {
        let embedUrl = URL(string: "https://open.spotify.com/embed/playlist/\(playlistId)")!

        // Tier 1: Ephemeral URLSession (retry once on -1005)
        for attempt in 0..<2 {
            do {
                let html = try await fetchHTML(url: embedUrl, pinTLS12: attempt == 1)
                if let parsed = try? parseNextDataHTML(html) {
                    return parsed
                }
            } catch {
                // Continue to next tier
            }
        }

        // Tier 2: Attached WKWebView fallback on /embed/playlist/ then /playlist/
        let loader = SpotifyWebLoader()
        do {
            let payload = try await loader.loadPlaylistData(urlString: "https://open.spotify.com/embed/playlist/\(playlistId)")
            let parsed = try parseWebLoaderPayload(payload)
            if !parsed.1.isEmpty { return parsed }
        } catch {
            // Try full playlist page via WKWebView
        }

        let fallbackLoader = SpotifyWebLoader()
        let payload = try await fallbackLoader.loadPlaylistData(urlString: "https://open.spotify.com/playlist/\(playlistId)")
        return try parseWebLoaderPayload(payload)
    }

    private func fetchHTML(url: URL, pinTLS12: Bool) async throws -> String {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldUsePipelining = false
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 25
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        if pinTLS12 {
            config.tlsMaximumSupportedProtocolVersion = .TLSv12
        }
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var req = URLRequest(url: url)
        req.assumesHTTP3Capable = false
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "SpotifyImport", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "Spotify returned HTTP \(http.statusCode)."
            ])
        }
        guard let html = String(data: data, encoding: .utf8) else {
            throw URLError(.cannotDecodeContentData)
        }
        return html
    }

    private func parseNextDataHTML(_ html: String) throws -> (String, [(title: String, artist: String)]) {
        let marker = "<script id=\"__NEXT_DATA__\" type=\"application/json\">"
        guard let startRange = html.range(of: marker),
              let endRange = html.range(of: "</script>", range: startRange.upperBound..<html.endIndex) else {
            throw NSError(domain: "SpotifyImport", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "Could not read playlist metadata from Spotify."
            ])
        }
        let jsonStr = String(html[startRange.upperBound..<endRange.lowerBound])
        return try parseNextDataJSON(jsonStr)
    }

    private func parseNextDataJSON(_ jsonStr: String) throws -> (String, [(title: String, artist: String)]) {
        guard let jsonData = jsonStr.data(using: .utf8),
              let root = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let props = root["props"] as? [String: Any],
              let pageProps = props["pageProps"] as? [String: Any],
              let state = pageProps["state"] as? [String: Any],
              let dataObj = state["data"] as? [String: Any],
              let entity = dataObj["entity"] as? [String: Any] else {
            throw NSError(domain: "SpotifyImport", code: -2, userInfo: [
                NSLocalizedDescriptionKey: "Unexpected Spotify response format."
            ])
        }

        let title = (entity["name"] as? String) ?? "Spotify Playlist"
        let trackList = entity["trackList"] as? [[String: Any]] ?? []
        let tracks = trackList.compactMap { item -> (String, String)? in
            guard let t = item["title"] as? String, !t.isEmpty else { return nil }
            let a = (item["subtitle"] as? String) ?? ""
            return (t, a)
        }
        return (title, tracks)
    }

    private func parseWebLoaderPayload(_ payload: String) throws -> (String, [(title: String, artist: String)]) {
        guard let data = payload.data(using: .utf8),
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let kind = obj["kind"] as? String else {
            throw NSError(domain: "SpotifyImport", code: -3, userInfo: [
                NSLocalizedDescriptionKey: "Could not parse Spotify playlist page."
            ])
        }

        if kind == "next_data", let raw = obj["raw"] as? String {
            return try parseNextDataJSON(raw)
        }

        let title = (obj["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Spotify Playlist"
        let rawTracks = obj["tracks"] as? [[String: Any]] ?? []
        let tracks = rawTracks.compactMap { item -> (String, String)? in
            guard let t = item["title"] as? String, !t.isEmpty else { return nil }
            let a = (item["subtitle"] as? String) ?? ""
            return (t, a)
        }
        return (title, tracks)
    }
}

@MainActor
private final class SpotifyWebLoader: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<String, Error>?
    private var timeoutTask: Task<Void, Never>?

    func loadPlaylistData(urlString: String) async throws -> String {
        guard let url = URL(string: urlString) else {
            throw URLError(.badURL)
        }

        return try await withCheckedThrowingContinuation { cont in
            self.continuation = cont

            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
            wv.alpha = 0.01
            wv.isUserInteractionEnabled = false
            wv.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
            wv.navigationDelegate = self
            if let window = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows)
                .first(where: { $0.isKeyWindow }) {
                window.addSubview(wv)
            }
            self.webView = wv

            self.timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 18_000_000_000)
                self?.finish(with: .failure(URLError(.timedOut)))
            }

            wv.load(URLRequest(url: url))
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self, self.continuation != nil else { return }

            let js = """
            (() => {
              const next = document.getElementById('__NEXT_DATA__');
              if (next && next.textContent) {
                return JSON.stringify({ kind: 'next_data', raw: next.textContent });
              }
              const titleEl = document.querySelector('h1, [data-testid="entityTitle"]');
              const title = titleEl ? titleEl.textContent.trim() : document.title.replace(/ \\| Spotify.*/i, '').trim();
              const rows = Array.from(document.querySelectorAll('[data-testid="tracklist-row"], li'));
              const tracks = [];
              for (const r of rows) {
                const links = r.querySelectorAll('a[href*="/track/"]');
                let t = '';
                let a = '';
                if (links.length > 0) {
                  t = links[0].textContent.trim();
                  const artistLinks = r.querySelectorAll('a[href*="/artist/"]');
                  a = Array.from(artistLinks).map(x => x.textContent.trim()).filter(Boolean).join(', ');
                } else {
                  const h3 = r.querySelector('h3, h4');
                  if (h3) t = h3.textContent.trim();
                  const p = r.querySelector('p, span');
                  if (p) a = p.textContent.trim();
                }
                if (t) tracks.push({ title: t, subtitle: a });
              }
              return JSON.stringify({ kind: 'dom', title, tracks });
            })()
            """

            webView.evaluateJavaScript(js) { [weak self] result, error in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let str = result as? String {
                        self.finish(with: .success(str))
                    } else {
                        self.finish(with: .failure(error ?? URLError(.cannotParseResponse)))
                    }
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled { return }
        finish(with: .failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled { return }
        finish(with: .failure(error))
    }

    private func finish(with result: Result<String, Error>) {
        guard let cont = continuation else { return }
        continuation = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.removeFromSuperview()
        webView = nil
        cont.resume(with: result)
    }
}
