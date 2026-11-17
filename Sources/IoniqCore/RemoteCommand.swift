import Foundation

/// Settings for a remote climate (HVAC) start. Temperatures are Fahrenheit,
/// which is what Bluelink USA expects (`airTemp.unit = 1`).
public struct ClimateOptions: Hashable, Codable, Sendable {
    public static let temperatureRange = 62...82
    public static let durationRange = 1...10

    public var temperatureF: Int
    public var defrost: Bool
    /// Rear window and side mirror heat (`heating1`).
    public var heating: Bool
    public var durationMinutes: Int

    public init(temperatureF: Int = 70, defrost: Bool = false, heating: Bool = false, durationMinutes: Int = 10) {
        self.temperatureF = min(max(temperatureF, Self.temperatureRange.lowerBound), Self.temperatureRange.upperBound)
        self.defrost = defrost
        self.heating = heating
        self.durationMinutes = min(max(durationMinutes, Self.durationRange.lowerBound), Self.durationRange.upperBound)
    }
}

/// Every remote command the app can send. Paths, bodies and the poll
/// `service_type` mirror hyundai_kia_connect_api's HyundaiBlueLinkApiUSA.
public enum RemoteCommand: Hashable, Sendable {
    case lock
    case unlock
    case startClimate(ClimateOptions)
    case stopClimate
    case startCharge
    case stopCharge
    case setChargeLimits(ac: Int, dc: Int)
    case flashLights
    case hornAndLights

    public static let chargeLimitRange = 50...100

    /// Short label for errors and logs.
    public var name: String {
        switch self {
        case .lock: return "lock"
        case .unlock: return "unlock"
        case .startClimate: return "climate start"
        case .stopClimate: return "climate stop"
        case .startCharge: return "charge start"
        case .stopCharge: return "charge stop"
        case .setChargeLimits: return "charge limits"
        case .flashLights: return "lights"
        case .hornAndLights: return "horn and lights"
        }
    }

    /// Commands that change state the status endpoint reports, so the caller
    /// should re-read the vehicle afterwards.
    public var changesVehicleState: Bool {
        switch self {
        case .flashLights, .hornAndLights: return false
        default: return true
        }
    }

    public var requiresElectricVehicle: Bool {
        switch self {
        case .startCharge, .stopCharge, .setChargeLimits: return true
        default: return false
        }
    }

    func path(for vehicle: VehicleIdentity) -> String {
        switch self {
        case .lock: return "/ac/v2/rcs/rdo/off"
        case .unlock: return "/ac/v2/rcs/rdo/on"
        case .startClimate: return vehicle.isElectric ? "/ac/v2/evc/fatc/start" : "/ac/v2/rcs/rsc/start"
        case .stopClimate: return vehicle.isElectric ? "/ac/v2/evc/fatc/stop" : "/ac/v2/rcs/rsc/stop"
        case .startCharge: return "/ac/v2/evc/charge/start"
        case .stopCharge: return "/ac/v2/evc/charge/stop"
        case .setChargeLimits: return "/ac/v2/evc/charge/targetsoc/set"
        case .flashLights: return "/ac/v2/rcs/rhl/light"
        case .hornAndLights: return "/ac/v2/rcs/rhl/hnl"
        }
    }

    /// Lock and horn/light calls carry the VIN in an extra header.
    var sendsAppCloudVIN: Bool {
        switch self {
        case .lock, .unlock, .flashLights, .hornAndLights: return true
        default: return false
        }
    }

    /// `service_type` header for `getRunningStatus` polls of this command.
    var pollServiceType: String {
        switch self {
        case .flashLights: return "LIGHTS_ONLY"
        case .hornAndLights: return "HORN_AND_LIGHTS"
        default: return "REMOTE_POLL"
        }
    }

    func body(username: String, vehicle: VehicleIdentity) -> [String: Any]? {
        switch self {
        case .lock, .unlock, .flashLights, .hornAndLights:
            return ["userName": username, "vin": vehicle.vin]
        case .stopClimate, .startCharge, .stopCharge:
            return nil
        case .setChargeLimits(let ac, let dc):
            return ["targetSOClist": [
                ["plugType": 0, "targetSOClevel": dc],
                ["plugType": 1, "targetSOClevel": ac],
            ]]
        case .startClimate(let options):
            let seats: [String: Any] = [
                "drvSeatHeatState": 0, "astSeatHeatState": 0, "rlSeatHeatState": 0, "rrSeatHeatState": 0,
            ]
            if vehicle.isElectric {
                var body: [String: Any] = [
                    "airCtrl": 1,
                    "airTemp": ["value": String(options.temperatureF), "unit": 1],
                    "defrost": options.defrost,
                    "heating1": options.heating ? 1 : 0,
                ]
                if vehicle.generation == "3" {
                    body["igniOnDuration"] = options.durationMinutes
                    body["seatHeaterVentInfo"] = seats
                }
                return body
            }
            return [
                "Ims": 0,
                "airCtrl": 1,
                "airTemp": ["unit": 1, "value": options.temperatureF],
                "defrost": options.defrost,
                "heating1": options.heating ? 1 : 0,
                "igniOnDuration": options.durationMinutes,
                "seatHeaterVentInfo": seats,
                "username": username,
                "vin": vehicle.vin,
            ]
        }
    }
}
