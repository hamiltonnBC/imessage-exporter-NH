import ExporterKit
import UniformTypeIdentifiers
import SwiftUI

/// The state of the library: the open export, search, the transcript on screen, and tags.
@MainActor @Observable
final class LibraryModel {
    enum Section: Hashable {
        case export, combine, conversations, insights, saved
        case tag(Int64)
        case group(Int64)
    }

    var section: Section? = .conversations
    var searchText = ""
    /// What narrows a search besides its words.
    var filters = MessageFilters()
    /// Whether the filter controls are showing above the list.
    var showsFilters = false
    var sort = SearchQuery.Sort.relevance
    /// The ID of the selected row in the list: `c` and a conversation ID, or a `MessageHit` ID.
    var rowSelection: String?
    var errorMessage: String?

    private(set) var exports: [ExportFolder] = []
    private(set) var current: ExportFolder?
    private(set) var conversations: [Conversation] = []
    private(set) var tags: [Tag] = []
    private(set) var groups: [ConversationGroup] = []
    /// The group the Insights screen is limited to, or `nil` for every conversation.
    var insightsGroup: Int64?
    private(set) var savedCount = 0
    /// Messages for the selected sidebar tag, or all tagged messages.
    private(set) var saved: [MessageHit] = []
    /// Search results, or `nil` when the search field is empty.
    private(set) var results: SearchResults?
    /// Totals for each conversation of the open export, for the Insights screen.
    private(set) var stats: [ConversationStats] = []
    private(set) var timeline: [MonthCount] = []
    /// How the Insights screen orders conversations. The choice is remembered.
    var ranking = Ranking(rawValue: UserDefaults.standard.string(forKey: "ranking") ?? "") ?? .messages {
        didSet { UserDefaults.standard.set(ranking.rawValue, forKey: "ranking") }
    }
    private(set) var indexing: (done: Int, total: Int)?
    /// The transcript in the viewer.
    private(set) var opened: Conversation?
    /// The IDs of the messages selected in the transcript, in the order they appear.
    private(set) var selection: [String] = []
    /// The excerpt just saved from the selection, until the selection changes.
    private(set) var lastExcerpt: TranscriptExcerpt.Result?
    /// The tags on each message of the open conversation.
    private var tagsByGuid: [String: [Int64]] = [:]
    /// The transcript being exported as a reversed copy, while its sheet is up.
    var fileToReverse: URL?
    private(set) var selected: MessageDetail?
    private(set) var hasLoaded = false

    let viewer = TranscriptController()
    private var library: Library?
    private var indexTask: Task<Void, Never>?

    // MARK: Loading

    func load() async {
        guard library == nil else { return }
        viewer.onSelect = { [weak self] guids in
            Task { await self?.selectionChanged(guids) }
        }
        await attempt {
            let library = try Library()
            self.library = library
            exports = try await library.exports()
            let remembered = Int64(UserDefaults.standard.integer(forKey: "currentExport"))
            if let export = exports.first(where: { $0.id == remembered }) ?? exports.first {
                await show(export)
            }
            try await refreshTags()
            groups = try await library.groups()
        }
        hasLoaded = true
    }

    /// Run a library operation and show its error, if any.
    private func attempt(_ work: () async throws -> Void) async {
        do {
            try await work()
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Export folders

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.message = "Choose a folder of HTML transcripts made by iMessage Exporter"
        if panel.runModal() == .OK, let url = panel.url {
            Task { await addExport(path: url.path) }
        }
    }

    func addExport(path: String) async {
        await attempt {
            guard let library else { return }
            let export = try await library.addExport(path: path)
            exports = try await library.exports()
            section = .conversations
            await show(export)
        }
    }

    func show(_ export: ExportFolder) async {
        current = export
        UserDefaults.standard.set(Int(export.id), forKey: "currentExport")
        closeTranscript()
        searchText = ""
        results = nil
        filters.conversationIDs = []
        stats = []
        timeline = []
        await attempt {
            conversations = try await library?.conversations(exportID: export.id) ?? []
            try await refreshSaved()
            try await refreshInsights()
        }
        reindex()
    }

    func removeCurrentExport() async {
        guard let current, let library else { return }
        indexTask?.cancel()
        await attempt {
            try await library.removeExport(current.id)
            exports = try await library.exports()
            self.current = nil
            conversations = []
            closeTranscript()
            if let next = exports.first { await show(next) }
        }
    }

    /// Read new and changed transcripts in the open export.
    func reindex() {
        guard let current, let library else { return }
        indexTask?.cancel()
        indexTask = Task {
            await attempt {
                try await library.reindex(current) { done, total in
                    Task { @MainActor in
                        guard self.current == current, total > 0 else { return }
                        self.indexing = (done, total)
                        // Let conversations appear while a large export is still being read
                        if done % 20 == 0 {
                            self.conversations =
                                (try? await library.conversations(exportID: current.id)) ?? self.conversations
                        }
                    }
                }
                guard self.current == current else { return }
                conversations = try await library.conversations(exportID: current.id)
                try await refreshSaved()
                try await refreshInsights()
                await runSearch()
            }
            if self.current == current { indexing = nil }
        }
    }

    // MARK: Insights

    /// Load the totals, if the Insights screen is showing.
    func refreshInsights() async throws {
        guard section == .insights, let current, let library else { return }
        if insightsGroup != nil, !groups.contains(where: { $0.id == insightsGroup }) { insightsGroup = nil }
        let all = try await library.stats(exportID: current.id)
        if let group = groups.first(where: { $0.id == insightsGroup }) {
            stats = all.filter { group.members.contains($0.title) }
            timeline = try await library.timeline(exportID: current.id, conversationIDs: Set(stats.map(\.id)))
        } else {
            stats = all
            timeline = try await library.timeline(exportID: current.id)
        }
    }

    // MARK: Groups

    /// Whether the list shows conversations: all of them, or one group's.
    var isListSection: Bool {
        if case .group = section { true } else { section == .conversations }
    }

    /// The group chosen in the sidebar.
    var currentGroup: ConversationGroup? {
        guard case .group(let id) = section else { return nil }
        return groups.first { $0.id == id }
    }

    /// The conversations in the list: the chosen group's, or all of them.
    var listedConversations: [Conversation] {
        guard let group = currentGroup else { return conversations }
        return conversations.filter { group.members.contains($0.title) }
    }

    func groups(for title: String) -> [ConversationGroup] {
        groups.filter { $0.members.contains(title) }
    }

    /// How many of the group's conversations the open export has.
    func memberCount(_ group: ConversationGroup) -> Int {
        conversations.count { group.members.contains($0.title) }
    }

    /// Create or update a group. Returns a message if the name can't be used.
    func save(_ draft: GroupDraft) async -> String? {
        do {
            guard let library else { return nil }
            let id = try await library.saveGroup(
                id: draft.id, name: draft.name, color: draft.color.rawValue, members: draft.members)
            groups = try await library.groups()
            if draft.id == nil { section = .group(id) }
            try await refreshInsights()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func setMember(_ conversation: Conversation, of group: ConversationGroup, on: Bool) async {
        await attempt {
            try await library?.setMember(conversation.title, of: group.id, on: on)
            groups = try await library?.groups() ?? []
        }
    }

    func delete(_ group: ConversationGroup) async {
        await attempt {
            try await library?.deleteGroup(group.id)
            if section == .group(group.id) { section = .conversations }
            groups = try await library?.groups() ?? []
        }
    }

    // MARK: Search

    /// Everything the search depends on. The view searches again when it changes.
    var searchKey: [AnyHashable] {
        [
            searchText, current?.id, filters, sort, section, currentGroup?.members,
        ]
    }

    var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Whether the list shows messages that match, in place of every conversation.
    var showsResults: Bool {
        isListSection && (isSearching || filters.isActive)
    }

    func runSearch() async {
        guard let current, let library, showsResults else {
            results = nil
            return
        }
        var query = SearchQuery(text: searchText, exportID: current.id)
        filters.apply(to: &query, conversations: conversations)
        if currentGroup != nil {
            // Stay inside the group chosen in the sidebar
            let members = Set(listedConversations.map(\.id))
            query.conversationIDs = query.conversationIDs.isEmpty ? members : query.conversationIDs.intersection(members)
            guard !query.conversationIDs.isEmpty else {
                results = SearchResults()
                return
            }
        }
        query.sort = sort
        await attempt { results = try await library.search(query) }
    }

    // MARK: Viewer

    func activate(row id: String) async {
        if id.hasPrefix("c"), let conversation = conversations.first(where: { "c\($0.id)" == id }) {
            await open(conversation, focus: nil)
        } else if let hit = (results?.hits ?? []).first(where: { $0.id == id })
            ?? saved.first(where: { $0.id == id })
        {
            if let conversation = conversations.first(where: { $0.id == hit.conversationID }) {
                await open(conversation, focus: hit.guid)
            } else {
                // The open export doesn't include this message, so show the saved copy
                closeTranscript()
                await select(hit.guid)
            }
        }
    }

    func open(_ conversation: Conversation, focus guid: String?) async {
        guard let current else { return }
        opened = conversation
        let file = URL(filePath: current.path).appending(path: conversation.filename)
        viewer.show(file, focus: guid, tags: await pills(for: conversation))
        await select(guid)
    }

    /// Offer to export the open conversation with its two sides swapped.
    func reverseOpened() {
        guard let current, let opened else { return }
        fileToReverse = URL(filePath: current.path).appending(path: opened.filename)
    }

    private func closeTranscript() {
        opened = nil
        selected = nil
        selection = []
        lastExcerpt = nil
        viewer.clear()
    }

    func select(_ guid: String?) async {
        selection = guid.map { [$0] } ?? []
        lastExcerpt = nil
        guard let guid else {
            selected = nil
            return
        }
        await attempt { selected = try await library?.detail(guid: guid) }
    }

    /// The user changed which messages are selected in the transcript.
    private func selectionChanged(_ guids: [String]) async {
        if guids.count > 1 {
            selection = guids
            selected = nil
            lastExcerpt = nil
        } else {
            await select(guids.first)
        }
    }

    func deselect() {
        selected = nil
        selection = []
        lastExcerpt = nil
        viewer.select([])
    }

    /// How many of the selected messages have the tag.
    func selectedCount(with tag: Tag) -> Int {
        selection.count { tagsByGuid[$0]?.contains(tag.id) ?? false }
    }

    // MARK: Excerpts

    /// Ask where to save the selected messages, then write them as a page of their own.
    func exportExcerpt() {
        guard let current, let opened, !selection.isEmpty else { return }
        let folder = URL(filePath: current.path)
        let file = folder.appending(path: opened.filename)
        let panel = NSSavePanel()
        panel.message = "Save the \(selection.count == 1 ? "selected message" : "\(selection.count.formatted()) selected messages") as a page of their own"
        panel.nameFieldStringValue = file.deletingPathExtension().lastPathComponent + TranscriptExcerpt.suffix + ".html"
        panel.directoryURL = folder
        panel.allowedContentTypes = [.html]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        let guids = Set(selection)
        Task {
            await attempt {
                let labels = await pills(for: opened).mapValues { pills in
                    pills.map { TranscriptExcerpt.Label(name: $0.n, color: $0.c) }
                }
                let notes = try await library?.notesByMessage(conversationID: opened.id) ?? [:]
                lastExcerpt = try await Task.detached {
                    try TranscriptExcerpt.export(from: file, guids: guids, to: destination, tags: labels, notes: notes)
                }.value
            }
        }
    }

    private func pills(for conversation: Conversation) async -> [String: [TranscriptController.Pill]] {
        let byMessage = (try? await library?.tagsByMessage(conversationID: conversation.id)) ?? [:]
        tagsByGuid = byMessage
        let tags = Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0) })
        return byMessage.mapValues { ids in
            ids.compactMap { tags[$0] }.map {
                TranscriptController.Pill(n: $0.name, c: TagColor(stored: $0.color).hex)
            }
        }
    }

    // MARK: Tags

    private func refreshTags() async throws {
        tags = try await library?.tags() ?? []
        savedCount = try await library?.savedMessageCount() ?? 0
    }

    func refreshSaved() async throws {
        switch section {
        case .saved: saved = try await library?.savedMessages(tagID: nil, exportID: current?.id) ?? []
        case .tag(let id): saved = try await library?.savedMessages(tagID: id, exportID: current?.id) ?? []
        default: saved = []
        }
    }

    /// Update everything that shows tags.
    private func tagsChanged() async throws {
        try await refreshTags()
        try await refreshSaved()
        if let guid = selected?.guid { selected = try await library?.detail(guid: guid) }
        if let opened { viewer.setTags(await pills(for: opened)) }
        if results != nil { await runSearch() }
    }

    func toggle(_ tag: Tag) async {
        if selection.count > 1 {
            // Add it to all of them, unless they all have it already
            let on = selectedCount(with: tag) < selection.count
            await attempt {
                try await library?.setTag(tag.id, on: on, guids: selection)
                try await tagsChanged()
            }
            return
        }
        guard let selected else { return }
        await attempt {
            try await library?.setTag(tag.id, on: !selected.tagIDs.contains(tag.id), guid: selected.guid)
            try await tagsChanged()
        }
    }

    func setNote(_ note: String, guid: String) async {
        await attempt {
            try await library?.setNote(note, guid: guid)
            if selected?.guid == guid { selected?.note = note }
            try await refreshTags()
            try await refreshSaved()
        }
    }

    /// Create or update a tag. Returns a message if the name can't be used.
    func save(_ draft: TagDraft) async -> String? {
        do {
            if let id = draft.id {
                try await library?.updateTag(id, name: draft.name, color: draft.color.rawValue)
            } else if let id = try await library?.createTag(name: draft.name, color: draft.color.rawValue),
                draft.applyToSelection
            {
                try await library?.setTag(id, on: true, guids: selection)
            }
            try await tagsChanged()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func delete(_ tag: Tag) async {
        await attempt {
            try await library?.deleteTag(tag.id)
            if section == .tag(tag.id) { section = .saved }
            try await tagsChanged()
        }
    }
}

/// The search filters as the user sets them.
struct MessageFilters: Hashable {
    /// The conversations to look in. Empty means all of them.
    var conversationIDs: Set<Int64> = []
    var sender = SearchQuery.Sender.anyone
    var minLength: Int?
    var hasFirstDay = false
    var firstDay = Calendar.current.date(byAdding: .year, value: -1, to: .now) ?? .now
    var hasLastDay = false
    var lastDay = Date.now
    var timeOfDay = SearchQuery.TimeOfDay.any
    var hasAttachment = false
    var hasLink = false
    var isSaved = false

    /// How many filters are set.
    var count: Int {
        [
            !conversationIDs.isEmpty, sender != .anyone, (minLength ?? 0) > 0, hasFirstDay, hasLastDay,
            timeOfDay != .any, hasAttachment, hasLink, isSaved,
        ].count { $0 }
    }

    var isActive: Bool { count > 0 }

    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    func apply(to query: inout SearchQuery, conversations: [Conversation]) {
        // Leave out conversations that are no longer in the open export
        query.conversationIDs = conversationIDs.intersection(conversations.map(\.id))
        query.sender = sender
        query.minLength = minLength
        query.firstDay = hasFirstDay ? Self.day.string(from: firstDay) : nil
        query.lastDay = hasLastDay ? Self.day.string(from: lastDay) : nil
        query.timeOfDay = timeOfDay
        query.hasAttachment = hasAttachment
        query.hasLink = hasLink
        query.isSaved = isSaved
    }
}

/// Formats the sortable dates stored in the library.
@MainActor
enum DisplayDate {
    private static let parser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter
    }()

    static func day(_ stored: String?) -> String {
        stored.flatMap(parser.date)?.formatted(date: .abbreviated, time: .omitted) ?? ""
    }

    static func dayAndTime(_ stored: String?, fallback: String) -> String {
        guard let date = stored.flatMap(parser.date) else { return fallback }
        return date.formatted(date: .abbreviated, time: .omitted) + ", "
            + date.formatted(date: .omitted, time: .shortened)
    }
}
