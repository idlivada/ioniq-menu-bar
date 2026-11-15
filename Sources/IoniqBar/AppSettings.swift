import Foundation
import Observation

/// User preferences, persisted in UserDefaults. Credentials live in the Keychain.
@Observable
final class AppSettings {
    private enum Key {
        static let pollMinutes = "pollMinutes"
        static let autoLockDelayMinutes = "autoLockDelayMinutes"
        static let autoLockEnabledVINs = "autoLockEnabledVINs"
        static let menuBarVIN = "menuBarVIN"
        static let debugLogging = "debugLogging"
    }

    static let pollRange = 2...60
    static let autoLockDelayRange = 5...60

    private let defaults: UserDefaults

    var pollMinutes: Int { didSet { defaults.set(pollMinutes, forKey: Key.pollMinutes) } }
    var autoLockDelayMinutes: Int { didSet { defaults.set(autoLockDelayMinutes, forKey: Key.autoLockDelayMinutes) } }
    var autoLockEnabledVINs: Set<String> { didSet { defaults.set(Array(autoLockEnabledVINs).sorted(), forKey: Key.autoLockEnabledVINs) } }
    var menuBarVIN: String? { didSet { defaults.set(menuBarVIN, forKey: Key.menuBarVIN) } }
    var debugLogging: Bool { didSet { defaults.set(debugLogging, forKey: Key.debugLogging) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let poll = defaults.integer(forKey: Key.pollMinutes)
        pollMinutes = Self.pollRange.contains(poll) ? poll : 5
        let delay = defaults.integer(forKey: Key.autoLockDelayMinutes)
        autoLockDelayMinutes = Self.autoLockDelayRange.contains(delay) ? delay : 15
        autoLockEnabledVINs = Set(defaults.stringArray(forKey: Key.autoLockEnabledVINs) ?? [])
        menuBarVIN = defaults.string(forKey: Key.menuBarVIN)
        debugLogging = defaults.bool(forKey: Key.debugLogging)
    }
}
