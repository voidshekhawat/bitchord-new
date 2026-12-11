import Foundation

@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    @Published var downloadedSongs: [Song] = []
    @Published var activeDownloads: Set<String> = []
    @Published var lastDownloadError: String?

    private nonisolated static func downloadsDirectory() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("BitChordDownloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private let folderUrl: URL = DownloadManager.downloadsDirectory()

    private let indexKey = "bitchord_downloaded_songs_v1"

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 300
        return URLSession(configuration: cfg)
    }()

    init() {
        loadIndex()
    }

    func isDownloaded(_ videoId: String) -> Bool {
        downloadedSongs.contains { $0.videoId == videoId } && localAudioUrl(for: videoId) != nil
    }

    nonisolated static func cachedArtworkUrl(for videoId: String) -> URL? {
        let url = downloadsDirectory().appendingPathComponent("\(videoId).jpg")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func localAudioUrl(for videoId: String) -> URL? {
        for ext in ["flac", "m4a", "mp3"] {
            let url = folderUrl.appendingPathComponent("\(videoId).\(ext)")
            if FileManager.default.fileExists(atPath: url.path) {
                if Self.isValidAudioFile(at: url) {
                    return url
                } else {
                    try? FileManager.default.removeItem(at: url)
                    if downloadedSongs.contains(where: { $0.videoId == videoId }) {
                        downloadedSongs.removeAll { $0.videoId == videoId }
                        saveIndex()
                    }
                }
            }
        }
        return nil
    }

    func download(_ song: Song) async {
        guard !activeDownloads.contains(song.videoId), !isDownloaded(song.videoId) else { return }
        activeDownloads.insert(song.videoId)
        lastDownloadError = nil
        defer { activeDownloads.remove(song.videoId) }

        do {
            let stream = try await StreamResolver.shared.resolve(videoId: song.videoId, title: song.title, artist: song.artist)
            guard !stream.mimeType.contains("mpegURL") else {
                lastDownloadError = "HLS streams cannot be saved offline"
                return
            }

            let tempUrl = folderUrl.appendingPathComponent("\(song.videoId).tmp")
            try? FileManager.default.removeItem(at: tempUrl)
            FileManager.default.createFile(atPath: tempUrl.path, contents: nil)
            let handle = try FileHandle(forWritingTo: tempUrl)
            defer { try? handle.close() }

            let chunkSize: Int64 = 524_288
            var offset: Int64 = 0
            var totalLength: Int64? = URLComponents(url: stream.url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "clen" })?.value.flatMap(Int64.init)

            while true {
                let end = totalLength.map { min(offset + chunkSize - 1, $0 - 1) } ?? (offset + chunkSize - 1)
                if let total = totalLength, offset >= total { break }

                let (data, http) = try await fetchChunk(url: stream.url, headers: stream.headers, start: offset, end: end)
                guard (200...299).contains(http.statusCode), !data.isEmpty else {
                    try? FileManager.default.removeItem(at: tempUrl)
                    lastDownloadError = "Download failed (HTTP \(http.statusCode))"
                    return
                }
                if totalLength == nil,
                   let cr = http.value(forHTTPHeaderField: "Content-Range"),
                   let slash = cr.lastIndex(of: "/"),
                   let parsedTotal = Int64(cr[cr.index(after: slash)...]) {
                    totalLength = parsedTotal
                }
                try handle.write(contentsOf: data)
                offset += Int64(data.count)
                if totalLength == nil && Int64(data.count) < chunkSize { break }
            }
            try handle.close()

            guard Self.isValidAudioFile(at: tempUrl) else {
                try? FileManager.default.removeItem(at: tempUrl)
                lastDownloadError = "Downloaded file was not valid audio"
                return
            }

            let ext: String
            if stream.mimeType.lowercased().contains("flac") {
                ext = "flac"
            } else if stream.mimeType.lowercased().contains("mpeg") || stream.mimeType.lowercased().contains("mp3") {
                ext = "mp3"
            } else {
                ext = "m4a"
            }
            let dest = folderUrl.appendingPathComponent("\(song.videoId).\(ext)")
            if FileManager.default.fileExists(atPath: dest.path) {
                try? FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.moveItem(at: tempUrl, to: dest)

            if let artStr = song.artworkAt(ArtSize.player), let artUrl = URL(string: artStr) {
                var artReq = URLRequest(url: artUrl)
                artReq.assumesHTTP3Capable = false
                if let (artData, artResp) = try? await session.data(for: artReq),
                   let http = artResp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                   !artData.isEmpty {
                    let artDest = folderUrl.appendingPathComponent("\(song.videoId).jpg")
                    try? artData.write(to: artDest, options: .atomic)
                }
            }

            if let lyrics = await LyricsRepository.shared.fetchLyrics(for: song) {
                let lrc = LrcParser.toLrc(lyrics.lines)
                let lrcDest = folderUrl.appendingPathComponent("\(song.videoId).lrc")
                try? lrc.write(to: lrcDest, atomically: true, encoding: .utf8)
            }

            var saved = song
            saved.localPath = dest.path
            saved.downloadFormat = "\(stream.kbps) kbps"
            downloadedSongs.removeAll { $0.videoId == song.videoId }
            downloadedSongs.insert(saved, at: 0)
            saveIndex()
        } catch {
            lastDownloadError = error.localizedDescription
        }
    }

    func remove(_ videoId: String) {
        for ext in ["flac", "m4a", "mp3", "jpg", "lrc"] {
            let dest = folderUrl.appendingPathComponent("\(videoId).\(ext)")
            try? FileManager.default.removeItem(at: dest)
        }
        downloadedSongs.removeAll { $0.videoId == videoId }
        saveIndex()
    }

    func removeAllDownloads() {
        if let files = try? FileManager.default.contentsOfDirectory(at: folderUrl, includingPropertiesForKeys: nil) {
            for f in files {
                try? FileManager.default.removeItem(at: f)
            }
        }
        downloadedSongs.removeAll()
        saveIndex()
    }

    func totalDownloadsBytes() -> Int64 {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folderUrl,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        return files.reduce(0) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sum + Int64(size)
        }
    }

    func totalCacheBytes() -> Int64 {
        Int64(URLCache.shared.currentDiskUsage)
    }

    func clearCache() {
        URLCache.shared.removeAllCachedResponses()
    }

    private func fetchChunk(url: URL, headers: [String: String], start: Int64, end: Int64) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: url)
        req.assumesHTTP3Capable = false
        req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }

        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 403 {
            return (data, http)
        }

        var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var items = comps?.queryItems ?? []
        items.removeAll { $0.name == "range" }
        items.append(URLQueryItem(name: "range", value: "\(start)-\(end)"))
        comps?.queryItems = items
        if let rangeUrl = comps?.url {
            var rReq = URLRequest(url: rangeUrl)
            rReq.assumesHTTP3Capable = false
            for (k, v) in headers { rReq.setValue(v, forHTTPHeaderField: k) }
            let (rData, rResp) = try await session.data(for: rReq)
            if let rHttp = rResp as? HTTPURLResponse {
                return (rData, rHttp)
            }
        }
        return (data, resp as! HTTPURLResponse)
    }

    private static func isValidAudioFile(at url: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int64, size > 4096,
              let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fh.close() }
        guard let header = try? fh.read(upToCount: 12), header.count >= 8 else { return false }
        if String(data: header.subdata(in: 4..<8), encoding: .ascii) == "ftyp" { return true }
        if String(data: header.subdata(in: 0..<4), encoding: .ascii) == "fLaC" { return true }
        if String(data: header.subdata(in: 0..<3), encoding: .ascii) == "ID3" { return true }
        if header[0] == 0xFF && (header[1] & 0xE0) == 0xE0 { return true }
        return false
    }

    private func loadIndex() {
        guard let data = UserDefaults.standard.data(forKey: indexKey),
              let decoded = try? JSONDecoder().decode([Song].self, from: data) else { return }
        let valid = decoded.filter { song in
            ["flac", "m4a", "mp3"].contains { ext in
                let url = folderUrl.appendingPathComponent("\(song.videoId).\(ext)")
                return FileManager.default.fileExists(atPath: url.path) && Self.isValidAudioFile(at: url)
            }
        }
        downloadedSongs = valid
        if valid.count != decoded.count {
            saveIndex()
        }
    }

    private func saveIndex() {
        if let data = try? JSONEncoder().encode(downloadedSongs) {
            UserDefaults.standard.set(data, forKey: indexKey)
        }
    }
}
