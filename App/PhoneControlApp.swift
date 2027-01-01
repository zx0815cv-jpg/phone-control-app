import SwiftUI
import AVFoundation
import AVKit
import WebRTC

// 原生 OmeTV 客戶端（非網頁包裝）。信令端點依安卓 605122 公開程式碼所見：
// point-of-entry.com 大廳、api.ometv.chat 配對、STUN/TURN。訊息格式：三字母代碼 + JSON。
// 未做指紋偽造、封禁繞過或裝置偽裝；未真機驗證前不宣稱配對成功。

@main
struct PhoneControlApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}

enum Signal {
    static func encode(_ code: String, _ payload: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        return code + (String(data: data, encoding: .utf8) ?? "{}")
    }
    static func decode(_ text: String) -> (String, [String: Any]) {
        guard text.count >= 3 else { return (text, [:]) }
        let code = String(text.prefix(3))
        let rest = String(text.dropFirst(3))
        if let d = rest.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { return (code, obj) }
        return (code, ["raw": rest])
    }
}

final class CallEngine: NSObject, ObservableObject {
    @Published var status = "尚未連線"
    @Published var chat: [String] = []
    @Published var statsText = "統計：尚無資料"
    @Published var logText = ""
    @Published var mediaVersion = 0

    let remoteContainer = UIView()
    let localContainer = UIView()
    private let remoteRenderer = RTCMTLVideoView(frame: .zero)
    private let localRenderer = RTCMTLVideoView(frame: .zero)
    private var factory: RTCPeerConnectionFactory!
    private var pc: RTCPeerConnection?
    private var capturer: RTCCameraVideoCapturer?
    private var localVideo: RTCVideoTrack?
    private var localAudio: RTCAudioTrack?
    private var audioSource: RTCAudioSource?
    private var remoteVideo: RTCVideoTrack?
    private var remoteAudio: RTCAudioTrack?
    private var lobby: URLSessionWebSocketTask?
    private var chatWS: URLSessionWebSocketTask?
    private var iceServers: [RTCIceServer] = [RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"])]
    private var statsTimer: Timer?
    private var nextWork: DispatchWorkItem?
    private var pip: AVPictureInPictureController?
    private let synth = AVSpeechSynthesizer()
    private var greeted = false

    override init() {
        super.init()
        RTCInitializeSSL()
        factory = RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory())
        for (box, view) in [(remoteContainer, remoteRenderer), (localContainer, localRenderer)] {
            box.backgroundColor = .black
            view.videoContentMode = .scaleAspectFill
            view.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(view)
            NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: box.leadingAnchor), view.trailingAnchor.constraint(equalTo: box.trailingAnchor), view.topAnchor.constraint(equalTo: box.topAnchor), view.bottomAnchor.constraint(equalTo: box.bottomAnchor)])
        }
    }

    func log(_ s: String) {
        NSLog("[OmeNative] %@", s)
        DispatchQueue.main.async { self.logText = String((s + "\n" + self.logText).prefix(4000)) }
    }
    private func setStatus(_ s: String) { DispatchQueue.main.async { self.status = s }; log(s) }

    // MARK: 權限與音訊（原生）
    func requestPermissions(_ done: @escaping () -> Void) {
        AVCaptureDevice.requestAccess(for: .video) { _ in
            AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { done() } }
        }
    }
    private func setupAudioSession() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playAndRecord, mode: .videoChat, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetooth])
        try? s.setActive(true)
        let rtc = RTCAudioSession.sharedInstance()
        rtc.lockForConfiguration()
        let cfg = RTCAudioSessionConfiguration.webRTC()
        cfg.category = AVAudioSession.Category.playAndRecord.rawValue
        cfg.categoryOptions = [.mixWithOthers, .defaultToSpeaker, .allowBluetooth]
        cfg.mode = AVAudioSession.Mode.videoChat.rawValue
        try? rtc.setConfiguration(cfg, active: true)
        rtc.unlockForConfiguration()
    }

    // MARK: 本地媒體（AVCapture + WebRTC，優質平衡 640x480/24fps）
    private func setupLocalMedia() {
        guard localVideo == nil else { return }
        let audioConstraints = RTCMediaConstraints(mandatoryConstraints: ["googEchoCancellation": "true", "googNoiseSuppression": "true", "googAutoGainControl": "true"], optionalConstraints: nil)
        audioSource = factory.audioSource(with: audioConstraints)
        applyMicGain()
        localAudio = factory.audioTrack(with: audioSource!, trackId: "audio0")
        let videoSource = factory.videoSource()
        videoSource.adaptOutputFormat(toWidth: 640, height: 480, fps: 24)
        localVideo = factory.videoTrack(with: videoSource, trackId: "video0")
        localVideo?.add(localRenderer)
        let cap = RTCCameraVideoCapturer(delegate: videoSource)
        capturer = cap
        if let device = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == .front }) ?? RTCCameraVideoCapturer.captureDevices().first {
            let formats = RTCCameraVideoCapturer.supportedFormats(for: device)
            let chosen = formats.min(by: { a, b in
                let da = CMVideoFormatDescriptionGetDimensions(a.formatDescription)
                let db = CMVideoFormatDescriptionGetDimensions(b.formatDescription)
                return abs(Int(da.width) - 640) + abs(Int(da.height) - 480) < abs(Int(db.width) - 640) + abs(Int(db.height) - 480)
            })
            if let f = chosen { cap.startCapture(with: device, format: f, fps: 24) }
        }
        DispatchQueue.main.async { self.mediaVersion += 1 }
    }

    func applyMicGain() {
        // 內建聲卡增益只套用自己的麥克風來源，不放大對面聲音。
        let gain = UserDefaults.standard.object(forKey: "micGain") as? Double ?? 1.0
        audioSource?.volume = gain
    }
    func applyRemoteMute() {
        let muted = UserDefaults.standard.bool(forKey: "remoteMuted")
        remoteAudio?.isEnabled = !muted
    }

    // MARK: PeerConnection
    private func makePeerConnection() {
        pc?.close(); pc = nil; greeted = false
        let config = RTCConfiguration()
        config.iceServers = iceServers
        config.sdpSemantics = .unifiedPlan
        config.rtcpMuxPolicy = .require
        config.iceTransportPolicy = .all
        let constraints = RTCMediaConstraints(mandatoryConstraints: ["OfferToReceiveAudio": "true", "OfferToReceiveVideo": "true"], optionalConstraints: nil)
        pc = factory.peerConnection(with: config, constraints: constraints, delegate: self)
        if let a = localAudio { pc?.add(a, streamIds: ["stream0"]) }
        if let v = localVideo { pc?.add(v, streamIds: ["stream0"]) }
        applyBalancedBitrate()
    }
    private func applyBalancedBitrate() {
        guard let sender = pc?.senders.first(where: { $0.track?.kind == "video" }) else { return }
        let params = sender.parameters
        for enc in params.encodings { enc.maxBitrateBps = NSNumber(value: 800_000); enc.maxFramerate = NSNumber(value: 24) }
        sender.parameters = params
    }
    private func createOffer() {
        guard let pc else { return }
        let c = RTCMediaConstraints(mandatoryConstraints: ["OfferToReceiveAudio": "true", "OfferToReceiveVideo": "true"], optionalConstraints: nil)
        pc.offer(for: c) { [weak self] sdp, err in
            guard let self, let sdp else { self?.log("offer 失敗 \(String(describing: err))") ; return }
            pc.setLocalDescription(sdp) { e in if let e { self.log("setLocal 失敗 \(e)") } }
            self.send("WRD", ["type": "offer", "sdp": sdp.sdp])
        }
    }

    // MARK: 信令
    private func ws(_ urlString: String) -> URLSessionWebSocketTask? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.setValue("https://ometv.chat", forHTTPHeaderField: "Origin")
        let task = URLSession.shared.webSocketTask(with: req)
        task.resume()
        return task
    }
    func start() {
        requestPermissions { [weak self] in
            guard let self else { return }
            self.setupAudioSession(); self.setupLocalMedia(); self.makePeerConnection()
            self.setStatus("連線大廳 point-of-entry.com…")
            self.lobby = self.ws("wss://point-of-entry.com/ws")
            if let lobby = self.lobby { self.receive(lobby, isChat: false) }
            // 大廳 handshake 後登入並請求 TURN 憑證
            self.sendLobby("LOG", ["platform": "ios"])
            self.sendLobby("GTC", [:])
            self.scheduleAutoNext()
            self.startStats()
        }
    }
    func stop() {
        nextWork?.cancel(); statsTimer?.invalidate()
        lobby?.cancel(with: .normalClosure, reason: nil); chatWS?.cancel(with: .normalClosure, reason: nil)
        lobby = nil; chatWS = nil; pc?.close(); pc = nil
        setStatus("已停止")
    }
    func next() {
        send("NXT", [:])
        makePeerConnection()
        send("NCR", [:]); send("CGD", [:])
        createOffer(); scheduleAutoNext()
        setStatus("已送出 NXT，尋找下一位…")
    }
    func sendChat(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        send("CHT", ["text": t, "message": t])
        DispatchQueue.main.async { self.chat.append("我：\(t)") }
    }
    private func sendLobby(_ code: String, _ payload: [String: Any]) { lobby?.send(.string(Signal.encode(code, payload))) { [weak self] e in if let e { self?.log("大廳送出 \(code) 失敗 \(e)") } } }
    private func send(_ code: String, _ payload: [String: Any]) {
        let msg = Signal.encode(code, payload)
        log("送出 \(code)")
        if let chatWS { chatWS.send(.string(msg)) { [weak self] e in if let e { self?.log("送出 \(code) 失敗 \(e)") } } }
        else { sendLobby(code, payload) }
    }
    private func receive(_ task: URLSessionWebSocketTask, isChat: Bool) {
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text): self.handle(text, isChat: isChat)
                case .data(let data): if let t = String(data: data, encoding: .utf8) { self.handle(t, isChat: isChat) }
                @unknown default: break
                }
                self.receive(task, isChat: isChat)
            case .failure(let e): self.log("WebSocket 中斷 \(e.localizedDescription)")
            }
        }
    }
    private func findString(_ obj: Any, keys: [String]) -> String? {
        if let d = obj as? [String: Any] {
            for k in keys { if let v = d[k] as? String, !v.isEmpty { return v } }
            for v in d.values { if let r = findString(v, keys: keys) { return r } }
        } else if let a = obj as? [Any] {
            for v in a { if let r = findString(v, keys: keys) { return r } }
        }
        return nil
    }
    private func connectChat(addr: String) {
        guard chatWS == nil else { return }
        var url = addr
        if url.hasPrefix("//") { url = "wss:" + url }
        else if !url.contains("://") { url = "wss://" + url }
        setStatus("取得 ChatAddr，連線配對伺服器…")
        chatWS = ws(url)
        if let chatWS { receive(chatWS, isChat: true) }
        send("NCR", [:]); send("CGD", [:]); send("GTC", [:])
        createOffer()
    }
    private func handle(_ text: String, isChat: Bool) {
        let (code, payload) = Signal.decode(text)
        log("收到 \(code) \(String(text.prefix(160)))")
        if let addr = findString(payload, keys: ["ChatAddr", "chatAddr", "chat_addr", "addr", "url"]),
           addr.contains("ometv") || addr.contains("point-of-entry") || addr.contains("/ws") {
            connectChat(addr: addr)
        }
        switch code {
        case "WRD": handleRemoteSDP(payload)
        case "ICE": handleRemoteICE(payload)
        case "CHT":
            if let t = findString(payload, keys: ["text", "message", "msg"]) {
                DispatchQueue.main.async { self.chat.append("對方：\(t)") }
            }
        case "TUC", "GTC": handleTurn(payload)
        case "LOG", "NCR", "CGD": setStatus("信令 \(code) 已回應，等待配對…")
        default: break
        }
    }
    private func handleRemoteSDP(_ payload: [String: Any]) {
        guard let sdpText = findString(payload, keys: ["sdp"]), let pc else { return }
        let typeText = findString(payload, keys: ["type"]) ?? "offer"
        let type: RTCSdpType = typeText == "answer" ? .answer : .offer
        let remote = RTCSessionDescription(type: type, sdp: sdpText)
        pc.setRemoteDescription(remote) { [weak self] err in
            guard let self else { return }
            if let err { self.log("setRemote 失敗 \(err)"); return }
            if type == .offer {
                let c = RTCMediaConstraints(mandatoryConstraints: ["OfferToReceiveAudio": "true", "OfferToReceiveVideo": "true"], optionalConstraints: nil)
                pc.answer(for: c) { sdp, e in
                    guard let sdp else { self.log("answer 失敗 \(String(describing: e))"); return }
                    pc.setLocalDescription(sdp) { _ in }
                    self.send("WRD", ["type": "answer", "sdp": sdp.sdp])
                }
            }
            self.maybeGreet()
        }
    }
    private func handleRemoteICE(_ payload: [String: Any]) {
        guard let cand = findString(payload, keys: ["candidate", "sdp"]), let pc else { return }
        let mid = findString(payload, keys: ["sdpMid", "mid"])
        var index: Int32 = 0
        if let n = payload["sdpMLineIndex"] as? NSNumber { index = n.int32Value }
        pc.add(RTCIceCandidate(sdp: cand, sdpMLineIndex: index, sdpMid: mid)) { [weak self] e in if let e { self?.log("ICE 加入失敗 \(e)") } }
    }
    private func handleTurn(_ payload: [String: Any]) {
        guard let url = findString(payload, keys: ["turn", "urls", "url"]), url.hasPrefix("turn") else { return }
        let user = findString(payload, keys: ["username", "user"])
        let cred = findString(payload, keys: ["credential", "password", "cred"])
        iceServers.append(RTCIceServer(urlStrings: [url], username: user, credential: cred))
        log("已取得 TURN 憑證（TUC/GTC），下次重建連線套用")
    }
    private func maybeGreet() {
        guard !greeted, UserDefaults.standard.bool(forKey: "autoSpeak") else { return }
        greeted = true
        let phrase = UserDefaults.standard.string(forKey: "greeting") ?? "你好"
        sendChat(phrase)
        let u = AVSpeechUtterance(string: phrase); u.voice = AVSpeechSynthesisVoice(language: "zh-TW")
        synth.speak(u)
    }
    private func scheduleAutoNext() {
        nextWork?.cancel()
        let secs = UserDefaults.standard.integer(forKey: "nextSeconds")
        guard secs > 0 else { return }
        let work = DispatchWorkItem { [weak self] in self?.next() }
        nextWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(secs), execute: work)
    }

    // MARK: 子母畫面（系統 PiP）
    func startPiP() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { setStatus("此裝置不支援子母畫面"); return }
        let vc = AVPictureInPictureVideoCallViewController()
        let view = RTCMTLVideoView(frame: .zero)
        view.videoContentMode = .scaleAspectFill
        view.translatesAutoresizingMaskIntoConstraints = false
        vc.view.addSubview(view)
        NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: vc.view.leadingAnchor), view.trailingAnchor.constraint(equalTo: vc.view.trailingAnchor), view.topAnchor.constraint(equalTo: vc.view.topAnchor), view.bottomAnchor.constraint(equalTo: vc.view.bottomAnchor)])
        remoteVideo?.add(view)
        let source = AVPictureInPictureController.ContentSource(activeVideoCallSourceView: remoteContainer, contentViewController: vc)
        pip = AVPictureInPictureController(contentSource: source)
        pip?.canStartPictureInPictureAutomaticallyFromInline = true
        pip?.startPictureInPicture()
    }

    // MARK: 中文統計
    private func startStats() {
        statsTimer?.invalidate()
        statsTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, let pc = self.pc else { return }
            pc.statistics { report in
                var lines: [String] = []
                for s in report.statistics.values {
                    if s.type == "inbound-rtp", let kind = s.values["kind"] as? String {
                        let bytes = (s.values["bytesReceived"] as? NSNumber)?.intValue ?? 0
                        let lost = (s.values["packetsLost"] as? NSNumber)?.intValue ?? 0
                        lines.append("接收\(kind == "video" ? "影像" : "聲音")：\(bytes / 1024) KB，遺失封包 \(lost)")
                    }
                    if s.type == "candidate-pair", (s.values["nominated"] as? NSNumber)?.boolValue == true {
                        let rtt = (s.values["currentRoundTripTime"] as? NSNumber)?.doubleValue ?? 0
                        lines.append(String(format: "往返延遲：%.0f 毫秒", rtt * 1000))
                    }
                }
                DispatchQueue.main.async { self.statsText = lines.isEmpty ? "統計：連線中，尚無媒體資料" : "統計：" + lines.joined(separator: "；") }
            }
        }
    }
}

extension CallEngine: RTCPeerConnectionDelegate {
    func peerConnection(_ pc: RTCPeerConnection, didChange stateChanged: RTCSignalingState) { log("信令狀態 \(stateChanged.rawValue)") }
    func peerConnection(_ pc: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ pc: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ pc: RTCPeerConnection) {}
    func peerConnection(_ pc: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        setStatus("ICE 狀態：\(newState.rawValue)")
        if newState == .connected || newState == .completed { maybeGreet() }
    }
    func peerConnection(_ pc: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ pc: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        send("ICE", ["candidate": candidate.sdp, "sdpMLineIndex": candidate.sdpMLineIndex, "sdpMid": candidate.sdpMid ?? ""])
    }
    func peerConnection(_ pc: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ pc: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
    func peerConnection(_ pc: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams: [RTCMediaStream]) {
        if let track = rtpReceiver.track as? RTCVideoTrack { remoteVideo = track; track.add(remoteRenderer) }
        if let track = rtpReceiver.track as? RTCAudioTrack { remoteAudio = track; applyRemoteMute() }
        DispatchQueue.main.async { self.mediaVersion += 1 }
    }
}

struct VideoBox: UIViewRepresentable {
    let view: UIView
    func makeUIView(context: Context) -> UIView { view }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

struct ContentView: View {
    @StateObject private var engine = CallEngine()
    @State private var draft = ""
    @AppStorage("remoteMuted") private var remoteMuted = false
    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Text(engine.status).font(.headline).multilineTextAlignment(.center)
                ZStack(alignment: .bottomTrailing) {
                    VideoBox(view: engine.remoteContainer).frame(height: 360).clipShape(RoundedRectangle(cornerRadius: 12))
                    VideoBox(view: engine.localContainer).frame(width: 110, height: 150).clipShape(RoundedRectangle(cornerRadius: 10)).padding(8)
                }
                Text(engine.statsText).font(.footnote).foregroundStyle(.secondary)
                HStack {
                    Button("開始配對") { engine.start() }.buttonStyle(.borderedProminent)
                    Button("下一位") { engine.next() }.buttonStyle(.bordered)
                    Button("停止") { engine.stop() }.buttonStyle(.bordered)
                    Button("子母畫面") { engine.startPiP() }.buttonStyle(.bordered)
                }
                Toggle("關閉對面聲音", isOn: $remoteMuted).onChange(of: remoteMuted) { _, _ in engine.applyRemoteMute() }
                List(engine.chat, id: \.self) { Text($0) }.frame(height: 90)
                HStack {
                    TextField("輸入聊天訊息", text: $draft).textFieldStyle(.roundedBorder)
                    Button("送出") { engine.sendChat(draft); draft = "" }
                }
                NavigationLink("功能設定") { SettingsView(engine: engine) }
            }
            .padding()
            .navigationTitle("OmeTV 原生版")
        }
    }
}

struct SettingsView: View {
    @ObservedObject var engine: CallEngine
    @AppStorage("autoSpeak") private var autoSpeak = false
    @AppStorage("greeting") private var greeting = "你好"
    @AppStorage("micGain") private var micGain = 1.0
    @AppStorage("remoteMuted") private var remoteMuted = false
    @AppStorage("nextSeconds") private var nextSeconds = 0
    var body: some View {
        Form {
            Section("自動講話") {
                Toggle("配對後自動打招呼", isOn: $autoSpeak)
                TextField("招呼內容", text: $greeting)
            }
            Section("聲音") {
                Text("自己麥克風增益（只放大自己）：\(micGain, specifier: "%.1f") 倍")
                Slider(value: $micGain, in: 0...3, step: 0.1).onChange(of: micGain) { _, _ in engine.applyMicGain() }
                Toggle("關閉對面聲音", isOn: $remoteMuted).onChange(of: remoteMuted) { _, _ in engine.applyRemoteMute() }
            }
            Section("換人") {
                HStack { Text("自動換人秒數（0 為關閉）"); Spacer(); TextField("秒", value: $nextSeconds, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 80) }
            }
            Section("畫質") { Text("優質平衡：640×480、24fps、影像上限 800 kbps") }
            Section("中文統計") { Text(engine.statsText) }
            Section("除錯紀錄") { Text(engine.logText).font(.caption.monospaced()) }
        }
        .navigationTitle("功能設定")
    }
}
