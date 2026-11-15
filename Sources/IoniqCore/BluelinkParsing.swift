import Foundation

/// Maps raw Bluelink USA JSON into app models. Field paths mirror
/// hyundai_kia_connect_api's HyundaiBlueLinkApiUSA._update_vehicle_properties.
public enum BluelinkParsing {
    public static func vehicles(from root: Any) throws -> [VehicleIdentity] {
        guard let entries = JSON.value(root, "enrolledVehicleDetails") as? [Any] else {
            // Hyundai answers a stale/invalid token with a body that lacks this key.
            throw BluelinkError.authentication("enrollment details missing from response")
        }
        return entries.compactMap { entry in
            let details = JSON.value(entry, "vehicleDetails")
            guard let vin = JSON.string(JSON.value(details, "vin")),
                  let regId = JSON.string(JSON.value(details, "regid")) else { return nil }
            let modelCode = JSON.string(JSON.value(details, "modelCode"))
            return VehicleIdentity(
                vin: vin,
                regId: regId,
                name: JSON.string(JSON.value(details, "nickName")) ?? modelCode ?? vin,
                generation: JSON.string(JSON.value(details, "vehicleGeneration")) ?? "2",
                modelCode: modelCode,
                isElectric: JSON.string(JSON.value(details, "evStatus")) == "E",
                isEnrolled: JSON.string(JSON.value(details, "enrollmentStatus")) != "CANCELLED"
            )
        }
    }

    public static func snapshot(identity: VehicleIdentity, statusRoot: Any, fetchedAt: Date) -> VehicleSnapshot {
        let status = JSON.value(statusRoot, "vehicleStatus") ?? statusRoot
        var snapshot = VehicleSnapshot(identity: identity, fetchedAt: fetchedAt)

        snapshot.isLocked = JSON.bool(JSON.value(status, "doorLock"))

        let doorFlags = ["frontLeft", "frontRight", "backLeft", "backRight"]
            .compactMap { JSON.bool(JSON.value(status, "doorOpen", $0)) }
        let otherFlags = [JSON.bool(JSON.value(status, "trunkOpen")), JSON.bool(JSON.value(status, "hoodOpen"))]
            .compactMap { $0 }
        let openFlags = doorFlags + otherFlags
        snapshot.doorsOpen = openFlags.isEmpty ? nil : openFlags.contains(true)

        snapshot.batteryPercent = JSON.int(JSON.value(status, "evStatus", "batteryStatus"))
        snapshot.isCharging = JSON.bool(JSON.value(status, "evStatus", "batteryCharge"))
        // batteryPlugin is an int plug type (0 = none); any non-zero value means plugged in.
        snapshot.isPluggedIn = JSON.bool(JSON.value(status, "evStatus", "batteryPlugin"))
        snapshot.engineRunning = JSON.bool(JSON.value(status, "engine"))

        let rangePath = ["evStatus", "drvDistance", "0", "rangeByFuel", "evModeRange"]
        if let value = JSON.double(JSON.value(status, path: rangePath + ["value"])) {
            let unit = JSON.int(JSON.value(status, path: rangePath + ["unit"]))
            snapshot.rangeMiles = unit == 1 ? value * 0.621371 : value
        }

        if let soc = JSON.int(JSON.value(status, "battery", "batSoc")), (0...100).contains(soc) {
            snapshot.battery12VPercent = soc
        }
        snapshot.odometerMiles = JSON.double(JSON.value(status, "odometer"))
        snapshot.lastUpdatedAt = parseDate(JSON.string(JSON.value(status, "dateTime")))
        return snapshot
    }

    /// Accepts "2026-11-15T18:20:30Z", "2026-11-15T18:20:30.000Z", compact
    /// "20261115182030" (UTC) and "Sat, 15 Nov 2026 18:20:30 GMT".
    public static func parseDate(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(raw) { return date }
        if let date = try? Date.ISO8601FormatStyle().parse(raw) { return date }

        let digits = raw.filter(\.isNumber)
        if digits.count >= 14, raw.first?.isNumber == true {
            let s = Array(digits.prefix(14))
            func part(_ range: Range<Int>) -> Int? { Int(String(s[range])) }
            var components = DateComponents()
            components.year = part(0..<4)
            components.month = part(4..<6)
            components.day = part(6..<8)
            components.hour = part(8..<10)
            components.minute = part(10..<12)
            components.second = part(12..<14)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            return calendar.date(from: components)
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: raw)
    }
}
