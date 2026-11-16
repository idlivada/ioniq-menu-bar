import Foundation

/// Path-based accessor over `JSONSerialization` output with lenient coercion.
/// Hyundai's API is loosely typed (booleans as 0/1, numbers as strings, fields
/// that come and go), so parsing goes through here rather than strict Codable.
enum JSON {
    static func parse(_ data: Data) throws -> Any {
        do {
            return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw BluelinkError.invalidResponse("body is not JSON")
        }
    }

    static func value(_ root: Any?, _ path: String...) -> Any? {
        value(root, path: path)
    }

    static func value(_ root: Any?, path: [String]) -> Any? {
        var current = root
        for key in path {
            if let dict = current as? [String: Any] {
                current = dict[key]
            } else if let array = current as? [Any], let index = Int(key), array.indices.contains(index) {
                current = array[index]
            } else {
                return nil
            }
            if current == nil || current is NSNull { return nil }
        }
        return current
    }

    static func bool(_ any: Any?) -> Bool? {
        switch any {
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue }
            return number.intValue != 0
        case let string as String:
            switch string.trimmingCharacters(in: .whitespaces).lowercased() {
            case "true", "1", "y", "yes", "on": return true
            case "false", "0", "n", "no", "off": return false
            default: return nil
            }
        default:
            return nil
        }
    }

    static func double(_ any: Any?) -> Double? {
        switch any {
        case let number as NSNumber: return number.doubleValue
        case let string as String: return Double(string.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    static func int(_ any: Any?) -> Int? {
        guard let d = double(any), d.isFinite else { return nil }
        return Int(d.rounded())
    }

    static func string(_ any: Any?) -> String? {
        switch any {
        case let string as String: return string
        case let number as NSNumber: return number.stringValue
        default: return nil
        }
    }
}

/// Strips secrets from raw API bodies before they reach a log file.
public enum Redactor {
    /// Credentials and tokens. Always string-valued in Bluelink responses.
    private static let secretKeys = [
        "access_token", "refresh_token", "accessToken", "refreshToken",
        "blueLinkServicePin", "password", "pin",
    ]

    /// Personal data that the enrollment and status responses carry: account
    /// holder and driver identity, contact details, home address, vehicle
    /// location and account numbers. Values may be strings or numbers.
    private static let personalKeys = [
        "username", "loginId", "userId", "email", "notificationEmail",
        "firstName", "lastName", "number", "telematicsPhoneNumber",
        "street", "city", "postalCode",
        "lat", "lon", "alt",
        "accountId", "billingAccountNumber", "idmId", "nadid", "enrollmentCode",
    ]

    private static let secretRegex: NSRegularExpression? = {
        let keys = secretKeys.joined(separator: "|")
        return try? NSRegularExpression(pattern: "\"(\(keys))\"\\s*:\\s*\"[^\"]*\"", options: [.caseInsensitive])
    }()

    private static let personalRegex: NSRegularExpression? = {
        let keys = personalKeys.joined(separator: "|")
        return try? NSRegularExpression(pattern: "\"(\(keys))\"\\s*:\\s*(\"[^\"]*\"|-?[0-9][0-9.eE+-]*)", options: [])
    }()

    /// Strips credentials, tokens and personal data from a JSON text so that
    /// `--raw` output and the debug log are safe to attach to a bug report.
    public static func redact(_ text: String) -> String {
        var result = text
        for regex in [secretRegex, personalRegex] {
            guard let regex else { continue }
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "\"$1\":\"***\"")
        }
        return result
    }
}
