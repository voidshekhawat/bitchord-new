import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// Proxies AVPlayer byte-range requests through URLSession in bounded 512 KB chunks
/// so googlevideo.com never receives open-ended Range requests or mismatched headers.
final class StreamResourceLoader: NSObject, AVAssetResourceLoaderDelegate {
    private let originalURL: URL
    private let headers: [String: String]
    private let mimeType: String
    private let session: URLSession
    private let queue = DispatchQueue(label: "com.music.bitchord.resourceloader")
    private var cancelledIds: Set<ObjectIdentifier> = []
    private var cachedContentLength: Int64 = 0
    private let maxChunkBytes: Int64 = 512 * 1024

    init(url: URL, headers: [String: String], mimeType: String) {
        self.originalURL = url
        self.headers = headers
        self.mimeType = mimeType
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let clen = comps.queryItems?.first(where: { $0.name == "clen" })?.value.flatMap(Int64.init),
           clen > 0 {
            self.cachedContentLength = clen
        }
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        self.session = URLSession(configuration: cfg)
        super.init()
    }

    func customAssetURL() -> URL {
        var comps = URLComponents(url: originalURL, resolvingAgainstBaseURL: false)!
        comps.scheme = "bitchordstream"
        return comps.url ?? originalURL
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        Task { [weak self] in
            await self?.handle(loadingRequest)
        }
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        queue.async { [weak self] in
            self?.cancelledIds.insert(ObjectIdentifier(loadingRequest))
        }
    }

    private func isCancelled(_ req: AVAssetResourceLoadingRequest) -> Bool {
        queue.sync { cancelledIds.contains(ObjectIdentifier(req)) }
    }

    private func handle(_ loadingRequest: AVAssetResourceLoadingRequest) async {
        if let info = loadingRequest.contentInformationRequest {
            do {
                let (data, http) = try await fetchRange(start: 0, end: 65535)
                if let rangeHeader = http.value(forHTTPHeaderField: "Content-Range"),
                   let totalStr = rangeHeader.split(separator: "/").last,
                   let total = Int64(totalStr), total > 0 {
                    cachedContentLength = total
                    info.contentLength = total
                } else if cachedContentLength > 0 {
                    info.contentLength = cachedContentLength
                } else if http.expectedContentLength > 0 {
                    cachedContentLength = http.expectedContentLength
                    info.contentLength = http.expectedContentLength
                }
                info.isByteRangeAccessSupported = true
                let lowerMime = mimeType.lowercased()
                if lowerMime.contains("flac") {
                    info.contentType = UTType("org.xiph.flac")?.identifier ?? "org.xiph.flac"
                } else if lowerMime.contains("mpeg") || lowerMime.contains("mp3") {
                    info.contentType = UTType.mp3.identifier
                } else if lowerMime.contains("wav") {
                    info.contentType = UTType.wav.identifier
                } else if lowerMime.contains("video/mp4") {
                    info.contentType = UTType.mpeg4Movie.identifier
                } else {
                    info.contentType = UTType.mpeg4Audio.identifier
                }
                if loadingRequest.dataRequest == nil {
                    _ = data
                    loadingRequest.finishLoading()
                    return
                }
            } catch {
                loadingRequest.finishLoading(with: error)
                return
            }
        }

        guard let dataReq = loadingRequest.dataRequest else {
            loadingRequest.finishLoading()
            return
        }

        var currentOffset = dataReq.requestedOffset
        let targetEnd: Int64
        if dataReq.requestsAllDataToEndOfResource {
            targetEnd = cachedContentLength > 0 ? (cachedContentLength - 1) : Int64.max
        } else {
            targetEnd = dataReq.requestedOffset + Int64(dataReq.requestedLength) - 1
        }

        while currentOffset <= targetEnd {
            if isCancelled(loadingRequest) { return }
            let chunkEnd = targetEnd == Int64.max
                ? (currentOffset + maxChunkBytes - 1)
                : min(currentOffset + maxChunkBytes - 1, targetEnd)
            let expectedBytes = chunkEnd - currentOffset + 1
            do {
                let (data, _) = try await fetchRange(start: currentOffset, end: chunkEnd)
                if data.isEmpty { break }
                dataReq.respond(with: data)
                currentOffset += Int64(data.count)
                if Int64(data.count) < expectedBytes {
                    break
                }
            } catch let nsErr as NSError where nsErr.code == 416 {
                break
            } catch {
                loadingRequest.finishLoading(with: error)
                return
            }
        }
        loadingRequest.finishLoading()
    }

    private func fetchRange(start: Int64, end: Int64) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: originalURL)
        req.assumesHTTP3Capable = false
        req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 403, var comps = URLComponents(url: originalURL, resolvingAgainstBaseURL: false) {
            var items = comps.queryItems ?? []
            items.removeAll { $0.name == "range" }
            items.append(URLQueryItem(name: "range", value: "\(start)-\(end)"))
            comps.queryItems = items
            if let rangeUrl = comps.url {
                var rReq = URLRequest(url: rangeUrl)
                rReq.assumesHTTP3Capable = false
                for (k, v) in headers { rReq.setValue(v, forHTTPHeaderField: k) }
                let (rData, rResp) = try await session.data(for: rReq)
                if let rHttp = rResp as? HTTPURLResponse, rHttp.statusCode < 400 {
                    return (rData, rHttp)
                }
            }
        }
        if http.statusCode >= 400 {
            throw NSError(domain: "StreamResourceLoader", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "OSStatus error \(http.statusCode)"
            ])
        }
        return (data, http)
    }
}
