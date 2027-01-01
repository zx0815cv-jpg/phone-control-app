# OmeTV 偽原生版 v1（分支 ome-pseudo-native）

連線與畫面：ome.tv 網頁（WKWebView），保留包裝版全部功能（雙方子母、中文圖示統計角落固定、換人秒數自填、滑動切人、優質平衡畫質、簡短版本串）。

原生部分（App/PseudoNative.swift）：
- 相機：AVCaptureSession 720p30 前鏡頭（可翻轉），原生權限請求。
- 麥克風：AVAudioEngine tap 原生抓取；AVAudioSession playAndRecord + mixWithOthers + duckOthers + defaultToSpeaker + allowBluetooth，學 LINE 視訊不搶音樂、壓低其他。
- 原生聲卡增益滑桿（0–4x，PCM 增益＋限幅，另設硬體 inputGain 上限）。
- 原生自動講話朗讀：AVSpeechSynthesizer.write 產生 PCM 直接混入送出音軌，不經喇叭；包裝版既有自動講話仍在下游疊加。

橋接（疊加多方法；研究結論）：iOS 無公開虛擬相機/麥克風裝置注入 API，也無法把原生 WebRTC 軌塞進網頁 RTCPeerConnection。最佳可行橋接：
1. getUserMedia 攔截回傳虛擬 MediaStream（canvas.captureStream 影像軌 + AudioContext MediaStreamDestination 音訊軌）。
2. 原生影像幀（JPEG 15fps 推送）繪入 canvas，軌道 30fps；sender 參數 maxBitrate 2.5Mbps、maxFramerate 30。
3. 原生麥克風 PCM（Float32）排程混入目的地；朗讀 PCM 另一增益節點混入。
4. RTCPeerConnection 攔截收集連線，週期 replaceTrack 影像 sender 為虛擬軌。
5. enumerateDevices 補虛擬裝置；權限被拒或面板停用時退回原始 getUserMedia。

未驗證：實機相機/麥克風同時原生抓取與網頁連線、對方實際收到原生影音、音樂共存、幀率與延遲，皆待實機測試。CI 僅驗證編譯與 IPA 產出。
