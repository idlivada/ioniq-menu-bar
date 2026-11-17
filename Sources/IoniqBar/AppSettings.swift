import Foundation
import IoniqCore
import Observation

/// What the menu bar item shows next to the lock icon.
enum MenuBarLabelStyle: String, CaseIterable, Identifiable {
    case battery
    case range
    case batteryAndRange
    case iconOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .battery: return "Battery %"
        case .range: return "Range"
        case .batteryAndRange: return "Battery % and range"
        case .iconOnly: return "Icon only"
        }
    }
}

/// User preferences, persisted in UserDefaults. Credentials live in the Keychain.
@Observable
final class AppSettings {
    private enum Key {
        static let pollMinutes = "pollMinutes"
        static let autoLockDelayMinutes = "autoLockDelayMinutes"
        static let autoLockEnabledVINs = "autoLockEnabledVINs"
        static let menuBarVIN = "menuBarVIN"
        static let menuBarLabelStyle = "menuBarLabelStyle"
        static let debugLogging = "debugLogging"
        static let notifyChargingComplete = "notifyChargingComplete"
        static let notifyLowBattery = "notifyLowBattery"
        static let lowBatteryPercent = "lowBatteryPercent"
        static let notifyLeftUnlocked = "notifyLeftUnlocked"
        static let leftUnlockedMinutes = "leftUnlockedMinutes"
        static let climateTemperatureF = "climateTemperatureF"
        static let climateDefrost = "climateDefrost"
        static let climateHeating = "climateHeating"
        static let climateDurationMinutes = "climateDurationMinutes"
    }

    static let pollRange = 2...60
    static let autoLockDelayRange = 5...60
    static let lowBatteryRange = 5...50
    static let leftUnlockedRange = 5...60

    private let defaults: UserDefaults

    var pollMinutes: Int { didSet { defaults.set(pollMinutes, forKey: Key.pollMinutes) } }
    var autoLockDelayMinutes: Int { didSet { defaults.set(autoLockDelayMinutes, forKey: Key.autoLockDelayMinutes) } }
    var autoLockEnabledVINs: Set<String> { didSet { defaults.set(Array(autoLockEnabledVINs).sorted(), forKey: Key.autoLockEnabledVINs) } }
    var menuBarVIN: String? { didSet { defaults.set(menuBarVIN, forKey: Key.menuBarVIN) } }
    var menuBarLabelStyle: MenuBarLabelStyle { didSet { defaults.set(menuBarLabelStyle.rawValue, forKey: Key.menuBarLabelStyle) } }
    var debugLogging: Bool { didSet { defaults.set(debugLogging, forKey: Key.debugLogging) } }

    var notifyChargingComplete: Bool { didSet { defaults.set(notifyChargingComplete, forKey: Key.notifyChargingComplete) } }
    var notifyLowBattery: Bool { didSet { defaults.set(notifyLowBattery, forKey: Key.notifyLowBattery) } }
    var lowBatteryPercent: Int { didSet { defaults.set(lowBatteryPercent, forKey: Key.lowBatteryPercent) } }
    /// Remind (without locking) when a car has sat unlocked; independent of auto-lock.
    var notifyLeftUnlocked: Bool { didSet { defaults.set(notifyLeftUnlocked, forKey: Key.notifyLeftUnlocked) } }
    var leftUnlockedMinutes: Int { didSet { defaults.set(leftUnlockedMinutes, forKey: Key.leftUnlockedMinutes) } }

    var climateTemperatureF: Int { didSet { defaults.set(climateTemperatureF, forKey: Key.climateTemperatureF) } }
    var climateDefrost: Bool { didSet { defaults.set(climateDefrost, forKey: Key.climateDefrost) } }
    var climateHeating: Bool { didSet { defaults.set(climateHeating, forKey: Key.climateHeating) } }
    var climateDurationMinutes: Int { didSet { defaults.set(climateDurationMinutes, forKey: Key.climateDurationMinutes) } }

    var climateOptions: ClimateOptions {
        ClimateOptions(temperatureF: climateTemperatureF, defrost: climateDefrost,
                       heating: climateHeating, durationMinutes: climateDurationMinutes)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func int(_ key: String, in range: ClosedRange<Int>, default fallback: Int) -> Int {
            let value = defaults.integer(forKey: key)
            return range.contains(value) ? value : fallback
        }
        func bool(_ key: String, default fallback: Bool) -> Bool {
            defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
        }
        pollMinutes = int(Key.pollMinutes, in: Self.pollRange, default: 5)
        autoLockDelayMinutes = int(Key.autoLockDelayMinutes, in: Self.autoLockDelayRange, default: 15)
        autoLockEnabledVINs = Set(defaults.stringArray(forKey: Key.autoLockEnabledVINs) ?? [])
        menuBarVIN = defaults.string(forKey: Key.menuBarVIN)
        menuBarLabelStyle = defaults.string(forKey: Key.menuBarLabelStyle).flatMap(MenuBarLabelStyle.init) ?? .battery
        debugLogging = defaults.bool(forKey: Key.debugLogging)
        notifyChargingComplete = bool(Key.notifyChargingComplete, default: true)
        notifyLowBattery = bool(Key.notifyLowBattery, default: true)
        lowBatteryPercent = int(Key.lowBatteryPercent, in: Self.lowBatteryRange, default: 20)
        notifyLeftUnlocked = bool(Key.notifyLeftUnlocked, default: false)
        leftUnlockedMinutes = int(Key.leftUnlockedMinutes, in: Self.leftUnlockedRange, default: 10)
        climateTemperatureF = int(Key.climateTemperatureF, in: ClimateOptions.temperatureRange, default: 70)
        climateDefrost = defaults.bool(forKey: Key.climateDefrost)
        climateHeating = defaults.bool(forKey: Key.climateHeating)
        climateDurationMinutes = int(Key.climateDurationMinutes, in: ClimateOptions.durationRange, default: 10)
    }
}
