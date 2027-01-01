import SwiftUI
import WebKit
import UIKit
import AVFoundation
import CoreImage

// MARK: - OmeTV 偽原生版 v1
// 連線與畫面仍由 ome.tv 網頁 (WKWebView) 負責；相機/麥克風改由原生抓取，
// 再餵進網頁連線。iOS 沒有公開的虛擬相機/虛擬麥克風裝置注入 API，
// 也無法把原生 WebRTC 軌直接塞進網頁的 RTCPeerConnection，因此疊加多方法：
//  1) getUserMedia 攔截：回傳虛擬 MediaStream（canvas.captureStream 影像軌
//     + AudioContext MediaStreamDestination 音訊軌），ome.tv 以為拿到裝置。
//  2) 原生影像：AVCaptureSession -> JPEG 幀 -> JS canvas 繪製 -> 影像軌送出。
//  3) 原生音訊：AVAudioEngine 麥克風 tap -> Float32 PCM -> JS 混音目的地；
//     既有包裝版聲卡/自動講話的 replaceTrack 仍在下游照常運作。
//  4) RTCPeerConnection 攔截：收集連線，週期把 video sender 換成虛擬影像軌，
//     並設優質平衡參數（720p30、2.5Mbps 上限）。
//  5) enumerateDevices 補上虛擬裝置標籤；權限被拒或停用時退回原始 getUserMedia。
//  6) 原生朗讀：AVSpeechSynthesizer.write 產生 PCM 直接混入送出音軌（不經喇叭）。

extension WKWebView {
    @objc func ome_pseudo_init(frame: CGRect, configuration: WKWebViewConfiguration) -> WKWebView {
        configuration.userContentController.add(PseudoNative.shared, name: "omePseudoNative")
        configuration.userContentController.addUserScript(WKUserScript(
            source: PseudoNative.jsInjection, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let webView = ome_pseudo_init(frame: frame, configuration: configuration)
        PseudoNative.shared.attach(webView)
        return webView
    }
}

final class PseudoNative: NSObject, ObservableObject, WKScriptMessageHandler, AVCaptureVideoDataOutputSampleBufferDelegate {
    static let shared = PseudoNative()
    @Published var enabled = true
    @Published var status = "🎥偽原生：待啟動"
    @Published var gain: Double = 1.0 { didSet { applyGain() } }
    @Published var remoteSound = true { didSet { pushState() } }; @Published var talkText = "你好"

    private var installed = false
    private var webViews: [WeakWebView] = []
    private let captureSession = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let videoQueue = DispatchQueue(label: "ome.pseudo.video")
    private let ciContext = CIContext(options: nil)
    private var currentInput: AVCaptureDeviceInput?
    private var position: AVCaptureDevice.Position = .front
    private let audioEngine = AVAudioEngine()
    private var tapInstalled = false
    private var lastFrameAt = Date.distantPast
    private let synthesizer = AVSpeechSynthesizer()
    private var denied = false

    private final class WeakWebView { weak var value: WKWebView?; init(_ v: WKWebView) { value = v } }

    static func install() { shared.installOnce() }

    private func installOnce() {
        guard !installed else { return }
        installed = true
        // 疊在既有 AudioMixInterceptor 的 WKWebView swizzle 之上（呼叫順序在其後）。
        if let orig = class_getInstanceMethod(WKWebView.self, #selector(WKWebView.init(frame:configuration:))),
           let swiz = class_getInstanceMethod(WKWebView.self, #selector(WKWebView.ome_pseudo_init(frame:configuration:))) {
            method_exchangeImplementations(orig, swiz)
            NSLog("[ome-pseudo] WKWebView init swizzled")
        }
        configureAudioSession(reason: "install")
    }

    func attach(_ webView: WKWebView) {
        webViews.removeAll { $0.value == nil }
        if !webViews.contains(where: { $0.value === webView }) { webViews.append(WeakWebView(webView)) }
    }

    // MARK: 音訊工作階段（學 LINE 視訊：不搶音樂）
    func configureAudioSession(reason: String) {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default,
                                    options: [.mixWithOthers, .duckOthers, .defaultToSpeaker, .allowBluetooth])
            try session.setPreferredSampleRate(48000)
            try session.setPreferredIOBufferDuration(0.02)
            try session.setActive(true, options: [])
            NSLog("[ome-pseudo] audio session %@ (%@)", session.category.rawValue, reason)
        } catch {
            NSLog("[ome-pseudo] audio session FAILED %@: %@", reason, String(describing: error))
        }
    }

    private func applyGain() {
        let session = AVAudioSession.sharedInstance()
        if session.isInputGainSettable {
            try? session.setInputGain(Float(min(1.0, max(0.0, gain))))
        }
        pushJS("window.__omeNativeGain && window.__omeNativeGain(\(gain))")
    }

    // MARK: 啟停與原生權限
    func setEnabled(_ on: Bool) {
        enabled = on
        pushState()
        if on { start() } else { stop(); setStatus("🎥偽原生：已停用（退回網頁取裝置）") }
    }

    func start() {
        guard enabled else { return }
        configureAudioSession(reason: "start")
        requestPermissions { [weak self] granted in
            guard let self else { return }
            if !granted {
                self.denied = true
                self.setStatus("🎥偽原生：相機/麥克風權限被拒，退回網頁")
                self.pushState()
                return
            }
            self.denied = false
            self.startVideo()
            self.startAudio()
            self.pushState()
        }
    }

    private func requestPermissions(_ done: @escaping (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .video) { videoOK in
            AVCaptureDevice.requestAccess(for: .audio) { audioOK in
                DispatchQueue.main.async { done(videoOK && audioOK) }
            }
        }
    }

    func stop() {
        if captureSession.isRunning { captureSession.stopRunning() }
        if tapInstalled { audioEngine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        if audioEngine.isRunning { audioEngine.stop() }
        pushState()
    }

    // MARK: 原生相機 AVCaptureSession（720p30 優質平衡）
    private func startVideo() {
        videoQueue.async { [weak self] in
            guard let self else { return }
            if self.captureSession.isRunning { return }
            self.captureSession.beginConfiguration()
            if self.captureSession.canSetSessionPreset(.hd1280x720) {
                self.captureSession.sessionPreset = .hd1280x720
            }
            if self.currentInput == nil {
                self.addCameraInput(position: self.position)
            }
            self.videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            self.videoOutput.alwaysDiscardsLateVideoFrames = true
            self.videoOutput.setSampleBufferDelegate(self, queue: self.videoQueue)
            if self.captureSession.canAddOutput(self.videoOutput) {
                self.captureSession.addOutput(self.videoOutput)
            }
            if let connection = self.videoOutput.connection(with: .video) {
                connection.videoOrientation = .portrait
                if connection.isVideoStabilizationSupported {
                    connection.preferredVideoStabilizationMode = .auto
                }
            }
            self.captureSession.commitConfiguration()
            self.captureSession.startRunning()
            DispatchQueue.main.async { self.setStatus("🎥偽原生：原生相機＋麥克風送出中") }
        }
    }

    private func addCameraInput(position: AVCaptureDevice.Position) {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: device) else { return }
        if captureSession.canAddInput(input) {
            captureSession.addInput(input)
            currentInput = input
            self.position = position
            if (try? device.lockForConfiguration()) != nil {
                let frame = CMTime(value: 1, timescale: 30)
                if device.activeFormat.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }) {
                    device.activeVideoMinFrameDuration = frame
                    device.activeVideoMaxFrameDuration = frame
                }
                device.unlockForConfiguration()
            }
        }
    }

    func flipCamera() {
        let next: AVCaptureDevice.Position = (position == .front) ? .back : .front
        videoQueue.async { [weak self] in
            guard let self else { return }
            self.captureSession.beginConfiguration()
            if let old = self.currentInput { self.captureSession.removeInput(old); self.currentInput = nil }
            self.addCameraInput(position: next)
            if let connection = self.videoOutput.connection(with: .video) {
                connection.videoOrientation = .portrait
            }
            self.captureSession.commitConfiguration()
            DispatchQueue.main.async { self.pushState() }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = Date()
        guard now.timeIntervalSince(lastFrameAt) >= 1.0 / 15.0 else { return } // 15fps 推送，軌道 30fps
        lastFrameAt = now
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        var image = CIImage(cvPixelBuffer: pixelBuffer)
        let width = image.extent.width
        if width > 540 {
            let scale = 540.0 / width
            image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        guard let cgImage = ciContext.createCGImage(image, from: image.extent),
              let jpeg = UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.55) else { return }
        let b64 = jpeg.base64EncodedString()
        pushJS("window.__omeNativeFrame && window.__omeNativeFrame('data:image/jpeg;base64,\(b64)')")
    }

    // MARK: 原生麥克風 AVAudioEngine tap -> PCM 混入網頁
    private func startAudio() {
        guard !audioEngine.isRunning else { return }
        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { return }
        if tapInstalled { input.removeTap(onBus: 0) }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            guard let self, let channel = buffer.floatChannelData?[0] else { return }
            let count = Int(buffer.frameLength)
            guard count > 0 else { return }
            var floats = [Float](repeating: 0, count: count)
            let g = Float(self.gain)
            for i in 0..<count {
                floats[i] = max(-1.0, min(1.0, channel[i] * g)) // 原生聲卡增益＋限幅
            }
            self.sendPCM(floats, sampleRate: format.sampleRate, kind: "mic")
        }
        tapInstalled = true
        audioEngine.prepare()
        do { try audioEngine.start() } catch {
            setStatus("🎥偽原生：麥克風引擎失敗 \(error.localizedDescription)")
        }
    }

    private func sendPCM(_ floats: [Float], sampleRate: Double, kind: String) {
        guard !floats.isEmpty else { return }
        let data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        let b64 = data.base64EncodedString()
        pushJS("window.__omeNativePCM && window.__omeNativePCM('\(b64)', \(Int(sampleRate)), '\(kind)')")
    }

    // MARK: 原生自動講話朗讀混入（PCM 直混，不經喇叭）
    func speak(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        configureAudioSession(reason: "speak")
        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-TW")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.volume = 1.0
        var sent = false
        synthesizer.write(utterance) { [weak self] buffer in
            guard let self, let pcm = buffer as? AVAudioPCMBuffer,
                  let channel = pcm.floatChannelData?[0], pcm.frameLength > 0 else { return }
            sent = true
            let floats = Array(UnsafeBufferPointer(start: channel, count: Int(pcm.frameLength)))
            self.sendPCM(floats, sampleRate: pcm.format.sampleRate, kind: "tts")
        }
        setStatus(sent ? "🗣️偽原生朗讀：混入送出中" : "🗣️偽原生朗讀：已送出（等音訊緩衝）")
    }

    // MARK: JS 橋接
    private func setStatus(_ text: String) {
        DispatchQueue.main.async { self.status = text }
        NSLog("[ome-pseudo] %@", text)
    }

    private func pushState() {
        let js = "window.__omeNativeState && window.__omeNativeState({enabled:\(enabled),denied:\(denied),mirrored:\(position == .front),remoteSound:\(remoteSound)})"
        pushJS(js)
    }

    private func pushJS(_ js: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.webViews.removeAll { $0.value == nil }
            for box in self.webViews {
                guard let webView = box.value else { continue }
                if let host = webView.url?.host, host != "ome.tv", !host.hasSuffix(".ome.tv") { continue }
                webView.evaluateJavaScript(js, completionHandler: nil)
            }
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let action = body["action"] as? String else { return }
        switch action {
        case "start": start()
        case "stop": stop()
        case "flip": flipCamera()
        case "speak": speak(body["text"] as? String ?? "")
        case "gain": if let v = body["value"] as? Double { gain = v }
        default: break
        }
    }

    static let jsInjection = #"""
    (function () {
      'use strict';
      if (window.__omePseudoInstalled) return;
      window.__omePseudoInstalled = true;
      var host = (location.hostname || '').toLowerCase();
      var isOme = host === 'ome.tv' || host.slice(-7) === '.ome.tv';
      var state = { enabled: true, denied: false, mirrored: true, remoteSound: true };
      var canvas = null, ctx = null, stream = null, actx = null, dest = null;
      var micGain = null, ttsGain = null, nextMic = 0, nextTts = 0, lastFrame = 0;
      var pcs = [];
      function post(action, extra) {
        try {
          var body = { action: action };
          if (extra) { for (var k in extra) body[k] = extra[k]; }
          window.webkit.messageHandlers.omePseudoNative.postMessage(body);
        } catch (e) {}
      }
      function ensure() {
        if (stream) return stream;
        canvas = document.createElement('canvas');
        canvas.width = 720; canvas.height = 1280;
        ctx = canvas.getContext('2d');
        ctx.fillStyle = '#111'; ctx.fillRect(0, 0, canvas.width, canvas.height);
        ctx.fillStyle = '#fff'; ctx.font = '36px sans-serif';
        ctx.fillText('偽原生相機啟動中…', 40, 640);
        var AC = window.AudioContext || window.webkitAudioContext;
        actx = new AC({ sampleRate: 48000 });
        dest = actx.createMediaStreamDestination();
        micGain = actx.createGain(); micGain.gain.value = 1; micGain.connect(dest);
        ttsGain = actx.createGain(); ttsGain.gain.value = 1; ttsGain.connect(dest);
        stream = new MediaStream();
        if (canvas.captureStream) {
          canvas.captureStream(30).getVideoTracks().forEach(function (t) { stream.addTrack(t); });
        }
        dest.stream.getAudioTracks().forEach(function (t) { stream.addTrack(t); });
        return stream;
      }
      window.__omeNativeState = function (s) { if (s) { for (var k in s) state[k] = s[k]; } };
      window.__omeNativeGain = function (v) { ensure(); if (micGain) micGain.gain.value = 1; };
      window.__omeNativeFrame = function (url) {
        ensure();
        var img = new Image();
        img.onload = function () {
          lastFrame = Date.now();
          ctx.save();
          if (state.mirrored) { ctx.translate(canvas.width, 0); ctx.scale(-1, 1); }
          ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
          ctx.restore();
        };
        img.src = url;
      };
      window.__omeNativePCM = function (b64, sampleRate, kind) {
        ensure();
        if (actx.state === 'suspended') { actx.resume(); }
        var bin = atob(b64);
        var bytes = new Uint8Array(bin.length);
        for (var i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
        var floats = new Float32Array(bytes.buffer);
        if (!floats.length) return;
        var buffer = actx.createBuffer(1, floats.length, sampleRate || 48000);
        buffer.copyToChannel(floats, 0);
        var source = actx.createBufferSource();
        source.buffer = buffer;
        source.connect(kind === 'tts' ? ttsGain : micGain);
        var now = actx.currentTime + 0.03;
        if (kind === 'tts') {
          nextTts = Math.max(nextTts, now);
          source.start(nextTts); nextTts += buffer.duration;
        } else {
          if (nextMic < now || nextMic > now + 0.5) nextMic = now;
          source.start(nextMic); nextMic += buffer.duration;
        }
      };
      var md = navigator.mediaDevices;
      if (isOme && md && md.getUserMedia && !md.getUserMedia.__omePseudo) {
        var originalGUM = md.getUserMedia.bind(md);
        var wrappedGUM = function (constraints) {
          if (state.enabled && !state.denied) {
            post('start');
            ensure();
            if (actx && actx.state === 'suspended') { actx.resume(); }
            var wantVideo = !constraints || constraints.video !== false;
            var wantAudio = !constraints || constraints.audio !== false;
            var out = new MediaStream();
            stream.getTracks().forEach(function (t) {
              if ((t.kind === 'video' && wantVideo) || (t.kind === 'audio' && wantAudio)) out.addTrack(t);
            });
            return Promise.resolve(out);
          }
          return originalGUM(constraints);
        };
        wrappedGUM.__omePseudo = true;
        md.getUserMedia = wrappedGUM;
        if (md.enumerateDevices && !md.enumerateDevices.__omePseudo) {
          var originalEnum = md.enumerateDevices.bind(md);
          var wrappedEnum = function () {
            return originalEnum().then(function (devices) {
              return devices.concat([
                { deviceId: 'ome-pseudo-camera', groupId: 'ome-pseudo', kind: 'videoinput', label: '偽原生相機' },
                { deviceId: 'ome-pseudo-mic', groupId: 'ome-pseudo', kind: 'audioinput', label: '偽原生麥克風' }
              ]);
            }).catch(function () {
              return [
                { deviceId: 'ome-pseudo-camera', groupId: 'ome-pseudo', kind: 'videoinput', label: '偽原生相機' },
                { deviceId: 'ome-pseudo-mic', groupId: 'ome-pseudo', kind: 'audioinput', label: '偽原生麥克風' }
              ];
            });
          };
          wrappedEnum.__omePseudo = true;
          md.enumerateDevices = wrappedEnum;
        }
      }
      var OriginalPC = window.RTCPeerConnection;
      if (isOme && OriginalPC && !OriginalPC.__omePseudo) {
        var WrappedPC = function (config) {
          var pc = new OriginalPC(config);
          pcs.push(pc);
          return pc;
        };
        WrappedPC.prototype = OriginalPC.prototype;
        try { Object.setPrototypeOf(WrappedPC, OriginalPC); } catch (e) {}
        WrappedPC.__omePseudo = true;
        window.RTCPeerConnection = WrappedPC;
        if (window.webkitRTCPeerConnection) window.webkitRTCPeerConnection = WrappedPC;
      }
      function applyRemoteSound(){try{document.querySelectorAll('video,audio').forEach(function(el){var s=el.srcObject;if(!s||!s.getAudioTracks)return;var local=false;if(stream){var ids=stream.getTracks().map(function(t){return t.id;});local=s.getTracks().some(function(t){return ids.indexOf(t.id)>=0;});}if(!local){el.muted=!state.remoteSound;el.volume=state.remoteSound?1:0;}});}catch(e){}try{pcs.forEach(function(pc){pc.getReceivers().forEach(function(r){if(r.track&&r.track.kind==='audio')r.track.enabled=state.remoteSound;});});}catch(e){}} window.__omeRemoteSound=function(v){state.remoteSound=!!v;applyRemoteSound();}; setInterval(function () { applyRemoteSound();
        if (!isOme || !state.enabled) return;
        ensure();
        var videoTrack = stream.getVideoTracks()[0];
        if (!videoTrack) return;
        pcs = pcs.filter(function (pc) { return pc.connectionState !== 'closed'; });
        pcs.forEach(function (pc) {
          try {
            pc.getSenders().forEach(function (sender) {
              if (!sender.track || sender.track.kind !== 'video') return;
              if (sender.track !== videoTrack) { sender.replaceTrack(videoTrack).catch(function () {}); }
              try {
                var params = sender.getParameters();
                if (params.encodings && params.encodings[0]) {
                  params.encodings[0].maxBitrate = 2500000;
                  params.encodings[0].maxFramerate = 30;
                  sender.setParameters(params).catch(function () {});
                }
              } catch (e) {}
            });
          } catch (e) {}
        });
      }, 1000);
      window.__omePseudoStatus = function () {
        return { enabled: state.enabled, denied: state.denied,
                 lastFrameAgeMs: lastFrame ? Date.now() - lastFrame : -1, pcs: pcs.length };
      };
    })();
    """#
}

// MARK: - 原生控制面板（固定左上、固定尺寸，不推擠統計角落）
struct PseudoNativePanel: View {
    @ObservedObject private var native = PseudoNative.shared
    @State private var expanded = true
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("偽原生 v1").font(.caption.bold())
                Toggle("", isOn: Binding(get: { native.enabled },
                                          set: { native.setEnabled($0) }))
                    .labelsHidden().scaleEffect(0.8)
                Button(expanded ? "收合" : "展開") { expanded.toggle() }
                    .font(.caption)
            }
            if expanded {
                Text(native.status)
                    .font(.caption2).lineLimit(2)
                    .frame(width: 210, height: 28, alignment: .leading); HStack(spacing: 6) { Text(native.remoteSound ? "🔊對面聲音：開" : "🔇對面聲音：關（對方仍聽得到我）").font(.caption2); Toggle("", isOn: $native.remoteSound).labelsHidden().scaleEffect(0.8) }.frame(width: 210, alignment: .leading)
                HStack(spacing: 6) {
                    Text("🎚️增益").font(.caption2)
                    Slider(value: $native.gain, in: 0...4, step: 0.1)
                    Text(String(format: "%.1fx", native.gain))
                        .font(.caption2).frame(width: 36, alignment: .trailing)
                }.frame(width: 210)
                HStack(spacing: 6) {
                    TextField("朗讀文字", text: $native.talkText)
                        .font(.caption).textFieldStyle(.roundedBorder)
                    Button("🗣️朗讀") { native.speak(native.talkText) }.font(.caption)
                    Button("🔄鏡頭") { native.flipCamera() }.font(.caption)
                }.frame(width: 210)
            }
        }
        .padding(8)
        .background(Color.black.opacity(0.55))
        .foregroundColor(.white)
        .cornerRadius(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 44).padding(.leading, 8)
        .onAppear { native.start() }
    }
}
