import Foundation

/// Every failure the Bluelink layer can surface. Kept small on purpose so the UI
/// can pattern-match and show a sensible message for each.
public enum BluelinkError: Error, Equatable, Sendable {
    case notConfigured
    case authentication(String)
    case network(String)
    case api(code: String, subCode: String?, message: String)
    case vehicleBusy
    case rateLimited
    case actionFailed(String)
    case actionTimeout
    case invalidResponse(String)
    case unknownVehicle(String)

    public var isAuthentication: Bool {
        if case .authentication = self { return true }
        return false
    }
}

extension BluelinkError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Bluelink credentials are not set up."
        case .authentication(let message):
            return "Sign-in failed: \(message)"
        case .network(let message):
            return "Network error: \(message)"
        case .api(let code, let subCode, let message):
            let suffix = subCode.map { " (\($0))" } ?? ""
            return "Bluelink error \(code)\(suffix): \(message)"
        case .vehicleBusy:
            return "The vehicle is still processing a previous request. Try again in a minute."
        case .rateLimited:
            return "Bluelink rate limit reached. Try again later."
        case .actionFailed(let action):
            return "The vehicle rejected the \(action) command."
        case .actionTimeout:
            return "The vehicle did not confirm the command in time."
        case .invalidResponse(let message):
            return "Unexpected response from Bluelink: \(message)"
        case .unknownVehicle(let vin):
            return "No vehicle with VIN \(vin) on this account."
        }
    }
}
