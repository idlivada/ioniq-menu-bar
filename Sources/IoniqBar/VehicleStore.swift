import Foundation
import IoniqCore
import Observation
@preconcurrency import UserNotifications

/// Single source of truth for the UI: vehicle snapshots, in-flight state,
/// errors, the poll loop and the auto-lock monitor.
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

    private var session: BluelinkSession?
    private var pollTask: Task<Void, Never>?
    private let logger = DebugLog()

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

    /// Normal cadence is `pollMinutes`; while an auto-lock-armed car sits
    /// unlocked, wake up close to its deadline and never slower than 2 minutes.
    private func nextPollDelay() -> TimeInterval {
        let base = TimeInterval(settings.pollMinutes * 60)
        guard autoLock.hasArmedVehicle else { return base }
        let now = Date()
        let soonest = settings.autoLockEnabledVINs
            .filter { autoLock.isArmed($0) }
            .compactMap { autoLock.deadline(for: $0) }
            .min()
        var untilDeadline: TimeInterval = 120
        if let soonest, soonest > now {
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
        } catch {
            errors[vin] = error.localizedDescription
        }
    }

    private func merge(_ snapshot: VehicleSnapshot) {
        if let index = vehicles.firstIndex(where: { $0.vin == snapshot.vin }) {
            vehicles[index] = snapshot
        } else {
            vehicles.append(snapshot)
        }
        if selectedVIN == nil { selectedVIN = snapshot.vin }
        autoLock.observe(snapshot, now: Date())
    }

    // MARK: Commands

    func toggleLock(vin: String) async {
        guard let snapshot = vehicle(vin), let locked = snapshot.isLocked else { return }
        _ = await setLocked(!locked, vin: vin)
    }

    /// Returns true when the car confirmed the new state.
    @discardableResult
    func setLocked(_ locked: Bool, vin: String) async -> Bool {
        guard let session, let snapshot = vehicle(vin), !busy.contains(vin) else { return false }
        busy.insert(vin)
        defer { busy.remove(vin) }
        do {
            merge(try await session.setLocked(locked, vehicle: snapshot.identity))
            errors[vin] = nil
            return true
        } catch {
            errors[vin] = error.localizedDescription
            return false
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
