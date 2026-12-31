import AppKit
import ExporterKit
import Observation

/// State for combining several export folders into one.
@MainActor
@Observable
final class CombineModel {
    enum State: Equatable {
        case idle
        case running(done: Int, total: Int)
        case finished(CombineResult)
        case failed(String)
    }

    private(set) var sources: [CombineSource] = []
    var options = CombineOptions() {
        didSet {
            if !isRunning { state = .idle }
            replan()
        }
    }
    var destination: URL?
    private(set) var plan = CombinePlan()
    private(set) var state = State.idle
    private(set) var isLookingUpContacts = false
    private(set) var contactsProblem: String?
    var errorMessage: String?

    private var contacts: [String: ContactMatch] = [:]
    private var lookedUp = Set<String>()
    private let binary: URL

    init(binary: URL) {
        self.binary = binary
    }

    var isRunning: Bool {
        if case .running = state { true } else { false }
    }

    var fileCount: Int { plan.items.reduce(0) { $0 + $1.parts.count } }

    /// Why the combine cannot start, or `nil` when it can.
    var problem: String? {
        if sources.isEmpty { return "Add the export folders you want to combine." }
        guard let destination else { return "Choose where to save the combined folder." }
        if let files = try? FileManager.default.contentsOfDirectory(atPath: destination.path),
            files.contains(where: { $0 != ".DS_Store" })
        {
            return CombineError.destinationNotEmpty(destination.lastPathComponent).errorDescription
        }
        return nil
    }

    // MARK: Folders

    func chooseFolders() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = "Choose export folders, or one folder that holds them all"
        panel.prompt = "Add"
        if panel.runModal() == .OK {
            let urls = panel.urls
            Task { await add(urls) }
        }
    }

    func add(_ urls: [URL]) async {
        let known = Set(sources.map(\.url.standardizedFileURL))
        let scanned = await Task.detached { urls.map(Self.scan) }.value
        var problems: [String] = []
        for case .failure(let error) in scanned { problems.append(error.localizedDescription) }
        let found = scanned.flatMap { (try? $0.get()) ?? [] }
        sources += found.filter { !known.contains($0.url.standardizedFileURL) }
        if !problems.isEmpty { errorMessage = problems.joined(separator: "\n") }
        if destination == nil, let newest = Combiner.ordered(sources).last {
            destination = Self.freeFolder(named: "Combined Messages", in: newest.url.deletingLastPathComponent())
        }
        state = .idle
        replan()
        await lookUpContacts()
    }

    /// A folder of transcripts, or the export folders directly inside a folder that has none.
    private nonisolated static func scan(_ url: URL) -> Result<[CombineSource], Error> {
        Result {
            do {
                return [try Combiner.scan(url)]
            } catch {
                let inside = (try? FileManager.default.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
                let exports = inside.compactMap { try? Combiner.scan($0) }
                if exports.isEmpty { throw error }
                return exports
            }
        }
    }

    private static func freeFolder(named name: String, in parent: URL) -> URL {
        var candidate = parent.appending(path: name)
        var copy = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = parent.appending(path: "\(name) \(copy)")
            copy += 1
        }
        return candidate
    }

    func remove(_ source: CombineSource) {
        sources.removeAll { $0.id == source.id }
        state = .idle
        replan()
    }

    func chooseDestination() {
        let panel = NSSavePanel()
        panel.message = "Name the new folder for the combined messages"
        panel.prompt = "Choose"
        panel.nameFieldLabel = "Folder name:"
        panel.nameFieldStringValue = destination?.lastPathComponent ?? "Combined Messages"
        panel.directoryURL = destination?.deletingLastPathComponent()
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            destination = url
            state = .idle
        }
    }

    // MARK: Contacts

    private func lookUpContacts() async {
        let addresses = Combiner.addresses(in: sources).filter { !lookedUp.contains($0) }
        guard !addresses.isEmpty else { return }
        isLookingUpContacts = true
        defer { isLookingUpContacts = false }
        let binary = binary
        // For trying the app out with a made-up address book
        let contactsPath = ProcessInfo.processInfo.environment["IMESSAGE_EXPORTER_CONTACTS"]
        let found = await Task.detached {
            Result { try ContactLookup.matches(for: addresses, binary: binary, contactsPath: contactsPath) }
        }.value
        switch found {
        case .success(let matches):
            lookedUp.formUnion(addresses)
            contacts.merge(matches) { _, new in new }
            contactsProblem = contacts.isEmpty
                ? "No contact names were found. Reading Contacts needs Full Disk Access for iMessage Exporter, in System Settings › Privacy & Security."
                : nil
        case .failure(let error):
            contactsProblem = "Contacts could not be read: \(error.localizedDescription)"
        }
        replan()
    }

    private func replan() {
        plan = Combiner.plan(sources: sources, options: options, contacts: contacts)
    }

    // MARK: Run

    func combine() {
        guard let destination, !isRunning else { return }
        let plan = plan, options = options
        state = .running(done: 0, total: plan.items.count)
        Task {
            let outcome = await Task.detached {
                Result {
                    try Combiner.run(plan, into: destination, options: options) { done, total in
                        Task { @MainActor in
                            if self.isRunning { self.state = .running(done: done, total: total) }
                        }
                    }
                }
            }.value
            switch outcome {
            case .success(let result): state = .finished(result)
            case .failure(let error): state = .failed(error.localizedDescription)
            }
        }
    }
}
