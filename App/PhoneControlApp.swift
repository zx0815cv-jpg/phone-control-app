import SwiftUI
import WebKit
import UIKit
import AVFoundation
import UniformTypeIdentifiers

@main
struct PhoneControlApp: App { init() { AudioMixInterceptor.install(); NativePermissionRequester.requestAtLaunch() ; PseudoNative.install() }   ; var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @StateObject private var store = WebViewStore()

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            WebView(store: store)
                .ignoresSafeArea()
            PseudoNativePanel()
            HStack(spacing: 10) {
                Button("下一位") { store.next() }
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.black.opacity(0.72))
            .clipShape(Capsule())
            .padding(.trailing, 12)
            .padding(.bottom, 18)
        }
    }
}

final class WebViewStore: ObservableObject {
    weak var webView: WKWebView?

    func next() {
        let js = """
        (function () {
          var els = Array.prototype.slice.call(document.querySelectorAll('button,a,[role="button"],input[type="button"]'));
          var re = /(next|skip|下一|下一個|下一个)/i;
          for (var i = 0; i < els.length; i++) {
            var el = els[i];
            if (el.closest && el.closest('#ome-af-panel,#ome-af-fab,#ome-af-hud')) continue;
            var label = [el.innerText, el.value,
              el.getAttribute && el.getAttribute('aria-label'),
              el.getAttribute && el.getAttribute('title'),
              el.className, el.id].join(' ');
            var r = el.getBoundingClientRect ? el.getBoundingClientRect() : {width: 1, height: 1};
            if (re.test(label) && r.width > 0 && r.height > 0 && !el.disabled) {
              el.click();
              return 'clicked';
            }
          }
          var x1 = window.innerWidth * 0.8, x2 = window.innerWidth * 0.2, y = window.innerHeight * 0.5;
          var target = document.elementFromPoint(window.innerWidth * 0.5, y) || document.body;
          function touch(type, x) {
            var t = new Touch({identifier: 1, target: target, clientX: x, clientY: y, pageX: x, pageY: y});
            target.dispatchEvent(new TouchEvent(type, {bubbles: true, cancelable: true, touches: type === 'touchend' ? [] : [t], targetTouches: type === 'touchend' ? [] : [t], changedTouches: [t]}));
          }
          touch('touchstart', x1);
          [0.65, 0.45, 0.3, 0.2].forEach(function (ratio, i) {
            setTimeout(function () { touch('touchmove', window.innerWidth * ratio); }, 8 * (i + 1));
          });
          setTimeout(function () { touch('touchend', x2); }, 40);
          return 'swiped';
        })();
        """
        webView?.evaluateJavaScript("window.__omeAfNext ? window.__omeAfNext() : " + js, completionHandler: nil)
    }

}

struct WebView: UIViewRepresentable {
    @ObservedObject var store: WebViewStore

    func makeCoordinator() -> Coordinator {
        Coordinator(store: store)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let audioSessionScript = WKUserScript(
            source: "try { if (navigator.audioSession) navigator.audioSession.type = 'play-and-record'; } catch (e) {}",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(audioSessionScript)

        // Native stats persistence: UserDefaults survives an overwrite
        // install/update with the same bundle id, unlike WKWebView
        // localStorage. Injected before the all-features script so JS can
        // merge (max) synchronously at startup; JS writes back via the
        // omeStats message handler on every change.
        let defaults = UserDefaults.standard
        let nativeSessions = defaults.integer(forKey: Coordinator.statsSessionsKey)
        let nativeTotalSeconds = defaults.double(forKey: Coordinator.statsTotalSecondsKey)
        let nativeStatsScript = WKUserScript(
            source: "window.__omeNativeStats = {sessions: \(nativeSessions), totalSeconds: \(nativeTotalSeconds)};",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(nativeStatsScript)

        // Injected at document start in all frames so the RTCPeerConnection and
        // getUserMedia hooks are installed before ome.tv creates its call.
        // The JS itself only builds the panel on the top frame of ome.tv and
        // its subdomains, so login popups on other domains are not covered.
        let allFeaturesScript = WKUserScript(
            source: Self.allFeaturesJS,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(allFeaturesScript)
        config.userContentController.add(context.coordinator, name: "omeSpeak")
        config.userContentController.add(context.coordinator, name: "omeStats")
        config.userContentController.add(context.coordinator, name: "omeStatsFile")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        store.webView = webView
        if let url = URL(string: "https://ome.tv") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        store.webView = uiView
    }

    // 版本標示（與注入腳本同步）：中文統計・優質平衡・快速切人・換人秒數可調).
    private static let allFeaturesJS = #"""
(function () {
  'use strict';
  if (window.__omeAllFeaturesInstalled) return;
  window.__omeAllFeaturesInstalled = true;

  var VERSION = '中文統計・優質平衡・快速切人・換人秒數可調';
  var host = (location.hostname || '').toLowerCase();
  var isOme = host === 'ome.tv' || host.slice(-7) === '.ome.tv';
  var isTop = true;
  try { isTop = window.top === window; } catch (e) { isTop = false; }

  var SETTINGS_KEY = 'omeAllFeatures.settings.v1';
  var STATS_KEY = 'omeAllFeatures.stats.v1';
  var defaults = {
    hud: true,
    voiceFx: false,
    soundcard: false,
    autoTalk: false,
    talkText: '你好',
    talkInterval: 8,
    voicePreset: 'Natural',
    voiceGain: 1,
    gate: 0.015,
    dark: false,
    hideSelf: false,
    unmirror: false,
    uncrop: false,
    autoSkipTimeout: false,
    autoNext8: false, autoNextSec: 8,
    muteRemote: false,
    muteMic: false,
    gestureNext: false,
    panelOpen: false,
    targetLang: 'ja'
  };
  var settings = Object.assign({}, defaults);
  try {
    var saved = JSON.parse(localStorage.getItem(SETTINGS_KEY) || '{}');
    if (saved && typeof saved === 'object') {
      // Only known keys survive: dead settings from older versions are dropped.
      Object.keys(defaults).concat(['naturalVoiceV1', 'prevVoiceFx', 'prevVoiceGain'])
        .forEach(function (k) { if (k in saved) settings[k] = saved[k]; });
    }
  } catch (e) {}
  settings.panelOpen = false;
  if (!settings.naturalVoiceV1) {
    settings.voicePreset = 'Natural';
    settings.naturalVoiceV1 = true;
  }

  var stats = { sessions: 0, totalSeconds: 0 };
  try {
    var savedStats = JSON.parse(localStorage.getItem(STATS_KEY) || '{}');
    if (savedStats && typeof savedStats === 'object') {
      stats.sessions = Number(savedStats.sessions) || 0;
      stats.totalSeconds = Number(savedStats.totalSeconds) || 0;
    }
  } catch (e) {}
  // Native persistence (Swift UserDefaults) is the source of truth across
  // app updates: WKWebView localStorage can be wiped by an update/reinstall,
  // UserDefaults in the app container survives an overwrite install with the
  // same bundle id. Swift injects window.__omeNativeStats before this script;
  // migrate by taking the max of native and legacy localStorage per field.
  try {
    var nativeStats = window.__omeNativeStats;
    if (nativeStats && typeof nativeStats === 'object') {
      stats.sessions = Math.max(stats.sessions, Number(nativeStats.sessions) || 0);
      stats.totalSeconds = Math.max(stats.totalSeconds, Number(nativeStats.totalSeconds) || 0);
    }
  } catch (e) {}
  var lastStatsCheckpointAt = 0;
  function postNativeStats(sessions, totalSeconds, clear) {
    if (!isTop) return;
    try {
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.omeStats) {
        window.webkit.messageHandlers.omeStats.postMessage({
          sessions: sessions, totalSeconds: totalSeconds, clear: !!clear
        });
      }
    } catch (e) {}
  }

  function saveSettings() {
    try { localStorage.setItem(SETTINGS_KEY, JSON.stringify(settings)); } catch (e) {}
  }
  function saveStats(clear) {
    try { localStorage.setItem(STATS_KEY, JSON.stringify(stats)); } catch (e) {}
    postNativeStats(stats.sessions, stats.totalSeconds, clear);
  }
  // Write the migrated max back immediately so legacy localStorage values
  // land in native storage even if no new session happens this launch.
  saveStats(false);

  // Local record file: export/import stats as a JSON file the user keeps
  // on-device (Files app / share sheet). No cloud. Import merges by max
  // per field so an older file can never shrink the lifetime counters.
  var statsFileStatusText = '';
  function setStatsFileStatus(text) {
    statsFileStatusText = text;
    try { if (els && els.statsFileStatus) els.statsFileStatus.textContent = text; } catch (e) {}
  }
  window.__omeStatsFileStatus = function (text) { setStatsFileStatus(String(text || '')); };
  function currentSessionSeconds() {
    return sessionStartedAt ? Math.max(0, (now() - sessionStartedAt) / 1000) : 0;
  }
  function exportStatsFile() {
    var payload = {
      app: 'OmeTV',
      type: 'ome-stats',
      sessions: stats.sessions,
      totalSeconds: Math.round((stats.totalSeconds + currentSessionSeconds()) * 1000) / 1000,
      exportedAt: new Date().toISOString(),
      version: VERSION
    };
    var content = JSON.stringify(payload, null, 2);
    var stamp = payload.exportedAt.replace(/[:.]/g, '-');
    var filename = 'ome-stats-' + stamp + '.json';
    try {
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.omeStatsFile) {
        window.webkit.messageHandlers.omeStatsFile.postMessage({
          action: 'export', filename: filename, content: content
        });
        setStatsFileStatus('匯出紀錄檔：開啟分享／存到檔案…（次數 ' + payload.sessions + '）');
        return;
      }
    } catch (e) {}
    // Fallback outside the app wrapper: plain browser download.
    try {
      var blob = new Blob([content], { type: 'application/json' });
      var a = document.createElement('a');
      a.href = URL.createObjectURL(blob);
      a.download = filename;
      document.body.appendChild(a);
      a.click();
      setTimeout(function () { URL.revokeObjectURL(a.href); a.remove(); }, 1000);
      setStatsFileStatus('匯出紀錄檔：已下載 ' + filename + '（次數 ' + payload.sessions + '）');
    } catch (e) {
      setStatsFileStatus('匯出紀錄檔失敗：' + (e && e.message ? e.message : String(e)));
    }
  }
  window.__omeImportStatsFile = function (text, errorText) {
    if (errorText) { setStatsFileStatus('匯入紀錄檔失敗：' + errorText); return; }
    var data;
    try { data = JSON.parse(String(text || '')); }
    catch (e) { setStatsFileStatus('匯入紀錄檔失敗：不是有效的 JSON 紀錄檔'); return; }
    if (!data || typeof data !== 'object') {
      setStatsFileStatus('匯入紀錄檔失敗：檔案內容不正確'); return;
    }
    var inSessions = Number(data.sessions);
    var inTotal = Number(data.totalSeconds);
    if (!isFinite(inSessions) || !isFinite(inTotal) || inSessions < 0 || inTotal < 0) {
      setStatsFileStatus('匯入紀錄檔失敗：找不到 sessions／totalSeconds'); return;
    }
    var beforeSessions = stats.sessions;
    var current = currentSessionSeconds();
    var beforeTotal = stats.totalSeconds + current;
    stats.sessions = Math.max(stats.sessions, Math.floor(inSessions));
    // Keep the in-progress session timing intact: store the merged total
    // minus the current session's elapsed part as the base.
    stats.totalSeconds = Math.max(0, Math.max(beforeTotal, inTotal) - current);
    saveStats(false);
    renderStats();
    setStatsFileStatus('匯入紀錄檔完成：次數 ' + beforeSessions + ' → ' + stats.sessions +
      '，累計 ' + fmtTime(beforeTotal) + ' → ' + fmtTime(stats.totalSeconds + current) +
      '（取最大值合併，已寫回本機）');
  };
  function importStatsFile() {
    try {
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.omeStatsFile) {
        window.webkit.messageHandlers.omeStatsFile.postMessage({ action: 'import' });
        setStatsFileStatus('匯入紀錄檔：選擇紀錄檔…');
        return;
      }
    } catch (e) {}
    // Fallback outside the app wrapper: browser file picker.
    try {
      var input = document.createElement('input');
      input.type = 'file';
      input.accept = '.json,application/json,text/plain';
      input.style.display = 'none';
      input.addEventListener('change', function () {
        var file = input.files && input.files[0];
        if (!file) { setStatsFileStatus('匯入紀錄檔：已取消'); return; }
        var reader = new FileReader();
        reader.onload = function () { window.__omeImportStatsFile(String(reader.result || ''), null); };
        reader.onerror = function () { window.__omeImportStatsFile(null, '讀檔失敗'); };
        reader.readAsText(file);
      });
      document.body.appendChild(input);
      input.click();
    } catch (e) {
      setStatsFileStatus('匯入紀錄檔失敗：' + (e && e.message ? e.message : String(e)));
    }
  }

  function now() { return Date.now(); }
  function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, v)); }
  function fmtTime(sec) {
    sec = Math.max(0, Math.floor(sec || 0));
    var m = Math.floor(sec / 60), s = sec % 60;
    return (m < 10 ? '0' : '') + m + ':' + (s < 10 ? '0' : '') + s;
  }

  var pcs = [];
  var localStream = null;
  var remoteStream = null;
  var remoteReadyAt = 0;
  var sessionStartedAt = 0;
  var countedTrackIds = {};
  var lastSkipAt = 0;
  var noRemoteSince = now();
  var audioCtx = null;
  var localAnalyser = null;
  var remoteAnalyser = null;
  var remotePeakPct = 0, remotePeakAt = 0;
  var remoteAnalyserStream = null;
  var remoteAnalyserSource = null;
  var localAnalyserStream = null;
  var localAnalyserSource = null;
  var analyserSources = [];
  var lastStats = null;
  var lastStatsAt = 0;
  var net = { rtt: null, jitter: null, lost: null, upKbps: null, downKbps: null };

  function installIceCandidateBatch(pc) { try { if (!pc || pc.__omeIceBatch) return; pc.__omeIceBatch = true; var handler = null, queue = [], timer = 0; function flush() { if (timer) { clearTimeout(timer); timer = 0; } var batch = queue; queue = []; if (!handler) return; batch.forEach(function (ev) { try { handler.call(pc, ev); } catch (e) {} }); } pc.addEventListener('icecandidate', function (ev) { if (!handler) return; queue.push(ev); if (!ev.candidate) { flush(); return; } if (!timer) timer = setTimeout(flush, 25); }); Object.defineProperty(pc, 'onicecandidate', { configurable: true, enumerable: true, get: function () { return handler; }, set: function (fn) { handler = (typeof fn === 'function') ? fn : null; if (!handler) { queue = []; if (timer) { clearTimeout(timer); timer = 0; } } } }); } catch (e) {} } function applyMaxQuality(pc) { try { var caps = (window.RTCRtpReceiver && RTCRtpReceiver.getCapabilities) ? RTCRtpReceiver.getCapabilities('video') : null; if (caps && caps.codecs && pc.getTransceivers) { var rank = function (c) { var m = (c.mimeType || '').toLowerCase(); return m === 'video/h264' ? 0 : (m === 'video/vp9' ? 1 : 2); }; var codecs = caps.codecs.slice().sort(function (a, b) { return rank(a) - rank(b); }); pc.getTransceivers().forEach(function (tr) { try { var kind = (tr.sender && tr.sender.track && tr.sender.track.kind) || (tr.receiver && tr.receiver.track && tr.receiver.track.kind); if (kind === 'video' && tr.setCodecPreferences) tr.setCodecPreferences(codecs); } catch (e) {} }); } if (pc.getSenders) pc.getSenders().forEach(function (s) { try { if (!s.track || s.track.kind !== 'video' || !s.getParameters || !s.setParameters) return; var p = s.getParameters(); if (!p.encodings || !p.encodings.length) p.encodings = [{}]; p.encodings.forEach(function (enc) { enc.maxBitrate = 2500000; enc.maxFramerate = 30; enc.scaleResolutionDownBy = 1; enc.priority = 'high'; enc.networkPriority = 'high'; }); p.degradationPreference = 'balanced'; var r = s.setParameters(p); if (r && r.catch) r.catch(function () {}); } catch (e) {} }); } catch (e) {} } function hookMaxQuality(pc) { try { if (!pc || pc.__omeMaxQuality) return; pc.__omeMaxQuality = true; ['addTrack', 'addTransceiver'].forEach(function (name) { try { var orig = pc[name]; if (typeof orig !== 'function') return; pc[name] = function () { var out = orig.apply(pc, arguments); applyMaxQuality(pc); return out; }; } catch (e) {} }); ['createOffer', 'createAnswer'].forEach(function (name) { try { var orig = pc[name]; if (typeof orig !== 'function') return; pc[name] = function () { applyMaxQuality(pc); return orig.apply(pc, arguments); }; } catch (e) {} }); try { var origSrd = pc.setRemoteDescription; if (typeof origSrd === 'function') pc.setRemoteDescription = function () { var out = origSrd.apply(pc, arguments); if (out && out.then) out.then(function () { applyMaxQuality(pc); }).catch(function () {}); return out; }; } catch (e) {} [0, 500, 1500, 3000].forEach(function (ms) { setTimeout(function () { applyMaxQuality(pc); }, ms); }); } catch (e) {} } function rememberPc(pc) {
    if (!pc || pcs.indexOf(pc) !== -1) return; installIceCandidateBatch(pc); hookMaxQuality(pc);
    pcs.push(pc);
    // AI-call style: every new peer connection gets the persistent
    // virtual outgoing track (mic + TTS mix) swapped onto its audio
    // sender, so switching partners does not drop auto-talk.
    if (settings.voiceFx || talkVirtualWanted) {
      [0, 500, 1500].forEach(function (ms) {
        setTimeout(function () { attachVirtualToSenders(); }, ms);
      });
    }
    try {
      pc.addEventListener('track', function (ev) {
        try {
          var stream = (ev.streams && ev.streams[0]) || null;
          if (stream) setRemoteStream(stream);
          if (ev.track && ev.track.kind === 'video') {
            remoteReadyAt = now();
            noRemoteSince = 0;
            beginSession(ev.track.id);
            ev.track.addEventListener('ended', function () {
              remoteReadyAt = 0;
              noRemoteSince = now();
              endSession();
            });
          }
        } catch (e) {}
      });
      pc.addEventListener('connectionstatechange', function () {
        if ((settings.voiceFx || talkVirtualWanted) && (pc.connectionState === 'connecting' || pc.connectionState === 'connected')) {
          attachVirtualToSenders();
        }
        if (pc.connectionState === 'connected') { applyMaxQuality(pc); } if (pc.connectionState === 'closed' || pc.connectionState === 'failed' || pc.connectionState === 'disconnected') {
          if (!remoteReadyAt) noRemoteSince = noRemoteSince || now();
          endSession();
        }
      });
    } catch (e) {}
  }

  function beginSession(trackId) {
    if (!sessionStartedAt) sessionStartedAt = now();
    if (trackId && !countedTrackIds[trackId]) {
      countedTrackIds[trackId] = true;
      stats.sessions += 1;
      saveStats();
      renderStats();
    }
  }
  function endSession() {
    if (sessionStartedAt) {
      stats.totalSeconds += Math.max(0, (now() - sessionStartedAt) / 1000);
      sessionStartedAt = 0;
      saveStats();
      renderStats();
    }
  }
  window.addEventListener('beforeunload', endSession);

  // ---- Transparent hooks (installed at document start) ----
  try {
    var OriginalPC = window.RTCPeerConnection; var sparePc = null, spareCfgKey = null; function scheduleSparePc(cfg, cfgKey) { setTimeout(function () { try { if (!sparePc || sparePc.connectionState === 'closed') { sparePc = new OriginalPC(cfgKey ? JSON.parse(cfgKey) : cfg); spareCfgKey = cfgKey; } } catch (e) { sparePc = null; } }, 0); } try { window.addEventListener('pagehide', function () { try { if (sparePc) sparePc.close(); } catch (e) {} sparePc = null; }); } catch (e) {}
    if (OriginalPC && !OriginalPC.__omeAllFeaturesWrapped) {
      var WrappedPC = function () {
        var cfg = arguments[0]; var cfgKey = ''; try { cfgKey = JSON.stringify(cfg || {}); } catch (e) {} var pc; if (sparePc && spareCfgKey === cfgKey && sparePc.connectionState !== 'closed') { pc = sparePc; sparePc = null; } else { pc = Reflect.construct(OriginalPC, arguments, WrappedPC); } scheduleSparePc(cfg, cfgKey);
        rememberPc(pc);
        return pc;
      };
      WrappedPC.prototype = OriginalPC.prototype;
      Object.setPrototypeOf(WrappedPC, OriginalPC);
      WrappedPC.__omeAllFeaturesWrapped = true;
      window.RTCPeerConnection = WrappedPC;
      if (window.webkitRTCPeerConnection) window.webkitRTCPeerConnection = WrappedPC;
    }
  } catch (e) {}

  try {
    if (navigator.mediaDevices && navigator.mediaDevices.getUserMedia &&
        !navigator.mediaDevices.getUserMedia.__omeAllFeaturesWrapped) {
      var originalGUM = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
      var wrappedGUM = function (constraints) { try { window.__omePostAudioNative && window.__omePostAudioNative('取麥前'); } catch (e) {}
        try {
          if (constraints && constraints.video) { var origVideo = (typeof constraints.video === 'object') ? constraints.video : {}; constraints = Object.assign({}, constraints, { video: Object.assign({}, origVideo, { width: { ideal: 1280 }, height: { ideal: 720 }, frameRate: { ideal: 30 } }) }); } if (constraints && constraints.audio) {
            var audio = (typeof constraints.audio === 'object') ? constraints.audio : {};
            audio.noiseSuppression = false; audio.autoGainControl = false; audio.echoCancellation = true;
            constraints = Object.assign({}, constraints, { audio: audio });
          }
        } catch (e) {}
        return originalGUM(constraints).then(function (stream) { try { window.__omePostAudioNative && window.__omePostAudioNative('取麥後'); [300, 1000, 2500].forEach(function (ms) { setTimeout(function () { try { window.__omePostAudioNative && window.__omePostAudioNative('取麥後重套'); } catch (e) {} }, ms); }); } catch (e) {}
          try {
            if (stream && stream.getAudioTracks && stream.getAudioTracks().length) {
              localStream = stream;
              try { var st = stream.getAudioTracks()[0].getSettings(); window.__omeMicSettings = st; console.log('[ome-mic]', JSON.stringify({echoCancellation:st.echoCancellation,noiseSuppression:st.noiseSuppression,autoGainControl:st.autoGainControl})); } catch(e) {}
              refreshAnalysers();
              if (settings.voiceFx || talkVirtualWanted) applyVoiceFx().catch(function () {});
            } else if (stream && !localStream) {
              localStream = stream;
            }
          } catch (e) {}
          return stream;
        });
      };
      wrappedGUM.__omeAllFeaturesWrapped = true;
      navigator.mediaDevices.getUserMedia = wrappedGUM;
    }
  } catch (e) {}

  function setRemoteStream(stream) {
    remoteStream = stream;
    refreshAnalysers();
    applyAudioMute();
  }

  function ensureAudioCtx() {
    if (!audioCtx) {
      var AC = window.AudioContext || window.webkitAudioContext;
      if (!AC) throw new Error('AudioContext unavailable');
      audioCtx = new AC();
    }
    if (audioCtx.state === 'suspended') audioCtx.resume().catch(function () {});
    return audioCtx;
  }

  function makeAnalyser(stream) {
    if (!stream || !stream.getAudioTracks || !stream.getAudioTracks().length) return null;
    var ctx = ensureAudioCtx();
    var src = ctx.createMediaStreamSource(stream);
    var an = ctx.createAnalyser();
    an.fftSize = 512;
    an.smoothingTimeConstant = 0.55;
    src.connect(an);
    analyserSources.push(src);
    an.__source = src;
    return an;
  }

  function findRemoteStream() {
    try {
      var found = null;
      pcs.forEach(function (pc) {
        if (found) return;
        pc.getReceivers().forEach(function (r) {
          if (!found && r.track && r.track.kind === 'audio' && r.track.readyState === 'live') {
            found = new MediaStream([r.track]);
          }
        });
      });
      if (found) return found;
      var videos = document.querySelectorAll('video');
      var best = null, bestArea = -1;
      videos.forEach(function (v) {
        if (v.srcObject && v.srcObject !== localStream && v.srcObject.getAudioTracks && v.srcObject.getAudioTracks().length) {
          var r = v.getBoundingClientRect();
          var area = Math.max(0, r.width) * Math.max(0, r.height);
          if (area > bestArea) { bestArea = area; best = v.srcObject; }
        }
      });
      return best;
    } catch (e) { return null; }
  }

  function refreshAnalysers() {
    if (!settings.hud && !settings.voiceFx) return;
    try {
      var discovered = findRemoteStream();
      if (discovered && (!remoteStream || remoteStream.getAudioTracks().length === 0 ||
          (discovered.getAudioTracks()[0] && remoteStream.getAudioTracks()[0] &&
           discovered.getAudioTracks()[0].id !== remoteStream.getAudioTracks()[0].id))) {
        remoteStream = discovered;
      }
      if (localStream && localAnalyserStream !== localStream) {
        try { localAnalyserSource && localAnalyserSource.disconnect(); } catch (e) {}
        localAnalyser = makeAnalyser(localStream);
        localAnalyserSource = localAnalyser ? localAnalyser.__source : null;
        localAnalyserStream = localStream;
      }
      remoteAnalyser = null;
    } catch (e) {}
  }

  function levelOf(analyser) {
    if (!analyser) return { pct: 0, db: null };
    try {
      var data = new Uint8Array(analyser.fftSize);
      analyser.getByteTimeDomainData(data);
      var sum = 0;
      for (var i = 0; i < data.length; i++) {
        var v = (data[i] - 128) / 128;
        sum += v * v;
      }
      var rms = Math.sqrt(sum / data.length);
      var db = rms > 0.0001 ? 20 * Math.log10(rms) : null;
      return { pct: clamp(Math.round(rms * 320), 0, 100), db: db, rms: rms };
    } catch (e) {
      return { pct: 0, db: null, rms: 0 };
    }
  }

  // ---- Voice FX / persistent virtual outgoing track (AI-call style) ----
  // One long-lived MediaStreamDestination carries the mix of my mic
  // (through the gain slider) and auto-talk TTS. It is built once and
  // never torn down between utterances; each new RTCPeerConnection gets
  // this same track swapped onto its audio sender via replaceTrack().
  var fx = null;
  var fxError = '';
  var talkStatus = '';
  var talkVirtualWanted = false; // auto-talk virtual track, separate from my soundcard switch

  function setTalkStatus(msg) {
    talkStatus = msg;
    renderFxStatus();
  }
  function mySoundcardGain() {
    return settings.voiceFx ? clamp(Number(settings.voiceGain) || 1, 1, 1000) : 1;
  }
  // Raw direct output (mic only): mic -> gain slider (up to 1000x)
  // -> mix bus -> out. No EQ, no compressor, no limiter, no saturation.
  // Soundcard OFF = original voice straight into the mix bus.
  function syncFxRouting() {
    if (!fx || !fx.gain || !fx.dest) return;
    // Mic routing: direct gain path vs original-voice bypass.
    if (fx.micInput && fx.micGain && fx.pre) {
      var wantChain = !!settings.voiceFx;
      if (fx.chainOn !== wantChain) {
        try { fx.micInput.disconnect(); } catch (e) {}
        if (wantChain) fx.micInput.connect(fx.micGain);
        else fx.micInput.connect(fx.pre);
        fx.chainOn = wantChain;
      }
    }
    // Output meter tap follows the actual output node.
    if (fx.outAnalyser) {
      try { fx.gain.connect(fx.outAnalyser); } catch (e) {}
    }
  }

  function ensureVirtualTrack() {
    var ctx = ensureAudioCtx();
    if (fx && fx.dest && fx.processedTrack && fx.processedTrack.readyState === 'live') {
      if (fx.micGain) fx.micGain.gain.value = mySoundcardGain();
      syncFxRouting();
      attachMicToVirtual();
      return fx;
    }
    var dest = ctx.createMediaStreamDestination();
    var pre = ctx.createGain();          // mix bus: mic + TTS
    pre.gain.value = 1;
    var micInput = ctx.createGain();     // mic entry; direct gain or bypass
    micInput.gain.value = 1;
    var micGain = ctx.createGain();      // direct output gain: slider, up to 1000x
    micGain.gain.value = mySoundcardGain();
    var gain = ctx.createGain();         // master mix gain, always unity
    gain.gain.value = 1;
    micGain.connect(pre);
    var outAnalyser = ctx.createAnalyser(); // send-level meter tap only
    outAnalyser.fftSize = 2048;
    pre.connect(gain);
    gain.connect(dest); // raw direct out, nothing after the mix bus
    var processedTrack = dest.stream.getAudioTracks()[0];
    if (!processedTrack) throw new Error('virtual track unavailable');
    fx = {
      dest: dest, comp: pre, pre: pre, gain: gain, micGain: micGain,
      micInput: micInput, chainOn: null, outAnalyser: outAnalyser,
      processedTrack: processedTrack,
      source: null, gate: null, gateAnalyser: null,
      originalTrack: null, micTrackId: null
    };
    syncFxRouting();
    attachMicToVirtual();
    return fx;
  }

  function attachMicToVirtual() {
    if (!fx) return false;
    if (!localStream || !localStream.getAudioTracks().length) return false;
    var track = localStream.getAudioTracks()[0];
    if (fx.micTrackId === track.id && fx.source) return true;
    try { fx.source && fx.source.disconnect(); } catch (e) {}
    try { fx.gate && fx.gate.disconnect(); } catch (e) {}
    var ctx = ensureAudioCtx();
    var source = ctx.createMediaStreamSource(new MediaStream([track]));
    var gate = ctx.createGain();
    gate.gain.value = 1;
    source.connect(gate); gate.connect(fx.micInput);
    fx.source = source; fx.gate = gate;
    fx.originalTrack = track; fx.micTrackId = track.id;
    return true;
  }

  function countVirtualSenders() {
    var n = 0, total = 0;
    if (!fx) return { onVirtual: 0, total: 0 };
    pcs.forEach(function (pc) {
      try {
        pc.getSenders().forEach(function (sender) {
          if (sender.track && sender.track.kind === 'audio') {
            total++;
            if (sender.track === fx.processedTrack) n++;
          }
        });
      } catch (e) {}
    });
    return { onVirtual: n, total: total };
  }

  function attachVirtualToSenders() {
    if (!settings.voiceFx && !talkVirtualWanted) return Promise.resolve(false);
    try { ensureVirtualTrack(); } catch (e) {
      setTalkStatus('虛擬音軌建立失敗：' + (e && e.message ? e.message : String(e)));
      return Promise.resolve(false);
    }
    var jobs = [];
    pcs.forEach(function (pc) {
      try {
        pc.getSenders().forEach(function (sender) {
          if (sender.track && sender.track.kind === 'audio' && sender.track !== fx.processedTrack) {
            jobs.push(sender.replaceTrack(fx.processedTrack));
          }
        });
      } catch (e) {}
    });
    return Promise.all(jobs).then(function () {
      var c = countVirtualSenders();
      if (c.total > 0) {
        setTalkStatus('虛擬音軌已接上送出端 ' + c.onVirtual + '/' + c.total +
          (fx.micTrackId ? '，麥克風已混入' : '，等麥克風接入'));
      }
      return c.onVirtual > 0;
    }).catch(function (err) {
      setTalkStatus('虛擬音軌接軌失敗：' + (err && err.message ? err.message : String(err)));
      return false;
    });
  }

  function applyVoiceFx() {
    if (fx && fx.micGain) fx.micGain.gain.value = mySoundcardGain();
    syncFxRouting();
    if (!settings.voiceFx && !talkVirtualWanted) return disableVoiceFx();
    if (!settings.voiceFx && talkVirtualWanted) {
      // My soundcard is OFF; only the auto-talk virtual track stays.
      return attachVirtualToSenders();
    }
    return attachVirtualToSenders().then(function (ok) {
      if (!ok && countVirtualSenders().total === 0) {
        setTalkStatus(fx && fx.micTrackId
          ? '虛擬音軌已建好，等通話連線接上送出端'
          : '虛擬音軌已建好，等麥克風與通話連線');
      }
      renderFxStatus();
      return ok;
    });
  }

  window.__omePlayTts = function (b64) {
    try {
      var ctx = ensureAudioCtx();
      if (ctx.state === 'suspended') ctx.resume();
      ensureVirtualTrack();
      var bin = atob(b64);
      var bytes = new Uint8Array(bin.length);
      for (var i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      ctx.decodeAudioData(bytes.buffer).then(function (audio) {
        return attachVirtualToSenders().then(function () {
          var src = ctx.createBufferSource(); src.buffer = audio;
          var g = ctx.createGain(); g.gain.value = 4;
          src.connect(g); g.connect(fx.pre);
          var c = countVirtualSenders();
          src.onended = function () {
            var c2 = countVirtualSenders();
            setTalkStatus('自動講話播完（' + Math.round(audio.duration * 10) / 10 +
              ' 秒，送出端在虛擬軌 ' + c2.onVirtual + '/' + c2.total +
              '，上行 ' + (net.upKbps == null ? '--' : Math.round(net.upKbps)) + ' kbps）');
            if (!settings.autoTalk && !settings.voiceFx) {
              talkVirtualWanted = false;
              disableVoiceFx();
            }
          };
          src.start();
          setTalkStatus('自動講話已解碼並接入常駐虛擬軌（' +
            Math.round(audio.duration * 10) / 10 + ' 秒，送出端 ' +
            c.onVirtual + '/' + c.total + '）');
        });
      }).catch(function (e) {
        setTalkStatus('自動講話解碼失敗：' + (e && e.message ? e.message : String(e)));
      });
    } catch (e) {
      setTalkStatus('自動講話失敗：' + (e && e.message ? e.message : String(e)));
    }
  };

  function speakToPartner(text) {
    text = String(text || '').trim();
    if (!text) return Promise.resolve(false);
    talkVirtualWanted = true; // separate from my soundcard switch; do not turn it on
    syncUi(); renderFxStatus();
    // Reuse the persistent virtual track; do not rebuild the graph.
    return attachVirtualToSenders().then(function () {
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.omeSpeak) {
        setTalkStatus('自動講話合成中，虛擬軌送出端 ' +
          countVirtualSenders().onVirtual + '/' + countVirtualSenders().total);
        window.webkit.messageHandlers.omeSpeak.postMessage(text.slice(0, 300));
        return true;
      }
      setTalkStatus('自動講話失敗：找不到原生語音合成通道');
      return false;
    });
  }

  function disableVoiceFx() {
    // Restore the raw mic on senders but keep the virtual graph alive
    // so re-enabling / auto-talk reuses the same track.
    var originalTrack = fx && fx.originalTrack;
    if (fx && fx.micGain) fx.micGain.gain.value = 1;
    syncFxRouting(); // soundcard off => original voice straight through
    renderFxStatus();
    if (!originalTrack) return Promise.resolve(true);
    var jobs = [];
    pcs.forEach(function (pc) {
      try {
        pc.getSenders().forEach(function (sender) {
          if (sender.track && sender.track.kind === 'audio' && fx && sender.track === fx.processedTrack) {
            jobs.push(sender.replaceTrack(originalTrack));
          }
        });
      } catch (e) {}
    });
    return Promise.all(jobs).then(function () { return true; }, function () { return false; });
  }

  // ---- WebRTC stats ----
  function updateNetStats() {
    var pc = pcs.filter(function (p) { return p.connectionState !== 'closed'; })[0] || pcs[0];
    if (!pc || !pc.getStats) return;
    pc.getStats().then(function (report) {
      var cur = { bytesSent: 0, bytesReceived: 0, packetsLost: 0, jitter: null, rtt: null };
      report.forEach(function (s) {
        if (s.type === 'outbound-rtp' && !s.isRemote) cur.bytesSent += s.bytesSent || 0;
        if (s.type === 'inbound-rtp' && !s.isRemote) {
          cur.bytesReceived += s.bytesReceived || 0;
          cur.packetsLost += s.packetsLost || 0;
          if (typeof s.jitter === 'number') cur.jitter = s.jitter;
        }
        if (s.type === 'candidate-pair' && (s.nominated || s.state === 'succeeded') &&
            typeof s.currentRoundTripTime === 'number') cur.rtt = s.currentRoundTripTime;
        if (s.type === 'remote-inbound-rtp' && typeof s.roundTripTime === 'number') cur.rtt = s.roundTripTime;
      });
      var t = now();
      if (lastStats && t > lastStatsAt) {
        var dt = (t - lastStatsAt) / 1000;
        net.upKbps = Math.max(0, (cur.bytesSent - lastStats.bytesSent) * 8 / dt / 1000);
        net.downKbps = Math.max(0, (cur.bytesReceived - lastStats.bytesReceived) * 8 / dt / 1000);
      }
      net.rtt = cur.rtt; net.jitter = cur.jitter; net.lost = cur.packetsLost;
      lastStats = cur; lastStatsAt = t;
    }).catch(function (e) {});
  }

  // ---- Visual toggles ----
  var styleEl = null;
  function applyVisual() {
    if (!document.documentElement) return;
    if (!styleEl) {
      styleEl = document.createElement('style');
      styleEl.id = 'ome-all-features-style';
      (document.head || document.documentElement).appendChild(styleEl);
    }
    var css = '';
    if (settings.dark) {
      css += 'html.ome-af-dark body{filter:invert(1) hue-rotate(180deg);background:#111;}';
      css += 'html.ome-af-dark video,html.ome-af-dark img{filter:invert(1) hue-rotate(180deg);}';
    }
    if (settings.unmirror) css += 'video{transform:scaleX(-1) !important;}';
    if (settings.uncrop) css += 'video{object-fit:contain !important;background:#000;}';
    styleEl.textContent = css;
    document.documentElement.classList.toggle('ome-af-dark', !!settings.dark);

    var videos = Array.prototype.slice.call(document.querySelectorAll('video'));
    videos.forEach(function (v) {
      if (v.dataset.omeAfPrevDisplay === undefined) v.dataset.omeAfPrevDisplay = v.style.display || '';
      if (!settings.hideSelf) v.style.display = v.dataset.omeAfPrevDisplay;
    });
    if (settings.hideSelf && videos.length > 1) {
      var smallest = null, smallestArea = Infinity;
      videos.forEach(function (v) {
        var r = v.getBoundingClientRect();
        var area = Math.max(0, r.width) * Math.max(0, r.height);
        if (area > 0 && area < smallestArea) { smallestArea = area; smallest = v; }
      });
      if (smallest) smallest.style.display = 'none';
    }
  }

  function findNextButton() {
    var els = Array.prototype.slice.call(document.querySelectorAll('button,a,[role="button"],input[type="button"]'));
    var re = /(next|skip|下一|下一個|下一个)/i;
    for (var i = 0; i < els.length; i++) {
      var el = els[i];
      if (el.closest && el.closest('#ome-af-panel,#ome-af-fab,#ome-af-hud')) continue;
      var label = [el.innerText, el.value, el.getAttribute && el.getAttribute('aria-label'),
        el.getAttribute && el.getAttribute('title'), el.className, el.id].join(' ');
      var r = el.getBoundingClientRect ? el.getBoundingClientRect() : { width: 1, height: 1 };
      if (re.test(label) && r.width > 0 && r.height > 0 && !el.disabled) return el;
    }
    return null;
  }

  // Next person: click the page's next/skip button when one exists, otherwise
  // fall back to the left-swipe touch sequence from the earlier working
  // build23 wrapper (ome.tv mobile switches partner on swipe).
  var learnedNext = null, learnNextUntil = 0, nextSockets = []; function learnableNextData(data) { if (typeof data !== 'string' || !data || data.length > 2000) return false; var s = data.toLowerCase(); if (s.indexOf('sdp') !== -1 || s.indexOf('candidate') !== -1 || s.indexOf('ice') !== -1) return false; return now() < learnNextUntil || /(next|skip|stop|disconnect|leave|下一)/.test(s); } function rememberNextSocket(ws) { try { if (!ws || nextSockets.indexOf(ws) !== -1) return; nextSockets.push(ws); var origSend = ws.send; ws.send = function (data) { try { if (learnableNextData(data)) learnedNext = { kind: 'ws', socket: ws, data: data, at: now() }; } catch (e) {} return origSend.apply(ws, arguments); }; } catch (e) {} } try { var OrigWS = window.WebSocket; if (OrigWS && !OrigWS.__omeNextLearnWrapped) { var WrappedWS = function () { var ws = Reflect.construct(OrigWS, arguments, WrappedWS); rememberNextSocket(ws); return ws; }; WrappedWS.prototype = OrigWS.prototype; Object.setPrototypeOf(WrappedWS, OrigWS); WrappedWS.__omeNextLearnWrapped = true; window.WebSocket = WrappedWS; } } catch (e) {} try { if (window.fetch && !window.fetch.__omeNextLearnWrapped) { var origFetch = window.fetch.bind(window); var wrappedFetch = function (input, init) { try { var body = init && init.body; var method = ((init && init.method) || 'GET').toUpperCase(); if (method !== 'GET' && learnableNextData(body)) learnedNext = { kind: 'fetch', input: input, init: init, at: now() }; } catch (e) {} return origFetch(input, init); }; wrappedFetch.__omeNextLearnWrapped = true; window.fetch = wrappedFetch; } } catch (e) {} function nextMarker() { return stats.sessions + '|' + sessionStartedAt + '|' + remoteReadyAt + '|' + pcs.length + '|' + pcs.map(function (p) { return p.connectionState; }).join(','); } function tryLearnedNext() { try { if (!learnedNext) return false; if (learnedNext.kind === 'ws') { var ws = learnedNext.socket; if (!ws || ws.readyState !== 1) return false; ws.send(learnedNext.data); return true; } if (learnedNext.kind === 'fetch') { window.fetch(learnedNext.input, learnedNext.init).catch(function () {}); return true; } } catch (e) {} return false; } function swipeNext() {
    var x1 = window.innerWidth * 0.8, x2 = window.innerWidth * 0.2;
    var y = window.innerHeight * 0.5;
    var target = document.elementFromPoint(window.innerWidth * 0.5, y) || document.body;
    function touch(type, x) {
      var t = new Touch({ identifier: 1, target: target, clientX: x, clientY: y, pageX: x, pageY: y });
      target.dispatchEvent(new TouchEvent(type, {
        bubbles: true, cancelable: true,
        touches: type === 'touchend' ? [] : [t],
        targetTouches: type === 'touchend' ? [] : [t],
        changedTouches: [t]
      }));
    }
    try {
      // Fast swipe: 4 move steps 8ms apart, touchend at ~40ms total.
      // Still a real elapsed-time sequence (not same-tick), which some
      // ignored by swipe recognizers that need real elapsed time.
      touch('touchstart', x1);
      var steps = [0.65, 0.45, 0.3, 0.2];
      steps.forEach(function (ratio, i) {
        setTimeout(function () { touch('touchmove', window.innerWidth * ratio); }, 8 * (i + 1));
      });
      setTimeout(function () { touch('touchend', x2); }, 40);
      return true;
    } catch (e) { return false; }
  }

  function goNext() { var marker = nextMarker(); if (tryLearnedNext()) { setTimeout(function () { if (nextMarker() === marker) goNextFallback(); }, 2500); return 'learned-command'; } return goNextFallback(); } function goNextFallback() {
    learnNextUntil = now() + 1500; var btn = findNextButton();
    if (btn) {
      try { btn.click(); return 'clicked'; } catch (e) {}
    }
    return swipeNext() ? 'swiped' : 'failed';
  }
  window.__omeAfNext = goNext;

  var lastAutoNextAt = 0;
  function checkAutoNext8() {
    if (!settings.autoNext8) { lastAutoNextAt = 0; return; }
    if (!lastAutoNextAt) { lastAutoNextAt = now(); return; }
    if (now() - lastAutoNextAt >= Math.min(3600, Math.max(1, Number(settings.autoNextSec) || 8)) * 1000) {
      lastAutoNextAt = now();
      goNext();
    }
  }

  // Two independent mutes:
  // muteRemote: I stop hearing the partner, partner still hears me
  //   (remote playback element muted locally, mic untouched).
  // muteMic: partner stops hearing me, I still hear the partner
  //   (local audio tracks disabled, remote playback untouched).
  function applyAudioMute() {
    if (localStream && localStream.getAudioTracks) {
      localStream.getAudioTracks().forEach(function (t) { t.enabled = !settings.muteMic; });
    }
    // muteRemote: silence only the local playback of the partner.
    // Toggle the remote media elements' muted flag only; playback level untouched,
    // never touch my mic / outgoing track. Restores prior muted state.
    try {
      var els = document.querySelectorAll('video,audio');
      els.forEach(function (v) {
        var so = v.srcObject;
        var isRemote = so && so !== localStream && so.getAudioTracks &&
          so.getAudioTracks().length > 0;
        if (!isRemote) return;
        if (settings.muteRemote) {
          if (v.dataset.omeAfPrevMuted === undefined) {
            v.dataset.omeAfPrevMuted = v.muted ? '1' : '0';
          }
          if (!v.muted) v.muted = true;
        } else if (v.dataset.omeAfPrevMuted !== undefined) {
          v.muted = v.dataset.omeAfPrevMuted === '1';
          delete v.dataset.omeAfPrevMuted;
        }
      });
    } catch (e) {}
  }

  // Gesture next: wave detection on the local camera preview via frame
  // differencing. Diagnostics are shown under the toggle so a failure is
  // visible (no local video found vs motion below threshold vs triggered)
  // instead of silently doing nothing.
  var gestureCanvas = null, gesturePrev = null, gestureHits = 0, lastGestureAt = 0;
  var gestureVideoEl = null, gestureStatusText = '';
  var GESTURE_DIFF = 48;        // per-pixel RGB-sum change (was 90: too strict)
  var GESTURE_RATIO = 0.055;    // 5.5% of pixels moving (was 16%: wave missed)
  var GESTURE_MAX_RATIO = 0.65; // whole-frame change = lighting/scene, ignore
  var GESTURE_HITS = 2;         // consecutive samples required (anti false-fire)
  var GESTURE_COOLDOWN_MS = 4000;
  function renderGestureStatus(text) {
    if (text === gestureStatusText) return;
    gestureStatusText = text;
    if (els.gestureStatus) els.gestureStatus.textContent = text;
  }
  function localVideoEl() {
    var videos = document.querySelectorAll('video');
    var smallest = null, smallestArea = Infinity;
    for (var i = 0; i < videos.length; i++) {
      var v = videos[i];
      // 1) exact local stream match wins, if it is actually rendering
      if (localStream && v.srcObject === localStream) {
        if (v.readyState >= 2 && v.videoWidth > 0) return v;
        continue;
      }
      // 2) otherwise smallest visible non-remote video (self preview)
      if (remoteStream && v.srcObject === remoteStream) continue;
      if (v.readyState < 2 || !v.videoWidth) continue;
      var r = v.getBoundingClientRect();
      var area = Math.max(0, r.width) * Math.max(0, r.height);
      if (area <= 0) continue;
      try {
        var cs = window.getComputedStyle(v);
        if (cs.display === 'none' || cs.visibility === 'hidden' || Number(cs.opacity) === 0) continue;
      } catch (e) {}
      if (area < smallestArea) { smallestArea = area; smallest = v; }
    }
    return smallest;
  }
  function checkGesture() {
    if (!settings.gestureNext) {
      gesturePrev = null; gestureHits = 0; gestureVideoEl = null;
      renderGestureStatus('手勢換人：關');
      return;
    }
    var v = localVideoEl();
    if (!v) {
      gesturePrev = null; gestureHits = 0; gestureVideoEl = null;
      renderGestureStatus('手勢偵測中：本地鏡頭未找到（等自己畫面出現）');
      return;
    }
    if (v !== gestureVideoEl) { gestureVideoEl = v; gesturePrev = null; gestureHits = 0; }
    if (!gestureCanvas) {
      gestureCanvas = document.createElement('canvas');
      gestureCanvas.width = 64; gestureCanvas.height = 48;
    }
    var ctx = gestureCanvas.getContext('2d', { willReadFrequently: true });
    if (!ctx) { renderGestureStatus('手勢偵測中：無法建立畫面取樣'); return; }
    var data;
    try {
      ctx.drawImage(v, 0, 0, 64, 48);
      data = ctx.getImageData(0, 0, 64, 48).data;
    } catch (e) {
      renderGestureStatus('手勢偵測中：讀取本地畫面失敗 ' + (e && e.message ? e.message : ''));
      return;
    }
    var ratio = 0;
    if (gesturePrev) {
      var changed = 0, total = 64 * 48;
      for (var i = 0; i < data.length; i += 4) {
        var diff = Math.abs(data[i] - gesturePrev[i]) +
                   Math.abs(data[i + 1] - gesturePrev[i + 1]) +
                   Math.abs(data[i + 2] - gesturePrev[i + 2]);
        if (diff > GESTURE_DIFF) changed++;
      }
      ratio = changed / total;
    }
    gesturePrev = new Uint8ClampedArray(data);
    var pct = Math.round(ratio * 1000) / 10;
    var cooldownLeft = GESTURE_COOLDOWN_MS - (now() - lastGestureAt);
    if (cooldownLeft > 0) {
      gestureHits = 0;
      renderGestureStatus('手勢已觸發下一位（動作量 ' + pct + '%），冷卻 ' +
        Math.ceil(cooldownLeft / 1000) + ' 秒');
      return;
    }
    if (ratio > GESTURE_MAX_RATIO) {
      gestureHits = 0;
      renderGestureStatus('手勢偵測中：動作量 ' + pct + '% 過大（光線/畫面變化，忽略）');
      return;
    }
    if (ratio >= GESTURE_RATIO) {
      gestureHits++;
      if (gestureHits >= GESTURE_HITS) {
        gestureHits = 0;
        lastGestureAt = now();
        gesturePrev = null;
        renderGestureStatus('手勢已觸發下一位（動作量 ' + pct + '%）');
        goNext();
        return;
      }
    } else {
      gestureHits = 0;
    }
    renderGestureStatus('手勢偵測中：動作量 ' + pct + '%（門檻 ' +
      (GESTURE_RATIO * 100) + '%，連續 ' + gestureHits + '/' + GESTURE_HITS + '）');
  }

  function remoteVideoReady() {
    if (remoteReadyAt) return true;
    if (remoteStream && remoteStream.getVideoTracks) {
      var live = remoteStream.getVideoTracks().some(function (t) { return t.readyState === 'live' && t.enabled; });
      if (!live) return false;
      var videos = document.querySelectorAll('video');
      for (var i = 0; i < videos.length; i++) {
        if (videos[i].srcObject === remoteStream &&
            videos[i].readyState >= 2 && videos[i].videoWidth > 0 && !videos[i].paused) return true;
      }
      return live;
    }
    return false;
  }

  function checkAutoSkip() {
    if (!settings.autoSkipTimeout) return;
    if (remoteVideoReady()) { noRemoteSince = 0; return; }
    if (!noRemoteSince) noRemoteSince = now();
    if (now() - noRemoteSince >= 30000 && now() - lastSkipAt >= 35000) {
      lastSkipAt = now();
      noRemoteSince = now();
      goNext();
    }
  }

  // ---- Chat input / translation / phrases ----
  function findChatInput() {
    var els = Array.prototype.slice.call(document.querySelectorAll(
      'textarea,input[type="text"],input:not([type]),[contenteditable="true"]'));
    var best = null, bestScore = -1;
    els.forEach(function (el) {
      if (el.closest && el.closest('#ome-af-panel')) return;
      var r = el.getBoundingClientRect();
      if (r.width < 40 || r.height < 10) return;
      var style = window.getComputedStyle(el);
      if (style.display === 'none' || style.visibility === 'hidden') return;
      var hint = [el.placeholder, el.getAttribute && el.getAttribute('aria-label'), el.className, el.id].join(' ');
      var score = r.width + (/message|chat|type|訊息|留言/i.test(hint) ? 1000 : 0);
      if (score > bestScore) { bestScore = score; best = el; }
    });
    return best;
  }

  function fillChatInput(text) {
    var el = findChatInput();
    if (!el) return false;
    try {
      el.focus();
      if (el.isContentEditable) {
        el.textContent = text;
      } else {
        var proto = el.tagName === 'TEXTAREA' ? window.HTMLTextAreaElement.prototype : window.HTMLInputElement.prototype;
        var setter = Object.getOwnPropertyDescriptor(proto, 'value');
        if (setter && setter.set) setter.set.call(el, text); else el.value = text;
      }
      el.dispatchEvent(new Event('input', { bubbles: true }));
      el.dispatchEvent(new Event('change', { bubbles: true }));
      return true;
    } catch (e) { return false; }
  }

  function translateText(text, target) {
    var url = 'https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=' +
      encodeURIComponent(target) + '&dt=t&q=' + encodeURIComponent(text);
    return fetch(url).then(function (res) {
      if (!res.ok) throw new Error('HTTP ' + res.status);
      return res.json();
    }).then(function (data) {
      if (!data || !Array.isArray(data[0])) throw new Error('unexpected response');
      return data[0].map(function (part) { return part && part[0] ? part[0] : ''; }).join('');
    });
  }

  // ---- UI ----
  var fab = null, panel = null, hud = null;
  var els = {};

  function el(tag, text, style) {
    var n = document.createElement(tag);
    if (text != null) n.textContent = text;
    if (style) n.setAttribute('style', style);
    return n;
  }
  var btnStyle = 'background:#222;color:#fff;border:1px solid #555;border-radius:8px;padding:7px 10px;margin:3px;font-size:14px;';
  var rowStyle = 'display:flex;align-items:center;justify-content:space-between;gap:10px;padding:6px 0;border-bottom:1px solid #333;min-height:38px;box-sizing:border-box;';

  function toggleRow(label, key, onChange) {
    var row = el('label', null, rowStyle);
    row.appendChild(el('span', label));
    var input = document.createElement('input');
    input.type = 'checkbox';
    input.checked = !!settings[key];
    input.style.width = '22px'; input.style.height = '22px';
    input.addEventListener('change', function () {
      settings[key] = input.checked;
      saveSettings();
      if (onChange) onChange(input.checked);
      syncUi();
    });
    row.appendChild(input);
    els['toggle_' + key] = input;
    return row;
  }

  function buildUi() {
    if (!isOme || !isTop || !document.body || fab) return;

    hud = el('div', null,
      'position:fixed;right:6px;bottom:64px;z-index:2147483000;background:rgba(0,0,0,.55);color:#fff;cursor:pointer;text-align:right;' +
      'font:11px/16px -apple-system,sans-serif;padding:4px 8px;border-radius:12px;max-width:74vw;width:74vw;height:40px;box-sizing:border-box;overflow:hidden;font-variant-numeric:tabular-nums;');
    hud.id = 'ome-af-hud';
    hud.title = '點一下收合／展開';
    hud.addEventListener('click', function () {
      els.hudCollapsed = !els.hudCollapsed; try { localStorage.setItem('omeHudCollapsed', els.hudCollapsed ? '1' : '0'); } catch (e) {} renderHud(); return;
      saveSettings();
      syncUi();
    });
    els.hudCollapsed = false; try { els.hudCollapsed = localStorage.getItem('omeHudCollapsed') === '1'; } catch (e) {} els.hudBody = el('div');
    hud.appendChild(els.hudBody);
    document.body.appendChild(hud);

    fab = el('button', '功能',
      'position:fixed;left:12px;bottom:18px;z-index:2147483001;background:rgba(20,20,20,.88);color:#fff;' +
      'border:1px solid #777;border-radius:999px;padding:11px 16px;font-size:15px;');
    fab.id = 'ome-af-fab';
    fab.addEventListener('click', function () {
      settings.panelOpen = !settings.panelOpen;
      saveSettings();
      syncUi();
      refreshAnalysers();
    });
    document.body.appendChild(fab);

    panel = el('div', null,
      'position:fixed;left:8px;right:72px;bottom:66px;z-index:2147483001;height:68vh;max-height:68vh;box-sizing:border-box;overflow-y:auto;overflow-x:hidden;overscroll-behavior:contain;font-variant-numeric:tabular-nums;' +
      'background:rgba(16,16,16,.96);color:#fff;border:1px solid #555;border-radius:14px;padding:12px;' +
      'font:14px/1.45 -apple-system,sans-serif;box-shadow:0 8px 30px rgba(0,0,0,.5);');
    panel.id = 'ome-af-panel';

    var header = el('div', null, 'display:flex;justify-content:space-between;align-items:center;');
    header.appendChild(el('strong', '功能｜' + VERSION));
    var close = el('button', '關閉', btnStyle);
    close.addEventListener('click', function () { settings.panelOpen = false; saveSettings(); syncUi(); });
    header.appendChild(close);
    panel.appendChild(header);

    panel.appendChild(toggleRow('🎤音量／連線統計小條', 'hud', function () { refreshAnalysers(); }));
    panel.appendChild(toggleRow('我方聲卡（只加工我送出的聲音，不動對方）', 'voiceFx', function () { if (!settings.voiceFx) settings.soundcard = false; saveSettings(); syncUi(); applyVoiceFx().catch(function () {}); }));
    var soundcardBtn = el('button', '', 'display:block;width:100%;padding:14px;margin:8px 0;border-radius:12px;font-size:18px;font-weight:700;');
    els.soundcardBtn = soundcardBtn;
    soundcardBtn.addEventListener('click', function () {
      settings.soundcard = !settings.soundcard;
      if (settings.soundcard) {
        settings.prevVoiceFx = settings.voiceFx; settings.prevVoiceGain = settings.voiceGain;
        settings.voiceFx = true; settings.voiceGain = 1000;
      } else {
        settings.voiceFx = !!settings.prevVoiceFx;
        settings.voiceGain = Number(settings.prevVoiceGain) || 1;
      }
      saveSettings(); syncUi();
      applyVoiceFx().catch(function () {});
    });
    panel.appendChild(soundcardBtn);

    var gainRow = el('div', null, rowStyle);
    gainRow.appendChild(el('span', '最強直輸出增益（直接大聲送出，1=原音，最高1000倍；聲卡關閉時不生效）'));
    var gain = document.createElement('input');
    gain.type = 'range'; gain.min = '1'; gain.max = '1000'; gain.step = '0.1';
    gain.value = clamp(Number(settings.voiceGain) || 1, 1, 1000);
    gain.addEventListener('input', function () {
      settings.voiceGain = Number(gain.value); saveSettings();
      if (fx && fx.micGain) fx.micGain.gain.value = mySoundcardGain();
      syncFxRouting();
      renderFxStatus(); // moving the slider never turns my soundcard on by itself
    });
    els.gainSlider = gain;
    gainRow.appendChild(gain);
    panel.appendChild(gainRow);

    els.loudMeter = el('div', '送出音量：未啟動', 'color:#9fd0ff;padding:0;height:26px;line-height:26px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-variant-numeric:tabular-nums;box-sizing:border-box;');
    panel.appendChild(els.loudMeter);

    els.fxStatus = el('div', '', 'color:#ffb3b3;height:44px;line-height:20px;padding:2px 0;overflow:hidden;box-sizing:border-box;font-variant-numeric:tabular-nums;');
    panel.appendChild(els.fxStatus);

    panel.appendChild(el('h3', '文字翻譯', 'margin:12px 0 6px;font-size:15px;'));
    els.translateInput = document.createElement('textarea');
    els.translateInput.placeholder = '輸入要翻譯的文字';
    els.translateInput.setAttribute('style', 'width:100%;box-sizing:border-box;min-height:58px;border-radius:8px;padding:8px;font-size:15px;');
    panel.appendChild(els.translateInput);
    var langRow = el('div', null, rowStyle);
    langRow.appendChild(el('span', '目標語言'));
    var lang = document.createElement('select');
    [['ja', '日文'], ['en', '英文'], ['ko', '韓文'], ['vi', '越南文'], ['th', '泰文'],
     ['id', '印尼文'], ['es', '西班牙文'], ['pt', '葡萄牙文'], ['ru', '俄文'], ['zh-TW', '繁體中文']
    ].forEach(function (pair) {
      var o = el('option', pair[1]); o.value = pair[0]; lang.appendChild(o);
    });
    lang.value = settings.targetLang;
    lang.addEventListener('change', function () { settings.targetLang = lang.value; saveSettings(); });
    langRow.appendChild(lang);
    panel.appendChild(langRow);
    var translateBtn = el('button', '翻譯', btnStyle);
    els.translateResult = el('div', '', 'white-space:pre-wrap;background:#222;border-radius:8px;padding:8px;height:64px;overflow:auto;margin:6px 0;box-sizing:border-box;');
    translateBtn.addEventListener('click', function () {
      var text = els.translateInput.value.trim();
      if (!text) { els.translateResult.textContent = '請先輸入文字'; return; }
      els.translateResult.textContent = '翻譯中…';
      translateText(text, settings.targetLang).then(function (out) {
        els.translateResult.textContent = out;
        els.lastTranslation = out;
      }).catch(function (err) {
        els.translateResult.textContent = '翻譯失敗：' + (err && err.message ? err.message : String(err));
      });
    });
    panel.appendChild(translateBtn);
    var fillBtn = el('button', '填入聊天框', btnStyle);
    fillBtn.addEventListener('click', function () {
      var text = els.lastTranslation || els.translateResult.textContent;
      els.translateResult.textContent = fillChatInput(text) ? text : '找不到聊天輸入框，請先開始聊天';
    });
    panel.appendChild(fillBtn);
    panel.appendChild(els.translateResult);

    panel.appendChild(el('h3', '自動講話（語音給對方聽，不是訊息）', 'margin:12px 0 6px;font-size:15px;'));
    var talkRow = el('div', null, rowStyle);
    var talkInput = document.createElement('input');
    talkInput.type = 'text'; talkInput.value = settings.talkText || '你好';
    talkInput.style.cssText = 'flex:1;min-width:0;padding:8px;border-radius:8px;';
    talkInput.addEventListener('input', function () { settings.talkText = talkInput.value; saveSettings(); });
    var talkBtn = el('button', '講給對方聽', btnStyle);
    talkBtn.addEventListener('click', function () { speakToPartner(talkInput.value); });
    talkRow.appendChild(talkInput); talkRow.appendChild(talkBtn);
    panel.appendChild(talkRow);
    var talkIntervalRow = el('div', null, rowStyle);
    talkIntervalRow.appendChild(el('span', '重複間隔（秒）'));
    var talkInterval = document.createElement('input');
    talkInterval.type = 'number'; talkInterval.min = '1'; talkInterval.max = '600';
    talkInterval.value = settings.talkInterval || 8;
    talkInterval.style.cssText = 'width:80px;padding:8px;border-radius:8px;';
    talkInterval.addEventListener('input', function () {
      settings.talkInterval = Math.max(1, Number(talkInterval.value) || 8); saveSettings();
    });
    talkIntervalRow.appendChild(talkInterval);
    panel.appendChild(talkIntervalRow);
    panel.appendChild(toggleRow('一直重複講', 'autoTalk', function () {
      if (settings.autoTalk) speakToPartner(settings.talkText);
      else {
        talkVirtualWanted = false;
        if (!settings.voiceFx) disableVoiceFx();
        renderFxStatus();
      }
    }));


    panel.appendChild(el('h3', '畫面與連線', 'margin:12px 0 6px;font-size:15px;'));
    panel.appendChild(toggleRow('Dark mode（不反轉視訊）', 'dark', applyVisual));
    panel.appendChild(toggleRow('隱藏自己鏡頭', 'hideSelf', applyVisual));
    panel.appendChild(toggleRow('取消鏡像', 'unmirror', applyVisual));
    panel.appendChild(toggleRow('取消裁切', 'uncrop', applyVisual));
    panel.appendChild(toggleRow('連線逾時 30 秒自動跳', 'autoSkipTimeout', function (on) {
      noRemoteSince = on ? now() : 0;
    }));
    panel.appendChild(toggleRow('自動換人開關', 'autoNext8', function (on) {
      lastAutoNextAt = on ? now() : 0;
    }));
    var autoNextSecRow = el('div', null, rowStyle); autoNextSecRow.appendChild(el('span', '每幾秒換人')); var autoNextSecInput = document.createElement('input'); autoNextSecInput.type = 'number'; autoNextSecInput.min = '1'; autoNextSecInput.max = '3600'; autoNextSecInput.step = 'any'; autoNextSecInput.inputMode = 'decimal'; autoNextSecInput.value = settings.autoNextSec || 8; autoNextSecInput.style.cssText = 'width:90px;padding:8px;border-radius:8px;font-size:16px;'; function saveAutoNextSec() { var sec = Number(autoNextSecInput.value); if (!isFinite(sec) || sec <= 0) return; settings.autoNextSec = Math.min(3600, Math.max(1, sec)); saveSettings(); if (settings.autoNext8) lastAutoNextAt = now(); } autoNextSecInput.addEventListener('input', saveAutoNextSec); autoNextSecInput.addEventListener('change', function () { saveAutoNextSec(); autoNextSecInput.value = settings.autoNextSec || 8; }); autoNextSecRow.appendChild(autoNextSecInput); autoNextSecRow.appendChild(el('span', '秒')); panel.appendChild(autoNextSecRow); panel.appendChild(toggleRow('關閉對方講話（我聽不到對方、對方聽得到我）', 'muteRemote', applyAudioMute));
    panel.appendChild(toggleRow('靜音我的麥克風（對方聽不到、我聽得到對方）', 'muteMic', applyAudioMute));
    panel.appendChild(toggleRow('手勢換人（對鏡頭揮手自動下一位）', 'gestureNext', function () {
      gesturePrev = null; gestureHits = 0; gestureVideoEl = null; gestureStatusText = '';
      checkGesture();
    }));
    els.gestureStatus = el('div', '', 'color:#9fd0ff;padding:0;height:26px;line-height:26px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-variant-numeric:tabular-nums;box-sizing:border-box;');
    panel.appendChild(els.gestureStatus);
    gestureStatusText = '';
    checkGesture();

    panel.appendChild(el('h3', '統計紀錄', 'margin:12px 0 6px;font-size:15px;'));
    els.statsBody = el('div', '', 'height:26px;line-height:26px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-variant-numeric:tabular-nums;box-sizing:border-box;');
    panel.appendChild(els.statsBody);
    var clearBtn = el('button', '清除統計', btnStyle);
    clearBtn.addEventListener('click', function () {
      stats = { sessions: 0, totalSeconds: 0 };
      countedTrackIds = {};
      if (sessionStartedAt) sessionStartedAt = now();
      saveStats(true); renderStats();
    });
    panel.appendChild(clearBtn);
    var exportBtn = el('button', '匯出紀錄檔', btnStyle);
    exportBtn.addEventListener('click', exportStatsFile);
    panel.appendChild(exportBtn);
    var importBtn = el('button', '匯入紀錄檔', btnStyle);
    importBtn.addEventListener('click', importStatsFile);
    panel.appendChild(importBtn);
    els.statsFileStatus = el('div', statsFileStatusText, 'color:#9fd0ff;height:44px;line-height:20px;padding:2px 0;white-space:pre-line;overflow:hidden;box-sizing:border-box;font-variant-numeric:tabular-nums;');
    panel.appendChild(els.statsFileStatus);

    document.body.appendChild(panel);
    syncUi();
    applyVisual();
    renderStats();
    renderFxStatus();
  }

  function syncUi() {
    if (panel) panel.style.display = settings.panelOpen ? 'block' : 'none';
    if (hud) hud.style.display = settings.hud ? 'block' : 'none';
    Object.keys(defaults).forEach(function (key) {
      var input = els['toggle_' + key];
      if (input) input.checked = !!settings[key];
    });
    if (els.gainSlider) els.gainSlider.value = clamp(Number(settings.voiceGain) || 1, 1, 1000);
    if (els.soundcardBtn) {
      els.soundcardBtn.textContent = settings.soundcard
        ? '最強直輸出：開（增益1000倍直接送出，點我關閉）'
        : '最強直輸出：關（點我開啟）';
      els.soundcardBtn.style.background = settings.soundcard ? '#d32f2f' : '#333';
      els.soundcardBtn.style.color = '#fff';
    }
  }
  function renderFxStatus() {
    if (els.fxStatus) {
      els.fxStatus.style.whiteSpace = 'pre-line';
      els.fxStatus.textContent =
        '我方聲卡：' + (settings.voiceFx ? '開（只加工我送出的聲音，不動對方）' : '關（我送出原音，不動對方）') +
        (talkStatus ? '\n自動講話虛擬軌：' + talkStatus : '');
    }
  }
  function renderLoudMeter() {
    if (!els.loudMeter) return;
    if (!fx || !fx.outAnalyser) { els.loudMeter.textContent = '送出音量：未啟動'; return; }
    var buf = new Float32Array(fx.outAnalyser.fftSize);
    fx.outAnalyser.getFloatTimeDomainData(buf);
    var peak = 0, sum = 0;
    for (var i = 0; i < buf.length; i++) { var a = Math.abs(buf[i]); if (a > peak) peak = a; sum += buf[i] * buf[i]; }
    var rms = Math.sqrt(sum / buf.length);
    function db(v) { return v > 0 ? (20 * Math.log10(v)).toFixed(1) + ' 分貝' : '無聲'; }
    els.loudMeter.textContent = '送出音量 峰值 ' + db(peak) + '（' + Math.round(peak * 100) + '%）　平均 ' + db(rms);
  }
  function renderStats() {
    var current = sessionStartedAt ? (now() - sessionStartedAt) / 1000 : 0;
    if (sessionStartedAt && now() - lastStatsCheckpointAt >= 5000) {
      lastStatsCheckpointAt = now();
      postNativeStats(stats.sessions, stats.totalSeconds + current, false);
    }
    if (!els.statsBody) return;
    els.statsBody.textContent =
      '🔢次數：' + stats.sessions + '　累計聊天：' + fmtTime(stats.totalSeconds + current) +
      '　本次：' + fmtTime(current);
  }
  function bar(pct) {
    var filled = Math.round(clamp(pct, 0, 100) / 10);
    return '█'.repeat(filled) + '░'.repeat(10 - filled);
  }
  function renderHud() {
    if (!els.hudBody || !settings.hud) return;
    refreshAnalysers();
    var local = levelOf(localAnalyser);
    var remote = levelOf(remoteAnalyser);
    function dbText(v) { return v.db == null ? '未偵測到聲音' : v.db.toFixed(0) + ' 分貝'; }
    function num(v, unit, digits) {
      return v == null || !isFinite(v) ? '--' : v.toFixed(digits == null ? 0 : digits) + unit;
    }
    var current = sessionStartedAt ? (now() - sessionStartedAt) / 1000 : 0;
    if (remote.pct >= remotePeakPct || now() - remotePeakAt > 3000) {
      remotePeakPct = remote.pct; remotePeakAt = now();
    }
    var speaking = remote.pct >= 5 ? '講話中' : '安靜';
    els.hudBody.textContent =
      (els.hudCollapsed ? '📊統計 ▸' : '📊 🔊對方音量\n' +
      bar(remote.pct) + ' ' + Math.round(remote.pct) + '% 峰值' + Math.round(remotePeakPct) + '%\n' +
      '🎤我方音量 ' + bar(local.pct) + ' ' + Math.round(local.pct) + '%（' + dbText(local) + '）' + '\n' +
      '⏱️延遲 ' + num(net.rtt == null ? null : net.rtt * 1000, '毫秒') +
      '　〰️抖動 ' + num(net.jitter == null ? null : net.jitter * 1000, '毫秒') + '\n' +
      '📦遺失 ' + (net.lost == null ? '--' : net.lost) +
      '　⬆️上行 ' + num(net.upKbps, '千位元/秒') + '　⬇️下行 ' + num(net.downKbps, '千位元/秒') + '\n' +
      '🕐聊天 ' + fmtTime(current) + '　🔢次數 ' + stats.sessions + ' ▾');
    els.hudBody.style.whiteSpace = 'normal';
  }

  function boot() {
    if (!isOme || !isTop) return;
    buildUi();
    applyVisual();
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot);
  else boot();
  setInterval(function () {
    if (isOme && isTop && !fab) boot();
    applyVisual();
    applyAudioMute();
    if (settings.voiceFx || talkVirtualWanted) {
      // Idempotent: reuses the persistent virtual track, only re-attaches
      // mic / senders if a new partner connection swapped them back.
      var c = countVirtualSenders();
      if (!fx || !fx.micTrackId || c.onVirtual < c.total) {
        attachVirtualToSenders().catch(function () {});
      }
    }
    checkAutoSkip();
    if (settings.muteRemote) applyAudioMute();
  }, 2000);
  setInterval(renderStats, 250);
  setInterval(renderLoudMeter, 250);
  setInterval(checkAutoNext8, 250);
  var lastTalkAt = 0;
  setInterval(function () {
    if (!settings.autoTalk || !settings.talkText) return;
    var intervalMs = Math.max(1, Number(settings.talkInterval) || 8) * 1000;
    if (now() - lastTalkAt >= intervalMs) {
      lastTalkAt = now();
      speakToPartner(settings.talkText);
    }
  }, 500);
  setInterval(checkGesture, 200);
  setInterval(renderHud, 100);
  setInterval(updateNetStats, 1000);
})();
"""#

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, UIDocumentPickerDelegate {
        static let statsSessionsKey = "omeAllFeatures.stats.sessions"
        static let statsTotalSecondsKey = "omeAllFeatures.stats.totalSeconds"
        private let synthesizer = AVSpeechSynthesizer()
        private let store: WebViewStore
        private var popupWebView: WKWebView?
        private weak var popupViewController: UIViewController?
        private var documentPicker: UIDocumentPickerViewController?

        init(store: WebViewStore) {
            self.store = store
        }


        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == "omeStats" {
                guard let body = message.body as? [String: Any] else { return }
                let defaults = UserDefaults.standard
                if (body["clear"] as? NSNumber)?.boolValue == true {
                    defaults.set(0, forKey: Self.statsSessionsKey)
                    defaults.set(0.0, forKey: Self.statsTotalSecondsKey)
                } else {
                    // Max-merge: a stale frame/checkpoint must never shrink
                    // the lifetime counters; only explicit clear resets.
                    if let sessions = (body["sessions"] as? NSNumber)?.intValue {
                        defaults.set(max(defaults.integer(forKey: Self.statsSessionsKey), sessions),
                                     forKey: Self.statsSessionsKey)
                    }
                    if let total = (body["totalSeconds"] as? NSNumber)?.doubleValue {
                        defaults.set(max(defaults.double(forKey: Self.statsTotalSecondsKey), total),
                                     forKey: Self.statsTotalSecondsKey)
                    }
                }
                return
            }
            if message.name == "omeStatsFile" {
                guard let body = message.body as? [String: Any],
                      let action = body["action"] as? String else { return }
                if action == "export" {
                    exportStatsFile(filename: body["filename"] as? String,
                                    content: body["content"] as? String)
                } else if action == "import" {
                    importStatsFile()
                }
                return
            }
            guard message.name == "omeSpeak", let text = message.body as? String, !text.isEmpty else { return }
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = AVSpeechSynthesisVoice(language: "zh-TW")
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate
            var samples: [Int16] = []
            var sampleRate: Double = 22050
            var sent = false
            var idleTimer: DispatchWorkItem?
            func finish() {
                if sent { return }
                sent = true
                let wav = Self.wavData(samples: samples, sampleRate: sampleRate)
                let b64 = wav.base64EncodedString()
                DispatchQueue.main.async { [weak self] in
                    self?.store.webView?.evaluateJavaScript("window.__omePlayTts && window.__omePlayTts('\(b64)')", completionHandler: nil)
                }
            }
            synthesizer.write(utterance) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 { finish(); return }
                sampleRate = pcm.format.sampleRate
                if let channel = pcm.floatChannelData?[0] {
                    for i in 0..<Int(pcm.frameLength) {
                        let v = max(-1.0, min(1.0, channel[i]))
                        samples.append(Int16(v * 32767))
                    }
                } else if let channel = pcm.int16ChannelData?[0] {
                    for i in 0..<Int(pcm.frameLength) { samples.append(channel[i]) }
                }
                idleTimer?.cancel()
                let work = DispatchWorkItem { finish() }
                idleTimer = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
            }
        }

        // Local record file bridge: export writes the JSON JS built to a
        // temp file and offers the share sheet (Save to Files etc.);
        // import opens the document picker and hands the file text back
        // to JS, which max-merges and writes UserDefaults/localStorage.
        private func exportStatsFile(filename: String?, content: String?) {
            guard let content = content, !content.isEmpty else {
                statsFileStatus("匯出紀錄檔失敗：沒有內容")
                return
            }
            let safeName = (filename ?? "ome-stats.json")
                .components(separatedBy: CharacterSet(charactersIn: "/\\:"))
                .joined(separator: "-")
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(safeName.isEmpty ? "ome-stats.json" : safeName)
            do {
                try content.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                statsFileStatus("匯出紀錄檔失敗：\(error.localizedDescription)")
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, let presenter = Self.topViewController() else {
                    self?.statsFileStatus("匯出紀錄檔失敗：找不到畫面呈現分享")
                    return
                }
                let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                share.completionWithItemsHandler = { [weak self] _, completed, _, error in
                    if let error = error {
                        self?.statsFileStatus("匯出紀錄檔失敗：\(error.localizedDescription)")
                    } else if completed {
                        self?.statsFileStatus("匯出紀錄檔完成：\(url.lastPathComponent)（存到檔案／分享）")
                    } else {
                        self?.statsFileStatus("匯出紀錄檔：已取消")
                    }
                }
                if let popover = share.popoverPresentationController {
                    popover.sourceView = presenter.view
                    popover.sourceRect = CGRect(x: presenter.view.bounds.midX,
                                                y: presenter.view.bounds.midY,
                                                width: 1, height: 1)
                }
                presenter.present(share, animated: true)
            }
        }

        private func importStatsFile() {
            DispatchQueue.main.async { [weak self] in
                guard let self = self, let presenter = Self.topViewController() else {
                    self?.statsFileStatus("匯入紀錄檔失敗：找不到畫面呈現選檔")
                    return
                }
                let picker = UIDocumentPickerViewController(
                    forOpeningContentTypes: [.json, .text, .data], asCopy: true)
                picker.delegate = self
                picker.allowsMultipleSelection = false
                self.documentPicker = picker
                presenter.present(picker, animated: true)
            }
        }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            documentPicker = nil
            guard let url = urls.first else {
                statsFileStatus("匯入紀錄檔：已取消")
                return
            }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let text = try String(contentsOf: url, encoding: .utf8)
                evaluateStatsImport(text: text, error: nil)
            } catch {
                evaluateStatsImport(text: nil,
                                    error: "讀檔失敗：\(error.localizedDescription)")
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            documentPicker = nil
            statsFileStatus("匯入紀錄檔：已取消")
        }

        private func statsFileStatus(_ text: String) {
            let arg = Self.jsStringLiteral(text)
            DispatchQueue.main.async { [weak self] in
                self?.store.webView?.evaluateJavaScript(
                    "window.__omeStatsFileStatus && window.__omeStatsFileStatus(\(arg))",
                    completionHandler: nil)
            }
        }

        private func evaluateStatsImport(text: String?, error: String?) {
            let textArg = text.map { Self.jsStringLiteral($0) } ?? "null"
            let errorArg = error.map { Self.jsStringLiteral($0) } ?? "null"
            DispatchQueue.main.async { [weak self] in
                self?.store.webView?.evaluateJavaScript(
                    "window.__omeImportStatsFile && window.__omeImportStatsFile(\(textArg), \(errorArg))",
                    completionHandler: nil)
            }
        }

        private static func jsStringLiteral(_ value: String) -> String {
            if let data = try? JSONSerialization.data(withJSONObject: [value]),
               let json = String(data: data, encoding: .utf8),
               json.hasPrefix("["), json.hasSuffix("]") {
                return String(json.dropFirst().dropLast())
            }
            return "\"\""
        }

        private static func wavData(samples: [Int16], sampleRate: Double) -> Data {
            var data = Data()
            let byteRate = UInt32(sampleRate) * 2
            let dataSize = UInt32(samples.count * 2)
            func appendString(_ str: String) { data.append(str.data(using: .ascii)!) }
            func appendU32(_ v: UInt32) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 4)) }
            func appendU16(_ v: UInt16) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 2)) }
            appendString("RIFF"); appendU32(36 + dataSize); appendString("WAVE")
            appendString("fmt "); appendU32(16); appendU16(1); appendU16(1)
            appendU32(UInt32(sampleRate)); appendU32(byteRate); appendU16(2); appendU16(16)
            appendString("data"); appendU32(dataSize)
            for sample in samples { var x = sample.littleEndian; data.append(Data(bytes: &x, count: 2)) }
            return data
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            let popup = WKWebView(frame: .zero, configuration: configuration)
            popup.navigationDelegate = self
            popup.uiDelegate = self
            popup.customUserAgent = webView.customUserAgent
            popupWebView = popup

            let viewController = UIViewController()
            viewController.view.backgroundColor = .black
            popup.translatesAutoresizingMaskIntoConstraints = false
            viewController.view.addSubview(popup)
            NSLayoutConstraint.activate([
                popup.leadingAnchor.constraint(equalTo: viewController.view.leadingAnchor),
                popup.trailingAnchor.constraint(equalTo: viewController.view.trailingAnchor),
                popup.topAnchor.constraint(equalTo: viewController.view.topAnchor),
                popup.bottomAnchor.constraint(equalTo: viewController.view.bottomAnchor)
            ])
            viewController.modalPresentationStyle = .fullScreen
            popupViewController = viewController

            if let presenter = Self.topViewController() {
                presenter.present(viewController, animated: true)
            }
            return popup
        }

        func webViewDidClose(_ webView: WKWebView) {
            if webView === popupWebView {
                popupViewController?.dismiss(animated: true)
                popupViewController = nil
                popupWebView = nil
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            decisionHandler(.allow)
        }

        private static func topViewController() -> UIViewController? {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let window = scenes.flatMap { $0.windows }.first { $0.isKeyWindow }
                ?? scenes.flatMap { $0.windows }.first
            var top = window?.rootViewController
            while let presented = top?.presentedViewController {
                top = presented
            }
            return top
        }
    }
}


// MARK: - Audio mix interception (all layers stacked, each switch defaults ON)
// Goal: opening the mic in the web page must not cut off other apps' music.
// Every layer below is independent; turning one off leaves the others working.
// Switches live in UserDefaults (absent key = ON):
//   omeAudioMix.swizzleSetCategory / .swizzleSetModeActive / .launchPreset
//   omeAudioMix.notifications / .watchdogTimer / .jsInjection
// This block only touches AVAudioSession category/mode/options/active state.
// It does not process the other party's voice: no EQ, no limiter, and the
// existing directraw JS audio logic above is left byte-for-byte untouched.
import ObjectiveC

// Bootstrap init lives in the PhoneControlApp struct definition above (earliest launch point).

enum AudioMixInterceptor {
    static func flag(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }
    static var swizzleSetCategoryEnabled: Bool { flag("omeAudioMix.swizzleSetCategory") }
    static var swizzleSetModeActiveEnabled: Bool { flag("omeAudioMix.swizzleSetModeActive") }
    static var launchPresetEnabled: Bool { flag("omeAudioMix.launchPreset") }
    static var notificationsEnabled: Bool { flag("omeAudioMix.notifications") }
    static var watchdogEnabled: Bool { flag("omeAudioMix.watchdogTimer") }
    static var jsInjectionEnabled: Bool { flag("omeAudioMix.jsInjection") }

    private static var installed = false; static var swizzleVerified = false; static var lastStatusText = "🎵音樂共存：檢查中"; ; static func statusText() -> String { let s = AVAudioSession.sharedInstance(); let cat: String; switch s.category { case .playAndRecord: cat = "播放錄音"; case .playback: cat = "播放"; case .record: cat = "錄音"; case .ambient: cat = "環境"; case .soloAmbient: cat = "獨占環境"; case .multiRoute: cat = "多路徑"; default: cat = s.category.rawValue }; let mode = s.mode == .default ? "預設" : (s.mode == .voiceChat ? "語音聊天" : (s.mode == .videoChat ? "視訊聊天" : s.mode.rawValue)); let text = "🎵音樂共存：類別 " + cat + "／模式 " + mode + "／混音 " + (s.categoryOptions.contains(.mixWithOthers) ? "開" : "關") + "／壓低其他 " + (s.categoryOptions.contains(.duckOthers) ? "開" : "關") + "／攔截 " + (swizzleVerified ? "已安裝" : "未確認") + "／其他音訊 " + (s.isOtherAudioPlaying ? "播放中" : "無") + "／次要音訊 " + (s.secondaryAudioShouldBeSilencedHint ? "應靜音" : "可播"); lastStatusText = text; return text } static func pushStatus(to webView: WKWebView?) { let text = statusText(); guard let webView = webView, let data = try? JSONSerialization.data(withJSONObject: [text]), let json = String(data: data, encoding: .utf8) else { return }; DispatchQueue.main.async { webView.evaluateJavaScript("window.__omeAudioStatus && window.__omeAudioStatus(" + json + "[0])", completionHandler: nil) } } 
    private static var isReapplying = false
    private static var watchdog: Timer?
    private static var observers: [NSObjectProtocol] = []

    static let presetOptions: AVAudioSession.CategoryOptions =
        [.mixWithOthers, .duckOthers, .allowBluetooth, .defaultToSpeaker]

    static func install() {
        guard !installed else { return }
        installed = true
        NSLog("[ome-audiomix] install setCategory=%@ setModeActive=%@ preset=%@ notify=%@ watchdog=%@ js=%@",
              swizzleSetCategoryEnabled ? "on" : "off",
              swizzleSetModeActiveEnabled ? "on" : "off",
              launchPresetEnabled ? "on" : "off",
              notificationsEnabled ? "on" : "off",
              watchdogEnabled ? "on" : "off",
              jsInjectionEnabled ? "on" : "off")
        // Layer 1 + 2: pre-emptive swizzles, installed before WKWebView exists.
        if swizzleSetCategoryEnabled || swizzleSetModeActiveEnabled {
            swizzleAudioSession()
        }
        if jsInjectionEnabled {
            swizzleWebViewInit()
        }
        // Layer 3: native preset right at launch.
        if launchPresetEnabled {
            applyPreset(reason: "launch")
        }
        // Extra stack: re-apply once the app has finished launching.
        observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didFinishLaunchingNotification,
            object: nil, queue: .main) { _ in
            if launchPresetEnabled { applyPreset(reason: "didFinishLaunching") }
        })
        // Layer 4: interruption / route-change notifications.
        if notificationsEnabled {
            registerNotifications()
        }
        // Layer 5: 1-second watchdog.
        if watchdogEnabled {
            startWatchdog()
        }
    }

    private static func exchange(_ cls: AnyClass, _ original: Selector, _ swizzled: Selector) {
        guard let origMethod = class_getInstanceMethod(cls, original),
              let swizMethod = class_getInstanceMethod(cls, swizzled) else {
            NSLog("[ome-audiomix] swizzle FAILED %@ <-> %@", NSStringFromSelector(original), NSStringFromSelector(swizzled))
            return
        }
        let before = method_getImplementation(origMethod); method_exchangeImplementations(origMethod, swizMethod); if method_getImplementation(origMethod) != before { swizzleVerified = true }
        NSLog("[ome-audiomix] swizzled %@", NSStringFromSelector(original))
    }

    private static func swizzleAudioSession() {
        let cls = AVAudioSession.self
        if swizzleSetCategoryEnabled {
            exchange(cls, #selector(AVAudioSession.setCategory(_:)),
                     #selector(AVAudioSession.ome_setCategory(_:)))
            exchange(cls, #selector(AVAudioSession.setCategory(_:options:)),
                     #selector(AVAudioSession.ome_setCategory(_:options:)))
            exchange(cls, #selector(AVAudioSession.setCategory(_:mode:options:)),
                     #selector(AVAudioSession.ome_setCategory(_:mode:options:)))
        }
        if swizzleSetModeActiveEnabled {
            exchange(cls, #selector(AVAudioSession.setMode(_:)),
                     #selector(AVAudioSession.ome_setMode(_:)))
            exchange(cls, Selector("setActive:error:"),
                     #selector(AVAudioSession.ome_setActive(_:)))
            exchange(cls, #selector(AVAudioSession.setActive(_:options:)),
                     #selector(AVAudioSession.ome_setActive(_:options:)))
        }
    }

    private static func swizzleWebViewInit() {
        exchange(WKWebView.self,
                 #selector(WKWebView.init(frame:configuration:)),
                 #selector(WKWebView.ome_init(frame:configuration:)))
    }

    /// Full preset: playAndRecord + mixWithOthers + allowBluetooth +
    /// defaultToSpeaker, then activate. Used at launch and by the watchdog
    /// when mixWithOthers has gone missing entirely.
    static func applyPreset(reason: String) {
        guard !isReapplying else { return }
        isReapplying = true
        defer { isReapplying = false }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: presetOptions)
            try session.setActive(true, options: [])
            NSLog("[ome-audiomix] preset applied (%@) category=%@ options=%lu",
                  reason, session.category.rawValue, session.categoryOptions.rawValue)
        } catch {
            NSLog("[ome-audiomix] preset FAILED (%@): %@", reason, String(describing: error))
        }
    }

    /// Re-apply mixWithOthers while preserving the current category and mode
    /// (used after setMode / setActive / notifications). Falls back to the
    /// full preset if the current category rejects mixWithOthers.
    static func reapplyPreserving(reason: String) {
        guard !isReapplying else { return }
        let session = AVAudioSession.sharedInstance()
        if session.categoryOptions.contains(.mixWithOthers) && session.categoryOptions.contains(.duckOthers) { _ = statusText(); return }
        isReapplying = true
        defer { isReapplying = false }
        do {
            try session.setCategory(session.category, mode: session.mode,
                                    options: session.categoryOptions.union([.mixWithOthers, .duckOthers]))
            try session.setActive(true, options: [])
            NSLog("[ome-audiomix] mix re-applied (%@) category=%@ mode=%@ options=%lu",
                  reason, session.category.rawValue, session.mode.rawValue,
                  session.categoryOptions.rawValue)
        } catch {
            NSLog("[ome-audiomix] preserve re-apply FAILED (%@): %@, using preset",
                  reason, String(describing: error))
            isReapplying = false
            applyPreset(reason: reason + "/fallback")
        }
    }

    private static func registerNotifications() {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            AVAudioSession.interruptionNotification,
            AVAudioSession.routeChangeNotification,
            AVAudioSession.mediaServicesWereResetNotification,
            AVAudioSession.silenceSecondaryAudioHintNotification
        ]
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
                guard notificationsEnabled else { return }
                NSLog("[ome-audiomix] notification %@ userInfo=%@",
                      note.name.rawValue, String(describing: note.userInfo))
                reapplyPreserving(reason: note.name.rawValue)
                // WebKit sometimes reconfigures the session a beat after the
                // event, so stack delayed retries on top of the immediate one.
                for delay in [0.1, 0.5, 1.5] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                        if notificationsEnabled {
                            reapplyPreserving(reason: note.name.rawValue + "/retry")
                        }
                    }
                }
            })
        }
    }

    private static func startWatchdog() {
        let timer = Timer(timeInterval: 0.25, repeats: true) { _ in
            guard watchdogEnabled else { return }
            let session = AVAudioSession.sharedInstance()
            _ = statusText(); if !session.categoryOptions.contains(.mixWithOthers) || !session.categoryOptions.contains(.duckOthers) {
                NSLog("[ome-audiomix] watchdog: mixWithOthers missing (category=%@ options=%lu), re-applying",
                      session.category.rawValue, session.categoryOptions.rawValue)
                reapplyPreserving(reason: "watchdog")
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    // Layer 6: JS injected at document start into every WKWebView (via the
    // init swizzle below, so it wraps the existing all-features/directraw
    // getUserMedia wrapper from the outside). Constraints are passed through
    // completely unchanged: no EQ, no limiter, no voice processing. It only
    // re-asserts navigator.audioSession.type so WebKit keeps requesting a
    // play-and-record session that the native layers above can mix.
    static let jsInjection = """
    (function () {
      if (window.__omeAudioMixJSInstalled) return;
      window.__omeAudioMixJSInstalled = true;
      var statusEl = null, statusCollapsed = false; window.__omeAudioStatus = function (text) { try { if (!document.body) return; if (!statusEl) { statusEl = document.createElement('div'); statusEl.id = 'ome-audio-status'; statusEl.style.cssText = 'position:fixed;left:6px;bottom:64px;z-index:2147483002;background:rgba(0,0,0,.55);color:#fff;font:11px/16px -apple-system,sans-serif;padding:4px 8px;border-radius:12px;width:74vw;height:24px;box-sizing:border-box;overflow:hidden;white-space:nowrap;text-overflow:ellipsis;font-variant-numeric:tabular-nums;cursor:pointer;'; statusEl.title = '點一下收合／展開'; statusEl.addEventListener('click', function () { statusCollapsed = !statusCollapsed; statusEl.textContent = statusCollapsed ? '🎵音樂 ▸' : (statusEl.dataset.full || '🎵音樂共存：檢查中'); }); document.body.appendChild(statusEl); } statusEl.dataset.full = text; if (!statusCollapsed) statusEl.textContent = text; } catch (e) {} }; function postNative(phase) { window.__omePostAudioNative = postNative; try { if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.omeAudioMix) window.webkit.messageHandlers.omeAudioMix.postMessage(phase); } catch (e) {} } function assertType() {
        try { if (navigator.audioSession) navigator.audioSession.type = 'play-and-record'; } catch (e) {}
      }
      assertType();
      if (navigator.mediaDevices && navigator.mediaDevices.getUserMedia &&
          !navigator.mediaDevices.getUserMedia.__omeAudioMixWrapped) { postNative('啟動'); setInterval(function () { assertType(); postNative('巡檢'); }, 2000);
        var originalGUM = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
        var wrappedGUM = function (constraints) { try { window.__omePostAudioNative && window.__omePostAudioNative('取麥前'); } catch (e) {}
          assertType();
          return originalGUM(constraints).then(function (stream) { try { window.__omePostAudioNative && window.__omePostAudioNative('取麥後'); [300, 1000, 2500].forEach(function (ms) { setTimeout(function () { try { window.__omePostAudioNative && window.__omePostAudioNative('取麥後重套'); } catch (e) {} }, ms); }); } catch (e) {}
            assertType();
            return stream;
          });
        };
        wrappedGUM.__omeAudioMixWrapped = true;
        navigator.mediaDevices.getUserMedia = wrappedGUM;
      }
    })();
    """
}

extension AVAudioSession {
    // After method_exchangeImplementations, calling an ome_ selector from
    // inside these bodies invokes the ORIGINAL implementation.

    @objc func ome_setCategory(_ category: AVAudioSession.Category) throws {
        guard AudioMixInterceptor.swizzleSetCategoryEnabled else {
            try ome_setCategory(category)
            return
        }
        do {
            try ome_setCategory(category, options: [.mixWithOthers, .duckOthers])
        } catch {
            NSLog("[ome-audiomix] setCategory(%@) with mix failed (%@), retrying plain",
                  category.rawValue, String(describing: error))
            try ome_setCategory(category)
        }
    }

    @objc func ome_setCategory(_ category: AVAudioSession.Category,
                               options: AVAudioSession.CategoryOptions) throws {
        guard AudioMixInterceptor.swizzleSetCategoryEnabled else {
            try ome_setCategory(category, options: options)
            return
        }
        do {
            try ome_setCategory(category, options: options.union([.mixWithOthers, .duckOthers]))
        } catch {
            NSLog("[ome-audiomix] setCategory(%@, options) with mix failed (%@), retrying original options",
                  category.rawValue, String(describing: error))
            try ome_setCategory(category, options: options)
        }
    }

    @objc func ome_setCategory(_ category: AVAudioSession.Category,
                               mode: AVAudioSession.Mode,
                               options: AVAudioSession.CategoryOptions) throws {
        guard AudioMixInterceptor.swizzleSetCategoryEnabled else {
            try ome_setCategory(category, mode: mode, options: options)
            return
        }
        do {
            try ome_setCategory(category, mode: mode, options: options.union([.mixWithOthers, .duckOthers]))
        } catch {
            NSLog("[ome-audiomix] setCategory(%@, mode:%@, options) with mix failed (%@), retrying original options",
                  category.rawValue, mode.rawValue, String(describing: error))
            try ome_setCategory(category, mode: mode, options: options)
        }
    }

    @objc func ome_setMode(_ mode: AVAudioSession.Mode) throws {
        try ome_setMode(mode)
        if AudioMixInterceptor.swizzleSetModeActiveEnabled {
            AudioMixInterceptor.reapplyPreserving(reason: "setMode")
        }
    }

    @objc func ome_setActive(_ active: Bool) throws {
        try ome_setActive(active)
        if active && AudioMixInterceptor.swizzleSetModeActiveEnabled {
            AudioMixInterceptor.reapplyPreserving(reason: "setActive")
        }
    }

    @objc func ome_setActive(_ active: Bool,
                             options: AVAudioSession.SetActiveOptions) throws {
        // Keep only notifyOthersOnDeactivation; drop anything else that could
        // cut off other apps' audio.
        let filtered = AudioMixInterceptor.swizzleSetModeActiveEnabled
            ? options.intersection([.notifyOthersOnDeactivation])
            : options
        try ome_setActive(active, options: filtered)
        if active && AudioMixInterceptor.swizzleSetModeActiveEnabled {
            AudioMixInterceptor.reapplyPreserving(reason: "setActiveOptions")
        }
    }
}

final class AudioMixMessageHandler: NSObject, WKScriptMessageHandler { static let shared = AudioMixMessageHandler(); func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) { let phase = String(describing: message.body); if phase == "巡檢" { AudioMixInterceptor.reapplyPreserving(reason: phase) } else { AudioMixInterceptor.applyPreset(reason: phase); for delay in [0.3, 1.0, 2.5] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { AudioMixInterceptor.reapplyPreserving(reason: phase + "/重套"); AudioMixInterceptor.pushStatus(to: message.webView) } } }; AudioMixInterceptor.pushStatus(to: message.webView) } } ; extension WKWebView {
    @objc func ome_init(frame: CGRect, configuration: WKWebViewConfiguration) -> WKWebView {
        if AudioMixInterceptor.jsInjectionEnabled {
            configuration.userContentController.add(AutoTalkNativeBackup.shared, name: "omeAutoTalkNative"); configuration.userContentController.add(AudioMixMessageHandler.shared, name: "omeAudioMix"); configuration.userContentController.addUserScript(WKUserScript(
                source: AudioMixInterceptor.jsInjection + AutoTalkStack.jsInjection + RemoteRawAudio.jsInjection + PictureInPictureStack.jsInjection,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false))
        }
        return ome_init(frame: frame, configuration: configuration)
    }
}


// MARK: - Native camera/microphone permission (not web-layer permission)
// The native shell requests camera + microphone access itself at launch via
// AVCaptureDevice.requestAccess (usage descriptions are in Info.plist:
// NSCameraUsageDescription / NSMicrophoneUsageDescription). The WKUIDelegate
// below then grants ome.tv media-capture requests directly, so the web
// page's getUserMedia never shows a web-layer permission prompt and simply
// uses the already-authorized native permission.
enum NativePermissionRequester {
    private static var requested = false
    private static var launchObserver: NSObjectProtocol?
    private static var requestStarted = false

    /// Called from PhoneControlApp.init (earliest launch point). The actual
    /// system prompt is presented after didFinishLaunching so it appears on
    /// a live window; if the app is already active it requests immediately.
    static func requestAtLaunch() {
        guard !requested else { return }
        requested = true
        if UIApplication.shared.applicationState == .active {
            requestCameraThenMicrophone()
        } else {
            launchObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didFinishLaunchingNotification,
                object: nil, queue: .main) { _ in
                if let observer = launchObserver {
                    NotificationCenter.default.removeObserver(observer)
                    launchObserver = nil
                }
                requestCameraThenMicrophone()
            }
            // Stacked fallback in case the notification was already posted.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                requestCameraThenMicrophone()
            }
        }
    }

    private static func requestCameraThenMicrophone() {
        guard !requestStarted else { return }
        requestStarted = true
        NSLog("[ome-permission] native request: camera=%ld microphone=%ld",
              AVCaptureDevice.authorizationStatus(for: .video).rawValue,
              AVCaptureDevice.authorizationStatus(for: .audio).rawValue)
        AVCaptureDevice.requestAccess(for: .video) { cameraGranted in
            NSLog("[ome-permission] camera granted=%@", cameraGranted ? "yes" : "no")
            AVCaptureDevice.requestAccess(for: .audio) { micGranted in
                NSLog("[ome-permission] microphone granted=%@", micGranted ? "yes" : "no")
                // Extra stack: also confirm record permission on the session.
                AVAudioSession.sharedInstance().requestRecordPermission { recordGranted in
                    NSLog("[ome-permission] record permission granted=%@",
                          recordGranted ? "yes" : "no")
                    if micGranted {
                        DispatchQueue.main.async {
                            AudioMixInterceptor.applyPreset(reason: "permissionGranted")
                        }
                    }
                }
            }
        }
    }

    /// Ensures native authorization for the requested capture type, asking
    /// natively (never via the web layer) if it has not been decided yet.
    static func ensureAuthorized(for type: WKMediaCaptureType,
                                 completion: @escaping (Bool) -> Void) {
        var mediaTypes: [AVMediaType] = []
        if type == .camera || type == .cameraAndMicrophone { mediaTypes.append(.video) }
        if type == .microphone || type == .cameraAndMicrophone { mediaTypes.append(.audio) }
        func next(_ index: Int) {
            guard index < mediaTypes.count else { completion(true); return }
            let mediaType = mediaTypes[index]
            switch AVCaptureDevice.authorizationStatus(for: mediaType) {
            case .authorized:
                next(index + 1)
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: mediaType) { granted in
                    DispatchQueue.main.async {
                        if granted { next(index + 1) } else { completion(false) }
                    }
                }
            default:
                NSLog("[ome-permission] native authorization denied/restricted for %@",
                      mediaType.rawValue)
                completion(false)
            }
        }
        next(0)
    }
}

extension WebView.Coordinator {
    // Grant ome.tv (and its subdomains) media capture directly using the
    // native permission; other origins keep the default prompt behaviour.
    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        let host = origin.host.lowercased()
        let isOmeTV = host == "ome.tv" || host.hasSuffix(".ome.tv")
        NSLog("[ome-permission] media capture request host=%@ type=%ld omeTV=%@",
              host, type.rawValue, isOmeTV ? "yes" : "no")
        guard isOmeTV else {
            decisionHandler(.prompt)
            return
        }
        NativePermissionRequester.ensureAuthorized(for: type) { granted in
            NSLog("[ome-permission] ome.tv decision=%@", granted ? "grant" : "deny")
            decisionHandler(granted ? .grant : .deny)
        }
    }
}


// MARK: - Auto-talk stacked delivery + uplink verification
// The existing all-features JS already synthesizes TTS natively (omeSpeak ->
// window.__omePlayTts) and mixes it into its virtual track, but that path
// alone was not reliably reaching the partner and its HUD could not prove
// delivery. This layer stacks on top, independently switchable in its HUD:
//  1. JS: wraps RTCPeerConnection (outer), saves every audio sender, mixes
//     mic + decoded TTS into its own MediaStreamDestination track and
//     replaceTrack()s it onto the senders; verifies with getStats that
//     outbound audio packets/bytes grow and remote-inbound packets rise,
//     showing uplink audio kbps + packet deltas in the HUD. It only claims
//     "partner receiving" when remote-inbound actually increases.
//  2. Native backup: AVSpeechSynthesizer speaks aloud through the speaker
//     with mic input gain maxed, so the mic picks it up and sends it.
//  3. SpeechSynthesis fallback if the native WAV never arrives.
//  4. Repeat playback with adjustable interval, independent switch.
// Switches persist in localStorage (omeAutoTalkStack.*), defaults: stack ON,
// native backup ON, repeat OFF (the panel's own repeat already exists).
final class AutoTalkNativeBackup: NSObject, WKScriptMessageHandler {
    static let shared = AutoTalkNativeBackup()
    private let synthesizer = AVSpeechSynthesizer()

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        let text: String
        if let body = message.body as? [String: Any], let t = body["text"] as? String {
            text = t
        } else if let t = message.body as? String {
            text = t
        } else {
            return
        }
        guard !text.isEmpty else { return }
        NSLog("[ome-autotalk] native aloud backup: %@", text)
        AudioMixInterceptor.applyPreset(reason: "autoTalkNativeBackup")
        let session = AVAudioSession.sharedInstance()
        do {
            try session.overrideOutputAudioPort(.speaker)
        } catch {
            NSLog("[ome-autotalk] speaker override failed: %@", String(describing: error))
        }
        if session.isInputGainSettable {
            do {
                try session.setInputGain(1.0)
            } catch {
                NSLog("[ome-autotalk] setInputGain failed: %@", String(describing: error))
            }
        }
        let utterance = AVSpeechUtterance(string: String(text.prefix(300)))
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-TW")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.volume = 1.0
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        synthesizer.speak(utterance)
    }
}

enum AutoTalkStack {
    static let jsInjection = """
    (function () {
      if (window.__omeAutoTalkStackInstalled) return;
      window.__omeAutoTalkStackInstalled = true;
      function lsGet(k, d) { try { var v = localStorage.getItem(k); return v == null ? d : v; } catch (e) { return d; } }
      function lsSet(k, v) { try { localStorage.setItem(k, v); } catch (e) {} }
      var cfg = {
        enabled: lsGet('omeAutoTalkStack.enabled', '1') === '1',
        nativeBackup: lsGet('omeAutoTalkStack.nativeBackup', '1') === '1',
        repeat: lsGet('omeAutoTalkStack.repeat', '0') === '1',
        intervalSec: Math.max(2, Number(lsGet('omeAutoTalkStack.intervalSec', '10')) || 10)
      };
      var pcs = [], micTrack = null, ctx = null, dest = null, mixBus = null;
      var lastText = '', utteranceSeq = 0, wavArrivedFor = 0, lastRepeatAt = 0;
      var hud = null, hudStatus = null, hudStats = null;
      function setStatus(msg) {
        if (hudStatus) hudStatus.textContent = '🗣️' + msg;
        try { console.log('[ome-autotalk]', msg); } catch (e) {}
      }
      function ensureCtx() {
        if (!ctx) {
          var AC = window.AudioContext || window.webkitAudioContext;
          ctx = new AC();
          dest = ctx.createMediaStreamDestination();
          mixBus = ctx.createGain(); mixBus.gain.value = 1;
          mixBus.connect(dest);
        }
        if (ctx.state === 'suspended') { ctx.resume().catch(function () {}); }
        return ctx;
      }
      function mixedTrack() { ensureCtx(); return dest.stream.getAudioTracks()[0]; }
      var micSource = null, micTrackId = null;
      function attachMic() {
        if (!micTrack || micTrack.readyState !== 'live') return false;
        ensureCtx();
        if (micTrackId === micTrack.id && micSource) return true;
        try { micSource && micSource.disconnect(); } catch (e) {}
        micSource = ctx.createMediaStreamSource(new MediaStream([micTrack]));
        var g = ctx.createGain(); g.gain.value = 1;
        micSource.connect(g); g.connect(mixBus);
        micTrackId = micTrack.id;
        return true;
      }
      function audioSenders() {
        var out = [];
        pcs.forEach(function (pc) {
          try {
            pc.getSenders().forEach(function (s) {
              var kind = (s.track && s.track.kind) || (s.getParameters && s.getParameters().codecs && s.getParameters().codecs[0] && s.getParameters().codecs[0].mimeType || '').split('/')[0];
              if (kind === 'audio') out.push(s);
            });
          } catch (e) {}
        });
        return out;
      }
      function attachToSenders() {
        var track = mixedTrack();
        var senders = audioSenders();
        var jobs = senders.filter(function (s) { return s.track !== track; })
          .map(function (s) { return s.replaceTrack(track).catch(function () {}); });
        return Promise.all(jobs).then(function () {
          var on = audioSenders().filter(function (s) { return s.track === track; }).length;
          return { on: on, total: senders.length };
        });
      }
      function audioStats() {
        var pc = pcs.filter(function (p) { return p.connectionState !== 'closed'; })[0] || pcs[0];
        if (!pc || !pc.getStats) return Promise.resolve(null);
        return pc.getStats().then(function (report) {
          var cur = { packets: 0, bytes: 0, remotePackets: 0, hasRemote: false, audioLevel: 0, totalAudioEnergy: 0, t: Date.now() };
          report.forEach(function (s) {
            var kind = s.kind || s.mediaType;
            if (s.type === 'outbound-rtp' && kind === 'audio') {
              cur.packets += s.packetsSent || 0; cur.bytes += s.bytesSent || 0; if (typeof s.audioLevel === 'number') cur.audioLevel = Math.max(cur.audioLevel, s.audioLevel); cur.totalAudioEnergy += s.totalAudioEnergy || 0;
            }
            if (s.type === 'remote-inbound-rtp' && kind === 'audio') {
              cur.remotePackets += s.packetsReceived || 0; cur.hasRemote = true;
            }
          });
          return cur;
        }).catch(function () { return null; });
      }
      function verifyUplink(before, label) {
        [1000, 2500].forEach(function (ms) {
          setTimeout(function () {
            audioStats().then(function (after) {
              if (!before || !after) { setStatus(label + '：⚠️無法驗證（未宣稱對方收到）'); return; }
              var dPackets = after.packets - before.packets;
              var dBytes = after.bytes - before.bytes;
              var dt = Math.max(0.1, (after.t - before.t) / 1000);
              var kbps = Math.max(0, dBytes * 8 / dt / 1000);
              var dRemote = after.remotePackets - before.remotePackets;
              var verdict = dPackets > 0
                ? (after.hasRemote && dRemote > 0 ? '📦對方接收 +' + dRemote + '（✅已驗證收到）' : '⬆️本機已送出，對方接收未驗證')
                : '❌音訊封包未增長（未送出）';
              var dEnergy = after.totalAudioEnergy - before.totalAudioEnergy; var silent = dEnergy < 0.0001; setStatus(label + '：⬆️上行 ' + kbps.toFixed(1) + ' 千位元/秒，📦封包 +' + dPackets + '，🎤我方音量 ' + before.audioLevel.toFixed(3) + '→' + after.audioLevel.toFixed(3) + '，⚡累計能量 +' + dEnergy.toFixed(5) + (silent ? '（🔇虛擬軌靜音，切原生外放）' : '') + '，' + verdict);
              if ((dPackets <= 0 || silent) && cfg.nativeBackup && lastText) nativeAloud(lastText, silent ? 'virtual-track-silent' : 'uplink-no-growth');
            });
          }, ms);
        });
      }
      function nativeAloud(text, reason) { var nowMs = Date.now(); if (window.__omeLastNativeAt && nowMs - window.__omeLastNativeAt < 6000) return true; window.__omeLastNativeAt = nowMs;
        try {
          if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.omeAutoTalkNative) {
            window.webkit.messageHandlers.omeAutoTalkNative.postMessage({ text: text, reason: reason });
            setStatus('🔊原生外放備援朗讀中，靠麥克風收音送出');
            return true;
          }
        } catch (e) {}
        return false;
      }
      function speechSynthesisFallback(text) {
        try {
          if (!window.speechSynthesis) return false;
          var u = new SpeechSynthesisUtterance(text);
          u.lang = 'zh-TW'; u.volume = 1;
          window.speechSynthesis.cancel();
          window.speechSynthesis.speak(u);
          setStatus('🔊系統語音備援朗讀中，靠麥克風收音送出');
          return true;
        } catch (e) { return false; }
      }
      // Capture peer connections (outer wrap; runs after all-features wrap).
      try {
        var PrevPC = window.RTCPeerConnection;
        if (PrevPC && !PrevPC.__omeAutoTalkWrapped) {
          var WrappedPC = function () {
            var pc = Reflect.construct(PrevPC, arguments, WrappedPC);
            if (pcs.indexOf(pc) === -1) pcs.push(pc);
            return pc;
          };
          WrappedPC.prototype = PrevPC.prototype;
          Object.setPrototypeOf(WrappedPC, PrevPC);
          WrappedPC.__omeAutoTalkWrapped = true;
          window.RTCPeerConnection = WrappedPC;
          if (window.webkitRTCPeerConnection) window.webkitRTCPeerConnection = WrappedPC;
        }
      } catch (e) {}
      // Capture the mic track.
      try {
        var md = navigator.mediaDevices;
        if (md && md.getUserMedia && !md.getUserMedia.__omeAutoTalkWrapped) {
          var prevGUM = md.getUserMedia.bind(md);
          var wrappedGUM = function (constraints) { try { window.__omePostAudioNative && window.__omePostAudioNative('取麥前'); } catch (e) {}
            return prevGUM(constraints).then(function (stream) {
              try {
                var t = stream.getAudioTracks()[0];
                if (t) { micTrack = t; if (cfg.enabled) attachMic(); }
              } catch (e) {}
              return stream;
            });
          };
          wrappedGUM.__omeAutoTalkWrapped = true;
          md.getUserMedia = wrappedGUM;
        }
      } catch (e) {}
      // Observe speak requests so fallbacks/repeat know the text.
      try {
        var mh = window.webkit && window.webkit.messageHandlers;
        if (mh && mh.omeSpeak && !mh.omeSpeak.__omeAutoTalkWrapped) {
          var origSpeak = mh.omeSpeak;
          var wrappedSpeak = {
            __omeAutoTalkWrapped: true,
            postMessage: function (text) {
              lastText = String(text || '');
              var seq = ++utteranceSeq;
              setTimeout(function () {
                if (wavArrivedFor < seq && cfg.enabled) {
                  setStatus('原生合成音檔未到，啟動備援');
                  if (cfg.nativeBackup) nativeAloud(lastText, 'wav-timeout');
                  speechSynthesisFallback(lastText);
                }
              }, 3000);
              return origSpeak.postMessage(text);
            }
          };
          try { mh.omeSpeak = wrappedSpeak; } catch (e) {}
        }
      } catch (e) {}
      // Intercept the synthesized WAV: mix into our track, send, verify.
      var prevPlayTts = window.__omePlayTts;
      window.__omePlayTts = function (b64) {
        wavArrivedFor = utteranceSeq;
        if (!cfg.enabled) { if (prevPlayTts) prevPlayTts(b64); return; }
        try {
          ensureCtx(); attachMic();
          var bin = atob(b64);
          var bytes = new Uint8Array(bin.length);
          for (var i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
          audioStats().then(function (before) {
            return ctx.decodeAudioData(bytes.buffer).then(function (audio) {
              return attachToSenders().then(function (c) {
                var src = ctx.createBufferSource(); src.buffer = audio;
                var g = ctx.createGain(); g.gain.value = 4;
                src.connect(g); g.connect(mixBus); window.__omeTalkPlayingUntil = Date.now() + audio.duration * 1000 + 500;
                src.start();
                setStatus('🗣️語音已混入送出軌（' + audio.duration.toFixed(1) + ' 秒，送出端 ' + c.on + '/' + c.total + '），驗證上行中…');
                if (c.total === 0 && cfg.nativeBackup && lastText) nativeAloud(lastText, 'no-sender');
                verifyUplink(before, '自動講話');
              });
            });
          }).catch(function (e) {
            setStatus('❌語音解碼／送出失敗');
            if (cfg.nativeBackup && lastText) nativeAloud(lastText, 'decode-failed');
            if (prevPlayTts) prevPlayTts(b64);
          });
        } catch (e) {
          setStatus('❌自動講話失敗');
          if (prevPlayTts) prevPlayTts(b64);
        }
      };
      // HUD with independent switches + repeat interval.
      function buildHud() {
        if (hud || !document.body) return;
        hud = document.createElement('div');
        hud.style.cssText = 'position:fixed;right:6px;bottom:140px;z-index:2147483646;background:rgba(0,0,0,.55);color:#fff;font-size:11px;line-height:1.45;padding:4px 8px;border-radius:12px;max-width:74vw;text-align:right;';
        var hudToggle = document.createElement('button'); hudToggle.textContent = '🗣️自動講話 ▾'; hudToggle.style.cssText = 'background:none;border:none;color:#fff;font-size:11px;padding:0;cursor:pointer;'; var hudBody = document.createElement('div'); hudToggle.addEventListener('click', function () { var open = hudBody.style.display === 'none'; hudBody.style.display = open ? 'block' : 'none'; hudToggle.textContent = open ? '🗣️自動講話 ▾' : '🗣️自動講話 ▸'; lsSet('omeTalkHudCollapsed', open ? '0' : '1'); }); if (lsGet('omeTalkHudCollapsed', '0') === '1') { hudBody.style.display = 'none'; hudToggle.textContent = '🗣️自動講話 ▸'; } hud.appendChild(hudToggle); hud.appendChild(hudBody); hudStatus = document.createElement('div');
        hudStatus.style.cssText = 'height:18px;line-height:18px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-variant-numeric:tabular-nums;'; hudStatus.textContent = '⏳待命，送出監控中';
        hudBody.appendChild(hudStatus); hudStats = document.createElement('div'); hudStats.textContent = '🎤我方音量 -- 🔊░░░░░░░░░░ ⚡累計能量 -- ⬆️上行 -- 千位元/秒'; hudStats.style.cssText = 'height:18px;line-height:18px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-variant-numeric:tabular-nums;'; hudBody.appendChild(hudStats);
        function row(label, key) {
          var lab = document.createElement('label');
          lab.style.cssText = 'display:inline-block;margin-right:10px;';
          var cb = document.createElement('input'); cb.type = 'checkbox'; cb.checked = !!cfg[key];
          cb.addEventListener('change', function () {
            cfg[key] = cb.checked;
            lsSet('omeAutoTalkStack.' + key, cb.checked ? '1' : '0');
            setStatus(label + (cb.checked ? ' 開' : ' 關'));
          });
          lab.appendChild(cb); lab.appendChild(document.createTextNode(label));
          hudBody.appendChild(lab);
        }
        row('疊加送出', 'enabled');
        row('原生外放備援', 'nativeBackup');
        row('重複講', 'repeat');
        var lab = document.createElement('label');
        lab.appendChild(document.createTextNode('間隔秒 '));
        var num = document.createElement('input');
        num.type = 'number'; num.min = '2'; num.max = '600'; num.value = cfg.intervalSec;
        num.style.cssText = 'width:56px;';
        num.addEventListener('change', function () {
          cfg.intervalSec = Math.max(2, Number(num.value) || 10);
          lsSet('omeAutoTalkStack.intervalSec', String(cfg.intervalSec));
        });
        lab.appendChild(num); hudBody.appendChild(lab);
        document.body.appendChild(hud);
      }
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', buildHud);
      else buildHud();
      setInterval(buildHud, 2000);
      var lastSample = null; setInterval(function () { audioStats().then(function (cur) { if (!cur || !hudStats) return; var kbps = '--'; if (lastSample && cur.t > lastSample.t) kbps = Math.max(0, (cur.bytes - lastSample.bytes) * 8 / ((cur.t - lastSample.t) / 1000) / 1000).toFixed(1); var playing = window.__omeTalkPlayingUntil && Date.now() < window.__omeTalkPlayingUntil; hudStats.textContent = (playing ? '▶️播放中' : '⏸️平常') + ' 🎤我方音量 ' + cur.audioLevel.toFixed(3) + ' 🔊' + '█'.repeat(Math.round(Math.min(1, cur.audioLevel) * 10)) + '░'.repeat(10 - Math.round(Math.min(1, cur.audioLevel) * 10)) + ' ' + Math.round(cur.audioLevel * 100) + '%，⚡累計能量 ' + cur.totalAudioEnergy.toFixed(5) + '，⬆️上行 ' + kbps + ' 千位元/秒，📦封包 ' + cur.packets; lastSample = cur; }); }, 1000);       // Repeat layer: re-request native synthesis of the last text.
      setInterval(function () {
        if (!cfg.enabled || !cfg.repeat || !lastText) return;
        var t = Date.now();
        if (t - lastRepeatAt < cfg.intervalSec * 1000) return;
        lastRepeatAt = t;
        try {
          var mh = window.webkit && window.webkit.messageHandlers;
          if (mh && mh.omeSpeak) mh.omeSpeak.postMessage(lastText.slice(0, 300));
        } catch (e) {}
      }, 500);
    })();
    """
}


// MARK: - Partner voice: completely unprocessed
// The partner's voice must be heard at its real volume and quality:
//  - remote media elements are forced to volume = 1 and muted = false,
//    unless the user turned on the existing muteRemote switch;
//  - no WebAudio analyser (or any node) is connected to the remote stream
//    here (the all-features code already leaves remoteAnalyser = null);
//  - the native session preset already uses .defaultToSpeaker so playback
//    goes to the loudspeaker;
//  - partner level statistics come from RTCPeerConnection.getStats()
//    inbound-rtp audioLevel / totalAudioEnergy, i.e. the real received
//    values, shown in a small HUD. Nothing here touches the partner's
//    audio samples, gain, EQ or dynamics.
enum RemoteRawAudio {
    static let jsInjection = """
    (function () {
      if (window.__omeRemoteRawInstalled) return;
      window.__omeRemoteRawInstalled = true;
      var pcs = [];
      try {
        var PrevPC = window.RTCPeerConnection;
        if (PrevPC && !PrevPC.__omeRemoteRawWrapped) {
          var WrappedPC = function () {
            var pc = Reflect.construct(PrevPC, arguments, WrappedPC);
            if (pcs.indexOf(pc) === -1) pcs.push(pc);
            return pc;
          };
          WrappedPC.prototype = PrevPC.prototype;
          Object.setPrototypeOf(WrappedPC, PrevPC);
          WrappedPC.__omeRemoteRawWrapped = true;
          window.RTCPeerConnection = WrappedPC;
          if (window.webkitRTCPeerConnection) window.webkitRTCPeerConnection = WrappedPC;
        }
      } catch (e) {}
      function muteRemoteOn() {
        try {
          var s = JSON.parse(localStorage.getItem('omeAllFeatures.settings.v1') || '{}');
          return !!s.muteRemote;
        } catch (e) { return false; }
      }
      function remoteTrackIds() {
        var ids = {};
        pcs.forEach(function (pc) {
          try {
            pc.getReceivers().forEach(function (r) {
              if (r.track && r.track.kind === 'audio') ids[r.track.id] = true;
            });
          } catch (e) {}
        });
        return ids;
      }
      function enforceRawPlayback() {
        var ids = remoteTrackIds();
        var muted = muteRemoteOn();
        try {
          document.querySelectorAll('video,audio').forEach(function (v) {
            var so = v.srcObject;
            if (!so || !so.getAudioTracks) return;
            var isRemote = so.getAudioTracks().some(function (t) { return ids[t.id]; });
            if (!isRemote) return;
            if (v.volume !== 1) v.volume = 1;
            if (v.muted !== muted) v.muted = muted;
          });
        } catch (e) {}
      }
      var hud = null;
      function buildHud() {
        if (hud || !document.body) return;
        hud = document.createElement('div');
        hud.style.cssText = 'position:fixed;right:6px;bottom:108px;z-index:2147483646;background:rgba(0,0,0,.55);color:#fff;font-size:11px;line-height:16px;padding:4px 8px;border-radius:12px;width:74vw;height:24px;box-sizing:border-box;overflow:hidden;white-space:nowrap;text-overflow:ellipsis;font-variant-numeric:tabular-nums;text-align:right;cursor:pointer;';
        hud.title = '點一下收合／展開'; hud.addEventListener('click', function () { hudCollapsedPartner = !hudCollapsedPartner; try { localStorage.setItem('omePartnerHudCollapsed', hudCollapsedPartner ? '1' : '0'); } catch (e) {} if (hudCollapsedPartner) hud.textContent = '🔊對方 ▸'; else updateStats(); }); hud.textContent = hudCollapsedPartner ? '🔊對方 ▸' : '🔊對方音量 ⏳等待連線';
        document.body.appendChild(hud);
      }
      var last = null; var hudCollapsedPartner = false; try { hudCollapsedPartner = localStorage.getItem('omePartnerHudCollapsed') === '1'; } catch (e) {}
      function updateStats() {
        var pc = pcs.filter(function (p) { return p.connectionState !== 'closed'; })[0] || pcs[0];
        if (!hud) return; if (hudCollapsedPartner) { hud.textContent = '🔊對方 ▸'; return; } if (!pc || !pc.getStats) return;
        pc.getStats().then(function (report) {
          var cur = { audioLevel: 0, totalAudioEnergy: 0, packets: 0, bytes: 0, jitter: null, t: Date.now(), found: false };
          report.forEach(function (s) {
            var kind = s.kind || s.mediaType;
            if (s.type === 'inbound-rtp' && kind === 'audio') {
              cur.found = true;
              if (typeof s.audioLevel === 'number') cur.audioLevel = Math.max(cur.audioLevel, s.audioLevel);
              cur.totalAudioEnergy += s.totalAudioEnergy || 0;
              cur.packets += s.packetsReceived || 0;
              cur.bytes += s.bytesReceived || 0;
              if (typeof s.jitter === 'number') cur.jitter = s.jitter;
            }
          });
          if (!cur.found) return;
          var kbps = '--', dEnergy = '--';
          if (last && cur.t > last.t) {
            kbps = Math.max(0, (cur.bytes - last.bytes) * 8 / ((cur.t - last.t) / 1000) / 1000).toFixed(1);
            dEnergy = (cur.totalAudioEnergy - last.totalAudioEnergy).toFixed(5);
          }
          var db = cur.audioLevel > 0.0001 ? (20 * Math.log10(cur.audioLevel)).toFixed(1) + ' 分貝' : '無聲';
          hud.textContent = '🔊對方音量 ' + '█'.repeat(Math.round(Math.min(1, cur.audioLevel) * 10)) + '░'.repeat(10 - Math.round(Math.min(1, cur.audioLevel) * 10)) + ' ' + Math.round(cur.audioLevel * 100) + '%（' +
            cur.audioLevel.toFixed(3) + '，' + db + '）⚡累計能量 +' + dEnergy +
            '/秒 ⬇️下行 ' + kbps + ' 千位元/秒 📦封包 ' + cur.packets +
            (cur.jitter != null ? ' 〰️抖動 ' + Math.round(cur.jitter * 1000) + '毫秒' : '') +
            (muteRemoteOn() ? ' 🔇靜音開' : ' 🔊未靜音') + ' ▾';
          last = cur;
        }).catch(function () {});
      }
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', buildHud);
      else buildHud();
      setInterval(buildHud, 2000);
      setInterval(enforceRawPlayback, 500);
      setInterval(updateStats, 1000);
    })();
    """
}


// MARK: - One-tap Picture in Picture of the partner (real-time, no recording)
// A draggable floating button that snaps to the nearest edge. Tapping it
// calls requestPictureInPicture() on the REMOTE video element (WKWebView
// already sets allowsPictureInPictureMediaPlayback = true), with the iOS
// webkitSetPresentationMode fallback. When the partner switches and the
// remote element/track changes while PiP is active, PiP is re-requested on
// the new element so the source updates with minimal delay. This is the
// live remote stream itself: no screen recording, no re-encode.
enum PictureInPictureStack {
    static let jsInjection = """
    (function () {
      if (window.__omePiPInstalled) return;
      window.__omePiPInstalled = true;
      var pcs = [], btn = null, pipVideo = null; var mode = 'both'; try { mode = localStorage.getItem('omePiP.mode') || 'both'; } catch (e) {} var pressAt = 0;
      try {
        var PrevPC = window.RTCPeerConnection;
        if (PrevPC && !PrevPC.__omePiPWrapped) {
          var WrappedPC = function () {
            var pc = Reflect.construct(PrevPC, arguments, WrappedPC);
            if (pcs.indexOf(pc) === -1) pcs.push(pc);
            return pc;
          };
          WrappedPC.prototype = PrevPC.prototype;
          Object.setPrototypeOf(WrappedPC, PrevPC);
          WrappedPC.__omePiPWrapped = true;
          window.RTCPeerConnection = WrappedPC;
          if (window.webkitRTCPeerConnection) window.webkitRTCPeerConnection = WrappedPC;
        }
      } catch (e) {}
      function remoteVideo() {
        var ids = {};
        pcs.forEach(function (pc) {
          try {
            pc.getReceivers().forEach(function (r) {
              if (r.track && r.track.kind === 'video') ids[r.track.id] = true;
            });
          } catch (e) {}
        });
        var best = null, bestArea = -1;
        document.querySelectorAll('video').forEach(function (v) {
          var so = v.srcObject;
          if (!so || !so.getVideoTracks) return;
          var isRemote = so.getVideoTracks().some(function (t) { return ids[t.id]; });
          if (!isRemote) return;
          var r = v.getBoundingClientRect();
          var area = Math.max(0, r.width) * Math.max(0, r.height);
          if (area > bestArea) { bestArea = area; best = v; }
        });
        return best;
      }
      function setLabel(msg) { if (btn) btn.textContent = msg; }
      function enterPiPElement(video) {
        if (!video) { setLabel('子母：等對方畫面'); return Promise.resolve(false); }
        try { video.disablePictureInPicture = false; video.removeAttribute('disablepictureinpicture'); } catch (e) {}
        pipVideo = video;
        if (video.requestPictureInPicture) {
          return video.requestPictureInPicture().then(function () {
            setLabel('子母開（點關）'); return true;
          }).catch(function (err) {
            return webkitPiP(video, err);
          });
        }
        return Promise.resolve(webkitPiP(video, null));
      }
      function webkitPiP(video, err) {
        try {
          if (video.webkitSupportsPresentationMode &&
              video.webkitSupportsPresentationMode('picture-in-picture')) {
            video.webkitSetPresentationMode('picture-in-picture');
            setLabel('子母開（點關）');
            return true;
          }
        } catch (e) {}
        setLabel('子母失敗' + (err && err.message ? '：' + err.message : ''));
        return false;
      }
      function exitPiP() { drawing = false; try { if (pipWorker) { pipWorker.terminate(); pipWorker = null; } } catch (e) {}
        try {
          if (document.pictureInPictureElement) document.exitPictureInPicture();
          else if (pipVideo && pipVideo.webkitPresentationMode === 'picture-in-picture')
            pipVideo.webkitSetPresentationMode('inline');
        } catch (e) {}
        setLabel('子母畫面');
      }
      function pipActive() {
        return !!document.pictureInPictureElement ||
          (pipVideo && pipVideo.webkitPresentationMode === 'picture-in-picture');
      }
      function localVideo() { var ids = {}; pcs.forEach(function (pc) { try { pc.getSenders().forEach(function (s) { if (s.track && s.track.kind === 'video') ids[s.track.id] = true; }); } catch (e) {} }); var found = null; document.querySelectorAll('video').forEach(function (v) { var so = v.srcObject; if (!found && so && so.getVideoTracks && so.getVideoTracks().some(function (t) { return ids[t.id]; })) found = v; }); return found; }       function drawCover(g, video, x, y, w, h) { if (!video || !video.videoWidth) return; var scale = Math.max(w / video.videoWidth, h / video.videoHeight); var dw = video.videoWidth * scale, dh = video.videoHeight * scale; g.drawImage(video, x + (w - dw) / 2, y + (h - dh) / 2, dw, dh); }       var canvas = null, hiddenVideo = null, drawing = false;       function drawFrame() { if (!drawing) return; var g = canvas.getContext('2d'); g.fillStyle = '#000'; g.fillRect(0, 0, canvas.width, canvas.height); drawCover(g, remoteVideo(), 0, 0, canvas.width, canvas.height); if (mode === 'both') { var lw = Math.round(canvas.width * 0.3), lh = Math.round(lw * 4 / 3); var lx = canvas.width - lw - 16, ly = canvas.height - lh - 16; g.save(); g.beginPath(); g.rect(lx, ly, lw, lh); g.clip(); drawCover(g, localVideo(), lx, ly, lw, lh); g.restore(); g.strokeStyle = '#fff'; g.lineWidth = 4; g.strokeRect(lx, ly, lw, lh); } requestAnimationFrame(drawLoop); }       function enterPiPComposite() { if (mode === 'remote') return enterPiPElement(remoteVideo()); try { if (!canvas) { canvas = document.createElement('canvas'); canvas.width = 720; canvas.height = 1280; } if (!hiddenVideo) { hiddenVideo = document.createElement('video'); hiddenVideo.muted = true; hiddenVideo.playsInline = true; hiddenVideo.style.cssText = 'position:fixed;right:8px;bottom:8px;width:90px;height:160px;opacity:0.01;pointer-events:none;z-index:2147483645;'; document.body.appendChild(hiddenVideo); } if (!canvas.captureStream) { setLabel('不支援合成，改只看對面'); return enterPiPElement(remoteVideo()); } drawing = true; drawFrame(); startDrawTimer(); if (!hiddenVideo.srcObject) hiddenVideo.srcObject = canvas.captureStream(30); var p = hiddenVideo.play(); var start = function () { enterPiPElement(hiddenVideo); }; if (p && p.then) p.then(start).catch(start); else start(); } catch (e) { setLabel('合成子母失敗，改只看對面'); return enterPiPElement(remoteVideo()); } }       function togglePiP() {
        if (pipActive()) exitPiP();
        else enterPiPComposite();
      }
      // Partner switch: if PiP is showing an old element, move it to the new
      // remote element immediately (checked twice a second).
      setInterval(function () {
        if (!pipActive()) return;
        var current = remoteVideo();
        if (current && current !== pipVideo && mode === 'remote') enterPiPElement(current);
      }, 500);
      function buildButton() {
        if (btn || !document.body) return;
        btn = document.createElement('button');
        btn.textContent = mode === 'both' ? '子母雙方' : '子母對面'; btn.title = '點按開關子母，長按切換雙方/只看對面';
        var saved = null;
        try { saved = JSON.parse(localStorage.getItem('omePiP.pos') || 'null'); } catch (e) {}
        var x = saved && typeof saved.x === 'number' ? saved.x : window.innerWidth - 92;
        var y = saved && typeof saved.y === 'number' ? saved.y : Math.round(window.innerHeight * 0.62);
        btn.style.cssText = 'position:fixed;z-index:2147483647;width:76px;height:44px;border-radius:22px;border:none;background:rgba(20,120,255,.92);color:#fff;font-size:14px;box-shadow:0 2px 10px rgba(0,0,0,.4);touch-action:none;left:' + x + 'px;top:' + y + 'px;';
        var dragging = false, moved = false, startX = 0, startY = 0, origX = 0, origY = 0;
        function down(cx, cy) {
          dragging = true; moved = false; startX = cx; startY = cy; pressAt = Date.now();
          origX = btn.offsetLeft; origY = btn.offsetTop;
        }
        function move(cx, cy) {
          if (!dragging) return;
          var dx = cx - startX, dy = cy - startY;
          if (Math.abs(dx) + Math.abs(dy) > 8) moved = true;
          if (!moved) return;
          btn.style.left = Math.max(0, Math.min(window.innerWidth - 76, origX + dx)) + 'px';
          btn.style.top = Math.max(0, Math.min(window.innerHeight - 44, origY + dy)) + 'px';
        }
        function up() {
          if (!dragging) return;
          dragging = false;
          if (!moved) { if (Date.now() - pressAt > 600) { mode = mode === 'both' ? 'remote' : 'both'; try { localStorage.setItem('omePiP.mode', mode); } catch (e) {} setLabel(mode === 'both' ? '子母雙方' : '子母對面'); if (pipActive()) { exitPiP(); setTimeout(function () { enterPiPComposite(); }, 350); } } else togglePiP(); return; }
          // Snap to the nearest horizontal edge (收邊).
          var cx = btn.offsetLeft + 38;
          btn.style.left = (cx < window.innerWidth / 2 ? 6 : window.innerWidth - 82) + 'px';
          try {
            localStorage.setItem('omePiP.pos', JSON.stringify({ x: btn.offsetLeft, y: btn.offsetTop }));
          } catch (e) {}
        }
        btn.addEventListener('touchstart', function (e) { var t = e.touches[0]; down(t.clientX, t.clientY); }, { passive: true });
        btn.addEventListener('touchmove', function (e) { var t = e.touches[0]; move(t.clientX, t.clientY); e.preventDefault(); }, { passive: false });
        btn.addEventListener('touchend', function (e) { e.preventDefault(); up(); }, { passive: false });
        btn.addEventListener('mousedown', function (e) { down(e.clientX, e.clientY); });
        window.addEventListener('mousemove', function (e) { move(e.clientX, e.clientY); });
        window.addEventListener('mouseup', up);
        document.body.appendChild(btn);
      }
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', buildButton);
      else buildButton();
      setInterval(buildButton, 2000);
    })();
    """
}
