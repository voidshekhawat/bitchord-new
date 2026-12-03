import SwiftUI
import WebKit

struct SignInSheet: View {
    @Environment(\.dismiss) private var dismiss
    var onSignedIn: () -> Void

    var body: some View {
        NavigationStack {
            YouTubeMusicLoginWebView { cookieHeader in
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
    let onCookieCaptured: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCookieCaptured: onCookieCaptured) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        let url = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https://music.youtube.com/")!
        wv.load(URLRequest(url: url))
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onCookieCaptured: (String) -> Void
        private var captured = false

        init(onCookieCaptured: @escaping (String) -> Void) {
            self.onCookieCaptured = onCookieCaptured
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !captured,
                  let url = webView.url?.absoluteString,
                  url.contains("music.youtube.com") else { return }

            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                let relevant = cookies.filter { $0.domain.contains("youtube.com") || $0.domain.contains("google.com") }
                let header = relevant.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
                if header.contains("SAPISID") || header.contains("__Secure-3PAPISID") {
                    self.captured = true
                    DispatchQueue.main.async {
                        self.onCookieCaptured(header)
                    }
                }
            }
        }
    }
}
