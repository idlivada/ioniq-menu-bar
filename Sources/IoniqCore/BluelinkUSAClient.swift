import Foundation

public struct BluelinkCredentials: Hashable, Sendable {
    public let username: String
    public let password: String
    public let pin: String

    public init(username: String, password: String, pin: String) {
        self.username = username
        self.password = password
        self.pin = pin
    }
}

public struct AuthToken: Hashable, Sendable {
    public let accessToken: String
    public let refreshToken: String?
    public let expiresAt: Date

    public init(accessToken: String, refreshToken: String?, expiresAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    public func isValid(at date: Date, margin: TimeInterval = 60) -> Bool {
        expiresAt.timeIntervalSince(date) > margin
    }
}

public enum LockAction: String, Sendable {
    case lock
    case unlock
}

public enum ActionStatus: Equatable, Sendable {
    case success
    case failed
    case pending
    case timeout
}

/// Abstracts URLSession so tests can replay fixtures.
public protocol BluelinkTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: BluelinkTransport {
    private let session: URLSession

    public init(timeout: TimeInterval = 30) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout * 2
        configuration.httpAdditionalHeaders = nil
        session = URLSession(configuration: configuration)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw BluelinkError.invalidResponse("not an HTTP response")
            }
            return (data, http)
        } catch let error as BluelinkError {
            throw error
        } catch {
            throw BluelinkError.network(error.localizedDescription)
        }
    }
}

/// Thin client for the Bluelink USA (Hyundai) telematics API. Stateless: the
/// caller supplies credentials and a token; see `BluelinkSession` for the
/// stateful wrapper the app uses.
///
/// Endpoints and headers follow hyundai_kia_connect_api's HyundaiBlueLinkApiUSA
/// and BetterBlueKit's HyundaiUSAAPIClient, which agree on every call used here.
public final class BluelinkUSAClient: Sendable {
    public static let host = "api.telematics.hyundaiusa.com"
    private static let clientID = "m66129Bb-em93-SPAHYN-bZ91-am4540zp19920"
    private static let clientSecret = "v558o935-6nne-423i-baa8"
    private static let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/75.0.3770.142 Safari/537.36"

    private let transport: any BluelinkTransport
    private let log: (@Sendable (String) -> Void)?
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (TimeInterval) async throws -> Void

    public init(
        transport: any BluelinkTransport = URLSessionTransport(),
        log: (@Sendable (String) -> Void)? = nil,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.transport = transport
        self.log = log
        self.now = now
        self.sleep = sleep
    }

    // MARK: Auth

    public func login(_ credentials: BluelinkCredentials) async throws -> AuthToken {
        let request = makeRequest("POST", path: "/v2/ac/oauth/token", headers: baseHeaders(),
                                  body: ["username": credentials.username, "password": credentials.password])
        do {
            let (data, _) = try await perform(request, label: "login")
            return try parseToken(data)
        } catch let error as BluelinkError {
            // A wrong password comes back as an API error body; surface it as auth.
            if case .api(_, _, let message) = error { throw BluelinkError.authentication(message) }
            throw error
        }
    }

    public func refresh(_ token: AuthToken, credentials: BluelinkCredentials) async throws -> AuthToken {
        guard let refreshToken = token.refreshToken else {
            return try await login(credentials)
        }
        // The endpoint insists on username + password even for a refresh grant.
        let request = makeRequest("POST", path: "/v2/ac/oauth/token", headers: baseHeaders(), body: [
            "username": credentials.username,
            "password": credentials.password,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
        ])
        do {
            let (data, _) = try await perform(request, label: "refresh")
            return try parseToken(data)
        } catch {
            log?("refresh failed (\(error)); falling back to full login")
            return try await login(credentials)
        }
    }

    // MARK: Vehicles

    public func vehicles(credentials: BluelinkCredentials, token: AuthToken) async throws -> [VehicleIdentity] {
        let encodedUser = credentials.username.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? credentials.username
        let request = makeRequest("GET", path: "/ac/v2/enrollment/details/\(encodedUser)",
                                  headers: authHeaders(credentials, token))
        let (data, _) = try await perform(request, label: "vehicles")
        return try BluelinkParsing.vehicles(from: JSON.parse(data))
    }

    /// Cached state from Hyundai's servers, or with `forceRefresh` a live read
    /// that wakes the car (slow, and it drains the 12V battery if overused).
    public func status(of vehicle: VehicleIdentity, credentials: BluelinkCredentials, token: AuthToken,
                       forceRefresh: Bool = false) async throws -> VehicleSnapshot {
        var headers = vehicleHeaders(credentials, token, vehicle)
        headers["refresh"] = forceRefresh ? "true" : "false"
        let request = makeRequest("GET", path: "/ac/v2/rcs/rvs/vehicleStatus", headers: headers)
        let (data, _) = try await perform(request, label: forceRefresh ? "status(force)" : "status")
        let root = try JSON.parse(data)
        guard JSON.value(root, "vehicleStatus") != nil else {
            throw BluelinkError.invalidResponse("vehicleStatus missing")
        }
        return BluelinkParsing.snapshot(identity: vehicle, statusRoot: root, fetchedAt: now())
    }

    // MARK: Location

    /// Last known position from Hyundai. Throws `invalidResponse` when the
    /// server has no fix (it answers with 0,0 or without `coord`).
    public func location(of vehicle: VehicleIdentity, credentials: BluelinkCredentials,
                         token: AuthToken) async throws -> VehicleLocation {
        let request = makeRequest("GET", path: "/ac/v2/rcs/rfc/findMyCar",
                                  headers: vehicleHeaders(credentials, token, vehicle))
        let (data, _) = try await perform(request, label: "findMyCar")
        guard let location = BluelinkParsing.location(from: try JSON.parse(data)) else {
            throw BluelinkError.invalidResponse("no location for this vehicle")
        }
        return location
    }

    // MARK: Commands

    /// Sends a remote command and returns the transaction id to poll, if Hyundai gave one.
    public func send(_ command: RemoteCommand, vehicle: VehicleIdentity, credentials: BluelinkCredentials,
                     token: AuthToken) async throws -> String? {
        if command.requiresElectricVehicle, !vehicle.isElectric {
            throw BluelinkError.api(code: "unsupported", subCode: nil,
                                    message: "\(command.name) is only available for electric vehicles")
        }
        var headers = vehicleHeaders(credentials, token, vehicle)
        if command.sendsAppCloudVIN { headers["APPCLOUD-VIN"] = vehicle.vin }
        let request = makeRequest("POST", path: command.path(for: vehicle), headers: headers,
                                  body: command.body(username: credentials.username, vehicle: vehicle))
        let (_, http) = try await perform(request, label: command.name)
        for key in ["tmsTid", "transactionId", "Xid"] {
            if let value = http.value(forHTTPHeaderField: key), !value.isEmpty { return value }
        }
        log?("\(command.name): no transaction id in response headers")
        return nil
    }

    /// Sends lock/unlock and returns the transaction id to poll, if Hyundai gave one.
    public func sendLock(_ action: LockAction, vehicle: VehicleIdentity, credentials: BluelinkCredentials,
                         token: AuthToken) async throws -> String? {
        try await send(action == .lock ? .lock : .unlock, vehicle: vehicle, credentials: credentials, token: token)
    }

    public func actionStatus(id: String, vehicle: VehicleIdentity, credentials: BluelinkCredentials,
                             token: AuthToken, serviceType: String = "REMOTE_POLL") async throws -> ActionStatus {
        var headers = vehicleHeaders(credentials, token, vehicle)
        headers["tid"] = id
        headers["login_id"] = credentials.username
        headers["service_type"] = serviceType
        let request = makeRequest("GET", path: "/ac/v2/rmt/getRunningStatus", headers: headers)
        let (data, _) = try await perform(request, label: "actionStatus")
        guard !data.isEmpty, let root = try? JSON.parse(data) else { return .pending }
        switch JSON.string(JSON.value(root, "status"))?.uppercased() {
        case "SUCCESS": return .success
        case "ERROR": return .failed
        default: return .pending
        }
    }

    public func awaitAction(id: String, vehicle: VehicleIdentity, credentials: BluelinkCredentials, token: AuthToken,
                            serviceType: String = "REMOTE_POLL",
                            timeout: TimeInterval = 120, interval: TimeInterval = 2) async throws -> ActionStatus {
        let deadline = now().addingTimeInterval(timeout)
        while true {
            let status = try await actionStatus(id: id, vehicle: vehicle, credentials: credentials, token: token,
                                                serviceType: serviceType)
            if status != .pending { return status }
            if now() >= deadline { return .timeout }
            try await sleep(interval)
        }
    }

    // MARK: Plumbing

    private func baseHeaders() -> [String: String] {
        let offsetHours = TimeZone.current.secondsFromGMT() / 3600
        return [
            "content-type": "application/json;charset=UTF-8",
            "accept": "application/json, text/plain, */*",
            "accept-language": "en-US,en;q=0.9",
            "user-agent": Self.userAgent,
            "origin": "https://\(Self.host)",
            "referer": "https://\(Self.host)/login",
            "from": "SPA",
            "to": "ISS",
            "language": "0",
            "offset": String(offsetHours),
            "refresh": "false",
            "encryptFlag": "false",
            "brandIndicator": "H",
            "client_id": Self.clientID,
            "clientSecret": Self.clientSecret,
        ]
    }

    private func authHeaders(_ credentials: BluelinkCredentials, _ token: AuthToken) -> [String: String] {
        var headers = baseHeaders()
        headers["username"] = credentials.username
        headers["accessToken"] = token.accessToken
        headers["blueLinkServicePin"] = credentials.pin
        return headers
    }

    private func vehicleHeaders(_ credentials: BluelinkCredentials, _ token: AuthToken,
                                _ vehicle: VehicleIdentity) -> [String: String] {
        var headers = authHeaders(credentials, token)
        headers["registrationId"] = vehicle.regId
        headers["vin"] = vehicle.vin
        headers["gen"] = vehicle.generation
        return headers
    }

    private func makeRequest(_ method: String, path: String, headers: [String: String],
                             body: [String: Any]? = nil) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://\(Self.host)\(path)")!)
        request.httpMethod = method
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if let body {
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    private func perform(_ request: URLRequest, label: String) async throws -> (Data, HTTPURLResponse) {
        let (data, http) = try await transport.send(request)
        if let log {
            let body = String(data: data, encoding: .utf8) ?? "<\(data.count) bytes>"
            log("\(label) → HTTP \(http.statusCode) \(Redactor.redact(body))")
        }
        try Self.checkForErrors(data: data, http: http)
        return (data, http)
    }

    private func parseToken(_ data: Data) throws -> AuthToken {
        let root = try JSON.parse(data)
        guard let accessToken = JSON.string(JSON.value(root, "access_token")) else {
            throw BluelinkError.authentication(JSON.string(JSON.value(root, "errorMessage")) ?? "no access token returned")
        }
        let expiresIn = JSON.double(JSON.value(root, "expires_in")) ?? 1800
        return AuthToken(accessToken: accessToken,
                         refreshToken: JSON.string(JSON.value(root, "refresh_token")),
                         expiresAt: now().addingTimeInterval(expiresIn))
    }

    /// Hyundai signals most failures with HTTP 200 and an `errorCode` body, so
    /// the body is inspected before the status code.
    static func checkForErrors(data: Data, http: HTTPURLResponse) throws {
        if !data.isEmpty,
           let root = try? JSONSerialization.jsonObject(with: data),
           let dict = root as? [String: Any],
           let codeValue = dict["errorCode"] {
            let code = JSON.string(codeValue) ?? "?"
            let subCode = JSON.string(dict["errorSubCode"])
            let message = JSON.string(dict["errorMessage"]) ?? "unknown error"
            if code == "502", subCode == "HT_534" { throw BluelinkError.rateLimited }
            if code == "502", subCode == "HT_533" { throw BluelinkError.vehicleBusy }
            if http.statusCode == 401 || http.statusCode == 403 || code == "401" {
                throw BluelinkError.authentication(message)
            }
            throw BluelinkError.api(code: code, subCode: subCode, message: message)
        }
        switch http.statusCode {
        case 200..<300:
            return
        case 401, 403:
            throw BluelinkError.authentication("HTTP \(http.statusCode)")
        default:
            let snippet = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw BluelinkError.api(code: "HTTP \(http.statusCode)", subCode: nil, message: snippet)
        }
    }
}
