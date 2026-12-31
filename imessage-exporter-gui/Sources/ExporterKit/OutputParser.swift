import Foundation

public struct ExportProgress: Equatable, Sendable {
    public var done: Int
    public var total: Int
    /// What the exporter is busy with, such as converting a video.
    public var activity: String?

    public var fraction: Double {
        total > 0 ? min(1, Double(done) / Double(total)) : 0
    }
}

public enum OutputLine: Equatable, Sendable {
    case progress(ExportProgress)
    case log(String)

    /// Read one line of exporter output; see `--plain-progress`.
    public init(_ line: String) {
        if let match = line.wholeMatch(of: /progress: (\d+)\/(\d+)(?: (.+))?/),
            let done = Int(match.1), let total = Int(match.2)
        {
            self = .progress(
                ExportProgress(done: done, total: total, activity: match.3.map(String.init)))
        } else {
            self = .log(line)
        }
    }
}

/// Splits a byte stream into lines. Works on bytes because a read can end inside a character.
struct LineSplitter {
    private var pending = Data()

    mutating func add(_ data: Data) -> [String] {
        pending.append(data)
        var lines: [String] = []
        while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
            lines.append(String(decoding: pending[..<newline], as: UTF8.self))
            pending = Data(pending[pending.index(after: newline)...])
        }
        return lines
    }

    mutating func finish() -> String? {
        defer { pending = Data() }
        return pending.isEmpty ? nil : String(decoding: pending, as: UTF8.self)
    }
}
