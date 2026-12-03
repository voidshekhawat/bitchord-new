import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// Proxies AVPlayer byte-range requests through URLSession so googlevideo.com
/// always receives the exact User-Agent and headers that minted the stream URL.
final class StreamResourceLoader: NSObject, AVAssetResourceLoaderDelegate {
    private let originalURL: URL
    private let headers: [String: String]
    private let mimeType: String
    private let session: URLSession
    private let queue = DispatchQueue(label: "com.music.bitchord.resourceloader")
    private var activeTasks: [ObjectIdentifier: URLSessionDataTask] = [:]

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
        queue.async { [weak self] in
            self?.handle(loadingRequest)
        }
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        queue.async { [weak self] in
            let key = ObjectIdentifier(loadingRequest)
            self?.activeTasks[key]?.cancel()
            self?.activeTasks.removeValue(forKey: key)
        }
    }

    private func handle(_ loadingRequest: AVAssetResourceLoadingRequest) {
        var req = URLRequest(url: originalURL)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }

        if let dataReq = loadingRequest.dataRequest {
            let offset = dataReq.requestedOffset
            let length = dataReq.requestedLength
            if dataReq.requestsAllDataToEndOfResource {
                req.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range")
            } else if length > 0 {
                let end = offset + Int64(length) - 1
                req.setValue("bytes=\(offset)-\(end)", forHTTPHeaderField: "Range")
            }
        } else if loadingRequest.contentInformationRequest != nil {
            req.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        }

        let key = ObjectIdentifier(loadingRequest)
        let task = session.dataTask(with: req) { [weak self] data, response, error in
            guard let self else { return }
            self.queue.async {
                self.activeTasks.removeValue(forKey: key)
            }
            if let error {
                loadingRequest.finishLoading(with: error)
                return
            }
            guard let http = response as? HTTPURLResponse else {
                loadingRequest.finishLoading(with: URLError(.badServerResponse))
                return
            }
            if http.statusCode >= 400 {
                loadingRequest.finishLoading(with: NSError(
                    domain: "StreamResourceLoader",
                    code: http.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "Stream HTTP \(http.statusCode)"]
                ))
                return
            }

            if let info = loadingRequest.contentInformationRequest {
                info.isByteRangeAccessSupported = true
                info.contentType = UTType.mpeg4Audio.identifier
                if let rangeHeader = http.value(forHTTPHeaderField: "Content-Range"),
                   let totalStr = rangeHeader.split(separator: "/").last,
                   let total = Int64(totalStr) {
                    info.contentLength = total
                } else if http.expectedContentLength > 0 {
                    info.contentLength = http.expectedContentLength
                }
            }

            if let data, !data.isEmpty {
                loadingRequest.dataRequest?.respond(with: data)
            }
            loadingRequest.finishLoading()
        }
        activeTasks[key] = task
        task.resume()
    }
}
