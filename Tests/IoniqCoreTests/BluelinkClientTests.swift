import XCTest
@testable import IoniqCore

final class BluelinkClientTests: XCTestCase {
    private func client(_ transport: FakeTransport, now: Date = t0) -> BluelinkUSAClient {
        BluelinkUSAClient(transport: transport, now: { now }, sleep: { _ in })
    }

    private var token: AuthToken { AuthToken(accessToken: "ACCESS-TOKEN-1", refreshToken: "REFRESH-TOKEN-1", expiresAt: t0 + 1800) }

    func testLoginSendsCredentialsAndParsesToken() async throws {
        let transport = FakeTransport([.init(body: Fixture.data("login"))])
        let token = try await client(transport).login(fixedCredentials)

        XCTAssertEqual(token.accessToken, "ACCESS-TOKEN-1")
        XCTAssertEqual(token.refreshToken, "REFRESH-TOKEN-1")
        XCTAssertEqual(token.expiresAt, t0 + 1800)

        let request = transport.requests[0]
        XCTAssertEqual(request.url?.path, "/v2/ac/oauth/token")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "client_id"), "m66129Bb-em93-SPAHYN-bZ91-am4540zp19920")
        XCTAssertEqual(request.value(forHTTPHeaderField: "brandIndicator"), "H")
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: String]
        XCTAssertEqual(body, ["username": "driver@example.com", "password": "hunter2"])
    }

    func testLoginWithBadPasswordIsAuthenticationError() async {
        let transport = FakeTransport([.init(body: Data(#"{"errorCode":"4004","errorMessage":"Invalid credentials"}"#.utf8))])
        do {
            _ = try await client(transport).login(fixedCredentials)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? BluelinkError, .authentication("Invalid credentials"))
        }
    }

    func testStatusSendsVehicleHeadersAndRefreshFlag() async throws {
        let transport = FakeTransport([.init(body: Fixture.data("status")), .init(body: Fixture.data("status"))])
        let client = client(transport)

        let cached = try await client.status(of: .ioniq, credentials: fixedCredentials, token: token)
        XCTAssertEqual(cached.batteryPercent, 72)
        let first = transport.requests[0]
        XCTAssertEqual(first.url?.path, "/ac/v2/rcs/rvs/vehicleStatus")
        XCTAssertEqual(first.value(forHTTPHeaderField: "accessToken"), "ACCESS-TOKEN-1")
        XCTAssertEqual(first.value(forHTTPHeaderField: "blueLinkServicePin"), "1234")
        XCTAssertEqual(first.value(forHTTPHeaderField: "username"), "driver@example.com")
        XCTAssertEqual(first.value(forHTTPHeaderField: "registrationId"), "REG-IONIQ-001")
        XCTAssertEqual(first.value(forHTTPHeaderField: "vin"), "KM8KRDAF1PU000001")
        XCTAssertEqual(first.value(forHTTPHeaderField: "gen"), "3")
        XCTAssertEqual(first.value(forHTTPHeaderField: "refresh"), "false")

        _ = try await client.status(of: .ioniq, credentials: fixedCredentials, token: token, forceRefresh: true)
        XCTAssertEqual(transport.requests[1].value(forHTTPHeaderField: "refresh"), "true")
    }

    func testVehiclesEncodesUsernameInPath() async throws {
        let transport = FakeTransport([.init(body: Fixture.data("enrollment"))])
        let vehicles = try await client(transport).vehicles(credentials: fixedCredentials, token: token)
        XCTAssertEqual(vehicles.count, 2)
        XCTAssertEqual(transport.requests[0].url?.path, "/ac/v2/enrollment/details/driver@example.com")
    }

    func testLockReturnsTransactionIDAndPollsUntilSuccess() async throws {
        let transport = FakeTransport([
            .init(status: 200, body: Data(), headers: ["tmsTid": "TX-1"]),
            .init(body: Data(#"{"status":"PENDING"}"#.utf8)),
            .init(body: Data()),
            .init(body: Data(#"{"status":"SUCCESS"}"#.utf8)),
        ])
        let client = client(transport)

        let id = try await client.sendLock(.lock, vehicle: .ioniq, credentials: fixedCredentials, token: token)
        XCTAssertEqual(id, "TX-1")
        let lockRequest = transport.requests[0]
        XCTAssertEqual(lockRequest.url?.path, "/ac/v2/rcs/rdo/off")
        XCTAssertEqual(lockRequest.value(forHTTPHeaderField: "APPCLOUD-VIN"), "KM8KRDAF1PU000001")
        let body = try JSONSerialization.jsonObject(with: lockRequest.httpBody!) as! [String: String]
        XCTAssertEqual(body, ["userName": "driver@example.com", "vin": "KM8KRDAF1PU000001"])

        let result = try await client.awaitAction(id: "TX-1", vehicle: .ioniq, credentials: fixedCredentials, token: token)
        XCTAssertEqual(result, .success)
        XCTAssertEqual(transport.requests.count, 4)
        let poll = transport.requests[1]
        XCTAssertEqual(poll.url?.path, "/ac/v2/rmt/getRunningStatus")
        XCTAssertEqual(poll.value(forHTTPHeaderField: "tid"), "TX-1")
        XCTAssertEqual(poll.value(forHTTPHeaderField: "service_type"), "REMOTE_POLL")
    }

    func testUnlockUsesOnEndpoint() async throws {
        let transport = FakeTransport([.init(body: Data(), headers: ["transactionId": "TX-2"])])
        let id = try await client(transport).sendLock(.unlock, vehicle: .ioniq, credentials: fixedCredentials, token: token)
        XCTAssertEqual(id, "TX-2")
        XCTAssertEqual(transport.requests[0].url?.path, "/ac/v2/rcs/rdo/on")
    }

    func testAwaitActionTimesOut() async throws {
        let transport = FakeTransport(Array(repeating: FakeTransport.Canned(body: Data(#"{"status":"PENDING"}"#.utf8)), count: 100))
        // Clock jumps past the deadline after the first poll.
        let clock = ClockBox(t0)
        let client = BluelinkUSAClient(transport: transport, now: { clock.now }, sleep: { _ in clock.advance(200) })
        let result = try await client.awaitAction(id: "TX", vehicle: .ioniq, credentials: fixedCredentials, token: token, timeout: 120)
        XCTAssertEqual(result, .timeout)
        XCTAssertEqual(transport.requests.count, 2)
    }

    func testSessionLogsInOnceReusesTokenAndRetriesAfterAuthFailure() async throws {
        let transport = FakeTransport([
            .init(body: Fixture.data("login")),
            .init(body: Fixture.data("enrollment")),
            .init(body: Fixture.data("status")),
            // token revoked server-side: auth error, then re-login, then retry succeeds
            .init(body: Data(#"{"errorCode":"401","errorMessage":"expired"}"#.utf8)),
            .init(body: Fixture.data("login")),
            .init(body: Fixture.data("status")),
        ])
        let session = BluelinkSession(credentials: fixedCredentials, client: client(transport))

        let vehicles = try await session.vehicles()
        XCTAssertEqual(vehicles.count, 1, "cancelled enrollments are filtered out")
        _ = try await session.status(of: vehicles[0])
        _ = try await session.status(of: vehicles[0])

        let paths = transport.requests.map { $0.url!.path }
        XCTAssertEqual(paths, [
            "/v2/ac/oauth/token",
            "/ac/v2/enrollment/details/driver@example.com",
            "/ac/v2/rcs/rvs/vehicleStatus",
            "/ac/v2/rcs/rvs/vehicleStatus",
            "/v2/ac/oauth/token",
            "/ac/v2/rcs/rvs/vehicleStatus",
        ])
    }

    func testSessionSetLockedConfirmsAndOverridesLockState() async throws {
        let transport = FakeTransport([
            .init(body: Fixture.data("login")),
            .init(body: Data(), headers: ["tmsTid": "TX-9"]),
            .init(body: Data(#"{"status":"SUCCESS"}"#.utf8)),
            .init(body: Fixture.data("status")), // cache still says unlocked
        ])
        let session = BluelinkSession(credentials: fixedCredentials, client: client(transport))
        let snapshot = try await session.setLocked(true, vehicle: .ioniq)
        XCTAssertEqual(snapshot.isLocked, true)
        XCTAssertEqual(snapshot.batteryPercent, 72)
    }

    func testSessionSetLockedSurfacesRejectedCommand() async throws {
        let transport = FakeTransport([
            .init(body: Fixture.data("login")),
            .init(body: Data(), headers: ["tmsTid": "TX-9"]),
            .init(body: Data(#"{"status":"ERROR"}"#.utf8)),
        ])
        let session = BluelinkSession(credentials: fixedCredentials, client: client(transport))
        do {
            _ = try await session.setLocked(true, vehicle: .ioniq)
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual(error as? BluelinkError, .actionFailed("lock"))
        }
    }
}

final class ClockBox: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date
    init(_ date: Date) { self.date = date }
    var now: Date { lock.withLock { date } }
    func advance(_ seconds: TimeInterval) { lock.withLock { date += seconds } }
}
