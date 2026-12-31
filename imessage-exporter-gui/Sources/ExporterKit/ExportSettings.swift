import Foundation

/// Every choice the window offers, and its translation to `imessage-exporter` arguments.
///
/// The backup password is deliberately absent: these settings are saved to disk and shown as a
/// command, and the password must reach neither.
public struct ExportSettings: Codable, Equatable, Sendable {
    public enum Task: String, Codable, CaseIterable, Sendable {
        case export, diagnostics
    }

    public enum Source: String, Codable, CaseIterable, Sendable {
        case thisMac, iPhoneBackup, databaseFile
    }

    public enum Format: String, Codable, CaseIterable, Sendable {
        case html, txt
    }

    public enum Attachments: String, Codable, CaseIterable, Sendable {
        case disabled, clone, basic, full
    }

    public enum OwnerName: String, Codable, CaseIterable, Sendable {
        case me, custom, callerID
    }

    public var task = Task.export
    public var source = Source.thisMac
    public var backupPath = ""
    public var databasePath = ""
    public var attachmentRoot = ""
    public var contactsPath = ""

    public var format = Format.html
    public var outputPath = ExportSettings.defaultOutputPath
    public var attachments = Attachments.disabled
    public var contactFilenames = true

    public var people = ""
    public var startDate: Date?
    public var endDate: Date?

    public var ownerName = OwnerName.me
    public var customName = ""
    public var readReceipts = true
    public var useMessageTimes = false
    public var lazyLoading = true
    public var ignoreDiskSpace = false

    public init() {}

    public static var defaultOutputPath: String {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "imessage_export").path
    }

    /// The people filter with stray spaces and empty entries removed.
    ///
    /// The exporter matches each entry literally, so in `Jane, Sam` it would look for " Sam", and
    /// an empty entry would match everyone.
    public var normalizedPeople: String {
        people.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ",")
    }

    // MARK: Arguments

    /// Arguments for the exporter. Values use `--option=value` so that one starting with `-` is
    /// never read as another option.
    public var arguments: [String] {
        var args: [String] = []
        func add(_ option: String, _ value: String) {
            if !value.isEmpty { args.append("--\(option)=\(value)") }
        }

        if task == .diagnostics {
            args.append("--diagnostics")
        } else {
            add("format", format.rawValue)
        }

        switch source {
        case .thisMac:
            break
        case .iPhoneBackup:
            add("db-path", backupPath)
            add("platform", "iOS")
        case .databaseFile:
            add("db-path", databasePath)
            add("platform", "macOS")
        }
        // The attachment root has no effect on iPhone backups
        if source != .iPhoneBackup { add("attachment-root", attachmentRoot) }
        add("contacts-path", contactsPath)

        // The exporter rejects everything below in diagnostics mode
        guard task == .export else { return args }

        add("export-path", outputPath)
        add("copy-method", attachments.rawValue)
        if contactFilenames { args.append("--contact-filenames") }
        add("conversation-filter", normalizedPeople)
        if let startDate { add("start-date", Self.day(startDate)) }
        if let endDate { add("end-date", Self.day(endDate)) }
        switch ownerName {
        case .me: break
        case .custom: add("custom-name", customName.trimmingCharacters(in: .whitespaces))
        case .callerID: args.append("--use-caller-id")
        }
        if !readReceipts { args.append("--no-read-receipts") }
        if useMessageTimes { args.append("--use-message-times") }
        if format == .html && !lazyLoading { args.append("--no-lazy") }
        if ignoreDiskSpace { args.append("--ignore-disk-warning") }
        return args
    }

    /// The equivalent Terminal command.
    public var command: String {
        (["imessage-exporter"] + arguments.map(Self.shellQuoted)).joined(separator: " ")
    }

    static func shellQuoted(_ argument: String) -> String {
        let safe = CharacterSet(
            charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_=/.,:@+%")
        if !argument.isEmpty && argument.unicodeScalars.allSatisfy(safe.contains) { return argument }
        return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The exporter expects Gregorian dates, whatever calendar the Mac displays.
    static func day(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    // MARK: Checks

    /// A reason the exporter would refuse these settings, or `nil` when they are ready to run.
    public var problem: String? {
        switch source {
        case .thisMac: break
        case .iPhoneBackup where backupPath.isEmpty: return "Choose an iPhone backup folder."
        case .databaseFile where databasePath.isEmpty: return "Choose a Messages database file."
        default: break
        }
        guard task == .export else { return nil }
        if outputPath.isEmpty { return "Choose a folder to save to." }
        if ownerName == .custom && customName.trimmingCharacters(in: .whitespaces).isEmpty {
            return "Enter the name to show for you."
        }
        if let startDate, let endDate, Self.day(startDate) >= Self.day(endDate) {
            return "The start date must be earlier than the end date."
        }
        if outputHasTranscripts {
            return "This folder already contains an export. Choose another folder."
        }
        return nil
    }

    /// Whether the output folder holds files of the chosen format, which the exporter won't add to.
    public var outputHasTranscripts: Bool {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: outputPath)) ?? []
        return files.contains { ($0 as NSString).pathExtension == format.rawValue }
    }

    /// A sibling of the output folder that does not exist yet, named for the current time.
    public func freshOutputPath(now: Date = .now) -> String {
        let base = URL(filePath: outputPath)
        let time = Calendar.current.dateComponents([.hour, .minute, .second], from: now)
        let stamp = String(format: "%02d%02d%02d", time.hour!, time.minute!, time.second!)
        // Replace an earlier stamp instead of adding a second one
        let name = base.lastPathComponent.replacing(#/ \d{4}-\d{2}-\d{2} \d{6}$/#, with: "")
        return base.deletingLastPathComponent()
            .appending(path: "\(name) \(Self.day(now)) \(stamp)").path
    }

    // MARK: Saving

    /// These settings without the filters, which describe one export and would silently
    /// leave messages out of the next.
    public var withoutFilters: ExportSettings {
        var copy = self
        copy.people = ""
        copy.startDate = nil
        copy.endDate = nil
        return copy
    }
}
