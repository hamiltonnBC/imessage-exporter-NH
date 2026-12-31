import ExporterKit
import SwiftUI

/// The form that sets up and runs an export.
struct ExportView: View {
    let runner: ExporterRunner
    /// Called with the export folder when the user asks to review a finished export.
    let onReview: (String) -> Void

    @AppStorage("settings") private var savedSettings = Data()
    @State private var settings = ExportSettings()
    @State private var password = ""
    @State private var hasMessagesAccess = true
    @State private var showsAdvanced = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if settings.source != .databaseFile && !hasMessagesAccess {
                    FullDiskAccessNotice()
                }
                Section {
                    Picker("Task", selection: $settings.task) {
                        Text("Export messages").tag(ExportSettings.Task.export)
                        Text("Check for problems").tag(ExportSettings.Task.diagnostics)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                SourceSection(settings: $settings, password: $password)
                if settings.task == .export {
                    OutputSection(settings: $settings, runState: runner.state)
                    FilterSection(settings: $settings)
                    AppearanceSection(settings: $settings)
                }
                AdvancedSection(settings: $settings, isExpanded: $showsAdvanced)
            }
            .formStyle(.grouped)
            .disabled(runner.isRunning)

            Divider()
            RunPanel(runner: runner, settings: settings, password: password, onReview: onReview)
        }
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .navigationTitle("New Export")
        .navigationSubtitle("")
        .onAppear {
            if let saved = try? JSONDecoder().decode(ExportSettings.self, from: savedSettings) {
                settings = saved
            }
            hasMessagesAccess = FullDiskAccess.isGranted
        }
        .onChange(of: settings) {
            savedSettings = (try? JSONEncoder().encode(settings.withoutFilters)) ?? Data()
        }
        .onChange(of: scenePhase) { hasMessagesAccess = FullDiskAccess.isGranted }
    }
}

// MARK: - Full Disk Access

enum FullDiskAccess {
    /// macOS has no API for this, so try to open the Messages database. A Mac without one
    /// is not missing any permission.
    static var isGranted: Bool {
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Messages/chat.db").path
        let descriptor = open(path, O_RDONLY)
        if descriptor >= 0 {
            close(descriptor)
            return true
        }
        return errno != EPERM && errno != EACCES
    }
}

private struct FullDiskAccessNotice: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            LabeledContent {
                Button("Open Settings") {
                    openURL(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                }
            } label: {
                Label {
                    Text("Full Disk Access is off")
                    Text("macOS blocks access to your messages until you turn it on for iMessage Exporter. Then reopen the app.")
                } icon: {
                    Image(systemName: "lock.fill").foregroundStyle(.orange)
                }
            }
        }
    }
}

// MARK: - Sections

private struct SourceSection: View {
    @Binding var settings: ExportSettings
    @Binding var password: String

    var body: some View {
        Section("Messages from") {
            Picker("Source", selection: $settings.source) {
                Text("This Mac").tag(ExportSettings.Source.thisMac)
                Text("iPhone backup").tag(ExportSettings.Source.iPhoneBackup)
                Text("Database file").tag(ExportSettings.Source.databaseFile)
            }
            switch settings.source {
            case .thisMac:
                EmptyView()
            case .iPhoneBackup:
                PathRow("Backup folder", path: $settings.backupPath, kind: .folder,
                    startIn: "Library/Application Support/MobileSync/Backup")
                SecureField(text: $password, prompt: Text("Only if encrypted")) {
                    Text("Backup password")
                    Text("Never saved.")
                }
            case .databaseFile:
                PathRow("Database", path: $settings.databasePath, kind: .file,
                    help: "A copy of chat.db, or sms.db from an iPhone.")
            }
        }
    }
}

private struct OutputSection: View {
    @Binding var settings: ExportSettings
    /// Unused in `body`, but a finished run adds files to the folder, so the view must check it again.
    let runState: ExporterRunner.State

    var body: some View {
        Section("Save as") {
            Picker("Format", selection: $settings.format) {
                Text("Web pages (HTML)").tag(ExportSettings.Format.html)
                Text("Plain text").tag(ExportSettings.Format.txt)
            }
            PathRow("Folder", path: $settings.outputPath, kind: .folder)
            if settings.outputHasTranscripts {
                LabeledContent {
                    Button("Use a New Folder") { settings.outputPath = settings.freshOutputPath() }
                } label: {
                    Label("This folder already contains an export", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            Picker(selection: $settings.attachments) {
                Text("Don’t copy").tag(ExportSettings.Attachments.disabled)
                Text("Copy originals").tag(ExportSettings.Attachments.clone)
                Text("Copy, convert images").tag(ExportSettings.Attachments.basic)
                Text("Copy, convert everything").tag(ExportSettings.Attachments.full)
            } label: {
                Text("Attachments")
                Text(attachmentsHelp)
            }
            Toggle(isOn: $settings.contactFilenames) {
                Text("Name files after contacts")
                Text(settings.contactFilenames
                    ? "Jane Doe (+15558675309).\(settings.format.rawValue)"
                    : "+15558675309.\(settings.format.rawValue)")
            }
        }
    }

    private var attachmentsHelp: String {
        switch settings.attachments {
        case .disabled: "Transcripts link to the files where they are now."
        case .clone: "Keeps every file as it is. Some browsers can’t show HEIC images."
        case .basic: "Converts HEIC images to JPEG."
        case .full: "Converts HEIC to JPEG, and CAF and MOV to MP4. Video needs ffmpeg."
        }
    }
}

private struct FilterSection: View {
    @Binding var settings: ExportSettings

    var body: some View {
        Section("Include") {
            TextField(text: $settings.people, prompt: Text("Everyone")) {
                Text("People")
                Text("Names, numbers, or emails, separated by commas. Capital letters matter. Includes their group chats.")
            }
            DateRow("Sent on or after", date: $settings.startDate)
            DateRow("Sent before", date: $settings.endDate)
        }
    }
}

private struct AppearanceSection: View {
    @Binding var settings: ExportSettings

    var body: some View {
        Section("In the transcripts") {
            Picker("Show you as", selection: $settings.ownerName) {
                Text("Me").tag(ExportSettings.OwnerName.me)
                Text("A custom name").tag(ExportSettings.OwnerName.custom)
                Text("Your number or email").tag(ExportSettings.OwnerName.callerID)
            }
            if settings.ownerName == .custom {
                TextField("Your name", text: $settings.customName)
            }
            Toggle("Show read receipts", isOn: $settings.readReceipts)
        }
    }
}

private struct AdvancedSection: View {
    @Binding var settings: ExportSettings
    @Binding var isExpanded: Bool

    var body: some View {
        Section("Advanced", isExpanded: $isExpanded) {
            if settings.task == .export {
                Toggle(isOn: $settings.useMessageTimes) {
                    Text("Date files by their messages")
                    Text("Sets file dates to when messages were sent, not when you exported.")
                }
                if settings.format == .html {
                    Toggle(isOn: $settings.lazyLoading) {
                        Text("Load images as you scroll")
                        Text("Turn off before printing or saving pages as PDF.")
                    }
                }
                Toggle("Skip the free space check", isOn: $settings.ignoreDiskSpace)
            }
            PathRow("Contacts database", path: $settings.contactsPath, kind: .file,
                prompt: "Automatic", help: "AddressBook-v22.abcddb or AddressBook.sqlitedb.")
            if settings.source != .iPhoneBackup {
                PathRow("Attachments location", path: $settings.attachmentRoot, kind: .folder,
                    prompt: "Automatic", help: "The folder that contains Attachments and StickerCache.")
            }
        }
    }
}

// MARK: - Rows

private struct PathRow: View {
    enum Kind { case file, folder }

    let title: String
    @Binding var path: String
    let kind: Kind
    let prompt: String
    let help: String?
    let startIn: String?

    init(
        _ title: String, path: Binding<String>, kind: Kind, prompt: String = "Not chosen",
        help: String? = nil, startIn: String? = nil
    ) {
        self.title = title
        self._path = path
        self.kind = kind
        self.prompt = prompt
        self.help = help
        self.startIn = startIn
    }

    var body: some View {
        LabeledContent {
            HStack {
                Text(path.isEmpty ? prompt : (path as NSString).abbreviatingWithTildeInPath)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(path)
                if !path.isEmpty && prompt == "Automatic" {
                    Button("Clear \(title)", systemImage: "xmark.circle.fill") { path = "" }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                }
                Button("Choose…", action: choose)
                    .accessibilityLabel("Choose \(title)")
            }
        } label: {
            Text(title)
            if let help { Text(help) }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = kind == .file
        panel.canChooseDirectories = kind == .folder
        panel.canCreateDirectories = kind == .folder
        panel.message = "Choose: \(title)"
        if !path.isEmpty {
            panel.directoryURL = URL(filePath: path)
        } else if let startIn {
            panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appending(path: startIn)
        }
        if panel.runModal() == .OK, let url = panel.url { path = url.path }
    }
}

private struct DateRow: View {
    let title: String
    @Binding var date: Date?

    init(_ title: String, date: Binding<Date?>) {
        self.title = title
        self._date = date
    }

    var body: some View {
        LabeledContent(title) {
            HStack {
                if let value = date {
                    DatePicker(title, selection: Binding { value } set: { date = $0 },
                        displayedComponents: .date)
                        .labelsHidden()
                } else {
                    Text("Any date")
                }
                Toggle(title, isOn: Binding { date != nil } set: { date = $0 ? .now : nil })
                    .labelsHidden()
            }
        }
    }
}
