import Foundation

/// Appends redacted API traffic to ~/Library/Logs/IoniqBar/bluelink.log when enabled.
final class DebugLog: @unchecked Sendable {
    static let url: URL = {
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/IoniqBar", isDirectory: true)
        return logs.appendingPathComponent("bluelink.log")
    }()

    private let lock = NSLock()
    private var enabled = false

    var isEnabled: Bool {
        get { lock.withLock { enabled } }
        set { lock.withLock { enabled = newValue } }
    }

    func write(_ line: String) {
        guard isEnabled else { return }
        let stamp = Date().formatted(.iso8601)
        let data = Data("\(stamp) \(line)\n".utf8)
        lock.withLock {
            let directory = Self.url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if let handle = try? FileHandle(forWritingTo: Self.url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: Self.url)
            }
        }
    }
}
