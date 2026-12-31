import ExporterKit
import SwiftUI

/// Sets up and runs a combine: folders and options on the left, what will be written on the right.
struct CombineView: View {
    @Bindable var model: CombineModel
    /// Called with the combined folder when the user asks to review it.
    let onReview: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Form {
                    FoldersSection(model: model)
                    OptionsSection(model: model)
                    DestinationSection(model: model)
                }
                .formStyle(.grouped)
                .frame(minWidth: 380, idealWidth: 440, maxWidth: 480)
                .disabled(model.isRunning)
                Divider()
                PlanList(model: model)
            }
            Divider()
            CombineBar(model: model, onReview: onReview)
        }
        .navigationTitle("Combine Exports")
        .navigationSubtitle("")
        .dropDestination(for: URL.self) { urls, _ in
            Task { await model.add(urls) }
            return true
        }
        .alert("Some folders were not added", isPresented: .init(
            get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

// MARK: - Settings

private struct FoldersSection: View {
    let model: CombineModel

    var body: some View {
        Section {
            ForEach(model.plan.sources) { source in
                HStack(spacing: 10) {
                    Image(systemName: source.isCombined ? "square.stack.3d.up.fill" : "folder.fill")
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.name).lineLimit(1).truncationMode(.middle)
                        Text(detail(source)).font(.caption).foregroundStyle(.secondary)
                    }
                    .help(source.url.path)
                    Spacer(minLength: 0)
                    Button("Remove \(source.name)", systemImage: "minus.circle") { model.remove(source) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                }
            }
            Button("Add Folders…", systemImage: "plus", action: model.chooseFolders)
        } header: {
            Text("Export folders")
        } footer: {
            Text(model.sources.isEmpty
                ? "Add each export folder, or drop them here. Choosing a folder that holds several exports adds them all."
                : "Listed oldest first, by each folder’s latest message. These folders are only read, never changed.")
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
        }
    }

    private func detail(_ source: CombineSource) -> String {
        var parts = ["\(source.files.count.formatted()) \(source.files.count == 1 ? "conversation" : "conversations")"]
        let latest = DisplayDate.day(source.newest)
        if !latest.isEmpty { parts.append("up to \(latest)") }
        if source.isCombined { parts.append("combined earlier") }
        if !source.hasAttachments { parts.append("no attachments folder") }
        return parts.joined(separator: " · ")
    }
}

private struct OptionsSection: View {
    @Bindable var model: CombineModel

    var body: some View {
        Section("Options") {
            Toggle(isOn: $model.options.useContactNames) {
                Text("Name files after contacts")
                Text("“+15558675309” becomes “Jane Doe (+15558675309)”. Anyone not in Contacts keeps their number.")
                if model.isLookingUpContacts {
                    Text("Looking up names…")
                } else if model.options.useContactNames, let problem = model.contactsProblem {
                    Text(problem).foregroundStyle(.orange)
                }
            }
            Toggle(isOn: $model.options.joinSamePerson) {
                Text("One file per person")
                Text("Puts a contact’s phone number and email conversations together.")
            }
            .disabled(!model.options.useContactNames)
            Toggle(isOn: $model.options.joinRenumberedGroups) {
                Text("Join group chats whose number changed")
                Text("“Trip - 4” in one export and “Trip - 9” in another are treated as one chat.")
            }
            Toggle(isOn: $model.options.copyAttachments) {
                Text("Copy attachments")
                Text(model.options.copyAttachments
                    ? "Photos and files that the exports saved are copied, so the combined folder works on its own."
                    : "Links keep pointing at the original folders, which must stay where they are.")
            }
        }
    }
}

private struct DestinationSection: View {
    let model: CombineModel

    var body: some View {
        Section("Save to") {
            LabeledContent("New folder") {
                HStack {
                    Text(model.destination.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "Not chosen")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(model.destination?.path ?? "")
                    Button("Choose…", action: model.chooseDestination)
                        .accessibilityLabel("Choose new folder")
                }
            }
        }
    }
}

// MARK: - Plan

private struct PlanList: View {
    let model: CombineModel

    enum Filter: String, CaseIterable {
        case all = "All", renamed = "Renamed", joined = "Joined"
    }

    @State private var filter = Filter.all
    @State private var search = ""

    private var items: [CombinePlan.Item] {
        model.plan.items.filter { item in
            switch filter {
            case .all: true
            case .renamed: item.renamed
            case .joined: item.joined
            }
        }
        .filter { item in
            search.isEmpty || item.name.localizedCaseInsensitiveContains(search)
                || item.parts.contains { $0.file.localizedCaseInsensitiveContains(search) }
        }
    }

    var body: some View {
        if model.plan.items.isEmpty {
            ContentUnavailableView {
                Label("Nothing to Combine Yet", systemImage: "arrow.triangle.merge")
            } description: {
                Text("Add your export folders. Each conversation becomes one file with every message once, even where the exports overlap. One folder is enough if you only want contact names.")
            } actions: {
                Button("Add Folders…", action: model.chooseFolders).buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                HStack {
                    Text(summary).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Picker("Show", selection: $filter) {
                        ForEach(Filter.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                Divider()
                List(items) { item in
                    PlanRow(item: item, sources: model.plan.sources)
                }
                .listStyle(.inset)
                .searchable(text: $search, prompt: "Filter conversations")
                .overlay {
                    if items.isEmpty {
                        ContentUnavailableView("No Matching Conversations", systemImage: "line.3.horizontal.decrease.circle")
                    }
                }
            }
        }
    }

    private var summary: String {
        let all = model.plan.items
        var parts = ["\(all.count.formatted()) conversations from \(model.fileCount.formatted()) files"]
        let renamed = all.count(where: \.renamed)
        let joined = all.count(where: \.joined)
        if renamed > 0 { parts.append("\(renamed.formatted()) renamed") }
        if joined > 0 { parts.append("\(joined.formatted()) joined") }
        return parts.joined(separator: " · ")
    }
}

private struct PlanRow: View {
    let item: CombinePlan.Item
    let sources: [CombineSource]

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            if item.joined { Badge(text: "Joined", color: .purple) }
            if item.renamed { Badge(text: "Renamed", color: .blue) }
        }
        .padding(.vertical, 2)
        .help(item.parts.map { "\(sources[$0.source].name)/\($0.file).html" }.joined(separator: "\n"))
    }

    private var detail: String {
        let folders = Set(item.parts.map(\.source)).count
        let from = "In \(folders) of \(sources.count) \(sources.count == 1 ? "folder" : "folders")"
        var originals: [String] = []
        for part in item.parts where part.file != item.name && !originals.contains(part.file) {
            originals.append(part.file)
        }
        return originals.isEmpty ? from : "\(from) · was \(originals.joined(separator: " and "))"
    }
}

private struct Badge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: .capsule)
            .foregroundStyle(color)
    }
}

// MARK: - Bottom bar

private struct CombineBar: View {
    let model: CombineModel
    let onReview: (String) -> Void

    var body: some View {
        HStack(spacing: 12) {
            status
            Spacer(minLength: 0)
            if case .finished(let result) = model.state {
                Button("Show in Finder") { NSWorkspace.shared.open(result.destination) }
                Button("Review in Library") { onReview(result.destination.path) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Combine", action: model.combine)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.problem != nil || model.isRunning)
            }
        }
        .padding()
    }

    @ViewBuilder private var status: some View {
        switch model.state {
        case .idle:
            Text(model.problem ?? "Ready. Nothing in the original folders will change.")
                .foregroundStyle(.secondary)
        case .running(let done, let total):
            ProgressView(value: Double(done), total: Double(max(total, 1))) {
                Text("Combining \(done.formatted()) of \(total.formatted()) conversations")
            }
            .frame(maxWidth: 420)
        case .finished(let result):
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Combined \(result.messages.formatted()) messages in \(result.conversations.formatted()) conversations")
                    Text(detail(result)).font(.caption).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }

    private func detail(_ result: CombineResult) -> String {
        var parts = ["\(result.duplicatesRemoved.formatted()) repeated messages left out"]
        if result.attachmentsCopied > 0 { parts.append("\(result.attachmentsCopied.formatted()) attachments copied") }
        if result.attachmentsMissing > 0 {
            parts.append("\(result.attachmentsMissing.formatted()) attachments were not in the export folders")
        }
        return parts.joined(separator: " · ")
    }
}
