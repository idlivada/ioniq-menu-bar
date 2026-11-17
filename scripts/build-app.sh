#!/usr/bin/env bash
# Builds dist/IoniqBar.app and dist/IoniqBar-<version>.zip.
#
#   scripts/build-app.sh            # version 0.0.0-dev
#   scripts/build-app.sh v0.1.0     # version 0.1.0 (the leading v is dropped)
#
# The app is ad-hoc signed. Without a Developer ID certificate macOS will ask
# the user to right-click → Open the first time; see README.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-${VERSION:-0.0.0-dev}}"
VERSION="${VERSION#v}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date -u +%Y%m%d%H%M)}"
ARCHS=(${ARCHS:-arm64 x86_64})
# "-" is ad-hoc (what releases ship). For local development set SIGN_IDENTITY to
# the name of a self-signed "Code Signing" certificate in your login keychain so
# every rebuild keeps the same identity and Keychain stops re-prompting.
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

# One build per architecture via --triple (works with the Command Line Tools
# alone; `--arch a --arch b` needs Xcode's xcbuild), then lipo them together.
BINARIES=()
for arch in "${ARCHS[@]}"; do
  echo "▸ swift build (release, $arch)"
  swift build -c release --product IoniqBar --triple "$arch-apple-macosx"
  BIN_DIR="$(swift build -c release --product IoniqBar --triple "$arch-apple-macosx" --show-bin-path)"
  BINARIES+=("$BIN_DIR/IoniqBar")
done

APP="dist/IoniqBar.app"
rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

if [ "${#BINARIES[@]}" -gt 1 ]; then
  lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/IoniqBar"
else
  cp "${BINARIES[0]}" "$APP/Contents/MacOS/IoniqBar"
fi
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" Packaging/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

if [ "$SIGN_IDENTITY" = "-" ]; then
  echo "▸ codesign (ad-hoc)"
else
  echo "▸ codesign ($SIGN_IDENTITY)"
fi
codesign --force --deep --sign "$SIGN_IDENTITY" --identifier com.pawandeshpande.ioniqbar "$APP"
codesign --verify --verbose=1 "$APP"

ZIP="dist/IoniqBar-$VERSION.zip"
ditto -c -k --keepParent "$APP" "$ZIP"
echo "▸ built $APP and $ZIP"
lipo -info "$APP/Contents/MacOS/IoniqBar" || true
