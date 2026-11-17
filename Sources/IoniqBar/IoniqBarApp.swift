import AppKit
import IoniqCore
import SwiftUI

@main
struct IoniqBarApp: App {
    @State private var store: VehicleStore

    init() {
        // Menu bar only: no Dock icon, no main window.
        NSApplication.shared.setActivationPolicy(.accessory)
        let store = VehicleStore()
        store.start()
        _store = State(initialValue: store)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContentView()
                .environment(store)
        } label: {
            StatusLabel(
                vehicle: store.menuBarVehicle,
                style: store.settings.menuBarLabelStyle,
                isConfigured: store.isConfigured,
                hasError: store.globalError != nil
                    || store.menuBarVehicle.map { store.errors[$0.vin] != nil } ?? false
            )
        }
        .menuBarExtraStyle(.window)

        Window("Ioniq Bar Settings", id: SettingsView.windowID) {
            SettingsView()
                .environment(store)
        }
        .windowResizability(.contentSize)
    }
}
