import Foundation
import Combine
import CoreLocation
import CoreMotion
import NetworkExtension
import EntrixyCore

struct AutomationWiFiNetwork: Equatable {
    let ssid: String
    let bssid: String
}

@MainActor final class AutomationSensors: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published private(set) var location: CLLocation?
    @Published private(set) var network: AutomationWiFiNetwork?
    private(set) var networkObservedAt: Date?
    @Published private(set) var locationAuthorization: CLAuthorizationStatus = .notDetermined
    @Published private(set) var preciseLocationAuthorized = false
    @Published private(set) var locating = false
    @Published private(set) var message: String?
    var onLocation: ((CLLocation) -> Void)?
    // Core Location delivers delegate callbacks on the initializing main run loop.
    private let manager = CLLocationManager()
    private var requests: [CheckedContinuation<CLLocation, Error>] = []
    private var requestTimeout: Task<Void, Never>?
    private var tracking = false
    private var backgroundTrackingRequested = false
    private var quality = LocationQualityMonitor()
    private let motion = CMMotionManager()
    private var motionGeneration = UUID()
    func locationUnreliable(at date: Date = Date()) -> Bool { tracking && (locationAuthorization == .authorizedAlways || locationAuthorization == .authorizedWhenInUse) && quality.unreliable(at:date) }

    private func stopMotionObservation() {
        motionGeneration = UUID(); motion.stopDeviceMotionUpdates()
    }
    private func startMotionObservation() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        let generation = UUID(); motionGeneration = generation
        // Diagnostic only; no activity history, persistence or transmission.
        // Core Motion may stop in the background: missing samples are not motion.
        motion.deviceMotionUpdateInterval = 0.5
        motion.startDeviceMotionUpdates(to:.main) { [weak self] sample,error in
            guard error == nil, let sample,
                  ProcessInfo.processInfo.systemUptime >= sample.timestamp,
                  ProcessInfo.processInfo.systemUptime-sample.timestamp <= 2 else { return }
            let a = sample.userAcceleration
            let magnitude = sqrt(a.x*a.x+a.y*a.y+a.z*a.z)*9.80665
            let received = Date()
            Task { @MainActor [weak self] in
                guard let self, self.tracking, self.motionGeneration == generation else { return }
                self.quality.receiveMotion(at:received,acceleration:magnitude)
            }
        }
    }

    override init() {
        super.init()
        manager.delegate = self; manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5; locationAuthorization = manager.authorizationStatus
        preciseLocationAuthorized = manager.accuracyAuthorization == .fullAccuracy
    }

    func currentLocation() async throws -> CLLocation {
        if let location, abs(location.timestamp.timeIntervalSinceNow) < 10,
           location.horizontalAccuracy >= 0, location.horizontalAccuracy <= 50 { return location }
        return try await withCheckedThrowingContinuation { continuation in
            requests.append(continuation); locating = true; message = nil
            switch manager.authorizationStatus {
            case .notDetermined: manager.requestWhenInUseAuthorization()
            case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
            default: finishLocation(.failure(CLError(.denied)))
            }
            guard !requests.isEmpty, requestTimeout == nil else { return }
            requestTimeout = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 20_000_000_000) } catch { return }
                self?.finishLocation(.failure(CLError(.locationUnknown)))
            }
        }
    }

    /// Personal signing omits the Wi-Fi information entitlement. Location
    /// permission cannot add it, so never offer that permission as a remedy.
    var canReadWiFiIdentity: Bool { Bundle.main.object(forInfoDictionaryKey:"EntrixyBuildVariant") as? String != "personal" }
    func refreshNetwork() {
        guard canReadWiFiIdentity else { network = nil; networkObservedAt = nil; return }
        NEHotspotNetwork.fetchCurrent { [weak self] value in
            Task { @MainActor in
                self?.network = value.map { AutomationWiFiNetwork(ssid: $0.ssid, bssid: $0.bssid.lowercased()) }
                self?.networkObservedAt = Date()
            }
        }
    }
    func requestLocationAccess() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
    }

    func requestNetworkAccess() {
        guard canReadWiFiIdentity else { return }
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        refreshNetwork()
    }

    func trackLocation(enabled: Bool, background: Bool) {
        if enabled && !tracking { quality.reset(at:Date()) }
        tracking = enabled
        backgroundTrackingRequested = enabled && background
        if !enabled { stopMotionObservation(); manager.stopUpdatingLocation(); manager.stopMonitoringSignificantLocationChanges(); return }
        guard manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorizedWhenInUse else { return }
        manager.allowsBackgroundLocationUpdates = background && manager.authorizationStatus == .authorizedAlways
        manager.pausesLocationUpdatesAutomatically = false
        startMotionObservation()
        manager.startUpdatingLocation()
        if manager.authorizationStatus == .authorizedAlways { manager.startMonitoringSignificantLocationChanges() }
    }

    func requestBackgroundLocation() {
        if manager.authorizationStatus == .authorizedWhenInUse { manager.requestAlwaysAuthorization() }
        else if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        locationAuthorization = manager.authorizationStatus
        preciseLocationAuthorized = manager.accuracyAuthorization == .fullAccuracy
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            if !requests.isEmpty { manager.requestLocation() }
            if tracking { trackLocation(enabled: true, background: backgroundTrackingRequested) }
            refreshNetwork()
        case .denied, .restricted: stopMotionObservation(); finishLocation(.failure(CLError(.denied)))
        default: break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let fresh = locations.filter { $0.horizontalAccuracy >= 0 && abs($0.timestamp.timeIntervalSinceNow) < 30 }.sorted { $0.timestamp < $1.timestamp }
        guard let latest = fresh.last else { return }
        location = latest
        if latest.horizontalAccuracy <= 100 { finishLocation(.success(latest)) }
        // Core Location can deliver a batch after waking the app. Preserve the
        // real route order instead of replacing the corridor with its last fix.
        for fix in fresh { quality.receive(at:fix.timestamp,accuracy:fix.horizontalAccuracy,position:AutomationGeoPoint(lat:fix.coordinate.latitude,lon:fix.coordinate.longitude)); onLocation?(fix) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finishLocation(.failure(error))
    }

    private func finishLocation(_ result: Result<CLLocation, Error>) {
        let pending = requests; requests.removeAll(); locating = false
        requestTimeout?.cancel(); requestTimeout = nil
        if case .failure = result { message = ProductText.string("action_gps_timeout") }
        for request in pending { request.resume(with: result) }
    }
}
