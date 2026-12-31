import Foundation

/// The contact that owns a phone number or email address.
public struct ContactMatch: Equatable, Sendable {
    public var name: String
    /// The same for every address of one contact; `nil` when several contacts claim the address.
    public var record: String?

    public init(name: String, record: String? = nil) {
        self.name = name
        self.record = record
    }
}

/// Asks the exporter for contact names, so files are named exactly as an export would name them.
public enum ContactLookup {
    public struct Failure: LocalizedError {
        public var errorDescription: String?
    }

    /// Look up `addresses` in the contacts on this Mac, or in the database at `contactsPath`.
    public static func matches(
        for addresses: [String], binary: URL, contactsPath: String? = nil
    ) throws -> [String: ContactMatch] {
        guard !addresses.isEmpty else { return [:] }
        let process = Process()
        process.executableURL = binary
        process.arguments = ["--lookup-contacts"] + (contactsPath.map { ["--contacts-path=\($0)"] } ?? [])
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try process.run()

        // Write on another thread: the exporter answers while it reads, and a full pipe would
        // otherwise block both sides
        let lines = Data((addresses.joined(separator: "\n") + "\n").utf8)
        DispatchQueue.global().async {
            try? input.fileHandleForWriting.write(contentsOf: lines)
            try? input.fileHandleForWriting.close()
        }
        let found = output.fileHandleForReading.readDataToEndOfFile()
        let complaint = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let text = String(decoding: complaint, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw Failure(errorDescription: text.isEmpty ? "The contact lookup failed." : text)
        }
        return parse(String(decoding: found, as: UTF8.self))
    }

    /// Read `<address>\t<record>\t<name>` lines.
    static func parse(_ output: String) -> [String: ContactMatch] {
        var matches: [String: ContactMatch] = [:]
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3, !fields[2].isEmpty else { continue }
            matches[String(fields[0])] = ContactMatch(
                name: String(fields[2]), record: fields[1].isEmpty ? nil : String(fields[1]))
        }
        return matches
    }
}
