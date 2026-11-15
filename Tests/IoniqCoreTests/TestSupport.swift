import Foundation
@testable import IoniqCore

enum Fixture {
    static func data(_ name: String) -> Data {
        let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")!
        return try! Data(contentsOf: url)
    }

    static func json(_ name: String) -> Any {
        try! JSONSerialization.jsonObject(with: data(name))
    }
}

/// Replays canned responses in order and records every request.
final class FakeTransport: BluelinkTransport, @unchecked Sendable {
    struct Canned {
        var status = 200
        var body = Data()
        var headers: [String: String] = [:]
    }

    private let lock = NSLock()
    private var queue: [Canned]
    private(set) var requests: [URLRequest] = []

    init(_ responses: [Canned]) {
        queue = responses
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let canned: Canned? = lock.withLock {
            requests.append(request)
            return queue.isEmpty ? nil : queue.removeFirst()
        }
        guard let canned else {
            throw BluelinkError.network("FakeTransport: no canned response left for \(request.url!.path)")
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: canned.status,
                                       httpVersion: "HTTP/1.1", headerFields: canned.headers)!
        return (canned.body, response)
    }
}

extension VehicleIdentity {
    static let ioniq = VehicleIdentity(vin: "KM8KRDAF1PU000001", regId: "REG-IONIQ-001", name: "Ioniq 5", generation: "3")
    static let kona = VehicleIdentity(vin: "KM8K2CAB0PU000003", regId: "REG-KONA-003", name: "Kona", generation: "3")
}

extension VehicleSnapshot {
    static func make(_ identity: VehicleIdentity = .ioniq, locked: Bool?, engine: Bool? = false,
                     doorsOpen: Bool? = false, reportedAt: Date? = nil, fetchedAt: Date = Date()) -> VehicleSnapshot {
        var snapshot = VehicleSnapshot(identity: identity, fetchedAt: fetchedAt)
        snapshot.isLocked = locked
        snapshot.engineRunning = engine
        snapshot.doorsOpen = doorsOpen
        snapshot.lastUpdatedAt = reportedAt
        return snapshot
    }
}

let fixedCredentials = BluelinkCredentials(username: "driver@example.com", password: "hunter2", pin: "1234")
let t0 = Date(timeIntervalSince1970: 1_800_000_000)
