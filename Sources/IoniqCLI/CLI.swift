import Foundation
import IoniqCore

// ioniq-cli: exercise the Bluelink USA client from a terminal.
//
//   ioniq-cli vehicles
//   ioniq-cli status [--force] [--vin VIN]
//   ioniq-cli lock --vin VIN
//   ioniq-cli unlock --vin VIN
//
// Credentials come from BLUELINK_USERNAME, BLUELINK_PASSWORD, BLUELINK_PIN.
// Add --raw to echo every (redacted) API response to stderr.

struct Failure: Encodable {
    let ok = false
    let error: String
}

struct VehicleList: Encodable {
    let ok = true
    let vehicles: [VehicleIdentity]
}

struct SnapshotList: Encodable {
    let ok = true
    let vehicles: [VehicleSnapshot]
}

@main
enum CLI {
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    static func emit<T: Encodable>(_ value: T) {
        let data = try! encoder.encode(value)
        print(String(decoding: data, as: UTF8.self))
    }

    static func fail(_ message: String, code: Int32 = 1) -> Never {
        emit(Failure(error: message))
        exit(code)
    }

    static func usage() -> Never {
        FileHandle.standardError.write(Data("""
        usage: ioniq-cli <vehicles|status [--force] [--vin VIN]|lock --vin VIN|unlock --vin VIN> [--raw]
        env:   BLUELINK_USERNAME BLUELINK_PASSWORD BLUELINK_PIN

        """.utf8))
        exit(2)
    }

    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard let command = arguments.first, !command.hasPrefix("-") else { usage() }

        let raw = arguments.contains("--raw")
        let force = arguments.contains("--force")
        var requestedVIN: String?
        if let index = arguments.firstIndex(of: "--vin"), index + 1 < arguments.count {
            requestedVIN = arguments[index + 1]
        }

        let environment = ProcessInfo.processInfo.environment
        guard let username = environment["BLUELINK_USERNAME"], !username.isEmpty,
              let password = environment["BLUELINK_PASSWORD"], !password.isEmpty,
              let pin = environment["BLUELINK_PIN"], !pin.isEmpty else {
            fail("Set BLUELINK_USERNAME, BLUELINK_PASSWORD and BLUELINK_PIN in the environment.", code: 2)
        }

        var logger: (@Sendable (String) -> Void)?
        if raw {
            logger = { line in FileHandle.standardError.write(Data((line + "\n").utf8)) }
        }
        let client = BluelinkUSAClient(log: logger)
        let credentials = BluelinkCredentials(username: username, password: password, pin: pin)
        let session = BluelinkSession(credentials: credentials, client: client)

        func targetVehicles() async throws -> [VehicleIdentity] {
            let vehicles = try await session.vehicles()
            guard let requestedVIN else { return vehicles }
            guard let match = vehicles.first(where: { $0.vin == requestedVIN }) else {
                throw BluelinkError.unknownVehicle(requestedVIN)
            }
            return [match]
        }

        do {
            switch command {
            case "vehicles":
                emit(VehicleList(vehicles: try await session.vehicles()))
            case "status":
                var snapshots: [VehicleSnapshot] = []
                for vehicle in try await targetVehicles() {
                    snapshots.append(try await session.status(of: vehicle, forceRefresh: force))
                }
                emit(SnapshotList(vehicles: snapshots))
            case "lock", "unlock":
                let vehicles = try await targetVehicles()
                guard vehicles.count == 1, let vehicle = vehicles.first else {
                    fail("This account has \(vehicles.count) vehicles; pass --vin to choose one.", code: 2)
                }
                let snapshot = try await session.setLocked(command == "lock", vehicle: vehicle)
                emit(SnapshotList(vehicles: [snapshot]))
            default:
                usage()
            }
        } catch {
            fail(error.localizedDescription)
        }
    }
}
