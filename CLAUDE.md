# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Ioniq Bar: a macOS 14+ menu bar app (SwiftUI `MenuBarExtra`) for Hyundai vehicles on **Bluelink USA**. Pure Swift, zero dependencies, talks directly to the unofficial `api.telematics.hyundaiusa.com` API. Also ships `ioniq-cli`, a terminal tool over the same client.

## Commands

```bash
swift build                        # debug build of all products
swift run IoniqBar                 # run the menu bar app unpackaged (no notifications; see below)
swift build --product ioniq-cli    # then: .build/debug/ioniq-cli vehicles|status [--force] [--vin VIN]|lock|unlock [--raw]
swift test                         # unit tests — REQUIRES XCODE (XCTest is not in the Command Line Tools)
swift test --filter BluelinkParsingTests/testVehiclesParsesEveryEnrolledEntry   # single test (Xcode only)
scripts/test-clt.sh                # same tests on a CLT-only Mac (all tests; no filter)
scripts/build-app.sh [v0.1.0]      # dist/IoniqBar.app + zip, universal, ad-hoc signed
SIGN_IDENTITY="Ioniq Bar Dev" scripts/build-app.sh   # sign with a self-signed cert so Keychain stops re-prompting between dev builds
ARCHS=arm64 scripts/build-app.sh   # single-arch, faster
```

`ioniq-cli` reads `BLUELINK_USERNAME`, `BLUELINK_PASSWORD`, `BLUELINK_PIN` from the environment. Live API checks with real credentials are run by the user in their own terminal; never ask for the password or PIN.

### Toolchain constraints on the dev Mac

The development machine has **only the Command Line Tools, no Xcode** (`xcode-select -p` → `/Library/Developer/CommandLineTools`). Consequences:

- `swift test` fails with "no such module 'XCTest'". Use `scripts/test-clt.sh`. CI (GitHub Actions, `macos-latest`) has Xcode and runs the real `swift test`, so both paths must keep working.
- `swift build --arch a --arch b` fails (needs xcbuild). `build-app.sh` builds once per `--triple` and `lipo`s the results.
- No Apple Developer account: releases are ad-hoc signed (`codesign --sign -`). Users right-click → Open. Keep it that way unless told otherwise. `build-app.sh` honours `SIGN_IDENTITY` for local builds only (a self-signed "Code Signing" cert created in Keychain Access; see README).

### How `scripts/test-clt.sh` works (and what it tolerates)

It copies `Tests/IoniqCoreTests/*.swift` + `Fixtures/` into a throwaway package under `.build/clt-tests`, compiles them against `scripts/clt-test-shim/XCTest.swift` (a minimal XCTest stand-in), and generates a `main` that calls every test method explicitly. Because test discovery is a bash regex over the source, new tests must:

- declare the class on one line as `final class Foo: XCTestCase` (regex: `class <Name> *: *XCTestCase`)
- name methods `func test…()` with no parameters (`async throws` is fine)
- use only the assertions the shim provides: `XCTFail`, `XCTAssertTrue/False/Equal/Nil/NotNil/ThrowsError/NoThrow`, `XCTAssertEqual(_:_:accuracy:)`, `XCTUnwrap`. Anything else (expectations, `XCTAssertGreaterThan`, `measure`, etc.) must be added to the shim first.

## Architecture

Three SwiftPM targets; the dependency direction is strictly `IoniqBar` / `IoniqCLI` → `IoniqCore`. `IoniqCore` has no AppKit/SwiftUI and no I/O other than through the injectable `BluelinkTransport`, which is what makes it testable with fixtures.

### IoniqCore (the Bluelink layer)

- **`BluelinkUSAClient`** — stateless HTTP client. Caller passes credentials + token on every call. Endpoints and headers mirror hyundai_kia_connect_api's `HyundaiBlueLinkApiUSA` (the reference when Hyundai changes something). Key quirk it encodes: Hyundai returns **HTTP 200 with an `errorCode` body** for most failures, so `checkForErrors` inspects the body before the status code and maps `502/HT_534` → `rateLimited`, `502/HT_533` → `vehicleBusy`. Injectable `transport`, `log`, `now`, `sleep` for tests.
- **`RemoteCommand`** — one enum for every command (lock/unlock, climate start/stop, charge start/stop, charge limits, lights, horn+lights). It owns the endpoint path (EV climate uses `evc/fatc/*`, combustion uses `rcs/rsc/*`), the request body, whether the `APPCLOUD-VIN` header is sent, and the `service_type` used when polling (`LIGHTS_ONLY` / `HORN_AND_LIGHTS` / `REMOTE_POLL`). Add new commands here, not as ad-hoc client methods. `ClimateOptions` clamps to the ranges Hyundai accepts.
- **`BluelinkSession`** (actor) — the stateful wrapper everything uses: owns the token, refreshes when near expiry, retries once on an auth error (`withToken`), caches the enrolled-vehicle list. `run(command)` is *send → poll transaction id → throw on ERROR/timeout*; `perform(command)` additionally re-reads status and overrides the field the command just set (`isLocked`, `climateOn`, charge limits) because Hyundai's cache can lag the car. `location(of:)` hits `findMyCar`; 0,0 means no fix and is an error.
- **`BluelinkParsing` + `JSON`** — all response parsing goes through a lenient path-based accessor (`JSON.value(root, "a", "b")`, `JSON.bool` accepts 0/1/"Y"/"true"…) rather than `Codable`, because the API is loosely typed and fields come and go. Optionals in `VehicleSnapshot` mean "the API did not say"; the UI shows unknown instead of guessing.
- **`Redactor`** — regex-strips tokens, credentials and personal data (name, email, phone, address, lat/lon, account ids) from raw bodies before they reach `--raw` output or the debug log. VINs intentionally stay visible. If you log a new field that could be personal, add its key here.
- **`AutoLockMonitor`** — pure, `Equatable` state machine with no I/O and an injected clock. The app feeds it every snapshot via `observe` and asks `vehiclesDue`. Rules: timer starts only when *parked and unlocked* (restarts after a drive), one attempt per unlock episode (`attempted` set cleared only when the car is seen locked), skip while doors/trunk/hood open or a command is in flight. Prefers the car's own `lastUpdatedAt` over poll time when computing the deadline.

### IoniqBar (the app)

- **`VehicleStore`** (`@MainActor @Observable`) is the single source of truth for the UI: snapshots, per-VIN `busy` set, per-VIN errors and `notices`, poll loop, the `AutoLockMonitor`, and notifications. Views read it from the environment. There is one `BluelinkSession` per store, rebuilt by `reconnect()` whenever credentials change. All commands go through `perform(_:vin:)`; `locate(vin:)` opens the Google Maps URL via `NSWorkspace`.
- **Polling**: normal cadence is `pollMinutes` reading Hyundai's *cached* state (does not wake the car). While an auto-lock-armed car is unlocked, or a left-unlocked reminder is pending, `nextPollDelay` shortens to land near the deadline, floor 30 s, cap 2 min. **Force refresh** (wakes the car over cellular) is only ever user-initiated; never add an automatic one.
- **Notifications** are edge-triggered in `merge` by comparing the previous and new snapshot (charging true→false while plugged in; battery crossing below the threshold with a re-arm 5 points above it). The left-unlocked reminder reuses `AutoLockMonitor.unlockedSince`, which the monitor tracks for every VIN regardless of enablement. `merge` also carries the last known `location` forward because status re-reads do not include it.
- **Persistence**: preferences in `UserDefaults` via `AppSettings`; credentials in Keychain via `KeychainStore` (service `com.pawandeshpande.ioniqbar`, a single generic-password item `credentials` holding JSON; older per-field items are migrated and deleted on first load). Because ad-hoc builds have no stable identity, every new build re-prompts for Keychain access unless signed with `SIGN_IDENTITY`.
- **Notifications** need a real `.app` bundle; `notify()` is a no-op under `swift run`. Test them with `scripts/build-app.sh` and `open dist/IoniqBar.app`.
- `DebugLog` writes redacted API traffic to `~/Library/Logs/IoniqBar/bluelink.log` when Settings → Diagnostics enables it.

### Tests

`Tests/IoniqCoreTests` only (the app target is untested). `FakeTransport` replays canned responses in order and records requests; `Fixtures/*.json` are redacted captures of real Bluelink USA responses (`login`, `enrollment`, `status`, `error_api`, `error_busy`). When adding a fixture, redact it the same way `Redactor` would.

## Release

Push a `v*` tag → `.github/workflows/release.yml` runs `swift test`, `scripts/build-app.sh "$GITHUB_REF_NAME"`, and creates a GitHub release with the zip. `Packaging/Info.plist` has `__VERSION__`/`__BUILD__` placeholders that `build-app.sh` substitutes.
