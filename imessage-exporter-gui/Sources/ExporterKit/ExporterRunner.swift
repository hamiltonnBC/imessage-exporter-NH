import Foundation
import Observation

/// Runs the bundled `imessage-exporter` binary and publishes its progress.
@MainActor @Observable
public final class ExporterRunner {
    public enum State: Equatable, Sendable {
        case idle
        case running
        case succeeded
        case failed(String)
        case cancelled
    }

    public private(set) var state = State.idle
    public private(set) var progress: ExportProgress?
    public private(set) var log: [String] = []
    /// The settings of the current or latest run, which the window may have changed since.
    public private(set) var settings = ExportSettings()

    /// Oldest lines are dropped beyond this, so a noisy export cannot exhaust memory.
    static let maxLogLines = 5_000

    private let binary: URL
    private var process: Process?
    private var scratch: URL?
    private var cancelRequested = false

    public init(binary: URL) {
        self.binary = binary
    }

    public var isRunning: Bool { state == .running }

    public func start(_ settings: ExportSettings, password: String = "") {
        guard !isRunning else { return }
        self.settings = settings
        log = []
        progress = nil
        cancelRequested = false

        let process = Process()
        process.executableURL = binary
        var arguments = settings.arguments
        if settings.task == .export { arguments.append("--plain-progress") }
        process.arguments = arguments

        let output = Pipe()
        process.standardOutput = output
        process.standardError = output

        do {
            let scratch = try ScratchDirectory.create()
            self.scratch = scratch
            process.environment = Self.environment(scratch: scratch)

            // Send the password over a pipe: arguments are visible to other processes
            if settings.source == .iPhoneBackup && !password.isEmpty {
                let input = Pipe()
                process.standardInput = input
                try process.run()
                let handle = input.fileHandleForWriting
                // If the exporter exits before reading, fail the write instead of killing the app
                _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
                try? handle.write(contentsOf: Data((password + "\n").utf8))
                try? handle.close()
            } else {
                process.standardInput = FileHandle.nullDevice
                try process.run()
            }
        } catch {
            removeScratch()
            state = .failed("Could not start the exporter: \(error.localizedDescription)")
            return
        }

        self.process = process
        state = .running

        let reader = output.fileHandleForReading
        Thread.detachNewThread { [weak self] in
            var splitter = LineSplitter()
            while case let data = reader.availableData, !data.isEmpty {
                let lines = splitter.add(data).map(OutputLine.init)
                DispatchQueue.main.async { self?.receive(lines) }
            }
            let rest = splitter.finish().map { [OutputLine($0)] } ?? []
            process.waitUntilExit()
            let status = process.terminationStatus
            DispatchQueue.main.async {
                self?.receive(rest)
                self?.finish(status: status)
            }
        }
    }

    public func cancel() {
        guard isRunning else { return }
        cancelRequested = true
        process?.terminate()
    }

    /// Stop the exporter and clean up before the app quits.
    public func shutDown() {
        guard isRunning, let process else { return }
        cancel()
        process.waitUntilExit()
        removeScratch()
    }

    private func receive(_ lines: [OutputLine]) {
        for line in lines {
            switch line {
            case .progress(let progress): self.progress = progress
            case .log(let text): log.append(text)
            }
        }
        if log.count > Self.maxLogLines { log.removeFirst(log.count - Self.maxLogLines) }
    }

    private func finish(status: Int32) {
        process = nil
        removeScratch()
        if cancelRequested {
            state = .cancelled
        } else if status == 0 {
            state = .succeeded
        } else {
            state = .failed(Self.failureMessage(in: log))
        }
    }

    private func removeScratch() {
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
        scratch = nil
    }

    /// The exporter's own explanation, which starts with one of the prefixes in its `main.rs`
    /// and can continue over the following lines.
    static func failureMessage(in log: [String]) -> String {
        let prefixes = [
            "Unable to export: ", "Invalid configuration: ", "Invalid command line options: ",
        ]
        for (index, line) in log.enumerated().reversed() {
            if let prefix = prefixes.first(where: line.hasPrefix) {
                return ([String(line.dropFirst(prefix.count))] + log[(index + 1)...])
                    .joined(separator: "\n")
            }
        }
        return log.last ?? "The exporter stopped unexpectedly."
    }

    /// Apps opened from Finder don't get the shell's `PATH`, so add the folders where Homebrew
    /// and MacPorts put `ffmpeg`.
    static func environment(scratch: URL) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let path = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["PATH"] = path + ":/opt/homebrew/bin:/usr/local/bin:/opt/local/bin"
        environment["TMPDIR"] = scratch.path + "/"
        return environment
    }
}

/// A private temporary folder for each run.
///
/// For an encrypted iPhone backup, the exporter writes a decrypted copy of the messages database
/// to its temporary folder and removes it when it exits normally. Cancelling skips that removal,
/// so the app gives it a folder of its own and always deletes it.
enum ScratchDirectory {
    static let prefix = "imessage-exporter-gui-"

    static func create() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "\(prefix)\(getpid())-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return url
    }

    /// Delete folders left by copies of the app that are no longer running, such as after a crash.
    static func removeAbandoned(in root: URL = FileManager.default.temporaryDirectory) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        for name in names where name.hasPrefix(prefix) {
            guard let pid = pid_t(name.dropFirst(prefix.count).prefix { $0 != "-" }),
                kill(pid, 0) == -1, errno == ESRCH
            else { continue }
            try? FileManager.default.removeItem(at: root.appending(path: name))
        }
    }
}

extension ExporterRunner {
    public static func removeAbandonedFiles() {
        ScratchDirectory.removeAbandoned()
    }
}
