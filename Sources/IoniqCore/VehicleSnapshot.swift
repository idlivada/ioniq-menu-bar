import Foundation

/// Static facts about a vehicle from the enrollment list.
public struct VehicleIdentity: Hashable, Codable, Sendable, Identifiable {
    public var id: String { vin }
    public let vin: String
    public let regId: String
    public let name: String
    public let generation: String
    public let modelCode: String?
    public let isElectric: Bool
    public let isEnrolled: Bool

    public init(vin: String, regId: String, name: String, generation: String = "2",
                modelCode: String? = nil, isElectric: Bool = true, isEnrolled: Bool = true) {
        self.vin = vin
        self.regId = regId
        self.name = name
        self.generation = generation
        self.modelCode = modelCode
        self.isElectric = isElectric
        self.isEnrolled = isEnrolled
    }
}

public enum ChargeState: String, Codable, Sendable {
    case charging
    case pluggedNotCharging
    case unplugged
    case unknown
}

public enum MotionState: String, Codable, Sendable {
    case driving
    case parked
    case unknown
}

/// Where the car last reported itself. Comes from the `findMyCar` endpoint or,
/// when Hyundai includes it, from the status response.
public struct VehicleLocation: Hashable, Codable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var altitude: Double?
    public var reportedAt: Date?

    public init(latitude: Double, longitude: Double, altitude: Double? = nil, reportedAt: Date? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.reportedAt = reportedAt
    }

    /// Opens a pin at the coordinate in Google Maps (web, so the default browser handles it).
    public var googleMapsURL: URL {
        var components = URLComponents(string: "https://www.google.com/maps/search/")!
        components.queryItems = [
            URLQueryItem(name: "api", value: "1"),
            URLQueryItem(name: "query", value: "\(latitude),\(longitude)"),
        ]
        return components.url!
    }
}

/// One vehicle's state as last reported to Hyundai. Optionals mean "the API did
/// not say", which the UI shows as unknown rather than guessing.
public struct VehicleSnapshot: Hashable, Codable, Sendable, Identifiable {
    public var id: String { identity.vin }
    public var identity: VehicleIdentity
    public var vin: String { identity.vin }
    public var name: String { identity.name }

    public var isLocked: Bool?
    /// True if any door, the trunk or the hood is open; nil when the API reported none of them.
    public var doorsOpen: Bool?
    /// Human-readable names of whatever is open ("front left door", "trunk", "hood").
    public var openParts: [String] = []
    public var batteryPercent: Int?
    public var isCharging: Bool?
    public var isPluggedIn: Bool?
    /// Ignition on. The US API exposes no speed or gear, so this is the only driving signal.
    public var engineRunning: Bool?
    public var rangeMiles: Double?
    public var battery12VPercent: Int?
    public var odometerMiles: Double?
    /// Minutes until the current charge reaches its target, when charging.
    public var minutesToTargetCharge: Int?
    /// Instantaneous charging power in kW, when Hyundai reports it.
    public var chargingPowerKW: Double?
    /// Target state of charge for AC (plug type 1) and DC (plug type 0) charging.
    public var chargeLimitAC: Int?
    public var chargeLimitDC: Int?
    /// Remote climate (HVAC) currently running.
    public var climateOn: Bool?
    /// Any tire pressure warning lamp lit.
    public var tirePressureWarning: Bool?
    public var location: VehicleLocation?
    /// When the car last reported this state to Hyundai (not when we fetched it).
    public var lastUpdatedAt: Date?
    public var fetchedAt: Date

    public init(identity: VehicleIdentity, fetchedAt: Date = Date()) {
        self.identity = identity
        self.fetchedAt = fetchedAt
    }

    public var chargeState: ChargeState {
        switch (isCharging, isPluggedIn) {
        case (true?, _): return .charging
        case (_, true?): return .pluggedNotCharging
        case (_, false?), (false?, nil): return .unplugged
        default: return .unknown
        }
    }

    public var motionState: MotionState {
        switch engineRunning {
        case true?: return .driving
        case false?: return .parked
        case nil: return .unknown
        }
    }
}
