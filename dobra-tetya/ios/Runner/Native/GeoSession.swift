import Foundation
import WebKit
import CoreLocation

/// A status refresh must not consume a GPS tick. Keep only the newest own-scope fix.
struct GeoFixBuffer {
    private var value: (Int,Int,CLLocation)?
    mutating func put(_ fix: CLLocation, user: Int, trip: Int) { value=(user,trip,fix) }
    mutating func clear() { value=nil }
    mutating func take(user: Int, trip: Int, now: Date=Date()) -> CLLocation? {
        defer { value=nil }
        guard let (owner,scope,fix)=value,owner==user,scope==trip,
              fix.timestamp.timeIntervalSince(now) >= -30,fix.timestamp.timeIntervalSince(now) <= 5,
              fix.horizontalAccuracy.isFinite,fix.horizontalAccuracy >= 0,fix.horizontalAccuracy <= 200 else { return nil }
        return fix
    }
}

struct GeoPolicy: Decodable {
    let ok: Bool
    var role: String? = nil
    let user_id: Int
    let allowed: Bool
    let trip_id: Int
    let interval: Int
    let lease_seconds: Int
    var stored: Bool? = nil

    var valid: Bool {
        ok && user_id > 0 && trip_id >= 0 && (10...300).contains(interval)
            && (1...30).contains(lease_seconds)
    }
}

private final class NoGeoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

/// Credentials stay in WK's cookie store. Each request takes a fresh, origin-filtered snapshot.
/// No shared URLSession cookie jar, disk cache, persistent copied token or redirect replay.
final class GeoSession {
    private let cookies: WKHTTPCookieStore
    private let session: URLSession
    private var task: URLSessionDataTask?
    private var generation = 0
    private var cachedCookies: [HTTPCookie] = []
    private var cachedHost: String?

    init(cookies: WKHTTPCookieStore, configuration: URLSessionConfiguration = .ephemeral) {
        self.cookies = cookies
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 10
        session = URLSession(configuration: configuration, delegate: NoGeoRedirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }
    func cancel() { generation += 1; task?.cancel(); task = nil }

    func clear() { cancel(); cachedCookies = []; cachedHost = nil }

    static func authCookies(_ values: [HTTPCookie], for url: URL, now: Date = Date()) -> [HTTPCookie] {
        guard OriginPolicy.trusted(url), let host = url.host?.lowercased() else { return [] }
        let names: Set<String> = ["sfuser", "sfpass", "sfsalt", "sfuser_direct", "ttimp", "PHPSESSID"]
        let eligible = values.filter { cookie in
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return names.contains(cookie.name) && (host == domain || host.hasSuffix("." + domain))
                && OriginPolicy.hosts.contains(domain) && cookie.path == "/"
                && (cookie.expiresDate == nil || cookie.expiresDate! > now)
        }.sorted { $0.domain.count > $1.domain.count }
        // Prefer the most specific domain. Never send conflicting duplicate cookie names.
        var selected: [String: HTTPCookie] = [:]
        for cookie in eligible where selected[cookie.name] == nil { selected[cookie.name] = cookie }
        return selected.values.sorted { $0.name < $1.name }
    }

    func request(origin: URL, payload: [String: Any], expectedUser: Int? = nil,
                 useCachedCookies: Bool = false,
                 completion: @escaping (Result<GeoPolicy, Error>) -> Void) {
        perform(origin: origin, path: "/ajax/ios_geo.php", payload: payload, expectedUser: expectedUser,
                useCachedCookies: useCachedCookies) { result in
            switch result {
            case .failure(let error): completion(.failure(error))
            case .success(let data):
                guard let policy = try? JSONDecoder().decode(GeoPolicy.self, from: data), policy.valid else {
                    completion(.failure(URLError(.cannotParseResponse))); return
                }
                completion(.success(policy))
            }
        }
    }

    func perform(origin: URL, path: String, payload: [String: Any], expectedUser: Int? = nil,
                 useCachedCookies: Bool = false, anonymousRevocation: Bool = false,
                 completion: @escaping (Result<Data, Error>) -> Void) {
        cancel()
        let requestGeneration = generation
        guard OriginPolicy.trusted(origin), ["/ajax/ios_geo.php", "/ajax/ios_push.php"].contains(path),
              !anonymousRevocation || (path == "/ajax/ios_push.php" && payload["action"] as? String == "revoke"),
              let endpoint = URL(string: path, relativeTo: origin)?.absoluteURL,
              let body = try? JSONSerialization.data(withJSONObject: payload) else {
            completion(.failure(URLError(.badURL))); return
        }
        let consume: ([HTTPCookie]) -> Void = { [weak self] values in
            guard let self = self, self.generation == requestGeneration else { return }
            let selected = Self.authCookies(values, for: endpoint)
            let uid = selected.first { $0.name == "sfuser" }.flatMap { Int($0.value) }
            guard anonymousRevocation || (uid != nil && (expectedUser == nil || uid == expectedUser)) else {
                completion(.failure(URLError(.userAuthenticationRequired))); return
            }
            if !useCachedCookies && !anonymousRevocation { self.cachedCookies = selected; self.cachedHost = endpoint.host }
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"; request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("1", forHTTPHeaderField: "X-Dobra-IOS")
            if !anonymousRevocation {
                for (name, value) in HTTPCookie.requestHeaderFields(with: selected) { request.setValue(value, forHTTPHeaderField: name) }
            }
            self.task = self.session.dataTask(with: request) { [weak self] data, response, error in
                DispatchQueue.main.async {
                    guard let self = self, self.generation == requestGeneration else { return }
                    self.task = nil
                    if let response=response as? HTTPURLResponse, response.statusCode==401 {
                        completion(.failure(URLError(.userAuthenticationRequired))); return
                    }
                    guard error == nil, let response = response as? HTTPURLResponse,
                          response.statusCode == 200, let data = data, data.count <= 4096,
                          let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                          json["ok"] as? Bool == true,
                          anonymousRevocation || (json["user_id"] as? Int == uid) else {
                        completion(.failure(error ?? URLError(.cannotParseResponse))); return
                    }
                    completion(.success(data))
                }
            }
            self.task?.resume()
        }
        if anonymousRevocation { consume([]) }
        else if useCachedCookies {
            guard cachedHost == endpoint.host else { completion(.failure(URLError(.userAuthenticationRequired))); return }
            consume(cachedCookies)
        } else { cookies.getAllCookies(consume) }
    }
}
