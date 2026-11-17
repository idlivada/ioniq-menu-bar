import XCTest
@testable import IoniqCore

final class RemoteCommandTests: XCTestCase {
    private func client(_ transport: FakeTransport) -> BluelinkUSAClient {
        BluelinkUSAClient(transport: transport, now: { t0 }, sleep: { _ in })
    }

    private var token: AuthToken { AuthToken(accessToken: "ACCESS-TOKEN-1", refreshToken: nil, expiresAt: t0 + 1800) }

    private func body(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    func testClimateStartForGen3EVUsesFatcEndpointWithDurationAndSeats() async throws {
        let transport = FakeTransport([.init(body: Data(), headers: ["tmsTid": "TX-C"])])
        let options = ClimateOptions(temperatureF: 72, defrost: true, heating: true, durationMinutes: 10)
        let id = try await client(transport).send(.startClimate(options), vehicle: .ioniq,
                                                  credentials: fixedCredentials, token: token)
        XCTAssertEqual(id, "TX-C")

        let request = transport.requests[0]
        XCTAssertEqual(request.url?.path, "/ac/v2/evc/fatc/start")
        XCTAssertNil(request.value(forHTTPHeaderField: "APPCLOUD-VIN"))
        let body = try body(request)
        XCTAssertEqual(body["airCtrl"] as? Int, 1)
        XCTAssertEqual(body["defrost"] as? Bool, true)
        XCTAssertEqual(body["heating1"] as? Int, 1)
        XCTAssertEqual(body["igniOnDuration"] as? Int, 10)
        let temp = try XCTUnwrap(body["airTemp"] as? [String: Any])
        XCTAssertEqual(temp["value"] as? String, "72", "EV temperature is sent as a string")
        XCTAssertEqual(temp["unit"] as? Int, 1)
        let seats = try XCTUnwrap(body["seatHeaterVentInfo"] as? [String: Any])
        XCTAssertEqual(seats.count, 4)
        XCTAssertNil(body["username"], "EV body carries no username or vin")
    }

    func testClimateStartForCombustionVehicleUsesRscEndpoint() async throws {
        let transport = FakeTransport([.init(body: Data(), headers: ["tmsTid": "TX-C"])])
        let sonata = VehicleIdentity(vin: "5NPE34AF0PH000002", regId: "REG-SONATA-002", name: "Sonata",
                                     generation: "2", isElectric: false)
        _ = try await client(transport).send(.startClimate(ClimateOptions()), vehicle: sonata,
                                             credentials: fixedCredentials, token: token)
        let request = transport.requests[0]
        XCTAssertEqual(request.url?.path, "/ac/v2/rcs/rsc/start")
        let body = try body(request)
        XCTAssertEqual(body["Ims"] as? Int, 0)
        XCTAssertEqual(body["username"] as? String, "driver@example.com")
        XCTAssertEqual(body["vin"] as? String, "5NPE34AF0PH000002")
        XCTAssertEqual((body["airTemp"] as? [String: Any])?["value"] as? Int, 70)
    }

    func testClimateStopHasNoBody() async throws {
        let transport = FakeTransport([.init(body: Data(), headers: ["Xid": "TX-S"])])
        let id = try await client(transport).send(.stopClimate, vehicle: .ioniq, credentials: fixedCredentials, token: token)
        XCTAssertEqual(id, "TX-S")
        XCTAssertEqual(transport.requests[0].url?.path, "/ac/v2/evc/fatc/stop")
        XCTAssertNil(transport.requests[0].httpBody)
    }

    func testChargeCommands() async throws {
        let transport = FakeTransport([
            .init(body: Data(), headers: ["tmsTid": "TX-1"]),
            .init(body: Data(), headers: ["tmsTid": "TX-2"]),
            .init(body: Data(), headers: ["tmsTid": "TX-3"]),
        ])
        let client = client(transport)
        _ = try await client.send(.startCharge, vehicle: .ioniq, credentials: fixedCredentials, token: token)
        _ = try await client.send(.stopCharge, vehicle: .ioniq, credentials: fixedCredentials, token: token)
        _ = try await client.send(.setChargeLimits(ac: 80, dc: 90), vehicle: .ioniq, credentials: fixedCredentials, token: token)

        XCTAssertEqual(transport.requests[0].url?.path, "/ac/v2/evc/charge/start")
        XCTAssertEqual(transport.requests[1].url?.path, "/ac/v2/evc/charge/stop")
        XCTAssertEqual(transport.requests[2].url?.path, "/ac/v2/evc/charge/targetsoc/set")
        let list = try XCTUnwrap(try body(transport.requests[2])["targetSOClist"] as? [[String: Int]])
        XCTAssertEqual(list, [["plugType": 0, "targetSOClevel": 90], ["plugType": 1, "targetSOClevel": 80]])
    }

    func testChargeCommandsRejectCombustionVehicles() async {
        let transport = FakeTransport([])
        let sonata = VehicleIdentity(vin: "5NPE34AF0PH000002", regId: "R", name: "Sonata", isElectric: false)
        do {
            _ = try await client(transport).send(.startCharge, vehicle: sonata, credentials: fixedCredentials, token: token)
            XCTFail("expected an error")
        } catch {
            XCTAssertTrue(transport.requests.isEmpty, "nothing should be sent")
        }
    }

    func testHornAndLightsUseTheirOwnPollServiceType() async throws {
        let transport = FakeTransport([
            .init(body: Data(), headers: ["tmsTid": "TX-L"]),
            .init(body: Data(#"{"status":"SUCCESS"}"#.utf8)),
            .init(body: Data(), headers: ["tmsTid": "TX-H"]),
            .init(body: Data(#"{"status":"SUCCESS"}"#.utf8)),
        ])
        let client = client(transport)

        let lights = try await client.send(.flashLights, vehicle: .ioniq, credentials: fixedCredentials, token: token)
        _ = try await client.awaitAction(id: lights!, vehicle: .ioniq, credentials: fixedCredentials, token: token,
                                         serviceType: RemoteCommand.flashLights.pollServiceType)
        let horn = try await client.send(.hornAndLights, vehicle: .ioniq, credentials: fixedCredentials, token: token)
        _ = try await client.awaitAction(id: horn!, vehicle: .ioniq, credentials: fixedCredentials, token: token,
                                         serviceType: RemoteCommand.hornAndLights.pollServiceType)

        XCTAssertEqual(transport.requests[0].url?.path, "/ac/v2/rcs/rhl/light")
        XCTAssertEqual(transport.requests[0].value(forHTTPHeaderField: "APPCLOUD-VIN"), "KM8KRDAF1PU000001")
        XCTAssertEqual(try body(transport.requests[0])["userName"] as? String, "driver@example.com")
        XCTAssertEqual(transport.requests[1].value(forHTTPHeaderField: "service_type"), "LIGHTS_ONLY")
        XCTAssertEqual(transport.requests[2].url?.path, "/ac/v2/rcs/rhl/hnl")
        XCTAssertEqual(transport.requests[3].value(forHTTPHeaderField: "service_type"), "HORN_AND_LIGHTS")
    }

    func testFindMyCarParsesLocationAndBuildsGoogleMapsURL() async throws {
        let transport = FakeTransport([.init(body: Fixture.data("findmycar"))])
        let location = try await client(transport).location(of: .ioniq, credentials: fixedCredentials, token: token)
        XCTAssertEqual(transport.requests[0].url?.path, "/ac/v2/rcs/rfc/findMyCar")
        XCTAssertEqual(transport.requests[0].httpMethod, "GET")
        XCTAssertEqual(location.latitude, 37.0)
        XCTAssertEqual(location.longitude, -122.0)
        XCTAssertEqual(location.altitude, 12.0)
        XCTAssertEqual(location.reportedAt, Date(timeIntervalSince1970: 1_794_766_830))
        XCTAssertEqual(location.googleMapsURL.absoluteString, "https://www.google.com/maps/search/?api=1&query=37.0,-122.0")
    }

    func testFindMyCarWithoutFixIsAnError() async {
        let transport = FakeTransport([.init(body: Data(#"{"coord":{"lat":0.0,"lon":0.0}}"#.utf8))])
        do {
            _ = try await client(transport).location(of: .ioniq, credentials: fixedCredentials, token: token)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? BluelinkError, .invalidResponse("no location for this vehicle"))
        }
    }

    func testSessionPerformOverridesClimateAndLimits() async throws {
        let transport = FakeTransport([
            .init(body: Fixture.data("login")),
            .init(body: Data(), headers: ["tmsTid": "TX-9"]),
            .init(body: Data(#"{"status":"SUCCESS"}"#.utf8)),
            .init(body: Fixture.data("status")), // cache still says climate off, limits 100/80
            .init(body: Data(), headers: ["tmsTid": "TX-10"]),
            .init(body: Data(#"{"status":"SUCCESS"}"#.utf8)),
            .init(body: Fixture.data("status")),
        ])
        let session = BluelinkSession(credentials: fixedCredentials, client: client(transport))
        let afterClimate = try await session.perform(.startClimate(ClimateOptions()), vehicle: .ioniq)
        XCTAssertEqual(afterClimate.climateOn, true)
        let afterLimits = try await session.perform(.setChargeLimits(ac: 70, dc: 60), vehicle: .ioniq)
        XCTAssertEqual(afterLimits.chargeLimitAC, 70)
        XCTAssertEqual(afterLimits.chargeLimitDC, 60)
    }

    func testSessionRunSurfacesRejectedCommandByName() async throws {
        let transport = FakeTransport([
            .init(body: Fixture.data("login")),
            .init(body: Data(), headers: ["tmsTid": "TX-9"]),
            .init(body: Data(#"{"status":"ERROR"}"#.utf8)),
        ])
        let session = BluelinkSession(credentials: fixedCredentials, client: client(transport))
        do {
            try await session.run(.hornAndLights, vehicle: .ioniq)
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual(error as? BluelinkError, .actionFailed("horn and lights"))
        }
    }

    func testClimateOptionsClampToSupportedRanges() {
        let options = ClimateOptions(temperatureF: 100, durationMinutes: 0)
        XCTAssertEqual(options.temperatureF, 82)
        XCTAssertEqual(options.durationMinutes, 1)
    }
}
