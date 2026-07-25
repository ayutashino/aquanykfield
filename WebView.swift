import SwiftUI
import WebKit
import CoreLocation
import Speech
import AVFoundation

/// HTMLプロトタイプ(index.html)を表示するWKWebViewラッパー。
/// - GPS: navigator.geolocation をネイティブ(CoreLocation)に差し替え。
///   file:// 由来の位置情報制限を回避し、watchPosition(GPSログ)も動く。
/// - Excel/JSONダウンロード: WKDownload で受けて共有シートを表示。
/// - alert/confirm: WKUIDelegate でネイティブダイアログ表示。
struct WebView: UIViewRepresentable {

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let ucc = WKUserContentController()
        ucc.add(context.coordinator, name: "location")
        ucc.add(context.coordinator, name: "speech")
        ucc.addUserScript(WKUserScript(
            source: Self.locationShim,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        config.userContentController = ucc

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.scrollView.bounces = false
        context.coordinator.webView = webView

        if let url = Bundle.main.url(forResource: "index", withExtension: "html") {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    /// navigator.geolocation をネイティブブリッジに置き換えるJS(ページ読み込み前に注入)
    static let locationShim = """
    (function () {
      var watchers = {};
      var nextId = 1;
      var pending = [];

      window.__nativeLocationUpdate = function (lat, lng, acc, ts) {
        var pos = { coords: { latitude: lat, longitude: lng, accuracy: acc }, timestamp: ts || Date.now() };
        Object.keys(watchers).forEach(function (id) {
          try { watchers[id].success(pos); } catch (e) {}
        });
        pending.forEach(function (cb) { try { cb.success(pos); } catch (e) {} });
        pending = [];
      };

      window.__nativeLocationError = function (msg) {
        var err = { code: 2, message: msg, POSITION_UNAVAILABLE: 2 };
        Object.keys(watchers).forEach(function (id) {
          if (watchers[id].error) try { watchers[id].error(err); } catch (e) {}
        });
        pending.forEach(function (cb) { if (cb.error) try { cb.error(err); } catch (e) {} });
        pending = [];
      };

      var native = {
        getCurrentPosition: function (success, error, opts) {
          pending.push({ success: success, error: error });
          window.webkit.messageHandlers.location.postMessage({ type: 'getCurrent' });
        },
        watchPosition: function (success, error, opts) {
          var id = nextId++;
          watchers[id] = { success: success, error: error };
          window.webkit.messageHandlers.location.postMessage({ type: 'startWatch' });
          return id;
        },
        clearWatch: function (id) {
          delete watchers[id];
          if (Object.keys(watchers).length === 0) {
            window.webkit.messageHandlers.location.postMessage({ type: 'stopWatch' });
          }
        }
      };
      Object.defineProperty(navigator, 'geolocation', { value: native, configurable: true });
    })();
    """

    // MARK: - Coordinator

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate,
                             WKScriptMessageHandler, CLLocationManagerDelegate, WKDownloadDelegate {

        weak var webView: WKWebView?
        private let locationManager = CLLocationManager()
        private var watching = false
        private var downloadedFileURL: URL?

        private static let deniedMessage =
            "位置情報が許可されていません。iPhoneの 設定 > プライバシーとセキュリティ > 位置情報サービス > FieldLog で「このAppの使用中」を選んでください。"

        /// バックグラウンド中に受信した位置(画面復帰時にまとめてJSへ流す)
        private var buffered: [(lat: Double, lng: Double, acc: Double, ts: Double)] = []
        private var lastRecordedAt: Date?

        override init() {
            super.init()
            locationManager.delegate = self
            locationManager.desiredAccuracy = kCLLocationAccuracyBest
            locationManager.pausesLocationUpdatesAutomatically = false
            locationManager.activityType = .otherNavigation
            NotificationCenter.default.addObserver(
                self, selector: #selector(appDidBecomeActive),
                name: UIApplication.didBecomeActiveNotification, object: nil
            )
        }

        deinit { NotificationCenter.default.removeObserver(self) }

        @objc private func appDidBecomeActive() { flushBuffer() }

        /// Background Modes(location)がプロジェクトに設定されているか
        private var hasBackgroundLocationMode: Bool {
            (Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String])?
                .contains("location") ?? false
        }

        // MARK: 位置情報ブリッジ

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let type = body["type"] as? String else { return }

            if message.name == "speech" {
                if type == "start" {
                    // JSから渡された生物名辞書を認識ヒント(contextualStrings)に設定
                    if let vocab = body["vocab"] as? [String] {
                        contextualVocab = Array(vocab.prefix(600))
                    } else {
                        contextualVocab = []
                    }
                    startSpeech()
                } else { stopSpeech() }
                return
            }
            guard message.name == "location" else { return }

            let status = locationManager.authorizationStatus
            if status == .notDetermined {
                locationManager.requestWhenInUseAuthorization()
            } else if status == .denied || status == .restricted {
                sendLocationError(Self.deniedMessage)
                return
            }
            switch type {
            case "getCurrent":
                if !watching { locationManager.requestLocation() }
            case "startWatch":
                watching = true
                if hasBackgroundLocationMode {
                    locationManager.allowsBackgroundLocationUpdates = true
                    locationManager.showsBackgroundLocationIndicator = true
                }
                locationManager.startUpdatingLocation()
            case "stopWatch":
                watching = false
                if hasBackgroundLocationMode {
                    locationManager.allowsBackgroundLocationUpdates = false
                }
                locationManager.stopUpdatingLocation()
            default:
                break
            }
        }

        private func sendLocationError(_ message: String) {
            let safe = message
                .replacingOccurrences(of: "\\", with: " ")
                .replacingOccurrences(of: "'", with: " ")
            DispatchQueue.main.async {
                self.webView?.evaluateJavaScript("window.__nativeLocationError('\(safe)');")
            }
        }

        func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
            guard let loc = locations.last else { return }
            // 記録中は5秒間隔に間引き(バックグラウンドで貯まりすぎないように)
            if watching, let last = lastRecordedAt, Date().timeIntervalSince(last) < 5 { return }
            lastRecordedAt = Date()
            buffered.append((
                lat: loc.coordinate.latitude,
                lng: loc.coordinate.longitude,
                acc: loc.horizontalAccuracy,
                ts: loc.timestamp.timeIntervalSince1970 * 1000 // 取得時刻を保持
            ))
            DispatchQueue.main.async { self.flushBuffer() }
        }

        /// フォアグラウンドならバッファをJSへ流す(スリープ中はJSが止まるため貯めておく)
        private func flushBuffer() {
            guard UIApplication.shared.applicationState == .active,
                  let webView = webView, !buffered.isEmpty else { return }
            let points = buffered
            buffered.removeAll()
            for p in points {
                let js = "window.__nativeLocationUpdate(\(p.lat), \(p.lng), \(p.acc), \(p.ts));"
                webView.evaluateJavaScript(js)
            }
        }

        func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
            if let clError = error as? CLError {
                switch clError.code {
                case .locationUnknown:
                    return // 一時的にGPSを捕捉できないだけ。CoreLocationが再試行するので無視
                case .denied:
                    sendLocationError(Self.deniedMessage)
                    return
                default:
                    break
                }
            }
            sendLocationError(error.localizedDescription)
        }

        func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
            // 許可ダイアログでOKした直後に、記録中なら自動で再開
            let status = manager.authorizationStatus
            if watching, status == .authorizedWhenInUse || status == .authorizedAlways {
                locationManager.startUpdatingLocation()
            }
        }

        // MARK: 音声入力(SFSpeechRecognizer)

        private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "ja-JP"))
        private let audioEngine = AVAudioEngine()
        private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
        private var recognitionTask: SFSpeechRecognitionTask?
        private var contextualVocab: [String] = [] // 音声認識ヒント(生物名辞書)

        private func jsEscape(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "'", with: "\\'")
                .replacingOccurrences(of: "\n", with: " ")
        }

        /// 文字列(漢字混じり)のカタカナ読みを推定して返す。
        /// CFStringTokenizerでローマ字転写を取り、カタカナへ変換する(生物名照合の精度向上用)。
        private func kanaReading(_ text: String) -> String {
            let cf = text as CFString
            let full = CFRangeMake(0, CFStringGetLength(cf))
            let tokenizer = CFStringTokenizerCreate(kCFAllocatorDefault, cf, full,
                                                    kCFStringTokenizerUnitWordBoundary, CFLocaleCreate(kCFAllocatorDefault, CFLocaleIdentifier("ja" as CFString)))
            var romaji = ""
            var type = CFStringTokenizerAdvanceToNextToken(tokenizer)
            while type.rawValue != 0 {
                if let attr = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription),
                   let s = attr as? String {
                    romaji += s + " "
                }
                type = CFStringTokenizerAdvanceToNextToken(tokenizer)
            }
            if romaji.trimmingCharacters(in: .whitespaces).isEmpty { return "" }
            let m = NSMutableString(string: romaji) as CFMutableString
            CFStringTransform(m, nil, kCFStringTransformLatinKatakana, false)
            return (m as String).replacingOccurrences(of: " ", with: "")
        }

        private func speechJS(_ js: String) {
            DispatchQueue.main.async { self.webView?.evaluateJavaScript(js) }
        }

        private func startSpeech() {
            SFSpeechRecognizer.requestAuthorization { [weak self] status in
                guard let self else { return }
                guard status == .authorized else {
                    self.speechJS("window.__speechError('音声認識が許可されていません。設定 > FieldLog で音声認識を許可してください。');")
                    return
                }
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    guard granted else {
                        self.speechJS("window.__speechError('マイクが許可されていません。設定 > FieldLog でマイクを許可してください。');")
                        return
                    }
                    DispatchQueue.main.async { self.beginRecognition() }
                }
            }
        }

        private func beginRecognition() {
            guard let recognizer = speechRecognizer, recognizer.isAvailable else {
                speechJS("window.__speechError('音声認識を利用できません(機種または言語設定の制限)。');")
                return
            }
            stopSpeechInternal() // 念のため既存セッションを掃除
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.record, mode: .measurement, options: .duckOthers)
                try session.setActive(true, options: .notifyOthersOnDeactivation)

                let request = SFSpeechAudioBufferRecognitionRequest()
                request.shouldReportPartialResults = true
                if recognizer.supportsOnDeviceRecognition {
                    request.requiresOnDeviceRecognition = true // 対応機種なら圏外(沖)でも動作
                }
                if !contextualVocab.isEmpty {
                    request.contextualStrings = contextualVocab // 生物名(和名)を認識しやすくする
                }
                recognitionRequest = request

                let inputNode = audioEngine.inputNode
                let format = inputNode.outputFormat(forBus: 0)
                inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                    request.append(buffer)
                }
                audioEngine.prepare()
                try audioEngine.start()

                recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                    guard let self else { return }
                    if let result {
                        let raw = result.bestTranscription.formattedString
                        let text = self.jsEscape(raw)
                        let reading = self.jsEscape(self.kanaReading(raw)) // 漢字の読み(かな)を併送し、生物名照合の精度を上げる
                        self.speechJS("window.__speechResult('\(text)', \(result.isFinal), '\(reading)');")
                        if result.isFinal {
                            self.stopSpeechInternal()
                            self.speechJS("window.__speechEnded();")
                        }
                    }
                    if error != nil {
                        self.stopSpeechInternal()
                        self.speechJS("window.__speechEnded();")
                    }
                }
            } catch {
                stopSpeechInternal()
                speechJS("window.__speechError('\(jsEscape(error.localizedDescription))');")
            }
        }

        private func stopSpeech() {
            stopSpeechInternal()
            speechJS("window.__speechEnded();")
        }

        private func stopSpeechInternal() {
            if audioEngine.isRunning {
                audioEngine.stop()
                audioEngine.inputNode.removeTap(onBus: 0)
            }
            recognitionRequest?.endAudio()
            recognitionTask?.cancel()
            recognitionRequest = nil
            recognitionTask = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }

        // MARK: ダウンロード(Excel出力・JSONバックアップ)

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if navigationAction.shouldPerformDownload {
                decisionHandler(.download)
            } else if navigationAction.request.url?.scheme == "blob" {
                decisionHandler(.download)
            } else {
                decisionHandler(.allow)
            }
        }

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationResponse: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
        }

        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            download.delegate = self
        }

        func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
            download.delegate = self
        }

        func download(_ download: WKDownload,
                      decideDestinationUsing response: URLResponse,
                      suggestedFilename: String,
                      completionHandler: @escaping (URL?) -> Void) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(suggestedFilename)
            try? FileManager.default.removeItem(at: url)
            downloadedFileURL = url
            completionHandler(url)
        }

        func downloadDidFinish(_ download: WKDownload) {
            guard let url = downloadedFileURL else { return }
            DispatchQueue.main.async { self.presentShareSheet(for: url) }
        }

        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            print("Download failed: \(error.localizedDescription)")
        }

        private func presentShareSheet(for url: URL) {
            guard let rootVC = Self.topViewController() else { return }
            let activityVC = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            if let popover = activityVC.popoverPresentationController {
                popover.sourceView = rootVC.view
                popover.sourceRect = CGRect(x: rootVC.view.bounds.midX, y: rootVC.view.bounds.midY, width: 0, height: 0)
                popover.permittedArrowDirections = []
            }
            rootVC.present(activityVC, animated: true)
        }

        private static func topViewController() -> UIViewController? {
            let scene = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
            var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
            while let presented = top?.presentedViewController { top = presented }
            return top
        }

        // MARK: JSダイアログ(alert / confirm / prompt)

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            guard let vc = Self.topViewController() else { completionHandler(); return }
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
            vc.present(alert, animated: true)
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            guard let vc = Self.topViewController() else { completionHandler(false); return }
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel) { _ in completionHandler(false) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
            vc.present(alert, animated: true)
        }

        func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                     defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (String?) -> Void) {
            guard let vc = Self.topViewController() else { completionHandler(nil); return }
            let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel) { _ in completionHandler(nil) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
                completionHandler(alert.textFields?.first?.text)
            })
            vc.present(alert, animated: true)
        }

        // window.open(写真の拡大表示など)は同じWebView内で開く
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }
    }
}
