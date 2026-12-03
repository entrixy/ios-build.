import XCTest
import WebKit
import Security
import CoreLocation
@testable import Runner

final class RunnerTests: XCTestCase {
  func testStationarySamplingDeadlineAndFailedAttemptRetry() {
    var clock=GeoSampleSchedule()
    XCTAssertTrue(clock.shouldProbe(now:0,interval:300))
    clock.probed(now:0); clock.attempted(now:1)
    XCTAssertFalse(clock.maySend(now:5,interval:300))
    XCTAssertTrue(clock.maySend(now:11,interval:300),"failed attempt must not consume five minutes")
    XCTAssertFalse(clock.shouldProbe(now:19,interval:300))
    XCTAssertTrue(clock.shouldProbe(now:20,interval:300),"a fresh sample must be requested even without movement")
    clock.stored(now:21)
    XCTAssertFalse(clock.maySend(now:320,interval:300))
    XCTAssertTrue(clock.shouldProbe(now:321,interval:300))
    XCTAssertTrue(clock.maySend(now:31,interval:10),"active trip keeps server10s interval")
    for seconds in [10.0,30.0,300.0] {
      var stationary=GeoSampleSchedule();stationary.probed(now:0);stationary.stored(now:0)
      XCTAssertFalse(stationary.maySend(now:seconds-0.1,interval:seconds))
      XCTAssertTrue(stationary.shouldProbe(now:seconds,interval:seconds))
    }
  }
  func testServerStoredFalseIsNotLostDuringGeoDecoding() throws {
    let data=Data("{\"ok\":true,\"user_id\":3,\"allowed\":true,\"trip_id\":0,\"interval\":300,\"lease_seconds\":30,\"stored\":false}".utf8)
    let policy=try JSONDecoder().decode(GeoPolicy.self,from:data)
    XCTAssertEqual(policy.stored,false)
  }

  func testBackgroundPolicyRenewalRequiresSameConsentingTrackingUser() {
    XCTAssertTrue(BackgroundPolicyRenewal.allowed(tracking:true,serverAllowed:true,user:3,consent:3,systemEnabled:true))
    XCTAssertFalse(BackgroundPolicyRenewal.allowed(tracking:false,serverAllowed:true,user:3,consent:3,systemEnabled:true))
    XCTAssertFalse(BackgroundPolicyRenewal.allowed(tracking:true,serverAllowed:false,user:3,consent:3,systemEnabled:true))
    XCTAssertFalse(BackgroundPolicyRenewal.allowed(tracking:true,serverAllowed:true,user:3,consent:4,systemEnabled:true))
    XCTAssertFalse(BackgroundPolicyRenewal.allowed(tracking:true,serverAllowed:true,user:nil,consent:nil,systemEnabled:true))
    XCTAssertFalse(BackgroundPolicyRenewal.allowed(tracking:true,serverAllowed:true,user:3,consent:3,systemEnabled:false))
  }

  func testBridgeOnlyAcceptsExactMainFrameOrigins() {
    XCTAssertTrue(OriginPolicy.bridgeAllowed(document: OriginPolicy.primary, frame: OriginPolicy.primary, mainFrame: true))
    XCTAssertFalse(OriginPolicy.bridgeAllowed(document: OriginPolicy.primary, frame: OriginPolicy.primary, mainFrame: false))
    XCTAssertFalse(OriginPolicy.bridgeAllowed(document: OriginPolicy.primary, frame: OriginPolicy.fallback, mainFrame: true))
    XCTAssertFalse(OriginPolicy.trusted(URL(string: "https://app.xn--80abi4blna6hcs.xn--p1ai.evil.test/")))
    XCTAssertFalse(OriginPolicy.trusted(URL(string: "https://user@app.xn--80abi4blna6hcs.xn--p1ai/")))
  }

  func testBridgeIsBundledForDocumentStartAndDoesNotAdvertiseUnimplementedFeatures() throws {
    let bundle = Bundle(for: AppDelegate.self)
    let path = try XCTUnwrap(bundle.path(forResource: "bridge", ofType: "js"))
    let script = try String(contentsOfFile: path, encoding: .utf8)
    XCTAssertTrue(script.contains("DobraTeyaReady"))
    XCTAssertTrue(script.contains("backgroundLocation: false"))
    XCTAssertTrue(script.contains("push: false"))
  }
}

// Runs the bundled document-start script in WebKit, without network or live users.
private final class BridgeProbe: NSObject, WKScriptMessageHandler {
  let received: (Any) -> Void
  init(_ received: @escaping (Any) -> Void) { self.received = received }
  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    received(message.body)
  }
}

extension RunnerTests {
  func testConcurrentPolicyRefreshKeepsNewestFreshFixInItsOriginalScope() {
    let now=Date()
    func fix(_ latitude: Double,_ age: Double=0) -> CLLocation {
      CLLocation(coordinate:CLLocationCoordinate2D(latitude:latitude,longitude:37.61),altitude:0,
                 horizontalAccuracy:10,verticalAccuracy:10,timestamp:now.addingTimeInterval(age))
    }
    var buffer=GeoFixBuffer()
    buffer.put(fix(55.75),user:1,trip:10);buffer.put(fix(55.76),user:1,trip:10)
    XCTAssertEqual(buffer.take(user:1,trip:10,now:now)?.coordinate.latitude,55.76)
    XCTAssertNil(buffer.take(user:1,trip:10,now:now))
    buffer.put(fix(55.75),user:1,trip:10);XCTAssertNil(buffer.take(user:2,trip:10,now:now))
    buffer.put(fix(55.75),user:1,trip:10);XCTAssertNil(buffer.take(user:1,trip:11,now:now))
    buffer.put(fix(55.75,-31),user:1,trip:10);XCTAssertNil(buffer.take(user:1,trip:10,now:now))
    buffer.put(fix(55.75,6),user:1,trip:10);XCTAssertNil(buffer.take(user:1,trip:10,now:now))
    buffer.put(fix(55.75),user:1,trip:10);buffer.clear();XCTAssertNil(buffer.take(user:1,trip:10,now:now))
  }

  @MainActor
  func testRealFlutterHostCreatesAndStartsNativeWorkspace() {
    let ready=expectation(description:"Dart UI creates native workspace and calls start")
    let timer=Timer.scheduledTimer(withTimeInterval:0.1,repeats:true){timer in
      if WorkspaceFactory.latestViewForTests?.dartStartedNativeViewForTests == true {timer.invalidate();ready.fulfill()}
    }
    defer{timer.invalidate()}
    wait(for:[ready],timeout:25)
    XCTAssertTrue((WorkspaceFactory.latestViewForTests?.view() as? WKWebView)?.configuration.allowsInlineMediaPlayback == true)
  }

  // Actual guest UI only. These frames are not evidence of signed-device GPS/push.
  @MainActor
  func testVisibleGuestAndNativeSettingsScreenshots() throws {
    let ready=expectation(description:"guest host ready for screenshots")
    DispatchQueue.main.asyncAfter(deadline:.now()+25) { ready.fulfill() }
    wait(for:[ready],timeout:30)
    let workspace=try XCTUnwrap(WorkspaceFactory.latestViewForTests)
    let window=try XCTUnwrap(workspace.view().window)
    let directory=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("qa-screenshots")
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    func capture(_ name:String) throws {
      let image=UIGraphicsImageRenderer(bounds:window.bounds).image { _ in
        XCTAssertTrue(window.drawHierarchy(in:window.bounds,afterScreenUpdates:true))
      }
      try XCTUnwrap(image.pngData()).write(to:directory.appendingPathComponent(name+".png"))
    }
    try capture("01-guest")
    let launch=try XCTUnwrap(UIStoryboard(name:"LaunchScreen",bundle:Bundle(for:AppDelegate.self)).instantiateInitialViewController())
    // Render this actual storyboard view directly: a window screenshot taken
    // in the presentation turn may still contain the previous Flutter frame.
    launch.view.frame=window.bounds
    launch.view.layoutIfNeeded()
    let logo=try XCTUnwrap(launch.view.subviews.compactMap { $0 as? UIImageView }.first)
    XCTAssertEqual(logo.image?.cgImage?.width,400)
    XCTAssertEqual(logo.bounds.width,200,accuracy:1)
    XCTAssertEqual(logo.bounds.height,77,accuracy:1)
    let launchImage=UIGraphicsImageRenderer(bounds:launch.view.bounds).image { context in
      launch.view.layer.render(in:context.cgContext)
    }
    try XCTUnwrap(launchImage.pngData()).write(to:directory.appendingPathComponent("00-launch-storyboard.png"))
    workspace.showNativeSettingsForTests()
    let displayed=expectation(description:"native settings displayed")
    let settingsTimer=Timer.scheduledTimer(withTimeInterval:0.1,repeats:true) { timer in
      var top=window.rootViewController
      while let next=top?.presentedViewController { top=next }
      if let alert=top as? UIAlertController,alert.title=="Настройки приложения",
         alert.view.window != nil,!alert.isBeingPresented { timer.invalidate();displayed.fulfill() }
    }
    defer { settingsTimer.invalidate() }
    wait(for:[displayed],timeout:30)
    try capture("02-native-settings")
    var controller=window.rootViewController
    while let next=controller?.presentedViewController { controller=next }
    XCTAssertEqual((controller as? UIAlertController)?.title,"Настройки приложения")
    let settingsDismissed=expectation(description:"settings dismissed")
    controller?.dismiss(animated:false) { settingsDismissed.fulfill() }
    wait(for:[settingsDismissed],timeout:5)
    workspace.showNetworkFailureForTests()
    let offlineDisplayed=expectation(description:"Dart renders native network failure")
    DispatchQueue.main.asyncAfter(deadline:.now()+1) { offlineDisplayed.fulfill() }
    wait(for:[offlineDisplayed],timeout:5)
    try capture("03-network-error")
    workspace.retryNetworkForTests()
  }

  @MainActor
  func testPushPrepareBindAndLogoutRevocationUsePersistedReceipt() throws {
    let store=WKWebsiteDataStore.nonPersistent().httpCookieStore
    let cookie=try XCTUnwrap(HTTPCookie(properties:[.domain:OriginPolicy.primary.host!,.path:"/",.name:"sfuser",.value:"1",.secure:"TRUE"]))
    let set=expectation(description:"push fixture cookie")
    store.setCookie(cookie){set.fulfill()};wait(for:[set],timeout:10)
    let config=URLSessionConfiguration.ephemeral;config.protocolClasses=[GeoFixtureProtocol.self]
    let vault=MemoryPushVault()
    let binder=PushBinding(transport:GeoSession(cookies:store,configuration:config),vault:vault)
    var actions:[String]=[]
    GeoFixtureProtocol.response={request in
      var bytes=request.httpBody ?? Data()
      if bytes.isEmpty,let stream=request.httpBodyStream {
        stream.open();defer{stream.close()};var buffer=[UInt8](repeating:0,count:1024)
        while stream.hasBytesAvailable {let count=stream.read(&buffer,maxLength:buffer.count);if count<=0{break};bytes.append(contentsOf:buffer.prefix(count))}
      }
      let json=(try? JSONSerialization.jsonObject(with:bytes)) as? [String:Any]
      let action=json?["action"] as? String ?? "missing";actions.append(action)
      XCTAssertEqual(vault.records.count,1,"receipt must be persisted before any activation request")
      XCTAssertEqual(json?["revocation_secret"] as? String,vault.records.first?.secret)
      if action=="revoke" {XCTAssertNil(request.value(forHTTPHeaderField:"Cookie"));return(200,Data("{\"ok\":true}".utf8))}
      XCTAssertEqual(request.value(forHTTPHeaderField:"Cookie"),"sfuser=1")
      return(200,Data("{\"ok\":true,\"user_id\":1}".utf8))
    }
    defer{GeoFixtureProtocol.response=nil}
    let bound=expectation(description:"two-phase binding")
    let timer=Timer.scheduledTimer(withTimeInterval:0.02,repeats:true){timer in
      if binder.isBound {timer.invalidate();bound.fulfill()}
    }
    defer{timer.invalidate()}
    binder.authenticate(userID:1,origin:OriginPolicy.primary,token:"isolated-fixture-push-token")
    wait(for:[bound],timeout:10);XCTAssertEqual(actions,["prepare","bind"])
    let deleted=expectation(description:"logout cookies cleared")
    store.delete(cookie){deleted.fulfill()};wait(for:[deleted],timeout:10)
    let revoked=expectation(description:"receipt revoked without auth cookies")
    let revokeTimer=Timer.scheduledTimer(withTimeInterval:0.02,repeats:true){timer in
      if vault.records.isEmpty {timer.invalidate();revoked.fulfill()}
    }
    defer{revokeTimer.invalidate()}
    binder.logout();wait(for:[revoked],timeout:10)
    XCTAssertFalse(binder.isBound);XCTAssertEqual(actions,["prepare","bind","revoke"])
  }

  @MainActor
  func testPushVaultFailureDoesNotDiscardStateOrBind() {
    let config=URLSessionConfiguration.ephemeral;config.protocolClasses=[GeoFixtureProtocol.self]
    let vault=MemoryPushVault();vault.failRead=true
    let binder=PushBinding(transport:GeoSession(cookies:WKWebsiteDataStore.nonPersistent().httpCookieStore,configuration:config),vault:vault)
    GeoFixtureProtocol.response={_ in XCTFail("Keychain read failure must block binding");return(500,Data())}
    defer{GeoFixtureProtocol.response=nil}
    binder.authenticate(userID:1,origin:OriginPolicy.primary,token:"isolated-fixture-push-token")
    XCTAssertFalse(binder.isBound);XCTAssertTrue(vault.records.isEmpty)
  }

  func testBridgeCapabilitiesReflectBuildIntegration() {
    let source="backgroundLocation: false, push: false, version: '__APP_VERSION__'"
    XCTAssertEqual(BridgeConfiguration.script(source,version:"1.2';bad",background:true,push:false),
                   "backgroundLocation: true, push: false, version: '1.2'")
  }

  func testPushRouteOriginAndActionAllowlist() {
    XCTAssertEqual(PushRoute.resolve("/app/orders/10?chat=1&dev_auth=bad",origin:OriginPolicy.primary)?.absoluteString,
                   OriginPolicy.primary.absoluteString+"/orders/10?chat=1")
    XCTAssertEqual(PushRoute.resolve("/orders/10",origin:OriginPolicy.fallback)?.path,"/app/orders/10")
    for value in ["https://evil.invalid/app/orders/10","javascript:alert(1)","/app/logout","/app?mode=logout","/ajax/order_cancel.php","/app/../ajax/x","//evil.invalid/app"] {
      XCTAssertNil(PushRoute.resolve(value,origin:OriginPolicy.primary),value)
    }
  }

  func testPushRevocationKeychainRoundTripAndRandomness() throws {
    let service="ru.tyotya.tests."+UUID().uuidString
    defer { SecItemDelete([kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service] as CFDictionary) }
    let store=PushVault(service:service)
    XCTAssertTrue(try store.read().isEmpty)
    let secret=try PushVault.secret()
    XCTAssertEqual(secret.count,64); XCTAssertNotEqual(secret,try PushVault.secret())
    let receipt=PushReceipt(origin:OriginPolicy.primary,userID:1,token:"isolated-fixture-token",secret:secret)
    try store.write([receipt]); XCTAssertEqual(try store.read(),[receipt])
    try store.write([]); XCTAssertTrue(try store.read().isEmpty)
  }

  @MainActor
  func testGeoCookieScopeAndExpiry() throws {
    func cookie(_ domain: String, _ name: String = "sfuser", _ path: String = "/", expired: Bool = false) -> HTTPCookie {
      var props: [HTTPCookiePropertyKey: Any] = [.domain: domain, .path: path, .name: name, .value: "1", .secure: "TRUE"]
      if expired { props[.expires] = Date(timeIntervalSince1970: 0) }
      return HTTPCookie(properties: props)!
    }
    let host = OriginPolicy.primary.host!
    let parent = OriginPolicy.fallback.host!
    XCTAssertEqual(GeoSession.authCookies([cookie(host),cookie("." + parent)], for: OriginPolicy.primary).count, 1)
    XCTAssertEqual(GeoSession.authCookies([cookie(host,"ttimp")], for: OriginPolicy.primary).first?.name, "ttimp")
    XCTAssertEqual(GeoSession.authCookies([cookie(host,"PHPSESSID")], for: OriginPolicy.primary).first?.name, "PHPSESSID")
    XCTAssertTrue(GeoSession.authCookies([cookie("evil.invalid"),cookie(host,"other"),cookie(host,"sfuser","/app"),cookie(host,expired:true)], for: OriginPolicy.primary).isEmpty)
    XCTAssertTrue(GeoSession.authCookies([cookie(host)], for: URL(string:"http://\(host)")!).isEmpty)
    XCTAssertTrue(GeoSession.authCookies([cookie(host)], for: OriginPolicy.fallback).isEmpty)
  }

  @MainActor
  func testNativeGeoTransportWithIsolatedCookieStore() throws {
    let store = WKWebsiteDataStore.nonPersistent().httpCookieStore
    let set = expectation(description: "fixture cookies")
    let cookie = try XCTUnwrap(HTTPCookie(properties: [.domain: OriginPolicy.primary.host!, .path: "/", .name: "sfuser", .value: "1", .secure: "TRUE"]))
    store.setCookie(cookie) { set.fulfill() }
    wait(for: [set], timeout: 10)
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [GeoFixtureProtocol.self]
    let transport = GeoSession(cookies: store, configuration: config)
    defer { GeoFixtureProtocol.response = nil; transport.cancel() }
    let valid = Data("{\"ok\":true,\"user_id\":1,\"allowed\":true,\"trip_id\":10,\"interval\":10,\"lease_seconds\":30}".utf8)
    for (status, data, success) in [(200, valid, true), (401, valid, false), (403, valid, false), (302, valid, false), (200, Data("{}".utf8), false)] {
      let done = expectation(description: "geo status \(status)")
      GeoFixtureProtocol.response = { request in
        XCTAssertEqual(request.url?.path, "/ajax/ios_geo.php")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "sfuser=1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Dobra-IOS"), "1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        return (status, data)
      }
      transport.request(origin: OriginPolicy.primary, payload: ["action":"status"], expectedUser: 1) { result in
        switch result {
        case .success(let policy): XCTAssertTrue(success); XCTAssertEqual(policy.trip_id, 10)
        case .failure(let error):
          XCTAssertFalse(success)
          if status==403 {XCTAssertNotEqual((error as? URLError)?.code,.userAuthenticationRequired,"Trip completion is not account logout")}
          if status==401 {XCTAssertEqual((error as? URLError)?.code,.userAuthenticationRequired)}
        }
        done.fulfill()
      }
      wait(for: [done], timeout: 10)
    }
    let changed = expectation(description: "account mismatch rejected before request")
    GeoFixtureProtocol.response = { _ in XCTFail("Must not send for a different cookie owner"); return (200,valid) }
    transport.request(origin: OriginPolicy.primary, payload: ["action":"status"], expectedUser: 2) { result in
      if case .success = result { XCTFail("Old account accepted") }; changed.fulfill()
    }
    wait(for: [changed], timeout: 10)
    // Background uses only the last foreground snapshot, then clear/logout makes it unusable.
    let removed=expectation(description:"delete WK fixture cookie")
    store.delete(cookie) { removed.fulfill() }; wait(for:[removed],timeout:10)
    GeoFixtureProtocol.response={_ in (200,valid)}
    let cached=expectation(description:"memory-only background credentials")
    transport.request(origin:OriginPolicy.primary,payload:["action":"status"],expectedUser:1,useCachedCookies:true) { result in
      if case .failure=result { XCTFail("Foreground cookie snapshot not retained") }; cached.fulfill()
    }
    wait(for:[cached],timeout:10)
    transport.clear()
    let cleared=expectation(description:"logout discards background credentials")
    transport.request(origin:OriginPolicy.primary,payload:["action":"status"],expectedUser:1,useCachedCookies:true) { result in
      if case .success=result { XCTFail("Cleared credentials reused") }; cleared.fulfill()
    }
    wait(for:[cleared],timeout:10)
  }

  @MainActor
  func testBundledBridgeRunsInWebKitOnlyOnTrustedOrigin() throws {
    let path = try XCTUnwrap(Bundle(for: AppDelegate.self).path(forResource: "bridge", ofType: "js"))
    let script = try String(contentsOfFile: path, encoding: .utf8)
    for (origin, expected) in [(OriginPolicy.primary, "ios"), (URL(string: "https://untrusted.invalid")!, "absent")] {
      let ready = expectation(description: "WebKit bridge at \(origin.host!)")
      let config = WKWebViewConfiguration()
      config.websiteDataStore = .nonPersistent()
      let probe = BridgeProbe { body in
        XCTAssertEqual(body as? String, expected)
        ready.fulfill()
      }
      config.userContentController.add(probe, name: "testProbe")
      config.userContentController.addUserScript(WKUserScript(source: script,
          injectionTime: .atDocumentStart, forMainFrameOnly: true))
      let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
      let window = try XCTUnwrap(scene.windows.first(where: { $0.isKeyWindow }))
      let host = try XCTUnwrap(window.rootViewController?.view)
      let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: config)
      host.addSubview(web) // A visible main-frame fixture, not a throttled zero-size web view.
      defer {
        web.stopLoading(); web.removeFromSuperview()
        config.userContentController.removeScriptMessageHandler(forName: "testProbe")
      }
      web.loadHTMLString("""
        <html><body><script>
        document.addEventListener('DOMContentLoaded', function () {
          window.webkit.messageHandlers.testProbe.postMessage(
            window.DobraTetya ? window.DobraTetya.platform : 'absent');
        });
        </script></body></html>
        """, baseURL: origin)
      wait(for: [ready], timeout: 60)
    }
  }
}

private final class GeoFixtureProtocol: URLProtocol {
  static var response: ((URLRequest) -> (Int, Data))?
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    guard let handler = Self.response, let url = request.url else {
      client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return
    }
    let (status, data) = handler(request)
    let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type":"application/json"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: data)
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

private final class MemoryPushVault: PushVaultStore {
  var records:[PushReceipt]=[]
  var failRead=false
  func read() throws -> [PushReceipt] {
    if failRead {throw NSError(domain:"fixture",code:1)}
    return records
  }
  func write(_ records:[PushReceipt]) throws {self.records=records}
}
