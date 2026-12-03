import Foundation
import WebKit

@MainActor
final class PoTokenWebView: NSObject, WKNavigationDelegate {
    static let shared = PoTokenWebView()

    private var webView: WKWebView?
    private var isReady = false
    private var loadContinuation: CheckedContinuation<Void, Never>?

    private func ensureLoaded() async {
        if isReady, webView != nil { return }
        let config = WKWebViewConfiguration()
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = self
        self.webView = wv
        await withCheckedContinuation { cont in
            self.loadContinuation = cont
            wv.loadHTMLString(Self.poTokenHTML, baseURL: URL(string: "https://music.youtube.com"))
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isReady = true
        loadContinuation?.resume()
        loadContinuation = nil
    }

    func mintToken(for identifier: String) async -> String? {
        await ensureLoaded()
        guard let webView else { return nil }
        let bytes = Array(identifier.utf8).map(String.init).joined(separator: ",")
        let js = """
        (async function() {
            if (typeof obtainPoToken !== 'function' || !window.poTokenMinter) return null;
            const res = await obtainPoToken(new Uint8Array([\(bytes)]));
            return Array.from(res).join(',');
        })();
        """
        guard let raw = try? await webView.evaluateJavaScript(js) as? String else { return nil }
        let rawBytes = raw.split(separator: ",").compactMap { UInt8($0) }
        guard !rawBytes.isEmpty else { return nil }
        return Data(rawBytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
    }

    private static let poTokenHTML = """
    <!DOCTYPE html>
    <html lang="en"><head><title></title><script>
    var bgVmFunctions = null;
    var poTokenMinter = null;
    async function obtainPoToken(identifier) {
      if (!poTokenMinter) return null;
      return await poTokenMinter(identifier);
    }
    </script></head><body></body></html>
    """
}
