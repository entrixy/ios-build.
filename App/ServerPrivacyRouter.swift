import Foundation
import Combine
import Network
import EntrixyCore

/// The production composition boundary for server HTTPS/WSS only. This router
/// must be started before any live model request. Never routes camera/webhooks.
/// Installs a closed gate during initialization, before live model requests.
@MainActor final class ServerPrivacyRouter: ObservableObject {
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var address: ServerPrivacyProxy.Address?
        private var ready = false
        private var restricted = false
        private var forcedClosed = false
        private var routeBlocked = true
        func restrict(_ blocked: Bool) { lock.lock(); routeBlocked = blocked; lock.unlock() }
        func update(address: ServerPrivacyProxy.Address?,ready: Bool,restricted: Bool,forcedClosed: Bool) {
            lock.lock(); self.address = address; self.ready = ready; self.restricted = restricted; self.forcedClosed = forcedClosed; lock.unlock()
        }
        func configure(_ configuration: URLSessionConfiguration) {
            lock.lock(); let address = address; let restricted = restricted; lock.unlock()
            // Ordinary networks use URLSession's system route directly. Only
            // a persisted restriction needs the authenticated cellular tunnel.
            if #available(iOS 17.0,*),restricted,let address { address.configure(configuration) }
        }
        func authorize(_ url: URL) throws {
            lock.lock(); let permitted = ready && !forcedClosed && !routeBlocked && (!restricted || address != nil); lock.unlock()
            guard permitted, ["https","wss"].contains(url.scheme?.lowercased() ?? "") else {
                throw GuestAPI.Failure(status:0,code:"network_policy_blocked")
            }
        }
    }
    @Published private(set) var ready = false
    @Published private(set) var message: String?
    @Published private(set) var route = ServerNetworkRoute.blocked
    private let gate = Gate()
    private var proxy: ServerPrivacyProxy?
    private var address: ServerPrivacyProxy.Address?
    private var monitor: NWPathMonitor?
    private var cellularPath = false
    private var restricted = false
    private var cellularAuthorized = false
    private var forcedClosed = false
    private var starting = false
    private var generation = UUID()
    private var installed = false
    private let connector: ServerPrivacyProxy.Connect?
    init(connect: ServerPrivacyProxy.Connect? = nil) {
        connector = connect
        let gate = gate
        ServerSessionPolicy.shared.install({ gate.configure($0) },authorize:{ try gate.authorize($0) },networkPrivacyEnforced:true)
        installed = true
    }
    var supportsConstrainedRouting: Bool { if #available(iOS 17.0,*) { return true }; return false }

    func start() async -> Bool {
        if ready { return true }
        guard !starting else { return false }
        starting = true; message = nil
        let attempt = UUID(); generation = attempt
        if !installed {
            let gate = gate
            ServerSessionPolicy.shared.install({ gate.configure($0) },authorize:{ try gate.authorize($0) },networkPrivacyEnforced:true)
            installed = true
        }
        defer { if generation == attempt { starting = false } }
        do {
            if #available(iOS 17.0,*) {
                let next = try ServerPrivacyProxy(decide:{ [weak self] _ in self?.effectiveRoute ?? .blocked },connect:connector)
                proxy = next
                let value = try await next.start()
                guard generation == attempt, !Task.isCancelled else { next.stop(); return false }
                address = value
            }
            ready = true
            gate.update(address:address,ready:true,restricted:restricted,forcedClosed:forcedClosed)
            ServerSessionPolicy.shared.resetSessions()
            let monitor = NWPathMonitor(); self.monitor = monitor
            monitor.pathUpdateHandler = { [weak self] path in
                let cellular = path.status == .satisfied && path.usesInterfaceType(.cellular) && !path.usesInterfaceType(.wifi)
                Task { @MainActor in
                    guard let self,self.generation == attempt else { return }
                    self.cellularPath = cellular; self.recheck()
                }
            }
            monitor.start(queue:DispatchQueue(label:"com.entrixy.server.route"))
            recheck(); return true
        } catch {
            guard generation == attempt else { return false }
            proxy?.stop(); proxy = nil; address = nil
            gate.update(address:nil,ready:false,restricted:restricted,forcedClosed:forcedClosed)
            route = .blocked
            message = "Не удалось подготовить защищённое подключение. Повторите попытку."
            return false
        }
    }
    func update(restricted: Bool,cellularAuthorized: Bool,forcedClosed: Bool = false) {
        let changed = self.restricted != restricted || self.cellularAuthorized != cellularAuthorized || self.forcedClosed != forcedClosed
        self.restricted = restricted; self.cellularAuthorized = cellularAuthorized
        self.forcedClosed = forcedClosed
        gate.update(address:address,ready:ready,restricted:restricted,forcedClosed:forcedClosed)
        recheck()
        if changed && installed { ServerSessionPolicy.shared.resetSessions() }
    }
    private var effectiveRoute: ServerNetworkRoute {
        guard ready, !forcedClosed else { return .blocked }
        guard restricted else { return .system }
        guard supportsConstrainedRouting else { return .blocked }
        // Public iOS TCP APIs cannot pin a tunnel to one SSID across Wi-Fi
        // roaming. When any home-network rule exists, pin all server tunnels
        // to cellular. Never infer safety from a one-time SSID observation.
        return cellularAuthorized || cellularPath ? .cellular : .blocked
    }
    private func recheck() {
        route = effectiveRoute
        gate.restrict(route == .blocked)
        proxy?.restrict(to:route)
    }
    func stop() {
        generation = UUID(); starting = false; ready = false
        monitor?.cancel(); monitor = nil
        proxy?.stop(); proxy = nil; address = nil; route = .blocked
        gate.restrict(true)
        gate.update(address:nil,ready:false,restricted:restricted,forcedClosed:forcedClosed)
        if installed { ServerSessionPolicy.shared.resetSessions() }
    }
}
