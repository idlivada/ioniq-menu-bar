import Foundation

/// Stateful wrapper around `BluelinkUSAClient`: owns the token, refreshes it
/// when it is about to expire, retries once after an auth failure, and caches
/// the vehicle list. One instance per account.
public actor BluelinkSession {
    private let client: BluelinkUSAClient
    private let credentials: BluelinkCredentials
    private var token: AuthToken?
    private var cachedVehicles: [VehicleIdentity]?

    public init(credentials: BluelinkCredentials, client: BluelinkUSAClient = BluelinkUSAClient()) {
        self.credentials = credentials
        self.client = client
    }

    public func vehicles(forceReload: Bool = false) async throws -> [VehicleIdentity] {
        if !forceReload, let cachedVehicles { return cachedVehicles }
        let list = try await withToken { token in
            try await self.client.vehicles(credentials: self.credentials, token: token)
        }.filter(\.isEnrolled)
        cachedVehicles = list
        return list
    }

    public func vehicle(vin: String) async throws -> VehicleIdentity {
        guard let vehicle = try await vehicles().first(where: { $0.vin == vin }) else {
            throw BluelinkError.unknownVehicle(vin)
        }
        return vehicle
    }

    public func status(of vehicle: VehicleIdentity, forceRefresh: Bool = false) async throws -> VehicleSnapshot {
        try await withToken { token in
            try await self.client.status(of: vehicle, credentials: self.credentials, token: token, forceRefresh: forceRefresh)
        }
    }

    public func location(of vehicle: VehicleIdentity) async throws -> VehicleLocation {
        try await withToken { token in
            try await self.client.location(of: vehicle, credentials: self.credentials, token: token)
        }
    }

    // MARK: Commands

    /// Sends a command and waits for the car to confirm it. Throws
    /// `actionFailed` / `actionTimeout` when it does not.
    public func run(_ command: RemoteCommand, vehicle: VehicleIdentity) async throws {
        let transactionID = try await withToken { token in
            try await self.client.send(command, vehicle: vehicle, credentials: self.credentials, token: token)
        }
        guard let transactionID else {
            // No transaction id to poll; give the car a moment before anyone reads back.
            try await Task.sleep(for: .seconds(5))
            return
        }
        let result = try await withToken { token in
            try await self.client.awaitAction(id: transactionID, vehicle: vehicle, credentials: self.credentials,
                                              token: token, serviceType: command.pollServiceType)
        }
        switch result {
        case .failed: throw BluelinkError.actionFailed(command.name)
        case .timeout: throw BluelinkError.actionTimeout
        case .success, .pending: break
        }
    }

    /// Runs a state-changing command, then re-reads the cached state. Fields
    /// the command just set override the re-read, because Hyundai's cache can
    /// lag the car by a few seconds.
    public func perform(_ command: RemoteCommand, vehicle: VehicleIdentity) async throws -> VehicleSnapshot {
        try await run(command, vehicle: vehicle)
        var snapshot = try await status(of: vehicle)
        switch command {
        case .lock: snapshot.isLocked = true
        case .unlock: snapshot.isLocked = false
        case .startClimate: snapshot.climateOn = true
        case .stopClimate: snapshot.climateOn = false
        case .setChargeLimits(let ac, let dc):
            snapshot.chargeLimitAC = ac
            snapshot.chargeLimitDC = dc
        case .startCharge, .stopCharge, .flashLights, .hornAndLights: break
        }
        return snapshot
    }

    /// Locks or unlocks, waits for the car to confirm, then re-reads the cached state.
    public func setLocked(_ locked: Bool, vehicle: VehicleIdentity) async throws -> VehicleSnapshot {
        try await perform(locked ? .lock : .unlock, vehicle: vehicle)
    }

    /// Drops any cached state and signs in from scratch.
    public func testConnection() async throws -> [VehicleIdentity] {
        token = nil
        cachedVehicles = nil
        return try await vehicles(forceReload: true)
    }

    // MARK: Token handling

    private func validToken() async throws -> AuthToken {
        if let token, token.isValid(at: Date()) { return token }
        let fresh: AuthToken
        if let token {
            fresh = try await client.refresh(token, credentials: credentials)
        } else {
            fresh = try await client.login(credentials)
        }
        token = fresh
        return fresh
    }

    private func withToken<T>(_ operation: (AuthToken) async throws -> T) async throws -> T {
        let current = try await validToken()
        do {
            return try await operation(current)
        } catch let error as BluelinkError where error.isAuthentication {
            token = nil
            let fresh = try await validToken()
            return try await operation(fresh)
        }
    }
}
