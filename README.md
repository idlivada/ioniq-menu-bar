# Ioniq Bar

A macOS menu bar app for Hyundai vehicles on **Bluelink USA**. Built for an Ioniq 5, works with any vehicle on the account.

From the menu bar you can see, per vehicle:

- battery percentage and range
- charging state (charging / plugged in, not charging / not plugged in)
- lock state, with a one-click lock / unlock
- parked vs. driving (inferred from the ignition; Bluelink USA reports no speed)
- an optional **auto-lock**: if a car is left parked and unlocked for 15 minutes (configurable), the app locks it

Pure Swift, no dependencies, no Python. Talks directly to `api.telematics.hyundaiusa.com` using the same unofficial API as the MyHyundai app. Credentials live in your macOS Keychain.

## Install

1. Download `IoniqBar-<version>.zip` from the [latest release](../../releases/latest) and unzip it.
2. Move `IoniqBar.app` to `/Applications`.
3. The build is **not signed with an Apple Developer certificate**, so the first launch needs one of:
   - right-click (or Control-click) `IoniqBar.app` → **Open** → **Open** again in the dialog, or
   - `xattr -dr com.apple.quarantine /Applications/IoniqBar.app` in Terminal, then double-click.
4. Click the car icon in the menu bar → **Open Settings…** → enter your MyHyundai email, password and 4-digit Bluelink PIN → **Save & Connect**.

macOS 14 (Sonoma) or newer, Apple Silicon or Intel.

To start it at login: System Settings → General → Login Items → add Ioniq Bar.

## How it refreshes

- Every **5 minutes** (2–60, in Settings) the app reads the **last state the car reported to Hyundai**. This does not wake the car.
- **Refresh from car…** in the menu forces a live reading: Hyundai wakes the car over cellular. Do this sparingly — frequent forced refreshes drain the 12V battery and hit Hyundai's rate limits. The app never does it automatically.
- Hyundai's cached state updates when the car reports an event (lock/unlock, ignition off, charging changes), so it is usually current within a minute or two of anything happening.

## Auto-lock

Enable it per vehicle in Settings or with the switch in the menu. The app locks a car when **all** of these hold:

- it has been **parked** (ignition off) and **unlocked** for the delay (default 15 min; the clock starts when the car is parked, not while driving)
- every door, the trunk and the hood are closed (it waits while something is open)
- no other command is in flight for that car

Each unlock gets **one** attempt. If the car rejects the lock, the app does not retry until the car has been seen locked again. While an armed car is unlocked the app polls more often (at most every 2 minutes) so the lock lands close to the deadline. When running from the `.app` bundle you get a notification when it fires.

Because the app only sees what the car has reported to Hyundai, a car that never reports its unlock cannot be auto-locked.

## Command-line tool

`ioniq-cli` exercises the same API from a terminal and is handy for debugging:

```bash
swift build --product ioniq-cli
export BLUELINK_USERNAME=you@example.com BLUELINK_PASSWORD=… BLUELINK_PIN=1234
.build/debug/ioniq-cli vehicles
.build/debug/ioniq-cli status            # cached; add --force to wake the car
.build/debug/ioniq-cli lock --vin KMH…
.build/debug/ioniq-cli unlock --vin KMH…
```

Add `--raw` to print every API response to stderr. Tokens, password, PIN and personal data (name, email, phone, address, account numbers, vehicle location) are redacted; VINs stay visible.

## Build from source

Requires Swift 5.10+ (Xcode or the Command Line Tools on macOS 14+).

```bash
swift build            # debug build of everything
swift run IoniqBar     # run the menu bar app without packaging
swift test             # unit tests (needs Xcode for XCTest)
scripts/test-clt.sh    # same tests on a Mac with only the Command Line Tools
scripts/build-app.sh   # dist/IoniqBar.app + zip (universal, ad-hoc signed)
```

Releases are built by GitHub Actions when a `v*` tag is pushed.

## Troubleshooting

- **"Sign-in failed"** — check email, password and PIN in Settings → **Test**. The PIN is the 4-digit Bluelink PIN you set in the MyHyundai app, not your password.
- **"The vehicle is still processing a previous request"** — Hyundai is busy with an earlier command (often a force refresh). Wait a minute.
- **Lock state wrong / stale** — the app shows what the car last reported. Use **Refresh from car…** once to be sure.
- **Keychain prompt after updating** — the app is ad-hoc signed, so each new build is a new identity to Keychain. Click **Always Allow**.
- **Debug log** — Settings → Diagnostics → *Log API responses* writes API traffic to `~/Library/Logs/IoniqBar/bluelink.log` with tokens, credentials and personal data (name, email, phone, address, account numbers, vehicle location) redacted. VINs stay visible. Attach it to bug reports.

## Limitations

- Bluelink USA only (Hyundai; Genesis may work, Kia uses a different API). Europe and Canada have different endpoints and are not supported.
- "Driving" means the ignition is on; the US API does not expose speed or gear.
- Unofficial API: Hyundai can change it without notice. The endpoints mirror the actively maintained [hyundai_kia_connect_api](https://github.com/Hyundai-Kia-Connect/hyundai_kia_connect_api) project, which is the first place to look when something breaks.

## License

MIT.
