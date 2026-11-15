import AppKit
import IoniqCore
import SwiftUI

struct SettingsView: View {
    static let windowID = "settings"

    @Environment(VehicleStore.self) private var store

    @State private var username = KeychainStore.read(.username) ?? ""
    @State private var password = ""
    @State private var pin = ""
    @State private var connectionMessage: String?
    @State private var connectionFailed = false
    @State private var isTesting = false

    private var hasSavedCredentials: Bool { KeychainStore.loadCredentials() != nil }

    var body: some View {
        @Bindable var settings = store.settings
        Form {
            Section("Bluelink USA account") {
                TextField("Email", text: $username)
                    .textContentType(.username)
                SecureField("Password", text: $password,
                            prompt: Text(hasSavedCredentials ? "Saved · leave blank to keep" : "Password"))
                SecureField("Bluelink PIN", text: $pin,
                            prompt: Text(hasSavedCredentials ? "Saved · leave blank to keep" : "4-digit PIN"))
                HStack {
                    Button("Save & Connect") { saveAndConnect() }
                        .disabled(!canSubmit)
                    Button("Test") { Task { await test() } }
                        .disabled(!canSubmit || isTesting)
                    if isTesting { ProgressView().controlSize(.small) }
                    Spacer()
                    if hasSavedCredentials {
                        Button("Sign out", role: .destructive) {
                            store.signOut()
                            username = ""
                            password = ""
                            pin = ""
                            connectionMessage = nil
                        }
                    }
                }
                if let connectionMessage {
                    Text(connectionMessage)
                        .font(.caption)
                        .foregroundStyle(connectionFailed ? .red : .secondary)
                }
                Text("Credentials are stored in your macOS Keychain and sent only to api.telematics.hyundaiusa.com.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Refresh") {
                Stepper("Check Hyundai every \(settings.pollMinutes) min",
                        value: $settings.pollMinutes, in: AppSettings.pollRange)
                    .onChange(of: settings.pollMinutes) { store.applySettingsChange() }
                Text("Reads the last state the car reported. Use “Refresh from car” in the menu to wake the car for a live reading; doing that often drains the 12V battery.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Auto-lock") {
                Stepper("Lock after \(settings.autoLockDelayMinutes) min left unlocked",
                        value: $settings.autoLockDelayMinutes, in: AppSettings.autoLockDelayRange)
                    .onChange(of: settings.autoLockDelayMinutes) { store.applySettingsChange() }
                if store.vehicles.isEmpty {
                    Text("Vehicles appear here once connected.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.vehicles) { vehicle in
                        Toggle(vehicle.name, isOn: Binding(
                            get: { store.isAutoLockEnabled(vehicle.vin) },
                            set: { store.setAutoLock($0, vin: vehicle.vin) }
                        ))
                    }
                }
                Text("Locks a car that has been parked and unlocked for the delay, with the ignition off and all doors closed. One attempt per unlock; a rejected lock is not retried.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if store.vehicles.count > 1 {
                Section("Menu bar") {
                    Picker("Show in menu bar", selection: $settings.menuBarVIN) {
                        ForEach(store.vehicles) { vehicle in
                            Text(vehicle.name).tag(Optional(vehicle.vin))
                        }
                    }
                }
            }

            Section("Diagnostics") {
                Toggle("Log API responses (secrets redacted)", isOn: $settings.debugLogging)
                    .onChange(of: settings.debugLogging) { store.applySettingsChange() }
                HStack {
                    Text(DebugLog.url.path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Reveal") {
                        NSWorkspace.shared.activateFileViewerSelecting([DebugLog.url])
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var canSubmit: Bool {
        !username.isEmpty && (hasSavedCredentials || (!password.isEmpty && !pin.isEmpty))
    }

    private func effectiveCredentials() -> BluelinkCredentials? {
        let saved = KeychainStore.loadCredentials()
        let effectivePassword = password.isEmpty ? saved?.password : password
        let effectivePIN = pin.isEmpty ? saved?.pin : pin
        guard let effectivePassword, let effectivePIN, !username.isEmpty else { return nil }
        return BluelinkCredentials(username: username.trimmingCharacters(in: .whitespaces),
                                   password: effectivePassword, pin: effectivePIN)
    }

    private func saveAndConnect() {
        guard let credentials = effectiveCredentials() else { return }
        do {
            try store.saveCredentials(credentials)
            password = ""
            pin = ""
            connectionFailed = false
            connectionMessage = "Saved. Connecting…"
        } catch {
            connectionFailed = true
            connectionMessage = error.localizedDescription
        }
    }

    private func test() async {
        guard let credentials = effectiveCredentials() else { return }
        isTesting = true
        defer { isTesting = false }
        do {
            let vehicles = try await store.testConnection(credentials)
            connectionFailed = false
            connectionMessage = vehicles.isEmpty
                ? "Signed in, but no vehicles are enrolled on this account."
                : "Signed in. Vehicles: " + vehicles.map(\.name).joined(separator: ", ")
        } catch {
            connectionFailed = true
            connectionMessage = error.localizedDescription
        }
    }
}
