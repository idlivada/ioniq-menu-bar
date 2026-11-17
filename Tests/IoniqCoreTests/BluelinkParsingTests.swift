import XCTest
@testable import IoniqCore

final class BluelinkParsingTests: XCTestCase {
    func testVehiclesParsesEveryEnrolledEntry() throws {
        let vehicles = try BluelinkParsing.vehicles(from: Fixture.json("enrollment"))
        XCTAssertEqual(vehicles.count, 2)

        let ioniq = vehicles[0]
        XCTAssertEqual(ioniq.vin, "KM8KRDAF1PU000001")
        XCTAssertEqual(ioniq.regId, "REG-IONIQ-001")
        XCTAssertEqual(ioniq.name, "Ioniq 5")
        XCTAssertEqual(ioniq.generation, "3")
        XCTAssertTrue(ioniq.isElectric)
        XCTAssertTrue(ioniq.isEnrolled)

        let sonata = vehicles[1]
        XCTAssertEqual(sonata.name, "SONATA", "falls back to model code when there is no nickname")
        XCTAssertFalse(sonata.isElectric)
        XCTAssertFalse(sonata.isEnrolled)
    }

    func testVehiclesWithoutEnrollmentKeyIsAnAuthFailure() {
        XCTAssertThrowsError(try BluelinkParsing.vehicles(from: ["errorMessage": "nope"])) { error in
            XCTAssertTrue((error as? BluelinkError)?.isAuthentication == true)
        }
    }

    func testSnapshotMapsStatusFields() {
        let snapshot = BluelinkParsing.snapshot(identity: .ioniq, statusRoot: Fixture.json("status"), fetchedAt: t0)
        XCTAssertEqual(snapshot.isLocked, false)
        XCTAssertEqual(snapshot.doorsOpen, false)
        XCTAssertEqual(snapshot.batteryPercent, 72)
        XCTAssertEqual(snapshot.isCharging, true)
        XCTAssertEqual(snapshot.isPluggedIn, true, "plug type 2 counts as plugged in")
        XCTAssertEqual(snapshot.engineRunning, false)
        XCTAssertEqual(snapshot.rangeMiles, 201)
        XCTAssertEqual(snapshot.battery12VPercent, 87)
        XCTAssertEqual(snapshot.odometerMiles, 12346.1)
        XCTAssertEqual(snapshot.lastUpdatedAt, Date(timeIntervalSince1970: 1_794_766_830)) // 2026-11-15T18:20:30Z
        XCTAssertEqual(snapshot.fetchedAt, t0)
        XCTAssertEqual(snapshot.chargeState, .charging)
        XCTAssertEqual(snapshot.motionState, .parked)
        XCTAssertEqual(snapshot.openParts, [])
        XCTAssertEqual(snapshot.minutesToTargetCharge, 95)
        XCTAssertEqual(snapshot.chargeLimitAC, 80)
        XCTAssertEqual(snapshot.chargeLimitDC, 100)
        XCTAssertEqual(snapshot.climateOn, false)
        XCTAssertEqual(snapshot.tirePressureWarning, false)
        XCTAssertNil(snapshot.chargingPowerKW)
        XCTAssertNil(snapshot.location, "0,0 means Hyundai has no fix")
    }

    func testSnapshotNamesOpenPartsAndWarnings() {
        let root: [String: Any] = ["vehicleStatus": [
            "doorOpen": ["frontLeft": 1, "backRight": "1"],
            "trunkOpen": true,
            "hoodOpen": 0,
            "airCtrlOn": true,
            "tirePressureLamp": ["tirePressureWarningLampAll": 0, "tirePressureWarningLampRearLeft": 1],
            "vehicleLocation": ["coord": ["lat": 37.0, "lon": -122.0, "alt": 5]],
            "evStatus": ["batteryCharge": false, "remainTime2": ["atc": ["value": 95]], "realTimePower": 7.2],
        ]]
        let snapshot = BluelinkParsing.snapshot(identity: .ioniq, statusRoot: root, fetchedAt: t0)
        XCTAssertEqual(snapshot.doorsOpen, true)
        XCTAssertEqual(snapshot.openParts, ["front left door", "rear right door", "trunk"])
        XCTAssertEqual(snapshot.climateOn, true)
        XCTAssertEqual(snapshot.tirePressureWarning, true)
        XCTAssertEqual(snapshot.location?.latitude, 37.0)
        XCTAssertEqual(snapshot.location?.longitude, -122.0)
        XCTAssertNil(snapshot.minutesToTargetCharge, "time-to-full only matters while charging")
        XCTAssertEqual(snapshot.chargingPowerKW, 7.2)
    }

    func testSnapshotIsLenientAboutTypes() {
        let root: [String: Any] = ["vehicleStatus": [
            "dateTime": "20261115182030",
            "doorLock": "true",
            "doorOpen": ["frontLeft": 1],
            "engine": 1,
            "battery": ["batSoc": 255],
            "evStatus": ["batteryStatus": "64", "batteryCharge": 0, "batteryPlugin": 0,
                         "drvDistance": [["rangeByFuel": ["evModeRange": ["value": "160.9", "unit": 1]]]]],
        ]]
        let snapshot = BluelinkParsing.snapshot(identity: .ioniq, statusRoot: root, fetchedAt: t0)
        XCTAssertEqual(snapshot.isLocked, true)
        XCTAssertEqual(snapshot.doorsOpen, true)
        XCTAssertEqual(snapshot.engineRunning, true)
        XCTAssertEqual(snapshot.batteryPercent, 64)
        XCTAssertEqual(snapshot.isCharging, false)
        XCTAssertEqual(snapshot.isPluggedIn, false)
        XCTAssertNil(snapshot.battery12VPercent, "255 is Hyundai's 'unavailable' sentinel")
        XCTAssertEqual(snapshot.rangeMiles!, 100, accuracy: 0.1, "km converted to miles")
        XCTAssertEqual(snapshot.lastUpdatedAt, Date(timeIntervalSince1970: 1_794_766_830))
        XCTAssertEqual(snapshot.chargeState, .unplugged)
        XCTAssertEqual(snapshot.motionState, .driving)
    }

    func testSnapshotLeavesUnknownsNil() {
        let snapshot = BluelinkParsing.snapshot(identity: .ioniq, statusRoot: ["vehicleStatus": [:]], fetchedAt: t0)
        XCTAssertNil(snapshot.isLocked)
        XCTAssertNil(snapshot.doorsOpen)
        XCTAssertNil(snapshot.batteryPercent)
        XCTAssertNil(snapshot.lastUpdatedAt)
        XCTAssertNil(snapshot.climateOn)
        XCTAssertNil(snapshot.tirePressureWarning)
        XCTAssertNil(snapshot.chargeLimitAC)
        XCTAssertEqual(snapshot.chargeState, .unknown)
        XCTAssertEqual(snapshot.motionState, .unknown)
    }

    func testParseDateFormats() {
        let expected = Date(timeIntervalSince1970: 1_794_766_830)
        XCTAssertEqual(BluelinkParsing.parseDate("2026-11-15T18:20:30Z"), expected)
        XCTAssertEqual(BluelinkParsing.parseDate("2026-11-15T18:20:30.000Z"), expected)
        XCTAssertEqual(BluelinkParsing.parseDate("20261115182030"), expected)
        XCTAssertEqual(BluelinkParsing.parseDate("Sun, 15 Nov 2026 18:20:30 GMT"), expected)
        XCTAssertNil(BluelinkParsing.parseDate(""))
        XCTAssertNil(BluelinkParsing.parseDate(nil))
    }

    func testErrorMapping() {
        func check(_ data: Data, status: Int = 200) -> BluelinkError? {
            let http = HTTPURLResponse(url: URL(string: "https://x")!, statusCode: status, httpVersion: nil, headerFields: nil)!
            do { try BluelinkUSAClient.checkForErrors(data: data, http: http); return nil }
            catch { return error as? BluelinkError }
        }
        XCTAssertEqual(check(Fixture.data("error_busy")), .vehicleBusy)
        XCTAssertEqual(check(Data(#"{"errorCode":"502","errorSubCode":"HT_534","errorMessage":"x"}"#.utf8)), .rateLimited)
        XCTAssertEqual(check(Fixture.data("error_api")), .api(code: "9789", subCode: nil, message: "Service failed"))
        XCTAssertEqual(check(Data(#"{"errorCode":"401","errorMessage":"Invalid token"}"#.utf8)), .authentication("Invalid token"))
        XCTAssertEqual(check(Data(), status: 403), .authentication("HTTP 403"))
        XCTAssertEqual(check(Data("boom".utf8), status: 500), .api(code: "HTTP 500", subCode: nil, message: "boom"))
        XCTAssertNil(check(Data(), status: 200), "empty 200 is how commands report success")
        XCTAssertNil(check(Fixture.data("status")))
    }

    func testRedactorHidesSecrets() {
        let redacted = Redactor.redact(#"{"access_token":"abc","refresh_token":"def","blueLinkServicePin":"1234","batteryStatus":72}"#)
        XCTAssertFalse(redacted.contains("abc"))
        XCTAssertFalse(redacted.contains("def"))
        XCTAssertFalse(redacted.contains("1234"))
        XCTAssertTrue(redacted.contains("\"batteryStatus\":72"))
    }

    func testRedactorHidesPersonalData() throws {
        let enrollment = try XCTUnwrap(String(data: Fixture.data("enrollment"), encoding: .utf8))
        let redacted = Redactor.redact(enrollment)
        for leak in ["owner@example.com", "driver@example.com", "5555550100", "1 Example Street",
                     "Springfield", "\"Alex\"", "\"Owner\"", "A00000000", "BBBB0000"] {
            XCTAssertFalse(redacted.contains(leak), "\(leak) survived redaction")
        }
        // Vehicle identifiers stay visible: they are what a bug report needs.
        XCTAssertTrue(redacted.contains("KM8KRDAF1PU000001"))
        XCTAssertTrue(redacted.contains("REG-IONIQ-001"))
        XCTAssertTrue(redacted.contains("\"enrollmentStatus\": \"ACTIVE\""))
        XCTAssertNoThrow(try JSON.parse(Data(redacted.utf8)), "redacted output is still valid JSON")

        let status = Redactor.redact(#"{"vehicleLocation":{"coord":{"alt":25.0,"lon":-122.09772777,"type":0.0,"lat":37.38716666}},"username":"me@example.com"}"#)
        XCTAssertFalse(status.contains("122.09"))
        XCTAssertFalse(status.contains("37.38"))
        XCTAssertFalse(status.contains("me@example.com"))
        XCTAssertTrue(status.contains("\"type\":0.0"))
    }
}
