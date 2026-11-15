import IoniqCore
import SwiftUI

/// One vehicle's state plus its lock and auto-lock controls.
struct VehicleCardView: View {
    @Environment(VehicleStore.self) private var store
    let vehicle: VehicleSnapshot

    private var isBusy: Bool { store.isBusy(vehicle.vin) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(vehicle.name)
                .font(.headline)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(vehicle.batteryPercent.map { "\($0)%" } ?? "––%")
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                if let range = vehicle.rangeMiles {
                    Text("\(Int(range.rounded())) mi")
                        .foregroundStyle(.secondary)
                }
            }

            row(chargeSymbol, chargeText)

            HStack {
                row(lockSymbol, lockText)
                Spacer()
                Button {
                    Task { await store.toggleLock(vin: vehicle.vin) }
                } label: {
                    if isBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(vehicle.isLocked == true ? "Unlock" : "Lock")
                            .frame(minWidth: 48)
                    }
                }
                .disabled(isBusy || vehicle.isLocked == nil)
            }

            row(motionSymbol, motionText)
                .help("Inferred from the ignition. Bluelink USA reports no speed or gear.")

            autoLockRow

            if let error = store.errors[vehicle.vin] {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            updatedText
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Rows

    private func row(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.callout)
    }

    private var chargeSymbol: String {
        switch vehicle.chargeState {
        case .charging: return "bolt.fill"
        case .pluggedNotCharging: return "powerplug.fill"
        case .unplugged: return "powerplug"
        case .unknown: return "questionmark.circle"
        }
    }

    private var chargeText: String {
        switch vehicle.chargeState {
        case .charging: return "Charging"
        case .pluggedNotCharging: return "Plugged in, not charging"
        case .unplugged: return "Not plugged in"
        case .unknown: return "Charge state unknown"
        }
    }

    private var lockSymbol: String {
        switch vehicle.isLocked {
        case true?: return "lock.fill"
        case false?: return "lock.open.fill"
        case nil: return "questionmark.circle"
        }
    }

    private var lockText: String {
        switch vehicle.isLocked {
        case true?: return "Locked"
        case false?: return vehicle.doorsOpen == true ? "Unlocked · door open" : "Unlocked"
        case nil: return "Lock state unknown"
        }
    }

    private var motionSymbol: String {
        switch vehicle.motionState {
        case .driving: return "car.side.fill"
        case .parked: return "parkingsign"
        case .unknown: return "questionmark.circle"
        }
    }

    private var motionText: String {
        switch vehicle.motionState {
        case .driving: return "Driving"
        case .parked: return "Parked"
        case .unknown: return "Motion unknown"
        }
    }

    private var autoLockRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(isOn: Binding(
                get: { store.isAutoLockEnabled(vehicle.vin) },
                set: { store.setAutoLock($0, vin: vehicle.vin) }
            )) {
                Text("Auto-lock after \(store.settings.autoLockDelayMinutes) min")
                    .font(.callout)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            if let status = autoLockStatus {
                status
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 2)
            }
        }
    }

    private var autoLockStatus: Text? {
        let monitor = store.autoLock
        if store.isAutoLockEnabled(vehicle.vin), monitor.isArmed(vehicle.vin), let deadline = monitor.deadline(for: vehicle.vin) {
            if vehicle.doorsOpen == true {
                return Text("Waiting for doors to close")
            }
            if deadline > Date() {
                return Text("Locks in ") + Text(deadline, style: .relative)
            }
            return Text("Locking at next check…")
        }
        if let event = monitor.lastEvent[vehicle.vin] {
            let time = event.date.formatted(date: .omitted, time: .shortened)
            switch event.outcome {
            case .locked: return Text("Auto-locked at \(time)")
            case .failed(let reason): return Text("Auto-lock failed at \(time): \(reason)")
            }
        }
        return nil
    }

    private var updatedText: Text {
        if let updated = vehicle.lastUpdatedAt {
            return Text("Updated ") + Text(updated, style: .relative) + Text(" ago")
        }
        return Text("No status from the car yet")
    }
}
