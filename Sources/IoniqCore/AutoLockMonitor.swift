import Foundation

/// Pure state machine behind the auto-lock feature. The app feeds it every
/// snapshot it receives and asks which vehicles are due. No I/O, injectable
/// clock, so it is fully unit-testable.
///
/// Rules:
/// - The timer starts when a vehicle is first seen unlocked *and parked*; it
///   restarts if the car is driven and parked again, and clears when locked.
/// - A lock fires only when the delay has elapsed, the ignition is off, no
///   door/trunk/hood is open, and no other command is in flight for that VIN.
/// - Each unlock episode gets exactly one attempt; a rejected lock is not
///   retried until the car has been seen locked again.
public struct AutoLockMonitor: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        case locked
        case failed(String)
    }

    public struct Event: Equatable, Sendable {
        public let date: Date
        public let outcome: Outcome
    }

    public var delay: TimeInterval
    public var enabledVINs: Set<String>
    public private(set) var unlockedSince: [String: Date] = [:]
    public private(set) var lastEvent: [String: Event] = [:]
    private var attempted: Set<String> = []
    private var lastReportedAt: [String: Date] = [:]

    public init(delay: TimeInterval = 15 * 60, enabledVINs: Set<String> = []) {
        self.delay = delay
        self.enabledVINs = enabledVINs
    }

    public mutating func observe(_ snapshot: VehicleSnapshot, now: Date) {
        let vin = snapshot.vin
        defer {
            if let reported = snapshot.lastUpdatedAt { lastReportedAt[vin] = reported }
        }

        if snapshot.isLocked == true {
            unlockedSince[vin] = nil
            attempted.remove(vin)
            return
        }
        if snapshot.engineRunning == true {
            // Driving: the "left unlocked" clock only runs once parked.
            unlockedSince[vin] = nil
            return
        }
        guard snapshot.isLocked == false, unlockedSince[vin] == nil else { return }

        // Prefer the car's own report time when it is newer than what we had,
        // so the delay counts from when Hyundai learned of the unlock, not from
        // whenever our poll happened to land.
        var since = now
        if let reported = snapshot.lastUpdatedAt,
           let previous = lastReportedAt[vin],
           reported > previous, reported <= now {
            since = reported
        }
        unlockedSince[vin] = since
    }

    public func deadline(for vin: String) -> Date? {
        unlockedSince[vin].map { $0.addingTimeInterval(delay) }
    }

    /// Enabled, currently unlocked, and no attempt made yet this episode.
    public func isArmed(_ vin: String) -> Bool {
        enabledVINs.contains(vin) && unlockedSince[vin] != nil && !attempted.contains(vin)
    }

    public var hasArmedVehicle: Bool {
        enabledVINs.contains(where: isArmed)
    }

    public func hasAttempted(_ vin: String) -> Bool {
        attempted.contains(vin)
    }

    public func vehiclesDue(now: Date, snapshots: [VehicleSnapshot], busy: Set<String>) -> [String] {
        snapshots.compactMap { snapshot in
            let vin = snapshot.vin
            guard enabledVINs.contains(vin),
                  !attempted.contains(vin),
                  !busy.contains(vin),
                  snapshot.isLocked == false,
                  snapshot.engineRunning == false,
                  snapshot.doorsOpen != true,
                  let deadline = deadline(for: vin),
                  now >= deadline else { return nil }
            return vin
        }
    }

    public mutating func markAttempted(_ vin: String) {
        attempted.insert(vin)
    }

    public mutating func record(_ vin: String, outcome: Outcome, at date: Date) {
        lastEvent[vin] = Event(date: date, outcome: outcome)
    }
}
