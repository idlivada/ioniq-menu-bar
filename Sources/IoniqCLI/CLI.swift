import Foundation
import IoniqCore

// ioniq-cli: exercise the Bluelink USA client from a terminal.
//
//   ioniq-cli vehicles
//   ioniq-cli status [--force] [--vin VIN]
//   ioniq-cli lock | unlock            --vin VIN (optional with one vehicle)
//   ioniq-cli climate-start [--temp 70] [--minutes 10] [--defrost] [--heat]
//   ioniq-cli climate-stop
//   ioniq-cli charge-start | charge-stop
//   ioniq-cli charge-limits --ac 80 --dc 100
//   ioniq-cli locate                   prints the location and a Google Maps link
//   ioniq-cli lights | horn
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

struct Done: Encodable {
    let ok = true
    let command: String
    let vin: String
}

struct LocationResult: Encodable {
    let ok = true
    let vin: String
    let location: VehicleLocation
    let googleMapsURL: URL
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
        usage: ioniq-cli <command> [--vin VIN] [--raw]
          vehicles
          status [--force]
          lock | unlock
          climate-start [--temp F] [--minutes N] [--defrost] [--heat]
          climate-stop
          charge-start | charge-stop
          charge-limits --ac PCT --dc PCT
          locate
          lights | horn
        env:   BLUELINK_USERNAME BLUELINK_PASSWORD BLUELINK_PIN

        """.utf8))
        exit(2)
    }

    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard let command = arguments.first, !command.hasPrefix("-") else { usage() }

        func flag(_ name: String) -> Bool { arguments.contains(name) }
        func value(_ name: String) -> String? {
            guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        func intValue(_ name: String, default fallback: Int) -> Int {
            guard let raw = value(name) else { return fallback }
            guard let parsed = Int(raw) else { fail("\(name) needs a whole number, got \(raw)", code: 2) }
            return parsed
        }

        let raw = flag("--raw")
        let requestedVIN = value("--vin")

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

        func singleVehicle() async throws -> VehicleIdentity {
            let vehicles = try await targetVehicles()
            guard vehicles.count == 1, let vehicle = vehicles.first else {
                fail("This account has \(vehicles.count) vehicles; pass --vin to choose one.", code: 2)
            }
            return vehicle
        }

        func perform(_ remote: RemoteCommand) async throws {
            let vehicle = try await singleVehicle()
            if remote.changesVehicleState {
                emit(SnapshotList(vehicles: [try await session.perform(remote, vehicle: vehicle)]))
            } else {
                try await session.run(remote, vehicle: vehicle)
                emit(Done(command: remote.name, vin: vehicle.vin))
            }
        }

        do {
            switch command {
            case "vehicles":
                emit(VehicleList(vehicles: try await session.vehicles()))
            case "status":
                var snapshots: [VehicleSnapshot] = []
                for vehicle in try await targetVehicles() {
                    snapshots.append(try await session.status(of: vehicle, forceRefresh: flag("--force")))
                }
                emit(SnapshotList(vehicles: snapshots))
            case "lock":
                try await perform(.lock)
            case "unlock":
                try await perform(.unlock)
            case "climate-start":
                let options = ClimateOptions(temperatureF: intValue("--temp", default: 70),
                                             defrost: flag("--defrost"), heating: flag("--heat"),
                                             durationMinutes: intValue("--minutes", default: 10))
                try await perform(.startClimate(options))
            case "climate-stop":
                try await perform(.stopClimate)
            case "charge-start":
                try await perform(.startCharge)
            case "charge-stop":
                try await perform(.stopCharge)
            case "charge-limits":
                guard let ac = value("--ac").flatMap(Int.init), let dc = value("--dc").flatMap(Int.init) else {
                    fail("charge-limits needs --ac PCT and --dc PCT", code: 2)
                }
                guard RemoteCommand.chargeLimitRange.contains(ac), RemoteCommand.chargeLimitRange.contains(dc) else {
                    fail("Charge limits must be between \(RemoteCommand.chargeLimitRange.lowerBound) and \(RemoteCommand.chargeLimitRange.upperBound).", code: 2)
                }
                try await perform(.setChargeLimits(ac: ac, dc: dc))
            case "locate":
                let vehicle = try await singleVehicle()
                let location = try await session.location(of: vehicle)
                emit(LocationResult(vin: vehicle.vin, location: location, googleMapsURL: location.googleMapsURL))
            case "lights":
                try await perform(.flashLights)
            case "horn":
                try await perform(.hornAndLights)
            default:
                usage()
            }
        } catch {
            fail(error.localizedDescription)
        }
    }
}
