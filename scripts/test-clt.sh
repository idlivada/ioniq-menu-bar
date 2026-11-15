#!/usr/bin/env bash
# Runs Tests/IoniqCoreTests on a machine with only the Command Line Tools,
# where `swift test` fails with "no such module 'XCTest'".
#
# It generates a throwaway executable package under .build/clt-tests that
# compiles the test sources against a tiny XCTest shim and calls every
# `func test…()` explicitly. With Xcode installed just use `swift test`.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
OUT="$ROOT/.build/clt-tests"
TESTS="$ROOT/Tests/IoniqCoreTests"

rm -rf "$OUT"
mkdir -p "$OUT/Sources/XCTest" "$OUT/Sources/Runner"
cp scripts/clt-test-shim/XCTest.swift "$OUT/Sources/XCTest/"
cp "$TESTS"/*.swift "$OUT/Sources/Runner/"
cp -R "$TESTS/Fixtures" "$OUT/Sources/Runner/Fixtures"

cat > "$OUT/Package.swift" <<PKG
// swift-tools-version: 5.10
import PackageDescription
let package = Package(
    name: "clt-tests",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "ioniq-menu-bar", path: "$ROOT")],
    targets: [
        .target(name: "XCTest"),
        .executableTarget(
            name: "Runner",
            dependencies: ["XCTest", .product(name: "IoniqCore", package: "ioniq-menu-bar")],
            resources: [.copy("Fixtures")]
        ),
    ]
)
PKG

# Generate main.swift: one call per test method, grouped by XCTestCase subclass.
{
  echo 'import Foundation'
  echo 'import XCTest'
  echo
  echo '@main enum Main {'
  echo '    static func run(_ name: String, _ body: () async throws -> Void) async {'
  echo '        TestReport.current = name'
  echo '        let before = TestReport.failures.count'
  echo '        do { try await body() } catch { TestReport.failures.append("\(name): threw \(error)"); print("    ✗ threw \(error)") }'
  echo '        print((TestReport.failures.count == before ? "  ✓ " : "  ✗ ") + name)'
  echo '    }'
  echo '    static func main() async {'
  for file in "$TESTS"/*.swift; do
    cls=""
    while IFS= read -r line; do
      if [[ $line =~ class[[:space:]]+([A-Za-z0-9_]+)[[:space:]]*:[[:space:]]*XCTestCase ]]; then
        cls="${BASH_REMATCH[1]}"
        echo "        print(\"$cls\")"
      elif [[ -n $cls && $line =~ func[[:space:]]+(test[A-Za-z0-9_]+)\(\) ]]; then
        m="${BASH_REMATCH[1]}"
        echo "        await run(\"$cls.$m\") { let t = $cls(); t.setUp(); defer { t.tearDown() }; try await t.$m() }"
      fi
    done < "$file"
  done
  echo '        print("")'
  echo '        if TestReport.failures.isEmpty { print("All tests passed.") } else {'
  echo '            print("\(TestReport.failures.count) failure(s):"); TestReport.failures.forEach { print("  - \($0)") }; exit(1) }'
  echo '    }'
  echo '}'
} > "$OUT/Sources/Runner/Runner.swift"

cd "$OUT"
swift build 2>&1 | grep -E "error|warning: unre|Build complete" || true
exec swift run --skip-build Runner
