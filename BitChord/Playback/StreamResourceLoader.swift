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
    private let maxChunkBytes: Int64 = 512 * 1024

    init(url: URL, headers: [String: String], mimeType: String) {
        self.originalURL = url
        self.headers = headers
        self.mimeType = mimeType
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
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
                   let total = Int64(totalStr) {
                    info.contentLength = total
                } else if http.expectedContentLength > 0 {
                    info.contentLength = http.expectedContentLength
                }
                info.isByteRangeAccessSupported = true
                info.contentType = mimeType.contains("video/mp4")
                    ? UTType.mpeg4Movie.identifier
                    : UTType.mpeg4Audio.identifier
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
        let totalLength = loadingRequest.contentInformationRequest?.contentLength ?? 0
        let targetEnd: Int64 = dataReq.requestsAllDataToEndOfResource
            ? (totalLength > 0 ? totalLength - 1 : currentOffset + maxChunkBytes - 1)
            : (dataReq.requestedOffset + Int64(dataReq.requestedLength) - 1)

        while currentOffset <= targetEnd {
            if isCancelled(loadingRequest) { return }
            let chunkEnd = min(currentOffset + maxChunkBytes - 1, targetEnd)
            do {
                let (data, _) = try await fetchRange(start: currentOffset, end: chunkEnd)
                if data.isEmpty { break }
                dataReq.respond(with: data)
                currentOffset += Int64(data.count)
                if Int64(data.count) < (chunkEnd - (currentOffset - Int64(data.count)) + 1) {
                    break
                }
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
        if http.statusCode >= 400 {
            throw NSError(domain: "StreamResourceLoader", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "OSStatus error \(http.statusCode)"
            ])
        }
        return (data, http)
    }
}
