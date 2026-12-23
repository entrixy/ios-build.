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

// Native transport survives the Dart/UI isolate. It never decrypts TLS or replays
// a stream once the 200 CONNECT response has been sent to WebKit/URLSession.
final class NativeGatewayTunnel {
    static let origin = "dobraya.tyotya.ru"
    static let russianBackends = ["87.242.87.150", "188.138.29.189"]
    private let queue = DispatchQueue(label: "ru.tyotya.native-gateway")
    private let backends: [String]
    private var selected = 0
    private var listener: NWListener?
    private var streams: [UUID: GatewayStream] = [:]
    private var stopped = false
    private var startCompletion: ((Result<UInt16, Error>) -> Void)?
    private(set) var port: UInt16?

    init(verifiedMarketAddresses: [String] = NativeGatewayTunnel.russianBackends) {
        // Addresses must be obtained from a verified SAME-MARKET configuration.
        precondition(!verifiedMarketAddresses.isEmpty && verifiedMarketAddresses.count <= 4)
        precondition(verifiedMarketAddresses.allSatisfy { IPv4Address($0) != nil || IPv6Address($0) != nil })
        backends = verifiedMarketAddresses
    }

    static func allowedHeader(_ data: Data) -> Bool {
        guard data.count <= 8192, let text = String(data: data, encoding: .ascii),
              text.hasSuffix("\r\n\r\n") else { return false }
        let lines = text.components(separatedBy: "\r\n")
        return lines.first == "CONNECT \(origin):443 HTTP/1.1"
            && !lines.contains { $0.lowercased().hasPrefix("content-length:") || $0.lowercased().hasPrefix("transfer-encoding:") }
    }

    func start(completion: @escaping (Result<UInt16, Error>) -> Void) {
        queue.async {
            guard !self.stopped, self.listener == nil else {
                DispatchQueue.main.async { completion(.failure(URLError(.cannotConnectToHost))) }; return
            }
            do {
                let parameters = NWParameters.tcp
                parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
                let listener = try NWListener(using: parameters)
                self.listener = listener; self.startCompletion = completion
                listener.stateUpdateHandler = { [weak self] state in
                    guard let self = self else { return }
                    switch state {
                    case .ready:
                        if let port = listener.port?.rawValue {
                            self.port = port; self.finishStart(.success(port))
                        } else { self.finishStart(.failure(URLError(.cannotConnectToHost))) }
                    case .failed(let error): self.finishStart(.failure(error)); self.stopOnQueue()
                    default: break
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
                listener.start(queue: self.queue)
            } catch { self.finishStart(.failure(error)) }
        }
    }

    private func finishStart(_ result: Result<UInt16, Error>) {
        guard let done = startCompletion else { return }
        startCompletion = nil
        DispatchQueue.main.async { done(result) }
    }

    private func accept(_ connection: NWConnection) {
        guard !stopped, streams.count < 32 else { connection.cancel(); return }
        let id = UUID()
        let order = [selected] + backends.indices.filter { $0 != selected }
        let stream = GatewayStream(client: connection, addresses: order.map { backends[$0] }, queue: queue,
            onSelected: { [weak self] index in self?.selected = order[index] },
            onClose: { [weak self] in self?.streams.removeValue(forKey: id) })
        streams[id] = stream; stream.start()
    }

    func stop() { queue.async { self.stopOnQueue() } }
    private func stopOnQueue() {
        stopped = true
        listener?.stateUpdateHandler = nil; listener?.newConnectionHandler = nil
        listener?.cancel(); listener = nil
        let active = Array(streams.values); streams.removeAll()
        active.forEach { $0.close() }
        finishStart(.failure(URLError(.cancelled)))
    }

    /// Apply to all native API sessions as well as WebKit, before creating tasks.
    /// Never change this during an existing request or copy session cookies to
    /// another origin. Loopback proxy enforces the one canonical CONNECT target.
    static func configure(_ configuration: URLSessionConfiguration, port: UInt16) {
        configuration.connectionProxyDictionary = [
            "HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": Int(port),
            "HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": Int(port),
            "ExceptionsList": ["localhost", "127.0.0.1"]
        ]
    }
}

private final class GatewayStream {
    private let client: NWConnection
    private var upstream: NWConnection?
    private let addresses: [String]
    private let queue: DispatchQueue
    private let onSelected: (Int) -> Void
    private var onClose: (() -> Void)?
    private var header = Data()
    private var deadline: DispatchWorkItem?
    private var closed = false
    private var established = false
    private var attempt = 0

    init(client: NWConnection, addresses: [String], queue: DispatchQueue,
         onSelected: @escaping (Int) -> Void, onClose: @escaping () -> Void) {
        self.client = client; self.addresses = addresses; self.queue = queue
        self.onSelected = onSelected; self.onClose = onClose
    }
    func start() {
        client.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready: self.readHeader()
            case .failed, .cancelled: self.close()
            default: break
            }
        }
        timeout(5) { [weak self] in self?.close() }
        client.start(queue: queue)
    }
    private func timeout(_ seconds: Double, _ action: @escaping () -> Void) {
        deadline?.cancel()
        let work = DispatchWorkItem(block: action); deadline = work
        queue.asyncAfter(deadline: .now() + seconds, execute: work)
    }
    private func readHeader() {
        client.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, complete, error in
            guard let self = self, !self.closed else { return }
            if let data = data { self.header.append(data) }
            if self.header.count > 8192 { self.reject(431); return }
            if let end = self.header.range(of: Data("\r\n\r\n".utf8)) {
                // Reject pipelined bytes until CONNECT succeeds: no ambiguous body.
                guard end.upperBound == self.header.endIndex, NativeGatewayTunnel.allowedHeader(self.header) else {
                    self.reject(403); return
                }
                self.deadline?.cancel(); self.connect(); return
            }
            if complete || error != nil { self.close(); return }
            self.readHeader()
        }
    }
    private func connect() {
        guard !closed, attempt < addresses.count else { reject(502); return }
        let index = attempt; attempt += 1
        let connection = NWConnection(host: NWEndpoint.Host(addresses[index]), port: .https, using: .tcp)
        upstream = connection
        timeout(4) { [weak self, weak connection] in
            guard let connection = connection else { return }; self?.failed(connection)
        }
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self = self, let connection = connection,
                  !self.closed, self.upstream === connection else { return }
            switch state {
            case .ready:
                self.deadline?.cancel(); self.onSelected(index)
                // This boundary forbids any subsequent backend retry.
                self.established = true
                self.client.send(content: Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8), completion: .contentProcessed { [weak self] error in
                    guard let self = self, !self.closed else { return }
                    if error != nil { self.close(); return }
                    self.pump(self.client, to: connection); self.pump(connection, to: self.client)
                })
            case .failed, .cancelled:
                if self.established { self.close() } else { self.failed(connection) }
            default: break
            }
        }
        connection.start(queue: queue)
    }
    private func failed(_ connection: NWConnection) {
        guard !closed, upstream === connection, !established else { return }
        deadline?.cancel(); deadline = nil; upstream = nil
        connection.stateUpdateHandler = nil; connection.cancel(); connect()
    }
    private func pump(_ source: NWConnection, to destination: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            guard let self = self, !self.closed else { return }
            if let data = data, !data.isEmpty {
                destination.send(content: data, completion: .contentProcessed { [weak self] sendError in
                    guard let self = self, !self.closed else { return }
                    if complete || error != nil || sendError != nil { self.close() }
                    else { self.pump(source, to: destination) }
                })
            } else if complete || error != nil { self.close() }
            else { self.pump(source, to: destination) }
        }
    }
    private func reject(_ code: Int) {
        guard !closed else { return }
        client.send(content: Data("HTTP/1.1 \(code) Rejected\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), completion: .contentProcessed { [weak self] _ in self?.close() })
    }
    func close() {
        guard !closed else { return }; closed = true; deadline?.cancel(); deadline = nil
        client.stateUpdateHandler = nil; upstream?.stateUpdateHandler = nil
        client.cancel(); upstream?.cancel(); upstream = nil
        let done = onClose; onClose = nil; done?()
    }
}

// Startup-only retry. A ready page and mutating requests are never replayed.
enum PageRecoveryPolicy {
    static func ignoreLateFailure(usable: Bool, loading: Bool) -> Bool { usable && !loading }
    static func canRetry(initial: Bool, usable: Bool, method: String) -> Bool { initial && !usable && method == "GET" }
}
