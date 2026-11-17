import IoniqCore
import SwiftUI

/// The menu bar item: lock state, a bolt while charging, and the user's choice
/// of battery percent, range, both or nothing.
struct StatusLabel: View {
    let vehicle: VehicleSnapshot?
    let style: MenuBarLabelStyle
    let isConfigured: Bool
    let hasError: Bool

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbolName)
            if vehicle?.isCharging == true {
                Image(systemName: "bolt.fill")
            }
            if let text {
                Text(text)
            } else if !isConfigured {
                Text("Set up")
            }
        }
    }

    private var text: String? {
        guard isConfigured, let vehicle else { return nil }
        let battery = vehicle.batteryPercent.map { "\($0)%" }
        let range = vehicle.rangeMiles.map { "\(Int($0.rounded())) mi" }
        switch style {
        case .battery: return battery
        case .range: return range ?? battery
        case .batteryAndRange:
            let parts = [battery, range].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        case .iconOnly: return nil
        }
    }

    private var symbolName: String {
        guard isConfigured else { return "car" }
        if hasError, vehicle?.batteryPercent == nil { return "exclamationmark.triangle" }
        switch vehicle?.isLocked {
        case true?: return "lock.fill"
        case false?: return "lock.open.fill"
        case nil: return "car"
        }
    }
}
