import ExporterKit
import SwiftUI

/// The library: a list on the left half, and the selected transcript on the right half.
struct LibraryView: View {
    @Bindable var model: LibraryModel

    var body: some View {
        Group {
            if model.current == nil {
                if model.hasLoaded { EmptyLibrary(model: model) }
            } else {
                HSplitView {
                    Group {
                        if model.section == .insights { InsightsPane(model: model) } else { ListPane(model: model) }
                    }
                        .frame(
                            minWidth: model.section == .insights ? 500 : 320, idealWidth: 480,
                            maxWidth: .infinity, maxHeight: .infinity)
                    ViewerPane(model: model)
                        .frame(minWidth: 400, idealWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .navigationTitle(title)
        .navigationSubtitle(model.current.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "")
        .searchable(text: $model.searchText, placement: .toolbar, prompt: searchPrompt)
        .task(id: model.searchKey) {
            // Wait for a pause in typing
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            await model.runSearch()
        }
        .task(id: model.section) {
            // A search belongs to the list it was typed over
            model.rowSelection = nil
            model.searchText = ""
            try? await model.refreshSaved()
            try? await model.refreshInsights()
        }
    }

    private var title: String {
        switch model.section {
        case .insights: "Insights"
        case .group(let id): model.groups.first { $0.id == id }?.name ?? "Group"
        case .saved: "Tagged & Notes"
        case .tag(let id): model.tags.first { $0.id == id }?.name ?? "Tag"
        default: "Conversations"
        }
    }

    private var searchPrompt: String {
        switch model.section {
        case .conversations: "Search all messages"
        case .group: "Search this group"
        case .insights: "Filter conversations"
        default: "Filter these messages"
        }
    }
}

private struct EmptyLibrary: View {
    let model: LibraryModel

    var body: some View {
        ContentUnavailableView {
            Label("No Export Open", systemImage: "tray")
        } description: {
            Text("Export your messages as web pages, or open a folder you exported earlier. Then you can search, read and tag them here.")
        } actions: {
            Button("New Export") { model.section = .export }
                .buttonStyle(.borderedProminent)
            Button("Open Export Folder…", action: model.chooseFolder)
        }
    }
}

// MARK: - List

private struct ListPane: View {
    @Bindable var model: LibraryModel
    @State private var groupDraft: GroupDraft?

    var body: some View {
        VStack(spacing: 0) {
            if model.isListSection && !model.listedConversations.isEmpty {
                FilterBar(model: model)
                Divider()
            }
            content
            if let indexing = model.indexing {
                Divider()
                ProgressView(value: Double(indexing.done), total: Double(max(indexing.total, 1))) {
                    Text("Reading \(indexing.done) of \(indexing.total) conversations")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
        .onChange(of: model.rowSelection) { _, row in
            if let row { Task { await model.activate(row: row) } }
        }
        .sheet(item: $groupDraft) { draft in
            GroupEditor(draft: draft, conversations: model.conversations, save: model.save)
        }
    }

    @ViewBuilder private var content: some View {
        if model.isListSection {
            if let results = model.results {
                let conversations = matchingConversations
                if results.hits.isEmpty && conversations.isEmpty {
                    if model.isSearching {
                        ContentUnavailableView.search(text: model.searchText)
                    } else {
                        ContentUnavailableView(
                            "No Messages Match", systemImage: "line.3.horizontal.decrease.circle",
                            description: Text("No message fits every filter. Try removing one."))
                    }
                } else {
                    List(selection: $model.rowSelection) {
                        if !conversations.isEmpty {
                            Section("Conversations") {
                                ForEach(conversations) { row($0) }
                            }
                        }
                        if !results.hits.isEmpty {
                            Section(messagesHeader(results)) {
                                ForEach(results.hits) {
                                    MessageRow(hit: $0, tags: model.tags, showsLength: showsLength).tag($0.id)
                                }
                            }
                        }
                    }
                }
            } else if let group = model.currentGroup, model.listedConversations.isEmpty {
                ContentUnavailableView {
                    Label("No Conversations in “\(group.name)”", systemImage: "person.2")
                } description: {
                    Text(group.members.isEmpty
                        ? "Add the people who belong together, then read and search them as one."
                        : "None of this group’s conversations are in the open export.")
                } actions: {
                    Button("Choose Conversations…") { groupDraft = GroupDraft(group) }
                }
            } else if model.conversations.isEmpty {
                if model.indexing == nil {
                    ContentUnavailableView(
                        "No Conversations", systemImage: "bubble.left.and.bubble.right",
                        description: Text("This folder has no HTML transcripts. Plain text exports can’t be reviewed here."))
                } else {
                    Spacer()
                }
            } else {
                List(model.listedConversations, selection: $model.rowSelection) { row($0) }
            }
        } else {
            let messages = filteredSaved
            if messages.isEmpty {
                if model.isSearching {
                    ContentUnavailableView.search(text: model.searchText)
                } else {
                    ContentUnavailableView(
                        "No Messages Yet", systemImage: "tag",
                        description: Text("Open a conversation and click a message to tag it or add a note."))
                }
            } else {
                List(messages, selection: $model.rowSelection) {
                    MessageRow(hit: $0, tags: model.tags).tag($0.id)
                }
            }
        }
    }

    /// A conversation's row, with a menu for putting it in groups.
    private func row(_ conversation: Conversation) -> some View {
        ConversationRow(conversation: conversation, groups: model.groups(for: conversation.title))
            .tag("c\(conversation.id)")
            .contextMenu {
                Menu("Groups") {
                    ForEach(model.groups) { group in
                        let isMember = group.members.contains(conversation.title)
                        Button {
                            Task { await model.setMember(conversation, of: group, on: !isMember) }
                        } label: {
                            Text(group.name)
                            if isMember { Image(systemName: "checkmark") }
                        }
                    }
                    if !model.groups.isEmpty { Divider() }
                    Button("New Group…") { groupDraft = GroupDraft(members: [conversation.title]) }
                }
            }
    }

    private var matchingConversations: [Conversation] {
        model.isSearching && !model.filters.isActive
            ? model.listedConversations.filter { $0.title.localizedCaseInsensitiveContains(model.searchText) } : []
    }

    /// Lengths matter to someone who is filtering or sorting by them.
    private var showsLength: Bool {
        (model.filters.minLength ?? 0) > 0 || model.sort == .longest
    }

    private var filteredSaved: [MessageHit] {
        guard model.isSearching else { return model.saved }
        let text = model.searchText.trimmingCharacters(in: .whitespaces)
        return model.saved.filter {
            $0.body.localizedCaseInsensitiveContains(text) || $0.note.localizedCaseInsensitiveContains(text)
                || $0.sender.localizedCaseInsensitiveContains(text)
                || $0.conversation.localizedCaseInsensitiveContains(text)
        }
    }

    private func messagesHeader(_ results: SearchResults) -> String {
        let count = "\(results.total.formatted()) \(results.total == 1 ? "message" : "messages")"
        return results.total > results.hits.count
            ? "\(count), showing the first \(results.hits.count)" : count
    }
}

private struct ConversationRow: View {
    let conversation: Conversation
    var groups: [ConversationGroup] = []

    var body: some View {
        HStack(spacing: 10) {
            Avatar(title: conversation.title)
            VStack(alignment: .leading, spacing: 2) {
                Text(conversation.title).fontWeight(.medium).lineLimit(1)
                HStack(spacing: 5) {
                    Text("\(conversation.messageCount.formatted()) \(conversation.messageCount == 1 ? "message" : "messages")")
                        .font(.callout).foregroundStyle(.secondary)
                        .layoutPriority(1)
                    ForEach(groups) { GroupChip(group: $0) }
                }
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(DisplayDate.day(conversation.lastSentAt))
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

/// A colored circle with the conversation's initials, or a group symbol.
struct Avatar: View {
    let title: String

    private static let colors: [Color] = [.blue, .green, .orange, .purple, .pink, .teal, .indigo, .red]

    var body: some View {
        // Group files are named "A, B - 12" or "Group name - 12"
        let isGroup = title.contains(", ") || title.range(of: #" - \d+$"#, options: .regularExpression) != nil
        let name = title.replacing(#/ \(.*\)$/#, with: "")
        let initials = name.split(separator: " ").prefix(2).compactMap(\.first).filter(\.isLetter)
        let color = Self.colors[Int(title.unicodeScalars.reduce(0) { ($0 &* 31 &+ $1.value) % 9973 }) % Self.colors.count]
        Circle().fill(color.gradient)
            .frame(width: 34, height: 34)
            .overlay {
                Group {
                    if isGroup {
                        Image(systemName: "person.2.fill").font(.footnote)
                    } else if initials.isEmpty {
                        Image(systemName: "person.fill")
                    } else {
                        Text(String(initials).uppercased()).font(.system(.footnote, design: .rounded, weight: .semibold))
                    }
                }
                .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

private struct MessageRow: View {
    let hit: MessageHit
    let tags: [Tag]
    var showsLength = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(hit.sender).fontWeight(.semibold)
                if hit.conversation != hit.sender {
                    Text(hit.isFromMe ? "to \(hit.conversation)" : "in \(hit.conversation)")
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(DisplayDate.dayAndTime(hit.sentAt, fallback: hit.dateText))
                    .font(.callout).foregroundStyle(.secondary)
                    .layoutPriority(1)
            }
            .lineLimit(1)
            Text(hit.body.isEmpty ? AttributedString("Attachment") : Self.highlighted(hit.snippet))
                .lineLimit(3)
                .foregroundStyle(hit.body.isEmpty ? .secondary : .primary)
            let own = tags.filter { hit.tagIDs.contains($0.id) }
            if !own.isEmpty {
                FlowLayout(spacing: 4) {
                    ForEach(own) { TagChip(tag: $0, compact: true) }
                }
            }
            if !hit.note.isEmpty {
                Label(hit.note, systemImage: "note.text")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            if showsLength {
                Text("\(hit.body.count.formatted()) characters")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if hit.conversationID == nil {
                Label("Not in the open export", systemImage: "questionmark.folder")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    /// Turn the search engine's markers into highlighted text.
    static func highlighted(_ snippet: String) -> AttributedString {
        var result = AttributedString()
        for (index, piece) in snippet.split(separator: SearchQuery.highlightStart, omittingEmptySubsequences: false).enumerated() {
            guard index > 0 else {
                result += AttributedString(String(piece))
                continue
            }
            let parts = piece.split(separator: SearchQuery.highlightEnd, maxSplits: 1, omittingEmptySubsequences: false)
            var match = AttributedString(String(parts[0]))
            match.backgroundColor = .yellow.opacity(0.4)
            match.inlinePresentationIntent = .stronglyEmphasized
            result += match
            if parts.count > 1 { result += AttributedString(String(parts[1])) }
        }
        return result
    }
}
