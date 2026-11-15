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
    private static let secretKeys = [
        "access_token", "refresh_token", "accessToken", "refreshToken",
        "blueLinkServicePin", "password", "pin",
    ]

    public static func redact(_ text: String) -> String {
        let keys = secretKeys.joined(separator: "|")
        let pattern = "\"(\(keys))\"\\s*:\\s*\"[^\"]*\""
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "\"$1\":\"***\"")
    }
}
