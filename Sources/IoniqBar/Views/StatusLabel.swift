import IoniqCore
import SwiftUI

/// The menu bar item: lock state, a bolt while charging, and battery percent.
struct StatusLabel: View {
    let vehicle: VehicleSnapshot?
    let isConfigured: Bool
    let hasError: Bool

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbolName)
            if vehicle?.isCharging == true {
                Image(systemName: "bolt.fill")
            }
            if let percent = vehicle?.batteryPercent {
                Text("\(percent)%")
            } else if !isConfigured {
                Text("Set up")
            }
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
