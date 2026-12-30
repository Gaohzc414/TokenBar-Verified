import Foundation
import Darwin

/// The local scan interval is independent of network queries.
public struct QuotaQueryGate: Sendable {
    public enum Trigger: Sendable { case periodic, panel, manual }
    private var lastStart: Date?
    public private(set) var running = false
    public init() {}

    public mutating func begin(_ trigger: Trigger, now: Date, enabled: Bool) -> Bool {
        guard enabled, !running else { return false }
        if trigger != .manual, let lastStart, (0..<60).contains(now.timeIntervalSince(lastStart)) {
            return false
        }
        running = true
        lastStart = now
        return true
    }

    public mutating func finish() { running = false }
}

public enum AntigravityUsage {
    public enum Failure: Error { case missing, failed, timeout, invalid }

    public static func executable() -> URL? {
        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser
        return [home.appendingPathComponent(".local/bin/agy"),
                URL(fileURLWithPath: "/opt/homebrew/bin/agy"),
                URL(fileURLWithPath: "/usr/local/bin/agy")]
            .first { manager.isExecutableFile(atPath: $0.path) }
    }

    /// Run only on a worker thread. Never pass a prompt, a project path or a shell command.
    public static func query(executable: URL, timeout: TimeInterval = 25) throws -> QuotaReport {
        let process = Process()
        process.executableURL = executable
        process.arguments = ["usage", "--json"]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        let handle = pipe.fileHandleForReading
        let fd = handle.fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else { throw Failure.failed }
        try process.run()
        defer {
            if process.isRunning { process.terminate() }
            try? handle.close()
        }
        // Bound both output and runtime, even if another process inherits the pipe.
        let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
        var bytes = Data()
        var buffer = [UInt8](repeating: 0, count: 16384)
        while true {
            guard ContinuousClock.now < deadline else { throw Failure.timeout }
            let count = read(fd, &buffer, buffer.count)
            if count > 0 {
                guard bytes.count + count <= 1024 * 1024 else { throw Failure.invalid }
                bytes.append(contentsOf: buffer.prefix(count))
            } else if count == 0 {
                if !process.isRunning { break }
                Thread.sleep(forTimeInterval: 0.025)
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
                var event = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                _ = poll(&event, 1, 100)
            } else if errno != EINTR {
                throw Failure.failed
            }
        }
        guard process.terminationStatus == 0 else { throw Failure.failed }
        guard let report = QuotaFeed.decodeUsage(bytes, at: Date()) else { throw Failure.invalid }
        return report
    }
}
