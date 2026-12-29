import SwiftUI
import WebKit
import AVFoundation
@main struct PhoneControlApp: App {
    init() {
        Self.configureAudioSession()
        Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { _ in
            PhoneControlApp.configureAudioSession()
        }
    }
    static func configureAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .videoChat, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetooth])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            print("AVAudioSession setup failed: \(error)")
        }
    }
    var body: some Scene { WindowGroup { WebView().ignoresSafeArea() } }
}
struct WebView: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        webView.load(URLRequest(url: URL(string: "https://ome.tv")!))
        return webView
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        weak var popupViewController: UIViewController?
        var popupWebView: WKWebView?
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            configuration.allowsInlineMediaPlayback = true
            configuration.mediaTypesRequiringUserActionForPlayback = []
            let popup = WKWebView(frame: .zero, configuration: configuration)
            popupWebView = popup
            popup.navigationDelegate = self
            popup.uiDelegate = self
            popup.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
            let viewController = UIViewController()
            viewController.view = popup
            viewController.modalPresentationStyle = .fullScreen
            popupViewController = viewController
            webView.window?.rootViewController?.present(viewController, animated: true)
            return popup
        }
        func webViewDidClose(_ webView: WKWebView) {
            popupViewController?.dismiss(animated: true)
            popupViewController = nil
            popupWebView = nil
        }
    }
}
