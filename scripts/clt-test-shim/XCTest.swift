// Minimal stand-in for XCTest so the unit tests can run on a Mac that has only
// the Command Line Tools (which ship neither XCTest nor Swift Testing).
// Used only by scripts/test-clt.sh; `swift test` with Xcode uses the real thing.
@_exported import Foundation

open class XCTestCase {
    public required init() {}
    open func setUp() {}
    open func tearDown() {}
}

public enum TestReport {
    nonisolated(unsafe) public static var failures: [String] = []
    nonisolated(unsafe) public static var current = ""
}

private func record(_ message: String, file: StaticString, line: UInt) {
    let location = "\(file)".split(separator: "/").last.map(String.init) ?? "\(file)"
    let text = "\(TestReport.current) @ \(location):\(line): \(message)"
    TestReport.failures.append(text)
    print("    ✗ \(text)")
}

private func describe(_ message: () -> String, _ fallback: String) -> String {
    let m = message()
    return m.isEmpty ? fallback : "\(fallback) — \(m)"
}

public func XCTFail(_ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    record(message.isEmpty ? "XCTFail" : message, file: file, line: line)
}

public func XCTAssertTrue(_ expression: @autoclosure () throws -> Bool, _ message: @autoclosure () -> String = "",
                          file: StaticString = #filePath, line: UInt = #line) {
    do { if try !expression() { record(describe(message, "expected true"), file: file, line: line) } }
    catch { record("threw \(error)", file: file, line: line) }
}

public func XCTAssertFalse(_ expression: @autoclosure () throws -> Bool, _ message: @autoclosure () -> String = "",
                           file: StaticString = #filePath, line: UInt = #line) {
    do { if try expression() { record(describe(message, "expected false"), file: file, line: line) } }
    catch { record("threw \(error)", file: file, line: line) }
}

public func XCTAssertEqual<T: Equatable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T,
                                         _ message: @autoclosure () -> String = "",
                                         file: StaticString = #filePath, line: UInt = #line) {
    do {
        let (x, y) = (try a(), try b())
        if x != y { record(describe(message, "\(x) is not equal to \(y)"), file: file, line: line) }
    } catch { record("threw \(error)", file: file, line: line) }
}

public func XCTAssertEqual<T: FloatingPoint>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T,
                                             accuracy: T, _ message: @autoclosure () -> String = "",
                                             file: StaticString = #filePath, line: UInt = #line) {
    do {
        let (x, y) = (try a(), try b())
        if abs(x - y) > accuracy { record(describe(message, "\(x) is not within \(accuracy) of \(y)"), file: file, line: line) }
    } catch { record("threw \(error)", file: file, line: line) }
}

public func XCTAssertNil(_ expression: @autoclosure () throws -> Any?, _ message: @autoclosure () -> String = "",
                         file: StaticString = #filePath, line: UInt = #line) {
    do { if let value = try expression() { record(describe(message, "expected nil, got \(value)"), file: file, line: line) } }
    catch { record("threw \(error)", file: file, line: line) }
}

public func XCTAssertNotNil(_ expression: @autoclosure () throws -> Any?, _ message: @autoclosure () -> String = "",
                            file: StaticString = #filePath, line: UInt = #line) {
    do { if try expression() == nil { record(describe(message, "expected a value, got nil"), file: file, line: line) } }
    catch { record("threw \(error)", file: file, line: line) }
}

public func XCTAssertThrowsError<T>(_ expression: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "",
                                    file: StaticString = #filePath, line: UInt = #line,
                                    _ errorHandler: (Error) -> Void = { _ in }) {
    do {
        _ = try expression()
        record(describe(message, "expected an error to be thrown"), file: file, line: line)
    } catch {
        errorHandler(error)
    }
}

public func XCTAssertNoThrow<T>(_ expression: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "",
                                file: StaticString = #filePath, line: UInt = #line) {
    do {
        _ = try expression()
    } catch {
        record(describe(message, "unexpected error: \(error)"), file: file, line: line)
    }
}

public struct XCTUnwrapError: Error, CustomStringConvertible {
    public let description: String
}

public func XCTUnwrap<T>(_ expression: @autoclosure () throws -> T?, _ message: @autoclosure () -> String = "",
                         file: StaticString = #filePath, line: UInt = #line) throws -> T {
    if let value = try expression() { return value }
    let text = describe(message, "XCTUnwrap found nil")
    record(text, file: file, line: line)
    throw XCTUnwrapError(description: text)
}
