import SwiftUI
import WebKit
import AVFoundation
import UniformTypeIdentifiers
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
    var body: some Scene { WindowGroup { ContentView() } }
}
struct ContentView: View {
    @State private var showingPicker = false
    @State private var player: AVAudioPlayer?
    @State private var isPlaying = false
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            WebView().ignoresSafeArea()
            Button(isPlaying ? "暫停" : "播歌") {
                if let player = player {
                    if player.isPlaying {
                        player.pause()
                        isPlaying = false
                    } else {
                        PhoneControlApp.configureAudioSession()
                        player.play()
                        isPlaying = true
                    }
                } else {
                    showingPicker = true
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.6))
            .foregroundColor(.white)
            .cornerRadius(20)
            .padding(.trailing, 16)
            .padding(.bottom, 32)
            .onLongPressGesture {
                showingPicker = true
            }
        }
        .fileImporter(isPresented: $showingPicker, allowedContentTypes: [.audio]) { result in
            if case .success(let url) = result {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                do {
                    PhoneControlApp.configureAudioSession()
                    let newPlayer = try AVAudioPlayer(contentsOf: url)
                    newPlayer.numberOfLoops = -1
                    newPlayer.prepareToPlay()
                    newPlayer.play()
                    player = newPlayer
                    isPlaying = true
                } catch {
                    print("AVAudioPlayer failed: \(error)")
                }
            }
        }
    }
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
