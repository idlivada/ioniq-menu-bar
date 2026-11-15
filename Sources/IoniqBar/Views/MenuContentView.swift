import AppKit
import IoniqCore
import SwiftUI

/// Contents of the menu bar popover.
struct MenuContentView: View {
    @Environment(VehicleStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 10) {
            if !store.isConfigured {
                setupPrompt
            } else {
                if store.vehicles.count > 1 {
                    Picker("Vehicle", selection: $store.selectedVIN) {
                        ForEach(store.vehicles) { vehicle in
                            Text(vehicle.name).tag(Optional(vehicle.vin))
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                if let vehicle = store.selectedVehicle {
                    VehicleCardView(vehicle: vehicle)
                } else if let error = store.globalError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .font(.callout)
                } else {
                    ProgressView("Connecting to Bluelink…")
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                }

                if let error = store.globalError, store.selectedVehicle != nil {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Divider()
            footer
        }
        .padding(12)
        .frame(width: 300)
    }

    private var setupPrompt: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Set up Bluelink", systemImage: "car")
                .font(.headline)
            Text("Sign in with your MyHyundai / Bluelink USA account to see your vehicles here.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("Open Settings…") { openSettings() }
        }
    }

    private var footer: some View {
        HStack {
            Button {
                Task { await store.refreshAll() }
            } label: {
                if store.isRefreshing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .help("Re-read the last state the car reported to Hyundai")
            .disabled(!store.isConfigured || store.isRefreshing)

            if let vehicle = store.selectedVehicle {
                Button("Refresh from car…") {
                    Task { await store.forceRefresh(vin: vehicle.vin) }
                }
                .help("Wakes the car over cellular for a live reading. Frequent use drains the 12V battery.")
                .disabled(store.isBusy(vehicle.vin))
            }

            Spacer()

            Button("Settings…") { openSettings() }
                .keyboardShortcut(",", modifiers: .command)
            Button("Quit") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
        }
        .controlSize(.small)
    }

    private func openSettings() {
        openWindow(id: SettingsView.windowID)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}
