import Foundation

@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    @Published var downloadedSongs: [Song] = []
    @Published var activeDownloads: Set<String> = []
    @Published var lastDownloadError: String?

    private let folderUrl: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("BitChordDownloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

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

    func localAudioUrl(for videoId: String) -> URL? {
        let url = folderUrl.appendingPathComponent("\(videoId).m4a")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard Self.isValidMp4File(at: url) else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return url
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

            guard Self.isValidMp4File(at: tempUrl) else {
                try? FileManager.default.removeItem(at: tempUrl)
                lastDownloadError = "Downloaded file was not valid audio"
                return
            }

            let dest = folderUrl.appendingPathComponent("\(song.videoId).m4a")
            if FileManager.default.fileExists(atPath: dest.path) {
                try? FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.moveItem(at: tempUrl, to: dest)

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
        let dest = folderUrl.appendingPathComponent("\(videoId).m4a")
        try? FileManager.default.removeItem(at: dest)
        downloadedSongs.removeAll { $0.videoId == videoId }
        saveIndex()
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

    private static func isValidMp4File(at url: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int64, size > 4096,
              let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fh.close() }
        guard let header = try? fh.read(upToCount: 12), header.count >= 8 else { return false }
        let boxType = String(data: header.subdata(in: 4..<8), encoding: .ascii)
        return boxType == "ftyp"
    }

    private func loadIndex() {
        guard let data = UserDefaults.standard.data(forKey: indexKey),
              let decoded = try? JSONDecoder().decode([Song].self, from: data) else { return }
        downloadedSongs = decoded
    }

    private func saveIndex() {
        if let data = try? JSONEncoder().encode(downloadedSongs) {
            UserDefaults.standard.set(data, forKey: indexKey)
        }
    }
}
