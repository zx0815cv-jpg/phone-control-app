import SwiftUI
import WebKit
@main struct PhoneControlApp: App {
    var body: some Scene { WindowGroup { WebView().ignoresSafeArea() } }
}
struct WebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.load(URLRequest(url: URL(string: "https://ome.tv")!))
        return webView
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
