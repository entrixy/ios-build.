import Foundation

var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    precondition(condition(), label); checks += 1
}
for url in [OriginPolicy.primary, OriginPolicy.fallback] {
    check(OriginPolicy.trusted(url), "app origin")
    check(OriginPolicy.bridgeAllowed(document: url, frame: url, mainFrame: true), "main frame")
    check(!OriginPolicy.bridgeAllowed(document: url, frame: url, mainFrame: false), "no iframe bridge")
}
for input in [
    "http://app.xn--80abi4blna6hcs.xn--p1ai/", "https://app.xn--80abi4blna6hcs.xn--p1ai:444/",
    "https://app.xn--80abi4blna6hcs.xn--p1ai.evil.test/", "https://evil.test/?app.xn--80abi4blna6hcs.xn--p1ai",
    "https://user@app.xn--80abi4blna6hcs.xn--p1ai/", "file:///tmp/page.html", "about:blank", "https://bot.tyotya.ru/"
] { check(!OriginPolicy.trusted(URL(string: input)), "reject \(input)") }
check(!OriginPolicy.bridgeAllowed(document: OriginPolicy.primary, frame: OriginPolicy.fallback, mainFrame: true), "no mismatched origins")
check(!OriginPolicy.bridgeAllowed(document: nil, frame: OriginPolicy.primary, mainFrame: true), "no missing document")
check(OriginPolicy.isLogout(URL(string: "https://example.test/app?mode=logout")!), "query logout")
check(OriginPolicy.isLogout(URL(string: "https://example.test/app/logout")!), "path logout")
check(!OriginPolicy.isLogout(URL(string: "https://example.test/app?mode=login")!), "not logout")
check(!OriginPolicy.external(URL(string: "javascript:alert(1)")!), "no javascript links")
check(!OriginPolicy.external(URL(string: "http://example.test")!), "no plaintext links")
check(OriginPolicy.external(URL(string: "tel:+70000000000")!), "telephone")
check(OriginPolicy.navigationExternal(URL(string:"yandexnavi://build_route_on_map?lat_to=55.75&lon_to=37.61")!),"navigation app")
check(OriginPolicy.navigationExternal(URL(string:"https://yandex.ru/maps/?rtext=~55,37")!),"maps web")
check(!OriginPolicy.navigationExternal(URL(string:"https://yandex.ru.evil.invalid/maps/")!),"no fake maps host")
check(!OriginPolicy.navigationExternal(URL(string:"https://yandex.ru/news")!),"non-map links keep normal policy")
check(OriginPolicy.navigationFallback(URL(string:"yandexnavi://build_route_on_map?lat_to=55.75&lon_to=37.61")!)?.host=="yandex.ru","navigator fallback")
check(OriginPolicy.navigationFallback(URL(string:"yandexnavi://build_route_on_map?lat_to=nan&lon_to=37")!)==nil,"no invalid fallback coordinates")
var reset=PushTokenResetState()
check(!reset.beginReset(),"no unnecessary Firebase reset")
reset.requireReset();check(reset.beginReset(),"logout begins reset")
check(!reset.beginReset(),"no concurrent resets")
reset.complete(success:false);check(reset.required && reset.beginReset(),"failed deletion blocks registration and retries")
reset.complete(success:true);check(!reset.required && !reset.inFlight,"registration resumes only after deletion")
check(BackgroundPolicyRenewal.allowed(tracking:true,serverAllowed:true,user:3,consent:3,systemEnabled:true),"background renewal permits matching consent")
check(!BackgroundPolicyRenewal.allowed(tracking:false,serverAllowed:true,user:3,consent:3,systemEnabled:true),"stopped tracking cannot renew")
check(!BackgroundPolicyRenewal.allowed(tracking:true,serverAllowed:false,user:3,consent:3,systemEnabled:true),"server refusal cannot renew")
check(!BackgroundPolicyRenewal.allowed(tracking:true,serverAllowed:true,user:3,consent:4,systemEnabled:true),"other user's consent cannot renew")
check(!BackgroundPolicyRenewal.allowed(tracking:true,serverAllowed:true,user:nil,consent:nil,systemEnabled:true),"anonymous cannot renew")
check(!BackgroundPolicyRenewal.allowed(tracking:true,serverAllowed:true,user:3,consent:3,systemEnabled:false),"disabled background cannot renew")
var sampling=GeoSampleSchedule()
check(sampling.shouldProbe(now:0,interval:300),"initial sample requested")
sampling.probed(now:0);sampling.attempted(now:1)
check(!sampling.maySend(now:5,interval:300),"attempt retry bounded")
check(sampling.maySend(now:11,interval:300),"failed attempt does not consume five minutes")
check(!sampling.shouldProbe(now:19,interval:300),"probe retry bounded")
check(sampling.shouldProbe(now:20,interval:300),"stationary phone requests fresh sample")
sampling.stored(now:21)
check(!sampling.maySend(now:320,interval:300),"stored point respects interval")
check(sampling.shouldProbe(now:321,interval:300),"stationary deadline independent of movement")
check(sampling.maySend(now:31,interval:10),"trip10s server interval")
for sampleInterval in [10.0,30.0,300.0] {
    var stationary=GeoSampleSchedule();stationary.probed(now:0);stationary.stored(now:0)
    check(!stationary.maySend(now:sampleInterval-0.1,interval:sampleInterval),"no early stationary transmission")
    check(stationary.shouldProbe(now:sampleInterval,interval:sampleInterval),"stationary probe honors server interval including10s trips")
}
print("OriginPolicy: \(checks) checks passed")

check(NativeGatewayTunnel.allowedHeader(Data("CONNECT dobraya.tyotya.ru:443 HTTP/1.1\r\nHost: dobraya.tyotya.ru:443\r\n\r\n".utf8)), "canonical proxy target")
for header in [
    "CONNECT 127.0.0.1:22 HTTP/1.1\r\n\r\n",
    "CONNECT dobraya.tyotya.ru.evil:443 HTTP/1.1\r\n\r\n",
    "GET https://dobraya.tyotya.ru/ HTTP/1.1\r\n\r\n",
    "CONNECT dobraya.tyotya.ru:443 HTTP/1.1\r\nContent-Length: 5\r\n\r\n",
    "CONNECT dobraya.tyotya.ru:443 HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"
] { check(!NativeGatewayTunnel.allowedHeader(Data(header.utf8)), "no arbitrary proxy/body") }
let proxyConfig = URLSessionConfiguration.ephemeral
NativeGatewayTunnel.configure(proxyConfig, port: 34567)
check(proxyConfig.connectionProxyDictionary?["HTTPSPort"] as? Int == 34567, "native HTTPS same transport")
print("Gateway header/native configuration checks passed")

check(PageRecoveryPolicy.ignoreLateFailure(usable:true,loading:false),"late resource error cannot cover a ready form")
check(!PageRecoveryPolicy.ignoreLateFailure(usable:true,loading:true),"new main navigation error remains visible")
check(PageRecoveryPolicy.canRetry(initial:true,usable:false,method:"GET"),"initial GET recovers")
check(!PageRecoveryPolicy.canRetry(initial:true,usable:false,method:"POST"),"never replay POST")
check(!PageRecoveryPolicy.canRetry(initial:false,usable:true,method:"GET"),"never reload an open form")
print("Page recovery policy checks passed")
