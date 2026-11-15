import XCTest
@testable import IoniqCore

final class AutoLockMonitorTests: XCTestCase {
    private let vin = VehicleIdentity.ioniq.vin
    private let delay: TimeInterval = 15 * 60

    private func monitor() -> AutoLockMonitor {
        AutoLockMonitor(delay: delay, enabledVINs: [vin])
    }

    private func due(_ monitor: AutoLockMonitor, _ snapshot: VehicleSnapshot, at date: Date, busy: Set<String> = []) -> [String] {
        monitor.vehiclesDue(now: date, snapshots: [snapshot], busy: busy)
    }

    func testFiresOnceAfterDelayWhenParkedWithDoorsClosed() {
        var monitor = monitor()
        let unlocked = VehicleSnapshot.make(locked: false)

        monitor.observe(unlocked, now: t0)
        XCTAssertTrue(monitor.isArmed(vin))
        XCTAssertEqual(monitor.deadline(for: vin), t0 + delay)
        XCTAssertEqual(due(monitor, unlocked, at: t0 + delay - 1), [])
        XCTAssertEqual(due(monitor, unlocked, at: t0 + delay), [vin])

        monitor.markAttempted(vin)
        XCTAssertFalse(monitor.isArmed(vin))
        XCTAssertEqual(due(monitor, unlocked, at: t0 + delay + 60), [], "one attempt per unlock episode")
    }

    func testDisabledVehicleNeverFires() {
        var monitor = AutoLockMonitor(delay: delay, enabledVINs: [])
        let unlocked = VehicleSnapshot.make(locked: false)
        monitor.observe(unlocked, now: t0)
        XCTAssertEqual(due(monitor, unlocked, at: t0 + delay * 2), [])
        XCTAssertFalse(monitor.hasArmedVehicle)
    }

    func testNeverFiresWhileEngineRunning() {
        var monitor = monitor()
        let driving = VehicleSnapshot.make(locked: false, engine: true)
        monitor.observe(driving, now: t0)
        XCTAssertNil(monitor.unlockedSince[vin], "clock does not run while driving")
        XCTAssertEqual(due(monitor, driving, at: t0 + delay * 2), [])

        // Parked at t0+10min: the 15 minutes count from parking, not from t0.
        let parked = VehicleSnapshot.make(locked: false, engine: false)
        monitor.observe(parked, now: t0 + 600)
        XCTAssertEqual(monitor.deadline(for: vin), t0 + 600 + delay)
        XCTAssertEqual(due(monitor, parked, at: t0 + delay + 60), [])
        XCTAssertEqual(due(monitor, parked, at: t0 + 600 + delay), [vin])
    }

    func testUnknownEngineStateIsTreatedAsUnsafe() {
        var monitor = monitor()
        let snapshot = VehicleSnapshot.make(locked: false, engine: nil)
        monitor.observe(snapshot, now: t0)
        XCTAssertEqual(due(monitor, snapshot, at: t0 + delay), [])
    }

    func testWaitsForDoorsToClose() {
        var monitor = monitor()
        let doorOpen = VehicleSnapshot.make(locked: false, doorsOpen: true)
        monitor.observe(doorOpen, now: t0)
        XCTAssertEqual(due(monitor, doorOpen, at: t0 + delay), [])

        let closed = VehicleSnapshot.make(locked: false, doorsOpen: false)
        monitor.observe(closed, now: t0 + delay)
        XCTAssertEqual(due(monitor, closed, at: t0 + delay), [vin], "timer kept running; fires as soon as the door closes")

        let unknownDoors = VehicleSnapshot.make(locked: false, doorsOpen: nil)
        XCTAssertEqual(due(monitor, unknownDoors, at: t0 + delay), [vin], "missing door data does not block")
    }

    func testSkipsBusyVehicle() {
        var monitor = monitor()
        let unlocked = VehicleSnapshot.make(locked: false)
        monitor.observe(unlocked, now: t0)
        XCTAssertEqual(due(monitor, unlocked, at: t0 + delay, busy: [vin]), [])
    }

    func testRelockThenUnlockStartsANewEpisode() {
        var monitor = monitor()
        let unlocked = VehicleSnapshot.make(locked: false)
        let locked = VehicleSnapshot.make(locked: true)

        monitor.observe(unlocked, now: t0)
        monitor.markAttempted(vin)
        monitor.record(vin, outcome: .failed("rejected"), at: t0 + delay)
        XCTAssertEqual(due(monitor, unlocked, at: t0 + delay * 3), [], "a failed attempt is not retried")

        monitor.observe(locked, now: t0 + delay * 3)
        XCTAssertNil(monitor.unlockedSince[vin])
        XCTAssertFalse(monitor.hasAttempted(vin))

        let t1 = t0 + delay * 4
        monitor.observe(unlocked, now: t1)
        XCTAssertEqual(monitor.deadline(for: vin), t1 + delay)
        XCTAssertEqual(due(monitor, unlocked, at: t1 + delay), [vin])
        XCTAssertEqual(monitor.lastEvent[vin]?.outcome, .failed("rejected"), "history survives across episodes")
    }

    func testUsesCarReportTimeWhenNewerThanPreviousReport() {
        var monitor = monitor()
        // First poll: locked, car reported at t0.
        monitor.observe(.make(locked: true, reportedAt: t0), now: t0 + 30)
        // Second poll 10 min later: unlocked, car reported the unlock 8 min ago.
        let reported = t0 + 120
        monitor.observe(.make(locked: false, reportedAt: reported), now: t0 + 600)
        XCTAssertEqual(monitor.unlockedSince[vin], reported)
    }

    func testFirstObservationUsesWallClockNotStaleReportTime() {
        var monitor = monitor()
        // App just launched; car says it has been unlocked since two hours ago.
        monitor.observe(.make(locked: false, reportedAt: t0 - 7200), now: t0)
        XCTAssertEqual(monitor.unlockedSince[vin], t0, "no earlier report to compare with, so count from now")
    }

    func testOnlyEnabledVehiclesAreArmed() {
        var monitor = AutoLockMonitor(delay: delay, enabledVINs: [VehicleIdentity.kona.vin])
        monitor.observe(.make(.ioniq, locked: false), now: t0)
        monitor.observe(.make(.kona, locked: false), now: t0)
        XCTAssertFalse(monitor.isArmed(VehicleIdentity.ioniq.vin))
        XCTAssertTrue(monitor.isArmed(VehicleIdentity.kona.vin))
        let snapshots = [VehicleSnapshot.make(.ioniq, locked: false), .make(.kona, locked: false)]
        XCTAssertEqual(monitor.vehiclesDue(now: t0 + delay, snapshots: snapshots, busy: []), [VehicleIdentity.kona.vin])
    }
}
