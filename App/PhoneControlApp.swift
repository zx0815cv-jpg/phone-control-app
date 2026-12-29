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
                      function isVisible(el) {
                        if (!el) { return false; }
                        var rect = el.getBoundingClientRect();
                        var style = window.getComputedStyle(el);
                        return rect.width > 0 && rect.height > 0 && style.display !== 'none' && style.visibility !== 'hidden';
                      }
                      function tap(el) {
                        try { el.scrollIntoView({block: 'center', inline: 'center'}); } catch (e) {}
                        ['pointerdown', 'mousedown', 'pointerup', 'mouseup', 'click'].forEach(function(type) {
                          var event;
                          try {
                            event = new PointerEvent(type, {bubbles: true, cancelable: true, view: window, pointerId: 1, pointerType: 'touch', isPrimary: true});
                          } catch (e) {
                            event = new MouseEvent(type, {bubbles: true, cancelable: true, view: window});
                          }
                          el.dispatchEvent(event);
                        });
                      }
                      var selectors = [
                        'button[aria-label*="next" i]',
                        'button[aria-label*="skip" i]',
                        'button[aria-label*="下一位"]',
                        'button[aria-label*="下一個"]',
                        '[role="button"][aria-label*="next" i]',
                        '[role="button"][aria-label*="skip" i]',
                        '[role="button"][aria-label*="下一位"]',
                        'a[aria-label*="next" i]',
                        'a[aria-label*="skip" i]',
                        '[data-testid*="next" i]',
                        '[data-testid*="skip" i]',
                        'button[class*="next" i]',
                        'button[class*="skip" i]',
                        '[role="button"][class*="next" i]',
                        '[role="button"][class*="skip" i]',
                        '[class*="next-button" i]',
                        '[class*="skip-button" i]',
                        '[class*="btn-next" i]',
                        '[class*="btn-skip" i]',
                        '[id*="next" i]',
                        '[id*="skip" i]'
                      ];
                      for (var i = 0; i < selectors.length; i++) {
                        var matches = document.querySelectorAll(selectors[i]);
                        for (var j = 0; j < matches.length; j++) {
                          if (isVisible(matches[j])) { tap(matches[j]); return 'clicked-selector:' + selectors[i]; }
                        }
                      }
                      var candidates = Array.from(document.querySelectorAll('button, [role="button"], a, input[type="button"], input[type="submit"]'));
                      var target = candidates.find(function(el){
                        if (!isVisible(el)) { return false; }
                        var text = ((el.innerText || el.textContent || '') + ' ' + (el.value || '') + ' ' + (el.getAttribute('aria-label') || '') + ' ' + (el.getAttribute('title') || '') + ' ' + (el.className || '') + ' ' + (el.id || '')).toLowerCase();
                        return text.includes('next') || text.includes('skip') || text.includes('下一位') || text.includes('下一個');
                      });
                      if (target) { tap(target); return 'clicked-text'; }
                      var startX = window.innerWidth * 0.85;
                      var endX = window.innerWidth * 0.15;
                      var y = window.innerHeight * 0.5;
                      var swipeTarget = document.elementFromPoint(window.innerWidth * 0.5, y) || document.body;
                      function touch(type, x) {
                        var event;
                        try {
                          var t = new Touch({identifier: 1, target: swipeTarget, clientX: x, clientY: y, pageX: x, pageY: y, screenX: x, screenY: y});
                          event = new TouchEvent(type, {bubbles: true, cancelable: true, view: window, touches: type === 'touchend' ? [] : [t], targetTouches: type === 'touchend' ? [] : [t], changedTouches: [t]});
                        } catch (e) {
                          event = new Event(type, {bubbles: true, cancelable: true});
                          var point = {identifier: 1, target: swipeTarget, clientX: x, clientY: y, pageX: x, pageY: y, screenX: x, screenY: y};
                          Object.defineProperty(event, 'touches', {value: type === 'touchend' ? [] : [point]});
                          Object.defineProperty(event, 'targetTouches', {value: type === 'touchend' ? [] : [point]});
                          Object.defineProperty(event, 'changedTouches', {value: [point]});
                        }
                        swipeTarget.dispatchEvent(event);
                      }
                      touch('touchstart', startX);
                      for (var step = 1; step <= 5; step++) {
                        touch('touchmove', startX + (endX - startX) * step / 5);
                      }
                      touch('touchend', endX);
                      function key(keyName, code, keyCode) {
                        ['keydown', 'keyup'].forEach(function(type) {
                          var event = new KeyboardEvent(type, {key: keyName, code: code, bubbles: true, cancelable: true, view: window});
                          Object.defineProperty(event, 'keyCode', {value: keyCode});
                          Object.defineProperty(event, 'which', {value: keyCode});
                          (document.body || document).dispatchEvent(event);
                        });
                      }
                      key('ArrowRight', 'ArrowRight', 39);
                      key(' ', 'Space', 32);
                      return 'swiped-and-keyboard';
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
                        try {
                          video.webkitSetPresentationMode('fullscreen');
                        } catch (e) {}
                        setTimeout(function(){
                          try {
                            video.webkitSetPresentationMode('picture-in-picture');
                          } catch (e) {
                            // Keep fullscreen so swiping home can trigger automatic PiP.
                          }
                        }, 800);
                        return 'webkit-fullscreen-then-pip';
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
    static let audioSessionScript = """
    (function(){
      try {
        if (navigator.audioSession) { navigator.audioSession.type = 'play-and-record'; }
      } catch (e) {}
      if (!navigator.mediaDevices || typeof navigator.mediaDevices.getUserMedia !== 'function') { return; }
      if (window.__phoneControlGetUserMediaHookInstalled) { return; }
      window.__phoneControlGetUserMediaHookInstalled = true;
      var originalGetUserMedia = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
      navigator.mediaDevices.getUserMedia = function(constraints) {
        return originalGetUserMedia(constraints).then(function(stream) {
          try {
            stream.getTracks().forEach(function(track) {
              track.addEventListener('ended', function() {
                try {
                  if (navigator.audioSession) { navigator.audioSession.type = 'play-and-record'; }
                } catch (e) {}
              });
            });
          } catch (e) {}
          setTimeout(function() {
            try {
              if (navigator.audioSession) { navigator.audioSession.type = 'ambient'; }
            } catch (e) {}
          }, 500);
          return stream;
        });
      };
    })();
    """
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
