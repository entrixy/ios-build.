import Foundation
import WebKit
import Network

struct PushTokenResetState {
    private(set) var required=false
    private(set) var inFlight=false
    mutating func requireReset() { required=true }
    mutating func beginReset() -> Bool {
        guard required && !inFlight else { return false }
        inFlight=true; return true
    }
    mutating func complete(success: Bool) {
        inFlight=false
        if success { required=false }
    }
}

enum BridgeConfiguration {
    static func script(_ template: String, version: String, background: Bool, push: Bool) -> String {
        template.replacingOccurrences(of:"__APP_VERSION__",with:version.filter{$0.isNumber || $0=="."})
            .replacingOccurrences(of:"backgroundLocation: false",with:"backgroundLocation: \(background)")
            .replacingOccurrences(of:"push: false",with:"push: \(push)")
    }
}

// Exact, HTTPS-only origins. Never widen this to contains()/suffix checks.
enum OriginPolicy {
    static let primary = URL(string: "https://app.xn--80abi4blna6hcs.xn--p1ai")!
    static let fallback = URL(string: "https://xn--80abi4blna6hcs.xn--p1ai/app")!
    static let hosts: Set<String> = [primary.host!, fallback.host!]

    static func trusted(_ url: URL?) -> Bool {
        guard let url = url, url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), hosts.contains(host),
              url.user == nil, url.password == nil,
              url.port == nil || url.port == 443 else { return false }
        return true
    }

    static func external(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "https" { return url.host != nil && url.user == nil && url.password == nil }
        return ["tel", "mailto", "tg", "whatsapp", "viber", "yandexmaps", "yandexnavi"].contains(scheme)
    }

    static func navigationExternal(_ url: URL) -> Bool {
        guard external(url) else { return false }
        if ["yandexmaps","yandexnavi"].contains(url.scheme?.lowercased() ?? "") { return true }
        let host=url.host?.lowercased() ?? ""
        return url.scheme=="https" && ((["yandex.ru","yandex.com"].contains(host) && url.path.hasPrefix("/maps"))
            || (["google.com","www.google.com"].contains(host) && url.path.hasPrefix("/maps"))
            || (host=="2gis.ru" && url.path.hasPrefix("/routeSearch"))
            || (["openstreetmap.org","www.openstreetmap.org"].contains(host) && url.path=="/directions"))
    }

    static func navigationFallback(_ url: URL) -> URL? {
        guard url.scheme=="yandexnavi", let parts=URLComponents(url:url,resolvingAgainstBaseURL:false),
              let latitude=parts.queryItems?.first(where:{$0.name=="lat_to"})?.value.flatMap(Double.init),
              let longitude=parts.queryItems?.first(where:{$0.name=="lon_to"})?.value.flatMap(Double.init),
              latitude.isFinite,longitude.isFinite,abs(latitude)<=90,abs(longitude)<=180 else { return nil }
        var web=URLComponents(string:"https://yandex.ru/maps/")!
        web.queryItems=[URLQueryItem(name:"rtext",value:"~\(latitude),\(longitude)"),URLQueryItem(name:"rtt",value:"auto")]
        return web.url
    }

    static func bridgeAllowed(document: URL?, frame: URL?, mainFrame: Bool) -> Bool {
        guard mainFrame, trusted(document), trusted(frame) else { return false }
        return document?.host?.lowercased() == frame?.host?.lowercased()
    }

    static func isLogout(_ url: URL) -> Bool {
        let parts = url.path.split(separator: "/")
        return parts.contains("logout") || URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.contains(where: { $0.name == "mode" && $0.value == "logout" }) == true
    }
}

// Allows only renewal of server authority, never uploading with an expired lease.
enum BackgroundPolicyRenewal {
    static func allowed(tracking: Bool, serverAllowed: Bool, user: Int?, consent: Int?, systemEnabled: Bool) -> Bool {
        guard tracking, serverAllowed, systemEnabled, let user = user, user > 0 else { return false }
        return consent == user
    }
}

// Monotonic receipt time, not coordinate movement or a failed submission,
// controls when the next fresh stationary fix is required.
struct GeoSampleSchedule {
    private(set) var storedAt: TimeInterval?
    private var attemptedAt: TimeInterval?
    private var probedAt: TimeInterval?
    func maySend(now: TimeInterval, interval: TimeInterval) -> Bool {
        return (storedAt == nil || now - storedAt! >= interval)
            && (attemptedAt == nil || now - attemptedAt! >= 10)
    }
    func shouldProbe(now: TimeInterval, interval: TimeInterval) -> Bool {
        return maySend(now:now,interval:interval) && (probedAt == nil || now - probedAt! >= min(20, interval))
    }
    mutating func probed(now: TimeInterval) { probedAt = now }
    mutating func attempted(now: TimeInterval) { attemptedAt = now }
    mutating func stored(now: TimeInterval) { storedAt = now }
}

// Opt-in only: called before navigation, never reconfigured during a recording.
// TLS stays in WebKit. Loopback proxy forwards only the canonical CONNECT target.
enum NativeGatewayProxy {
    static func install(on store: WKWebsiteDataStore, port: Int) -> Bool {
        guard (1024...65535).contains(port) else { return false }
        if #available(iOS 17.0, *) {
            let endpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: UInt16(port))!)
            var proxy = ProxyConfiguration(httpCONNECTProxy: endpoint)
            proxy.matchDomains = ["dobraya.tyotya.ru"]
            store.proxyConfigurations = [proxy]
            return true
        }
        // Never silently fall through to uncontrolled DNS / another origin.
        return false
    }
}
