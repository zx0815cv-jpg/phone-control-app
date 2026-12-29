import SwiftUI
import WebKit
@main struct PhoneControlApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}
class WebViewStore: ObservableObject {
    weak var webView: WKWebView?
}
struct ContentView: View {
    @StateObject private var store = WebViewStore()
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            WebView(store: store).ignoresSafeArea()
            HStack(spacing: 12) {
                Button("下一位") {
                    let js = """
                    (function(){
                      var candidates = Array.from(document.querySelectorAll('button, [role="button"], a'));
                      var target = candidates.find(function(el){
                        var text = ((el.innerText || el.textContent || '') + ' ' + (el.getAttribute('aria-label') || '') + ' ' + (el.className || '')).toLowerCase();
                        return text.includes('next') || text.includes('skip') || text.includes('下一位');
                      });
                      if (target) { target.click(); return 'clicked'; }
                      var x1 = window.innerWidth * 0.8, x2 = window.innerWidth * 0.2, y = window.innerHeight * 0.5;
                      function touch(type, x) {
                        var t = new Touch({identifier: 1, target: document.body, clientX: x, clientY: y, pageX: x, pageY: y});
                        document.body.dispatchEvent(new TouchEvent(type, {bubbles: true, cancelable: true, touches: type === 'touchend' ? [] : [t], targetTouches: type === 'touchend' ? [] : [t], changedTouches: [t]}));
                      }
                      touch('touchstart', x1);
                      touch('touchmove', (x1 + x2) / 2);
                      touch('touchmove', x2);
                      touch('touchend', x2);
                      return 'swiped';
                    })();
                    """
                    store.webView?.evaluateJavaScript(js, completionHandler: nil)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.6))
                .foregroundColor(.white)
                .cornerRadius(20)
                Button("子母") {
                    let js = """
                    (function(){
                      var videos = Array.from(document.querySelectorAll('video'));
                      var video = null;
                      var largestArea = 0;
                      videos.forEach(function(candidate){
                        var rect = candidate.getBoundingClientRect();
                        var area = rect.width * rect.height;
                        if (area > largestArea) {
                          largestArea = area;
                          video = candidate;
                        }
                      });
                      if (!video) { return 'no-video'; }
                      if (typeof video.webkitSetPresentationMode === 'function') {
                        video.webkitSetPresentationMode('picture-in-picture');
                        return 'webkit-pip';
                      }
                      if (typeof video.requestPictureInPicture === 'function') {
                        var result = video.requestPictureInPicture();
                        if (result && typeof result.catch === 'function') {
                          result.catch(function(){});
                        }
                        return 'request-pip';
                      }
                      return 'unsupported';
                    })();
                    """
                    store.webView?.evaluateJavaScript(js, completionHandler: nil)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.6))
                .foregroundColor(.white)
                .cornerRadius(20)
            }
            .padding(.trailing, 16)
            .padding(.bottom, 32)
            .zIndex(2147483647)
        }
    }
}
struct WebView: UIViewRepresentable {
    let store: WebViewStore
    static let audioSessionScript = "try { if (navigator.audioSession) { navigator.audioSession.type = 'play-and-record'; } } catch (e) {}"
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let script = WKUserScript(source: Self.audioSessionScript, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        config.userContentController.addUserScript(script)
        let webView = WKWebView(frame: .zero, configuration: config)
        store.webView = webView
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
            configuration.allowsPictureInPictureMediaPlayback = true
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
