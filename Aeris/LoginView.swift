import SwiftUI
import WebKit

struct LoginView: View {
    @Environment(\.dismiss) private var dismiss
    let onCookiesCaptured: (String) -> Void
    @State private var webViewRef: WKWebView? = nil

    var body: some View {
        NavigationStack {
            GoogleLoginWebView(
                onCookiesCaptured: { cookie in
                    onCookiesCaptured(cookie)
                },
                webViewCreated: { wv in
                    webViewRef = wv
                }
            )
            .navigationTitle("Iniciar sesión en Google")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") {
                        captureCookies(from: webViewRef)
                    }
                }
            }
        }
    }

    private func captureCookies(from webView: WKWebView?) {
        let store = webView?.configuration.websiteDataStore.httpCookieStore ?? WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { cookies in
            let relevant = cookies.filter {
                $0.domain.contains("youtube.com") || $0.domain.contains("google.com")
            }
            var map: [String: String] = [:]
            for c in relevant {
                map[c.name] = c.value
            }
            let header = map.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
            if header.contains("SAPISID=") || header.contains("__Secure-3PAPISID=") {
                DispatchQueue.main.async {
                    onCookiesCaptured(header)
                }
            }
        }
    }
}

private struct GoogleLoginWebView: UIViewRepresentable {
    let onCookiesCaptured: (String) -> Void
    let webViewCreated: (WKWebView) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCookiesCaptured: onCookiesCaptured)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = context.coordinator
        wv.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
        if let url = URL(string: "https://accounts.google.com/ServiceLogin?continue=https://music.youtube.com/") {
            wv.load(URLRequest(url: url))
        }
        DispatchQueue.main.async {
            webViewCreated(wv)
        }
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onCookiesCaptured: (String) -> Void
        private var finished = false

        init(onCookiesCaptured: @escaping (String) -> Void) {
            self.onCookiesCaptured = onCookiesCaptured
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            checkCookies(in: webView)
        }

        private func checkCookies(in webView: WKWebView) {
            guard !finished,
                  let url = webView.url?.absoluteString,
                  url.contains("music.youtube.com") else { return }

            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.finished else { return }
                let relevant = cookies.filter {
                    $0.domain.contains("youtube.com") || $0.domain.contains("google.com")
                }
                var map: [String: String] = [:]
                for c in relevant {
                    map[c.name] = c.value
                }
                if map["SAPISID"] != nil || map["__Secure-3PAPISID"] != nil {
                    self.finished = true
                    let header = map.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
                    DispatchQueue.main.async {
                        self.onCookiesCaptured(header)
                    }
                }
            }
        }
    }
}
