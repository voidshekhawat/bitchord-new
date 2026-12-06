import SwiftUI
import WebKit

struct SignInSheet: View {
    @Environment(\.dismiss) private var dismiss
    var onSignedIn: () -> Void
    @State private var triggerCheck = false

    var body: some View {
        NavigationStack {
            YouTubeMusicLoginWebView(triggerCheck: $triggerCheck) { cookieHeader in
                Task {
                    await InnertubeClient.shared.setCookie(cookieHeader)
                    await YtMusicRepository.shared.refreshAccount()
                    onSignedIn()
                    dismiss()
                }
            }
            .navigationTitle("Sign in to YouTube Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { triggerCheck = true }
                }
            }
        }
    }
}

private extension InnertubeClient {
    func setCookie(_ value: String?) {
        self.cookie = value
    }
}

private struct YouTubeMusicLoginWebView: UIViewRepresentable {
    @Binding var triggerCheck: Bool
    let onCookieCaptured: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCookieCaptured: onCookieCaptured) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        wv.navigationDelegate = context.coordinator
        context.coordinator.startPolling(webView: wv)
        let url = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&uilel=3&passive=true&continue=https%3A%2F%2Fmusic.youtube.com%2F&hl=en")!
        wv.load(URLRequest(url: url))
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if triggerCheck {
            context.coordinator.checkCookies(in: uiView, force: true)
            DispatchQueue.main.async { triggerCheck = false }
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onCookieCaptured: (String) -> Void
        private var captured = false
        private var timer: Timer?

        init(onCookieCaptured: @escaping (String) -> Void) {
            self.onCookieCaptured = onCookieCaptured
        }

        deinit {
            timer?.invalidate()
        }

        func startPolling(webView: WKWebView) {
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self, weak webView] _ in
                guard let self, let webView else { return }
                self.checkCookies(in: webView, force: false)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            checkCookies(in: webView, force: false)
        }

        func checkCookies(in webView: WKWebView, force: Bool) {
            guard !captured else { return }
            let host = webView.url?.host ?? ""
            guard force || host.contains("music.youtube.com") || host.contains("youtube.com") else { return }

            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                let relevant = cookies.filter { $0.domain.contains("youtube.com") || $0.domain.contains("google.com") }
                var byName: [String: String] = [:]
                for c in relevant { byName[c.name] = c.value }
                let header = byName.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
                if byName["SAPISID"] != nil || byName["__Secure-3PAPISID"] != nil || byName["__Secure-1PAPISID"] != nil {
                    self.captured = true
                    self.timer?.invalidate()
                    DispatchQueue.main.async {
                        self.onCookieCaptured(header)
                    }
                }
            }
        }
    }
}
