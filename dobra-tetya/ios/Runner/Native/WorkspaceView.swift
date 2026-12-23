import Flutter
import UIKit
import WebKit
import CoreLocation
import AVFoundation

final class WorkspaceFactory: NSObject, FlutterPlatformViewFactory {
    #if DEBUG
    static weak var latestViewForTests: WorkspaceView?
    #endif
    private let messenger: FlutterBinaryMessenger
    init(messenger: FlutterBinaryMessenger) { self.messenger = messenger; super.init() }
    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }
    func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
        let workspace=WorkspaceView(frame: frame, id: viewId, args: args as? [String: Any], messenger: messenger)
        #if DEBUG
        Self.latestViewForTests=workspace
        #endif
        return workspace
    }
}

// WKUserContentController retains handlers. Weak relay avoids retaining the whole view.
private final class ScriptRelay: NSObject, WKScriptMessageHandler {
    weak var owner: WorkspaceView?
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        owner?.receive(message)
    }
}

final class WorkspaceView: NSObject, FlutterPlatformView, WKNavigationDelegate, WKUIDelegate, CLLocationManagerDelegate {
    private var childDocumentID=UUID()
    private var childMode=false
    private let web: WKWebView
    private let channel: FlutterMethodChannel
    private let relay: ScriptRelay
    private let location = CLLocationManager()
    private let sampleLocation = CLLocationManager()
    private var loading = false
    private var failed = false
    private var started = false
    private var switched = false
    private var initialNavigation = true
    private var usableDocument = false
    private var lastMainMethod = "GET"
    private var recoveryTask: DispatchWorkItem?
    private var recoveryAttempt = 0
    private var generation = 0
    private var pendingExternalNavigation: URL?
    private var backgroundConsentUID: Int?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var userHint: Int?
    private var tracking = false
    private var singleFix = false
    private var promptOpen = false
    private var permissionRequested = false
    private var interval: TimeInterval = 30
    private var sampleSchedule = GeoSampleSchedule()
    private var probePending = false
    private var probeStarted: TimeInterval = 0
    private var receivedFixes = 0
    private var validFixes = 0
    private var storedFixes = 0
    private var lastReceived: TimeInterval?
    private var lastAccuracy: Double?
    private var geoReason = "idle"
    private var lastDiagnostic: TimeInterval = -100
    private var fixTimeout: Timer?
    private lazy var geoSession = GeoSession(cookies: web.configuration.websiteDataStore.httpCookieStore)
    private var geoPolicy: GeoPolicy?
    private var policyIssued: TimeInterval = 0
    private var lastPolicyRequest: TimeInterval = -100
    private var policyBusy = false
    private var pendingFix=GeoFixBuffer()
    private var policyTimer: Timer?
    private var foregroundObserver: NSObjectProtocol?
    private var backgroundObserver: NSObjectProtocol?
    private var pendingLocationAction: (() -> Void)?

    init(frame: CGRect, id: Int64, args: [String: Any]?, messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "ru.tyotya.ios/webview/\(id)", binaryMessenger: messenger)
        relay = ScriptRelay()
        let config = WKWebViewConfiguration()
        config.applicationNameForUserAgent = "DobraTetyaIOS/1.1.66"
        config.websiteDataStore = .default() // persistent WK cookie jar; no copying credentials into preferences.
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.allowsInlineMediaPlayback = true
        if let path = Bundle.main.path(forResource: "bridge", ofType: "js"),
           let template = try? String(contentsOfFile: path, encoding: .utf8) {
            let version = (args?["version"] as? String ?? "1.1.66")
            // Version originates from the app, never remote input.
            let safeVersion = version.filter { $0.isNumber || $0 == "." }
            config.userContentController.addUserScript(WKUserScript(
                source: BridgeConfiguration.script(template,version:safeVersion,
                    background:(Bundle.main.object(forInfoDictionaryKey:"UIBackgroundModes") as? [String])?.contains("location") == true,
                    push:PushHub.shared.configured),
                injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        for name in ["DobraTeyaGeo", "DobraTeyaService", "DobraTeyaSound", "DobraTeyaChild"] {
            config.userContentController.add(relay, name: name)
        }
        web = WKWebView(frame: frame, configuration: config)
        super.init()
        relay.owner = self
        PushHub.shared.attach(cookies:config.websiteDataStore.httpCookieStore)
        PushHub.shared.navigate = { [weak self] url in self?.load(url) }
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.isOpaque = false
        web.backgroundColor = UIColor(red: 0.984, green: 0.902, blue: 0.890, alpha: 1)
        sampleLocation.delegate = self
        sampleLocation.desiredAccuracy = kCLLocationAccuracyBest
        sampleLocation.pausesLocationUpdatesAutomatically = false
        sampleLocation.showsBackgroundLocationIndicator = true
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.distanceFilter = kCLDistanceFilterNone
        location.activityType = .automotiveNavigation
        location.pausesLocationUpdatesAutomatically = false
        location.showsBackgroundLocationIndicator = true
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self = self else { result(nil); return }
            switch call.method {
            case "start":
                if !self.started {
                    self.started = true
                    self.childMode=(call.arguments as? [String:Any])?["child"] as? Bool ?? false
                    self.load(self.childMode ? URL(string:"/child-account.php",relativeTo:OriginPolicy.primary)!.absoluteURL : OriginPolicy.primary)
                }
                result(nil)
            case "retry": self.switched = false; self.initialNavigation = true; self.load(OriginPolicy.primary); result(nil)
            case "presentationCachePath":
                result(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("dt-presentation").path)
            case "settings": self.showNativeSettings(); result(nil)
            case "back": if self.web.canGoBack { self.web.goBack() }; result(nil)
            default: result(FlutterMethodNotImplemented)
            }
        }
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            self.singleFix = false; self.pendingLocationAction = nil; self.fixTimeout?.invalidate()
            if self.backgroundEligible { self.beginNetworkTaskIfNeeded(); self.refreshPolicy(force: true) }
            else { self.stopLocation() }
        }
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.completePermissionActionIfActive()
            self?.startPolicyLoop()
        }
    }

    deinit {
        recoveryTask?.cancel()
        if let observer = backgroundObserver { NotificationCenter.default.removeObserver(observer) }
        if let observer = foregroundObserver { NotificationCenter.default.removeObserver(observer) }
        policyTimer?.invalidate()
        geoSession.cancel()
        fixTimeout?.invalidate()
        location.stopUpdatingLocation(); sampleLocation.stopUpdatingLocation()
        channel.setMethodCallHandler(nil)
    }

    func view() -> UIView { web }
    #if DEBUG
    var dartStartedNativeViewForTests: Bool { started && web.window != nil }
    func showNativeSettingsForTests() { showNativeSettings() }
    func showNetworkFailureForTests() { loading=true; fail(NSError(domain:NSURLErrorDomain,code:NSURLErrorNotConnectedToInternet)) }
    func retryNetworkForTests() { switched=false; initialNavigation=true; load(OriginPolicy.primary) }
    #endif

    private func load(_ url: URL) {
        guard OriginPolicy.trusted(url) else { return }
        failed = false; loading = true; state()
        let target=childMode ? URL(string:"/child-account.php",relativeTo:url)!.absoluteURL : url
        if childMode {
            let store=web.configuration.websiteDataStore.httpCookieStore
            store.getAllCookies { [weak self] cookies in
                guard let self=self, self.childMode else { return }
                let group=DispatchGroup()
                for cookie in cookies where OriginPolicy.hosts.contains(cookie.domain.trimmingCharacters(in:CharacterSet(charactersIn:"."))) {
                    group.enter(); store.delete(cookie) { group.leave() }
                }
                group.notify(queue:.main) { [weak self] in
                    guard let self=self, self.childMode else { return }
                    self.web.load(URLRequest(url:target,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:20))
                }
            }
        } else {
            web.load(URLRequest(url: target, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 20))
        }
    }

    private func state() {
        channel.invokeMethod("state", arguments: ["loading": loading, "error": failed, "canGoBack": web.canGoBack, "tracking": tracking])
        if UIApplication.shared.applicationState == .active { callback("_dtGeoStatus", geoStatus()) }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        childDocumentID=UUID()
        // A new document never inherits an active location callback or permission action.
        stopLocation(); pendingLocationAction = nil; generation += 1
        loading = true; failed = false; state()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        recoveryTask?.cancel(); recoveryTask=nil; recoveryAttempt=0; usableDocument=true
        initialNavigation = false; loading = false; failed = false; state(); startPolicyLoop()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        stopLocation(); pendingLocationAction = nil; loading = false; failed = true; state()
    }

    private func fail(_ error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        guard !PageRecoveryPolicy.ignoreLateFailure(usable:usableDocument,loading:loading) else { return }
        stopLocation()
        let code = (error as NSError).code
        // Fail over only the initial GET on connectivity errors, never replay form submissions.
        if initialNavigation, !switched, web.backForwardList.backList.isEmpty,
           [NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost, NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost].contains(code) {
            switched = true; load(OriginPolicy.fallback); return
        }
        loading = false; failed = true; state()
        if PageRecoveryPolicy.canRetry(initial:initialNavigation,usable:usableDocument,method:lastMainMethod),
           [NSURLErrorCannotConnectToHost,NSURLErrorCannotFindHost,NSURLErrorTimedOut,NSURLErrorNetworkConnectionLost,NSURLErrorNotConnectedToInternet].contains(code) {
            recoveryTask?.cancel(); recoveryAttempt += 1
            let task=DispatchWorkItem { [weak self] in
                guard let self=self, PageRecoveryPolicy.canRetry(initial:self.initialNavigation,usable:self.usableDocument,method:self.lastMainMethod) else { return }
                self.switched=false;self.load(OriginPolicy.primary)
            }
            recoveryTask=task;DispatchQueue.main.asyncAfter(deadline:.now()+min(30,Double(recoveryAttempt)*5),execute:task)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        if url.absoluteString == "dobra-child://connect" {
            if OriginPolicy.trusted(web.url), let path = web.url?.path,
               (path == "/login" || path == "/app/login"), navigationAction.sourceFrame.isMainFrame {
                stopLocation()
                PushHub.shared.logout()
                childMode=true
                load(URL(string:"/child-account.php",relativeTo:OriginPolicy.primary)!.absoluteURL)
            }
            decisionHandler(.cancel); return
        }
        if !childMode, url.path == "/child-account.php" { decisionHandler(.cancel); return }
        if childMode, navigationAction.targetFrame?.isMainFrame != false,
           (!OriginPolicy.trusted(url) || url.path != "/child-account.php") {
            decisionHandler(.cancel); return
        }
        // HTTPS child frames may display maps/payment widgets, but have no bridge.
        if navigationAction.targetFrame?.isMainFrame == false,
           url.scheme?.lowercased() == "https" {
            decisionHandler(.allow); return
        }
        if navigationAction.targetFrame?.isMainFrame != false { lastMainMethod=navigationAction.request.httpMethod ?? "GET" }
        if navigationAction.request.httpMethod != "GET" { initialNavigation = false;recoveryTask?.cancel() }
        if OriginPolicy.trusted(url) {
            if navigationAction.targetFrame?.isMainFrame != false && OriginPolicy.isLogout(url) {
                stopLocation(); PushHub.shared.logout(); backgroundConsentUID = nil; pendingLocationAction = nil
            }
            decisionHandler(.allow)
        } else {
            // Never open third party subframes externally (maps/payment widgets etc.).
            if navigationAction.targetFrame == nil || navigationAction.targetFrame?.isMainFrame == true {
                if navigationAction.navigationType == .linkActivated ||
                    (OriginPolicy.navigationExternal(url) && navigationAction.sourceFrame.isMainFrame && OriginPolicy.trusted(navigationAction.sourceFrame.request.url)) { openExternal(url) }
            }
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if navigationResponse.isForMainFrame,
           let response = navigationResponse.response as? HTTPURLResponse, response.statusCode >= 400 {
            loading = false; failed = true; state(); decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            if OriginPolicy.trusted(url) { web.load(navigationAction.request) }
            else if navigationAction.navigationType == .linkActivated ||
                    (OriginPolicy.navigationExternal(url) && navigationAction.sourceFrame.isMainFrame && OriginPolicy.trusted(navigationAction.sourceFrame.request.url)) { openExternal(url) }
        }
        return nil
    }

    private func openExternal(_ url: URL) {
        guard OriginPolicy.external(url) else { return }
        if OriginPolicy.navigationExternal(url), started, !loading, OriginPolicy.trusted(web.url), UIApplication.shared.applicationState == .active {
            pendingExternalNavigation=url
            refreshPolicy(force:true) // Current departure must be authorized before handing off to a navigator.
        } else { performExternalOpen(url) }
    }

    private func performExternalOpen(_ url: URL) {
        UIApplication.shared.open(url, options:[:]) { success in
            if !success,let fallback=OriginPolicy.navigationFallback(url) { UIApplication.shared.open(fallback) }
        }
    }

    private func finishExternalNavigation() {
        guard let url=pendingExternalNavigation else { return }
        pendingExternalNavigation=nil
        guard UIApplication.shared.applicationState == .active else { return }
        if let policy=geoPolicy,policy.allowed,tracking,backgroundConsentUID != policy.user_id {
            let alert=UIAlertController(title:"Геопозиция во время навигации",message:"Чтобы родитель продолжал видеть ваше движение после открытия навигатора, разрешите передачу геопозиции в фоне. На iPhone будет виден индикатор геолокации.",preferredStyle:.alert)
            alert.addAction(UIAlertAction(title:"Открыть без фоновой передачи",style:.cancel) { [weak self] _ in self?.performExternalOpen(url) })
            alert.addAction(UIAlertAction(title:"Разрешить и открыть",style:.default) { [weak self] _ in
                self?.afterAlertDismissal { [weak self] in
                    guard let self=self else { return }
                    self.backgroundConsentUID=policy.user_id
                    UserDefaults.standard.set(true,forKey:"background-consent-\(policy.user_id)")
                    self.pendingExternalNavigation=url; self.refreshPolicy(force:true)
                }
            })
            if !present(alert) { performExternalOpen(url) }
        } else { performExternalOpen(url) }
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        guard frame.isMainFrame, OriginPolicy.trusted(webView.url),
              origin.protocol == "https", OriginPolicy.hosts.contains(origin.host.lowercased()),
              origin.port == 0 || origin.port == 443,
              webView.url?.host?.lowercased() == origin.host.lowercased(),
              UIApplication.shared.applicationState == .active else { decisionHandler(.deny); return }
        let document = webView.url
        let promptGeneration = generation
        let media: [AVMediaType]
        switch type {
        case .camera: media = [.video]
        case .microphone: media = [.audio]
        case .cameraAndMicrophone: media = [.video, .audio]
        @unknown default: decisionHandler(.deny); return
        }
        // Ask the OS as the named application, then admit only this still-current
        // trusted main frame. Do not display a second website-origin prompt.
        func authorize(_ index: Int) {
            guard UIApplication.shared.applicationState == .active,
                  self.generation == promptGeneration, webView.url == document,
                  OriginPolicy.trusted(webView.url) else { decisionHandler(.deny); return }
            guard index < media.count else { decisionHandler(.grant); return }
            switch AVCaptureDevice.authorizationStatus(for: media[index]) {
            case .authorized: authorize(index + 1)
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: media[index]) { allowed in
                    DispatchQueue.main.async {
                        if allowed { authorize(index + 1) } else { decisionHandler(.deny) }
                    }
                }
            default: decisionHandler(.deny)
            }
        }
        authorize(0)
    }

    // Web chat and order forms use alert/confirm/prompt; WK has no default UI delegate.
    @discardableResult
    private func present(_ alert: UIAlertController) -> Bool {
        guard let root = web.window?.rootViewController,
              UIApplication.shared.applicationState == .active else { return false }
        var controller = root
        while let next = controller.presentedViewController { controller = next }
        guard !controller.isBeingDismissed, !controller.isBeingPresented,
              !(controller is UIAlertController) else { return false }
        controller.present(alert, animated: true)
        return true
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Хорошо", style: .default) { _ in completionHandler() })
        if !present(alert) { completionHandler() }
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "Подтвердить", style: .default) { _ in completionHandler(true) })
        if !present(alert) { completionHandler(false) }
    }
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "Хорошо", style: .default) { _ in completionHandler(alert.textFields?.first?.text) })
        if !present(alert) { completionHandler(nil) }
    }

    func receive(_ message: WKScriptMessage) {
        let frame = message.frameInfo
        let origin = frame.securityOrigin
        guard OriginPolicy.bridgeAllowed(document: web.url, frame: frame.request.url, mainFrame: frame.isMainFrame),
              origin.protocol == "https", OriginPolicy.hosts.contains(origin.host.lowercased()),
              origin.port == 0 || origin.port == 443,
              let text = message.body as? String, text.utf8.count <= 4096,
              let bytes = text.data(using: .utf8),
              let data = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any],
              let action = data["action"] as? String else { return }
        if childMode, message.name == "DobraTeyaChild", web.url?.path == "/child-account.php",
           let id=data["id"] as? String, id.range(of:"^[0-9]{1,20}$",options:.regularExpression) != nil {
            let before=web.url, documentID=childDocumentID
            channel.invokeMethod("childRequest",arguments:data) { [weak self] value in
                guard let self=self, self.childDocumentID==documentID, self.web.url==before, let response=value as? [String:Any],
                      let bytes=try? JSONSerialization.data(withJSONObject:[id,response]),
                      let json=String(data:bytes,encoding:.utf8) else { return }
                if response["disconnected"] as? Bool == true { self.childMode=false }
                self.web.evaluateJavaScript("window.ChildAccount?.receive(..."+json+");",completionHandler:nil)
            }
            return
        }
        if childMode { return }
        if message.name == "DobraTeyaGeo" {
            switch action {
            case "settings": showNativeSettings()
            case "getPosition": authorize { [weak self] in self?.singlePosition() }
            case "requestPermission", "start":
                // JS options are hints, never authority for tracking or trip ownership.
                authorize { [weak self] in self?.startPolicyLoop() }
            case "stop": stopLocation(); callback("_dtGeoStopped")
            case "status": callback("_dtGeoStatus", geoStatus())
            case "setUserId":
                // Untrusted hint can only revoke callbacks; it never authorizes uploads.
                let next = data["user_id"] as? Int ?? 0
                if next == 0 || next != userHint {
                    generation += 1 // Invalidate permission/map actions queued by the previous identity.
                    stopLocation(); backgroundConsentUID = nil
                    if next == 0 || userHint != nil { PushHub.shared.logout() }
                }
                userHint = next
                if next > 0 { startPolicyLoop() }
            case "getLogs": callback("_dtLogs", ["iOS location follows server trip policy. Background requires explicit consent; push requires Firebase/APNs configuration."])
            default: break
            }
        } else if message.name == "DobraTeyaService" {
            if action == "stop" { stopLocation(); callback("_dtGeoStopped") }
            else if action == "start" {
                authorize { [weak self] in self?.startPolicyLoop() }
                callback("_dtGeoStatus", geoStatus())
            }
        } else if message.name == "DobraTeyaSound" {
            // Do not fetch arbitrary URLs, or pretend Android sound settings apply on iOS.
            callback("_dtSoundError", "Выбор звука уведомлений для iOS пока не подключён")
        }
    }

    private func authorize(_ action: @escaping () -> Void) {
        guard UIApplication.shared.applicationState == .active, OriginPolicy.trusted(web.url) else { return }
        guard CLLocationManager.locationServicesEnabled() else { geoError("Геолокация отключена в настройках устройства"); return }
        switch location.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: action()
        case .denied, .restricted: geoError("Доступ к геолокации запрещён. Измените разрешение в настройках iPhone")
        case .notDetermined:
            guard !promptOpen, !permissionRequested else { return }
            promptOpen = true
            let document = web.url
            let promptGeneration = generation
            let alert = UIAlertController(title: "Доступ к геолокации", message: "Геопозиция используется на поездке или в указанные рабочие часы согласно настройкам профиля. Передачу в фоне можно отдельно включить в настройках приложения. Разрешить доступ?", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Не сейчас", style: .cancel) { [weak self] _ in
                self?.promptOpen = false; self?.geoError("Разрешение не предоставлено")
            })
            alert.addAction(UIAlertAction(title: "Продолжить", style: .default) { [weak self] _ in
                guard let self = self else { return }; self.promptOpen = false
                guard self.generation == promptGeneration, self.web.url == document, OriginPolicy.trusted(self.web.url) else { return }
                self.permissionRequested = true; self.pendingLocationAction = action
                self.location.requestWhenInUseAuthorization()
            })
            if !present(alert) { promptOpen = false; geoError("Откройте приложение и повторите запрос геолокации") }
        @unknown default: geoError("Разрешение геолокации недоступно")
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorizedWhenInUse {
            completePermissionActionIfActive()
            if UIApplication.shared.applicationState == .active { startPolicyLoop() }
        } else if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {
            pendingLocationAction = nil; stopLocation(); geoError("Доступ к геолокации запрещён")
        }
    }
    private func completePermissionActionIfActive() {
        guard UIApplication.shared.applicationState == .active,
              location.authorizationStatus == .authorizedAlways || location.authorizationStatus == .authorizedWhenInUse else { return }
        let action=pendingLocationAction; pendingLocationAction=nil; action?()
    }
    private func singlePosition() {
        singleFix = true; probePending = true; probeStarted = ProcessInfo.processInfo.systemUptime; sampleLocation.requestLocation()
        fixTimeout?.invalidate()
        fixTimeout = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
            guard let self = self, self.singleFix else { return }
            self.singleFix = false; self.sampleLocation.stopUpdatingLocation(); self.probePending = false
            self.geoReason = "no_fix"; self.state(); self.geoError("Не удалось получить свежую геопозицию")
        }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let now = ProcessInfo.processInfo.systemUptime
        if manager === sampleLocation { probePending = false }
        guard (UIApplication.shared.applicationState == .active || backgroundRenewalEligible),
              OriginPolicy.trusted(web.url), tracking || singleFix, let fix = locations.last else { return }
        receivedFixes = min(1_000_000_000,receivedFixes + 1)
        guard fix.horizontalAccuracy.isFinite else { geoReason = "poor_accuracy"; return }
        lastAccuracy = min(1_000_000_000,max(0,fix.horizontalAccuracy))
        guard fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= 200 else {
            geoReason = "poor_accuracy"; return
        }
        guard fix.timestamp.timeIntervalSinceNow >= -30, fix.timestamp.timeIntervalSinceNow <= 5,
              CLLocationCoordinate2DIsValid(fix.coordinate), fix.coordinate.latitude.isFinite,
              fix.coordinate.longitude.isFinite else { geoReason = "stale_fix"; return }
        validFixes = min(1_000_000_000,validFixes + 1); lastReceived = now
        if !singleFix && !policyFresh { geoReason = "renewing"; refreshPolicy(force: true); return }
        let userRequested = singleFix
        singleFix = false; fixTimeout?.invalidate()
        if tracking && sampleSchedule.maySend(now:now,interval:interval) { upload(fix) }
        else if tracking { geoReason = "waiting_interval" }
        if userRequested && UIApplication.shared.applicationState == .active {
            callback("_dtGeoPos", ["lat": fix.coordinate.latitude, "lng": fix.coordinate.longitude,
                "accuracy": fix.horizontalAccuracy, "speed": max(0, fix.speed),
                "timestamp": Int64(fix.timestamp.timeIntervalSince1970 * 1000)])
        }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if manager === sampleLocation { probePending = false }
        geoReason = (error as? CLError)?.code == .denied ? "permission_denied" : "no_fix"
        state()
        if singleFix { singleFix = false; fixTimeout?.invalidate(); geoError("Не удалось получить геопозицию") }
    }
    private func pollLocation() {
        guard tracking, policyFresh, !policyBusy,
              UIApplication.shared.applicationState == .active || backgroundEligible else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if probePending {
            if now - probeStarted < 20 { return }
            sampleLocation.stopUpdatingLocation(); probePending = false; geoReason = "no_fix"
        }
        guard sampleSchedule.shouldProbe(now:now,interval:interval) else { return }
        sampleSchedule.probed(now:now); probePending = true; probeStarted = now
        geoReason = "acquiring"
        sampleLocation.allowsBackgroundLocationUpdates = backgroundConsentUID == geoPolicy?.user_id
        sampleLocation.requestLocation()
        state()
    }
    private func geoStatus() -> [String:Any] {
        let now = ProcessInfo.processInfo.systemUptime
        var out: [String:Any] = ["tracking":tracking,"background":backgroundEligible,
            "reason":geoReason,"received":receivedFixes,"valid":validFixes,"sent":storedFixes,
            "requesting":probePending,"authorization":Int(location.authorizationStatus.rawValue),
            "foreground":UIApplication.shared.applicationState == .active,
            "precise":location.accuracyAuthorization == .fullAccuracy,"backgroundEnabled":backgroundRenewalEligible]
        if let stamp=lastReceived { out["lastFixAge"]=max(0,Int(now-stamp)) }
        if let stamp=sampleSchedule.storedAt { out["lastSendAge"]=max(0,Int(now-stamp)) }
        if let accuracy=lastAccuracy { out["accuracy"]=Int(accuracy) }
        return out
    }
    private func policyPayload() -> [String:Any] {
        var payload: [String:Any] = ["action":"status"]
        let now=ProcessInfo.processInfo.systemUptime
        if now-lastDiagnostic >= 30 {
            var diagnostic=geoStatus()
            diagnostic["build"]=Int(Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "0") ?? 0
            payload["diagnostic"]=diagnostic; lastDiagnostic=now
        }
        return payload
    }

    private func stopLocation() {
        pendingExternalNavigation=nil
        policyTimer?.invalidate(); policyTimer = nil; geoSession.clear(); policyBusy = false
        endNetworkTask(); location.allowsBackgroundLocationUpdates = false
        geoPolicy = nil; policyIssued = 0; lastPolicyRequest = -100
        pendingFix.clear()
        tracking = false; singleFix = false; sampleSchedule = GeoSampleSchedule()
        sampleLocation.stopUpdatingLocation(); sampleLocation.allowsBackgroundLocationUpdates = false
        probePending = false; receivedFixes = 0; validFixes = 0; storedFixes = 0
        lastReceived = nil; lastAccuracy = nil; geoReason = "idle"
        pendingLocationAction = nil; fixTimeout?.invalidate(); location.stopUpdatingLocation(); state()
    }
    private var backgroundRenewalEligible: Bool {
        return BackgroundPolicyRenewal.allowed(tracking: tracking,
            serverAllowed: geoPolicy?.allowed ?? false, user: geoPolicy?.user_id,
            consent: backgroundConsentUID, systemEnabled: location.allowsBackgroundLocationUpdates)
    }

    private var backgroundEligible: Bool {
        guard let policy = geoPolicy else { return false }
        return tracking && policy.allowed && policyFresh && backgroundConsentUID == policy.user_id
            && location.allowsBackgroundLocationUpdates
    }

    private func beginNetworkTaskIfNeeded() {
        guard UIApplication.shared.applicationState != .active, backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Trip location request") { [weak self] in
            self?.stopLocation()
        }
    }

    private func endNetworkTask() {
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid }
    }

    private func afterAlertDismissal(_ action: @escaping ()->Void) {
        let epoch=generation
        DispatchQueue.main.asyncAfter(deadline:.now()+0.4) { [weak self] in
            guard let self=self,self.generation==epoch,UIApplication.shared.applicationState == .active else { return }
            action()
        }
    }

    private func showNativeSettings() {
        let alert = UIAlertController(title: "Настройки приложения", message: "Геопозиция передаётся только в соответствии с настройкой вашего профиля и состоянием поездки.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Уведомления", style: .default) { [weak self] _ in
            self?.afterAlertDismissal { [weak self] in
            guard let self=self else { return }
            if !PushHub.shared.configured { self.showNativeNotice("Уведомления для этой сборки ещё не настроены"); return }
            if self.geoPolicy?.user_id == nil { self.showNativeNotice("Сначала войдите в аккаунт автоняни"); return }
            PushHub.shared.requestPermission { [weak self] granted in
                if !granted { self?.showNativeNotice("Разрешите уведомления в настройках iPhone") }
            }
            }
        })
        alert.addAction(UIAlertAction(title: "Разрешить геолокацию в фоне", style: .default) { [weak self] _ in self?.afterAlertDismissal { [weak self] in self?.requestBackgroundConsent() } })
        alert.addAction(UIAlertAction(title: "Остановить геолокацию в фоне", style: .default) { [weak self] _ in
            if let uid=self?.geoPolicy?.user_id { UserDefaults.standard.set(false,forKey:"background-consent-\(uid)") }
            self?.backgroundConsentUID = nil; self?.location.allowsBackgroundLocationUpdates = false
            self?.sampleLocation.stopUpdatingLocation(); self?.sampleLocation.allowsBackgroundLocationUpdates = false; self?.probePending = false
        })
        alert.addAction(UIAlertAction(title: "Настройки iPhone", style: .default) { _ in
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        })
        alert.addAction(UIAlertAction(title: "Закрыть", style: .cancel))
        present(alert)
    }

    private func showNativeNotice(_ message: String) {
        let alert=UIAlertController(title:"Добрая Тётя",message:message,preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:"Хорошо",style:.default)); present(alert)
    }

    private func requestBackgroundConsent() {
        guard let uid = geoPolicy?.user_id else { showNativeNotice("Сначала войдите в аккаунт автоняни"); return }
        guard location.authorizationStatus != .denied && location.authorizationStatus != .restricted else {
            showNativeNotice("Разрешите геолокацию в настройках iPhone"); return
        }
        let alert = UIAlertController(title: "Геолокация во время работы", message: "Во время поездки приложение сможет передавать вашу геопозицию при заблокированном экране или открытом навигаторе. iPhone покажет индикатор геолокации. Передача прекратится после завершения поездки или выхода из аккаунта. В режиме рабочих часов учитывается ваш график. После принудительного закрытия откройте приложение снова.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Не сейчас", style: .cancel))
        alert.addAction(UIAlertAction(title: "Разрешить", style: .default) { [weak self] _ in
            guard let self = self, self.geoPolicy?.user_id == uid else { return }
            self.backgroundConsentUID = uid
            UserDefaults.standard.set(true,forKey:"background-consent-\(uid)")
            self.afterAlertDismissal { [weak self] in self?.authorize { [weak self] in self?.startPolicyLoop() } }
        })
        present(alert)
    }

    private var policyFresh: Bool {
        guard let policy = geoPolicy else { return false }
        return ProcessInfo.processInfo.systemUptime - policyIssued < Double(policy.lease_seconds)
    }

    private func revokeServerLocation() {
        pendingFix.clear()
        geoPolicy = nil; tracking = false; sampleSchedule = GeoSampleSchedule()
        sampleLocation.stopUpdatingLocation(); sampleLocation.allowsBackgroundLocationUpdates = false; probePending = false
        location.allowsBackgroundLocationUpdates = false
        if !singleFix { location.stopUpdatingLocation() }
        state()
    }

    private func startPolicyLoop() {
        guard !childMode else { return }
        guard started, !loading, !failed, UIApplication.shared.applicationState == .active,
              OriginPolicy.trusted(web.url) else { return }
        if policyTimer == nil {
            let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
                self?.refreshPolicy(); self?.pollLocation()
            }
            RunLoop.main.add(timer, forMode: .common); policyTimer = timer
        }
        refreshPolicy(force: true)
    }

    private func refreshPolicy(force: Bool = false) {
        guard !childMode else { return }
        let renewInBackground = backgroundRenewalEligible
        let expiredBackgroundLease = !policyFresh && renewInBackground
        if !policyFresh && !renewInBackground { revokeServerLocation() }
        guard !policyBusy, let origin = web.url, OriginPolicy.trusted(origin),
              !loading, (UIApplication.shared.applicationState == .active || renewInBackground) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard force || now - lastPolicyRequest >= 10 else { return }
        lastPolicyRequest = now; policyBusy = true
        beginNetworkTaskIfNeeded()
        geoSession.request(origin: origin, payload: policyPayload(), useCachedCookies: UIApplication.shared.applicationState != .active) { [weak self] result in
            guard let self = self else { return }; self.policyBusy = false; self.endNetworkTask()
            defer { self.flushPendingFix(); self.finishExternalNavigation() }
            switch result {
            case .failure(let error):
                self.geoReason = "network_error"; self.revokeServerLocation()
                if (error as? URLError)?.code == .userAuthenticationRequired { PushHub.shared.logout() }
            case .success(let policy):
                let changed = self.geoPolicy?.user_id != policy.user_id || self.geoPolicy?.trip_id != policy.trip_id || self.geoPolicy?.role != policy.role
                if changed { self.sampleSchedule = GeoSampleSchedule(); self.pendingFix.clear() }
                if policy.role == "nanny" { PushHub.shared.authenticate(userID:policy.user_id,origin:origin) }
                else if changed { PushHub.shared.logout() }
                self.geoPolicy = policy; self.policyIssued = ProcessInfo.processInfo.systemUptime
                let authorized = self.location.authorizationStatus == .authorizedAlways
                    || self.location.authorizationStatus == .authorizedWhenInUse
                if self.backgroundConsentUID == nil && UserDefaults.standard.bool(forKey:"background-consent-\(policy.user_id)") {
                    self.backgroundConsentUID=policy.user_id
                }
                self.tracking = policy.allowed && authorized
                self.interval = Double(policy.interval)
                if self.tracking {
                    self.location.allowsBackgroundLocationUpdates = self.backgroundConsentUID == policy.user_id
                    self.location.desiredAccuracy = policy.trip_id > 0 ? kCLLocationAccuracyBest : kCLLocationAccuracyNearestTenMeters
                    // Obtain a new fix under the renewed lease, rather than upload
                    // the fix received while server authority was expired.
                    if expiredBackgroundLease { self.location.stopUpdatingLocation() }
                    self.location.startUpdatingLocation()
                }
                else if !self.singleFix {
                    self.location.stopUpdatingLocation(); self.sampleLocation.stopUpdatingLocation(); self.probePending = false
                    self.geoReason = authorized ? "server_denied" : "permission_denied"
                }
                self.pollLocation(); self.state()
            }
        }
    }

    private func upload(_ fix: CLLocation) {
        guard tracking, policyFresh, let policy = geoPolicy, policy.allowed,
              let origin = web.url else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard sampleSchedule.maySend(now:now,interval:interval) else { return }
        if policyBusy { pendingFix.put(fix,user:policy.user_id,trip:policy.trip_id); return }
        sampleSchedule.attempted(now:now); geoReason = "sending"
        policyBusy = true
        let payload: [String: Any] = ["action": "point", "session_user_id": policy.user_id,
            "trip_id": policy.trip_id, "lat": fix.coordinate.latitude, "lng": fix.coordinate.longitude,
            "accuracy": fix.horizontalAccuracy, "speed": max(0, fix.speed),
            "timestamp": Int64(fix.timestamp.timeIntervalSince1970 * 1000)]
        beginNetworkTaskIfNeeded()
        geoSession.request(origin: origin, payload: payload, expectedUser: policy.user_id,
                           useCachedCookies: UIApplication.shared.applicationState != .active) { [weak self] result in
            guard let self = self else { return }; self.policyBusy = false; self.endNetworkTask()
            defer { self.flushPendingFix(); self.finishExternalNavigation() }
            switch result {
            case .failure(let error):
                self.geoReason = "network_error"; self.revokeServerLocation()
                if (error as? URLError)?.code == .userAuthenticationRequired { PushHub.shared.logout() }
            case .success(let next):
                // Do not apply a delayed old-scope response to another tracking context.
                guard next.user_id == policy.user_id, next.trip_id == policy.trip_id, next.allowed else {
                    self.revokeServerLocation(); return
                }
                self.geoPolicy = next; self.policyIssued = ProcessInfo.processInfo.systemUptime
                if next.stored != false {
                    self.sampleSchedule.stored(now:ProcessInfo.processInfo.systemUptime)
                    self.storedFixes = min(1_000_000_000,self.storedFixes+1); self.geoReason = "sent"
                    self.sampleLocation.stopUpdatingLocation(); self.probePending = false
                } else { self.geoReason = "retrying" }
                self.state()
            }
        }
    }

    private func flushPendingFix() {
        guard !policyBusy,tracking,policyFresh,let policy=geoPolicy,policy.allowed else { pendingFix.clear(); return }
        if let fix=pendingFix.take(user:policy.user_id,trip:policy.trip_id) { upload(fix) }
    }

    private func geoError(_ message: String) { callback("_dtGeoErr", message) }
    private func callback(_ name: String, _ value: Any? = nil) {
        guard OriginPolicy.trusted(web.url) else { return }
        let array: [Any] = value.map { [$0] } ?? []
        guard let bytes = try? JSONSerialization.data(withJSONObject: array),
              let json = String(data: bytes, encoding: .utf8) else { return }
        // Callback names are native constants; values always pass JSON serialization.
        web.evaluateJavaScript("if(typeof window.\(name)==='function')window.\(name).apply(null,\(json));", completionHandler: nil)
    }
}
