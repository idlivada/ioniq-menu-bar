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
    public var batteryPercent: Int?
    public var isCharging: Bool?
    public var isPluggedIn: Bool?
    /// Ignition on. The US API exposes no speed or gear, so this is the only driving signal.
    public var engineRunning: Bool?
    public var rangeMiles: Double?
    public var battery12VPercent: Int?
    public var odometerMiles: Double?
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
