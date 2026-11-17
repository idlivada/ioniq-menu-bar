import IoniqCore
import SwiftUI

/// One vehicle's state plus its lock, auto-lock and remote-command controls.
struct VehicleCardView: View {
    @Environment(VehicleStore.self) private var store
    let vehicle: VehicleSnapshot

    @State private var showLimits = false
    @State private var limitAC = 80
    @State private var limitDC = 100

    private var isBusy: Bool { store.isBusy(vehicle.vin) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(vehicle.name)
                    .font(.headline)
                Spacer()
                if vehicle.climateOn == true {
                    Label("Climate on", systemImage: "fan.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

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

            if !vehicle.openParts.isEmpty {
                row("exclamationmark.triangle.fill", "Open: " + vehicle.openParts.joined(separator: ", "))
                    .foregroundStyle(.orange)
            }
            if vehicle.tirePressureWarning == true {
                row("exclamationmark.triangle.fill", "Tire pressure warning")
                    .foregroundStyle(.orange)
            }
            if let soc = vehicle.battery12VPercent {
                row("minus.plus.batteryblock", "12V battery \(soc)%")
                    .foregroundStyle(soc < 50 ? .red : soc < 65 ? .orange : .primary)
                    .help("The small battery that wakes the car. Forced refreshes drain it; below about 65% is worth watching.")
            }

            if vehicle.identity.isElectric, vehicle.chargeLimitAC != nil || vehicle.chargeLimitDC != nil {
                HStack {
                    row("gauge.with.needle", limitsText)
                    Spacer()
                    Button("Set…") {
                        limitAC = vehicle.chargeLimitAC ?? 80
                        limitDC = vehicle.chargeLimitDC ?? 100
                        showLimits = true
                    }
                    .disabled(isBusy)
                    .popover(isPresented: $showLimits, arrowEdge: .trailing) { limitsPopover }
                }
            }

            autoLockRow

            commandRow

            if let error = store.errors[vehicle.vin] {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let notice = store.notices[vehicle.vin] {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            updatedText
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .controlSize(.small)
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
        case .charging:
            var parts = ["Charging"]
            if let kw = vehicle.chargingPowerKW { parts.append(String(format: "%.1f kW", kw)) }
            if let minutes = vehicle.minutesToTargetCharge {
                let target = vehicle.isPluggedIn == true ? (vehicle.chargeLimitAC ?? vehicle.chargeLimitDC) : nil
                let duration = minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes) min"
                parts.append(target.map { "\(duration) to \($0)%" } ?? "\(duration) left")
            }
            return parts.joined(separator: " · ")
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
        case false?: return "Unlocked"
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

    private var limitsText: String {
        let ac = vehicle.chargeLimitAC.map { "AC \($0)%" }
        let dc = vehicle.chargeLimitDC.map { "DC \($0)%" }
        return "Charge limits " + [ac, dc].compactMap { $0 }.joined(separator: " · ")
    }

    private var limitsPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Charge limits").font(.headline)
            Stepper("AC (home / Level 2): \(limitAC)%", value: $limitAC, in: RemoteCommand.chargeLimitRange, step: 10)
            Stepper("DC (fast charger): \(limitDC)%", value: $limitDC, in: RemoteCommand.chargeLimitRange, step: 10)
            HStack {
                Spacer()
                Button("Cancel") { showLimits = false }
                Button("Apply") {
                    showLimits = false
                    Task { await store.perform(.setChargeLimits(ac: limitAC, dc: limitDC), vin: vehicle.vin) }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
        .frame(width: 260)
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

    // MARK: Remote commands

    private var commandRow: some View {
        HStack(spacing: 6) {
            Menu {
                if vehicle.climateOn == true {
                    Button("Stop climate") { run(.stopClimate) }
                } else {
                    let options = store.settings.climateOptions
                    Button("Start climate (\(options.temperatureF)°F, \(options.durationMinutes) min)") {
                        Task { await store.startClimate(vin: vehicle.vin) }
                    }
                    var defrost = options
                    let _ = { defrost.defrost = true; defrost.heating = true }()
                    Button("Start with defrost") { run(.startClimate(defrost)) }
                    Divider()
                    Button("Stop climate") { run(.stopClimate) }
                }
            } label: {
                Label("Climate", systemImage: "fan")
            }
            .help("Remote start the heating / air conditioning. Change the temperature in Settings.")

            if vehicle.identity.isElectric {
                Menu {
                    Button("Start charging") { run(.startCharge) }
                        .disabled(vehicle.isPluggedIn == false || vehicle.isCharging == true)
                    Button("Stop charging") { run(.stopCharge) }
                        .disabled(vehicle.isCharging == false)
                    Divider()
                    Button("Set charge limits…") {
                        limitAC = vehicle.chargeLimitAC ?? 80
                        limitDC = vehicle.chargeLimitDC ?? 100
                        showLimits = true
                    }
                } label: {
                    Label("Charging", systemImage: "bolt")
                }
            }

            Menu {
                Button("Find in Google Maps") {
                    Task { await store.locate(vin: vehicle.vin) }
                }
                if let location = vehicle.location, let reported = location.reportedAt {
                    Text("Last fix " + reported.formatted(date: .abbreviated, time: .shortened))
                }
                Divider()
                Button("Flash lights") { run(.flashLights) }
                Button("Horn and lights") { run(.hornAndLights) }
            } label: {
                Label("Car", systemImage: "car")
            }
            .help("Locate the car, or make it flash and honk so you can find it in a lot.")

            Spacer()
        }
        .menuStyle(.button)
        .disabled(isBusy)
    }

    private func run(_ command: RemoteCommand) {
        Task { await store.perform(command, vin: vehicle.vin) }
    }

    private var updatedText: Text {
        if let updated = vehicle.lastUpdatedAt {
            return Text("Updated ") + Text(updated, style: .relative) + Text(" ago")
        }
        return Text("No status from the car yet")
    }
}
