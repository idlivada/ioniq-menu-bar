import AppKit
import Foundation
import IoniqCore
import Observation
@preconcurrency import UserNotifications

/// Single source of truth for the UI: vehicle snapshots, in-flight state,
/// errors, the poll loop, the auto-lock monitor and notifications.
@MainActor
@Observable
final class VehicleStore {
    let settings: AppSettings

    private(set) var vehicles: [VehicleSnapshot] = []
    var selectedVIN: String?
    private(set) var busy: Set<String> = []
    private(set) var errors: [String: String] = [:]
    private(set) var globalError: String?
    private(set) var isConfigured = false
    private(set) var isRefreshing = false
    private(set) var lastPollAt: Date?
    private(set) var autoLock: AutoLockMonitor
    /// Short confirmation shown under a vehicle after a command ("Lights flashed").
    private(set) var notices: [String: String] = [:]

    private var session: BluelinkSession?
    private var pollTask: Task<Void, Never>?
    private let logger = DebugLog()
    /// VINs already reminded about this unlock episode / low-battery episode.
    private var unlockedReminded: Set<String> = []
    private var lowBatteryNotified: Set<String> = []

    init(settings: AppSettings = AppSettings()) {
        self.settings = settings
        autoLock = AutoLockMonitor(delay: TimeInterval(settings.autoLockDelayMinutes * 60),
                                   enabledVINs: settings.autoLockEnabledVINs)
        logger.isEnabled = settings.debugLogging
    }

    var selectedVehicle: VehicleSnapshot? {
        vehicles.first { $0.vin == selectedVIN } ?? vehicles.first
    }

    var menuBarVehicle: VehicleSnapshot? {
        vehicles.first { $0.vin == settings.menuBarVIN } ?? vehicles.first
    }

    func vehicle(_ vin: String) -> VehicleSnapshot? {
        vehicles.first { $0.vin == vin }
    }

    func isBusy(_ vin: String) -> Bool { busy.contains(vin) }

    // MARK: Lifecycle

    func start() {
        reconnect()
    }

    /// (Re)builds the session from the Keychain and restarts polling.
    func reconnect() {
        pollTask?.cancel()
        logger.isEnabled = settings.debugLogging
        guard let credentials = KeychainStore.loadCredentials() else {
            isConfigured = false
            session = nil
            vehicles = []
            errors = [:]
            notices = [:]
            globalError = nil
            return
        }
        isConfigured = true
        globalError = nil
        errors = [:]
        session = BluelinkSession(credentials: credentials, client: makeClient())
        restartPolling()
    }

    func applySettingsChange() {
        logger.isEnabled = settings.debugLogging
        syncAutoLockSettings()
        restartPolling()
    }

    private func makeClient() -> BluelinkUSAClient {
        let logger = self.logger
        return BluelinkUSAClient(log: { line in logger.write(line) })
    }

    private func restartPolling() {
        pollTask?.cancel()
        guard session != nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshAll()
                let delay = self.nextPollDelay()
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    /// Normal cadence is `pollMinutes`. While an auto-lock-armed car sits
    /// unlocked, or a left-unlocked reminder is pending, wake up close to the
    /// deadline and never slower than 2 minutes.
    private func nextPollDelay() -> TimeInterval {
        let base = TimeInterval(settings.pollMinutes * 60)
        let now = Date()
        var deadlines: [Date] = []
        if autoLock.hasArmedVehicle {
            deadlines += settings.autoLockEnabledVINs
                .filter { autoLock.isArmed($0) }
                .compactMap { autoLock.deadline(for: $0) }
        }
        if settings.notifyLeftUnlocked {
            deadlines += vehicles
                .filter { !unlockedReminded.contains($0.vin) && !isAutoLockEnabled($0.vin) }
                .compactMap { autoLock.unlockedSince[$0.vin] }
                .map { $0.addingTimeInterval(TimeInterval(settings.leftUnlockedMinutes * 60)) }
        }
        guard let soonest = deadlines.min() else { return base }
        var untilDeadline: TimeInterval = 120
        if soonest > now {
            untilDeadline = max(30, soonest.timeIntervalSince(now) + 5)
        }
        return min(base, untilDeadline, 120)
    }

    // MARK: Fetching

    func refreshAll() async {
        guard let session, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let identities = try await session.vehicles()
            if identities.isEmpty {
                globalError = "No vehicles are enrolled on this Bluelink account."
                return
            }
            globalError = nil
            for identity in identities {
                do {
                    merge(try await session.status(of: identity))
                    errors[identity.vin] = nil
                } catch {
                    errors[identity.vin] = error.localizedDescription
                    if vehicle(identity.vin) == nil {
                        merge(VehicleSnapshot(identity: identity))
                    }
                }
            }
            vehicles.removeAll { snapshot in !identities.contains { $0.vin == snapshot.vin } }
            lastPollAt = Date()
            await runAutoLock()
            checkReminders()
        } catch {
            globalError = error.localizedDescription
        }
    }

    func forceRefresh(vin: String) async {
        guard let session, let snapshot = vehicle(vin), !busy.contains(vin) else { return }
        busy.insert(vin)
        defer { busy.remove(vin) }
        do {
            merge(try await session.status(of: snapshot.identity, forceRefresh: true))
            errors[vin] = nil
            await runAutoLock()
            checkReminders()
        } catch {
            errors[vin] = error.localizedDescription
        }
    }

    private func merge(_ snapshot: VehicleSnapshot) {
        var snapshot = snapshot
        let previous = vehicle(snapshot.vin)
        // A status re-read does not carry the location; keep the last fix we had.
        if snapshot.location == nil { snapshot.location = previous?.location }
        if let index = vehicles.firstIndex(where: { $0.vin == snapshot.vin }) {
            vehicles[index] = snapshot
        } else {
            vehicles.append(snapshot)
        }
        if selectedVIN == nil { selectedVIN = snapshot.vin }
        autoLock.observe(snapshot, now: Date())
        if snapshot.isLocked == true { unlockedReminded.remove(snapshot.vin) }
        notifyTransitions(from: previous, to: snapshot)
    }

    // MARK: Commands

    func toggleLock(vin: String) async {
        guard let snapshot = vehicle(vin), let locked = snapshot.isLocked else { return }
        _ = await setLocked(!locked, vin: vin)
    }

    /// Returns true when the car confirmed the new state.
    @discardableResult
    func setLocked(_ locked: Bool, vin: String) async -> Bool {
        await perform(locked ? .lock : .unlock, vin: vin)
    }

    /// Sends a remote command and, for state-changing ones, merges the re-read
    /// snapshot. Returns true when the car confirmed it.
    @discardableResult
    func perform(_ command: RemoteCommand, vin: String) async -> Bool {
        guard let session, let snapshot = vehicle(vin), !busy.contains(vin) else { return false }
        busy.insert(vin)
        notices[vin] = nil
        defer { busy.remove(vin) }
        do {
            if command.changesVehicleState {
                merge(try await session.perform(command, vehicle: snapshot.identity))
            } else {
                try await session.run(command, vehicle: snapshot.identity)
            }
            errors[vin] = nil
            notices[vin] = Self.confirmation(for: command)
            return true
        } catch {
            errors[vin] = error.localizedDescription
            return false
        }
    }

    func startClimate(vin: String) async {
        await perform(.startClimate(settings.climateOptions), vin: vin)
    }

    /// Asks Hyundai for the car's last known position and opens it in Google
    /// Maps in the default browser.
    func locate(vin: String) async {
        guard let session, let snapshot = vehicle(vin), !busy.contains(vin) else { return }
        busy.insert(vin)
        defer { busy.remove(vin) }
        do {
            let location = try await session.location(of: snapshot.identity)
            if let index = vehicles.firstIndex(where: { $0.vin == vin }) {
                vehicles[index].location = location
            }
            errors[vin] = nil
            NSWorkspace.shared.open(location.googleMapsURL)
        } catch {
            errors[vin] = error.localizedDescription
        }
    }

    private static func confirmation(for command: RemoteCommand) -> String? {
        switch command {
        case .flashLights: return "Lights flashed"
        case .hornAndLights: return "Horn sounded and lights flashed"
        case .startClimate(let options): return "Climate started at \(options.temperatureF)°F"
        case .stopClimate: return "Climate stopped"
        case .startCharge: return "Charging started"
        case .stopCharge: return "Charging stopped"
        case .setChargeLimits(let ac, let dc): return "Charge limits set: AC \(ac)%, DC \(dc)%"
        case .lock, .unlock: return nil
        }
    }

    // MARK: Auto-lock

    func isAutoLockEnabled(_ vin: String) -> Bool {
        settings.autoLockEnabledVINs.contains(vin)
    }

    func setAutoLock(_ enabled: Bool, vin: String) {
        var set = settings.autoLockEnabledVINs
        if enabled { set.insert(vin) } else { set.remove(vin) }
        settings.autoLockEnabledVINs = set
        applySettingsChange()
    }

    private func syncAutoLockSettings() {
        autoLock.delay = TimeInterval(settings.autoLockDelayMinutes * 60)
        autoLock.enabledVINs = settings.autoLockEnabledVINs
    }

    private func runAutoLock() async {
        syncAutoLockSettings()
        let due = autoLock.vehiclesDue(now: Date(), snapshots: vehicles, busy: busy)
        for vin in due {
            autoLock.markAttempted(vin)
            let name = vehicle(vin)?.name ?? vin
            let succeeded = await setLocked(true, vin: vin)
            let failure = errors[vin] ?? "unknown error"
            autoLock.record(vin, outcome: succeeded ? .locked : .failed(failure), at: Date())
            if succeeded {
                notify(title: "\(name) auto-locked",
                       body: "It had been left unlocked for \(settings.autoLockDelayMinutes) minutes.")
            } else {
                notify(title: "Auto-lock failed for \(name)", body: failure)
            }
        }
    }

    // MARK: Notifications

    /// Charging finished and low battery are edge-triggered on the transition
    /// between consecutive snapshots, so a poll cannot re-fire them.
    private func notifyTransitions(from previous: VehicleSnapshot?, to current: VehicleSnapshot) {
        let vin = current.vin
        if settings.notifyChargingComplete,
           previous?.isCharging == true, current.isCharging == false, current.isPluggedIn == true {
            let percent = current.batteryPercent.map { " at \($0)%" } ?? ""
            notify(title: "\(current.name) finished charging", body: "Charging stopped\(percent).")
        }

        let threshold = settings.lowBatteryPercent
        if let percent = current.batteryPercent {
            if percent > threshold + 5 || current.isCharging == true {
                lowBatteryNotified.remove(vin)
            } else if settings.notifyLowBattery, percent <= threshold, current.isCharging != true,
                      !lowBatteryNotified.contains(vin) {
                lowBatteryNotified.insert(vin)
                let range = current.rangeMiles.map { " · about \(Int($0.rounded())) mi of range" } ?? ""
                notify(title: "\(current.name) battery is low", body: "\(percent)%\(range).")
            }
        }
    }

    /// "Left unlocked" reminder for cars without auto-lock. Uses the monitor's
    /// unlock clock, which it tracks for every vehicle regardless of enablement.
    private func checkReminders() {
        guard settings.notifyLeftUnlocked else { return }
        let now = Date()
        let delay = TimeInterval(settings.leftUnlockedMinutes * 60)
        for snapshot in vehicles where snapshot.isLocked == false && !isAutoLockEnabled(snapshot.vin) {
            let vin = snapshot.vin
            guard !unlockedReminded.contains(vin), let since = autoLock.unlockedSince[vin],
                  now.timeIntervalSince(since) >= delay else { continue }
            unlockedReminded.insert(vin)
            let parts = snapshot.openParts.isEmpty ? "" : " The \(snapshot.openParts.joined(separator: ", ")) \(snapshot.openParts.count == 1 ? "is" : "are") open."
            notify(title: "\(snapshot.name) is still unlocked",
                   body: "It has been parked and unlocked for \(settings.leftUnlockedMinutes) minutes.\(parts)")
        }
    }

    private func notify(title: String, body: String) {
        // UNUserNotificationCenter needs a real .app bundle; skip under `swift run`.
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    // MARK: Credentials

    func testConnection(_ credentials: BluelinkCredentials) async throws -> [VehicleIdentity] {
        try await BluelinkSession(credentials: credentials, client: makeClient()).testConnection()
    }

    func saveCredentials(_ credentials: BluelinkCredentials) throws {
        try KeychainStore.save(credentials)
        reconnect()
    }

    func signOut() {
        KeychainStore.clearCredentials()
        reconnect()
    }
}
