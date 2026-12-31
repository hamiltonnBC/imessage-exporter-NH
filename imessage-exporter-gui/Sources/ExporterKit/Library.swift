import Foundation

// MARK: Models

/// A folder of exported transcripts that the library has indexed.
public struct ExportFolder: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let path: String

    public var name: String { URL(filePath: path).lastPathComponent }
}

/// One transcript file.
public struct Conversation: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let exportID: Int64
    public let filename: String
    public let title: String
    public let messageCount: Int
    public let firstSentAt: String?
    public let lastSentAt: String?
}

/// What the library knows about one transcript, for comparing conversations.
public struct ConversationStats: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let title: String
    public let messages: Int
    /// How many of the messages are the user's own.
    public let sent: Int
    /// Photos, videos and other files in the conversation.
    public let attachments: Int
    public let attachmentBytes: Int
    /// The size of the transcript file itself.
    public let fileBytes: Int
    /// The characters of text in all messages.
    public let characters: Int
    public let longestMessage: Int
    /// How often the conversation passed from one person to another.
    public let turns: Int
    /// The number of different days with a message.
    public let activeDays: Int
    public let firstSentAt: String?
    public let lastSentAt: String?

    public var received: Int { messages - sent }
    public var bytes: Int { attachmentBytes + fileBytes }
    public var averageLength: Double { messages == 0 ? 0 : Double(characters) / Double(messages) }
}

/// The messages of one month.
public struct MonthCount: Identifiable, Hashable, Sendable {
    /// The month as `2023-03`.
    public let month: String
    public let sent: Int
    public let received: Int
    public var id: String { month }
}

/// Conversations the user has put together under a name, such as "Family".
public struct ConversationGroup: Identifiable, Hashable, Sendable {
    public let id: Int64
    public var name: String
    public var color: String
    /// The titles of its conversations: their file names without `.html`. Titles, so that a
    /// group keeps its members when an export is made again or another export is opened.
    public var members: Set<String>
}

public struct Tag: Identifiable, Hashable, Sendable {
    public let id: Int64
    public var name: String
    public var color: String
    /// The number of messages with this tag.
    public var count: Int
}

/// A message in a list: a search result or a tagged message.
public struct MessageHit: Identifiable, Hashable, Sendable {
    public let id: String
    public let guid: String
    /// The transcript that holds the message, or `nil` if the open export doesn't include it.
    public let conversationID: Int64?
    public let conversation: String
    public let sender: String
    public let isFromMe: Bool
    public let sentAt: String?
    public let dateText: String
    public let body: String
    /// The matching part of the body. `SearchQuery.highlightStart` and `highlightEnd` surround
    /// each match.
    public let snippet: String
    public let tagIDs: [Int64]
    public let note: String
}

/// Everything the app shows about a selected message.
public struct MessageDetail: Hashable, Sendable {
    public let guid: String
    public let sender: String
    public let dateText: String
    public let body: String
    public var tagIDs: Set<Int64>
    public var note: String
}

public struct SearchQuery: Hashable, Sendable {
    public enum Sender: String, CaseIterable, Sendable { case anyone, me, others }
    public enum Sort: String, CaseIterable, Sendable { case relevance, newest, oldest, longest }
    /// A part of the day, by the hour a message was sent.
    public enum TimeOfDay: String, CaseIterable, Sendable {
        case any, morning, afternoon, evening, night

        /// The first hour of the part, and the hour it ends before. Night runs past midnight.
        var hours: (from: Int, to: Int)? {
            switch self {
            case .any: nil
            case .morning: (5, 12)
            case .afternoon: (12, 17)
            case .evening: (17, 22)
            case .night: (22, 5)
            }
        }
    }

    public static let highlightStart: Character = "\u{2}"
    public static let highlightEnd: Character = "\u{3}"
    public static let limit = 500

    public var text: String
    public var exportID: Int64
    /// The conversations to look in. Empty means all of them.
    public var conversationIDs: Set<Int64> = []
    public var sender = Sender.anyone
    public var sort = Sort.relevance
    /// The fewest characters a message may have.
    public var minLength: Int?
    /// The first and last day to include, as `2023-03-08`.
    public var firstDay: String?
    public var lastDay: String?
    public var timeOfDay = TimeOfDay.any
    public var hasAttachment = false
    public var hasLink = false
    /// Only messages with a tag or a note.
    public var isSaved = false

    public init(text: String, exportID: Int64, conversationID: Int64? = nil) {
        self.text = text
        self.exportID = exportID
        self.conversationID = conversationID
    }

    /// The only conversation to look in, if there is exactly one.
    public var conversationID: Int64? {
        get { conversationIDs.count == 1 ? conversationIDs.first : nil }
        set { conversationIDs = newValue.map { [$0] } ?? [] }
    }

    /// Whether anything but the text narrows the search. A search needs text or one of these.
    public var hasFilters: Bool {
        !conversationIDs.isEmpty || sender != .anyone || (minLength ?? 0) > 0 || firstDay != nil
            || lastDay != nil || timeOfDay != .any || hasAttachment || hasLink || isSaved
    }

    /// The full-text query for what the user typed, or `nil` if it contains nothing to search for.
    ///
    /// Every word must appear and matches from its start, so `leas` finds "lease". Text in double
    /// quotes must appear exactly. Quoting each term stops the search engine from reading words
    /// such as OR, or punctuation, as its own syntax.
    public var matchExpression: String? {
        var terms: [String] = []
        for (index, piece) in text.split(separator: "\"", omittingEmptySubsequences: false).enumerated() {
            let isQuoted = index % 2 == 1
            if isQuoted {
                if piece.contains(where: { $0.isLetter || $0.isNumber }) { terms.append("\"\(piece)\"") }
            } else {
                for word in piece.split(whereSeparator: \.isWhitespace)
                where word.contains(where: { $0.isLetter || $0.isNumber }) {
                    terms.append("\"\(word)\"*")
                }
            }
        }
        return terms.isEmpty ? nil : terms.joined(separator: " ")
    }
}

public struct SearchResults: Equatable, Sendable {
    public var hits: [MessageHit] = []
    /// The number of matches, which can exceed `hits.count`.
    public var total = 0
    public init() {}
}

// MARK: Library

/// The app's database: an index of exported transcripts for searching, and the user's tags and
/// notes. `README.md` describes the tables for people who query the file themselves.
public actor Library {
    private let db: SQLiteConnection
    public nonisolated let path: URL

    public static var defaultPath: URL {
        if let custom = ProcessInfo.processInfo.environment["IMESSAGE_EXPORTER_LIBRARY"] {
            return URL(filePath: custom)
        }
        return URL.applicationSupportDirectory.appending(path: "iMessage Exporter/Library.sqlite")
    }

    public init(path: URL = Library.defaultPath) throws {
        self.path = path
        // The index holds message text, so keep it private to this user
        try FileManager.default.createDirectory(
            at: path.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        db = try SQLiteConnection(path: path.path)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
        try Self.createTables(in: db)
    }

    private static func createTables(in db: SQLiteConnection) throws {
        let version = try db.rows("PRAGMA user_version") { $0.int(0) }.first ?? 0
        if version < 1 { try createFirstTables(in: db) }
        if version < 2 {
            // Count each message's attachments. Setting the files' dates back makes the next
            // check read every transcript again; tags and notes are kept apart by message ID.
            try db.transaction {
                try db.script("""
                    ALTER TABLE messages ADD COLUMN attachments INTEGER NOT NULL DEFAULT 0;
                    ALTER TABLE messages ADD COLUMN attachment_bytes INTEGER NOT NULL DEFAULT 0;
                    UPDATE conversations SET file_modified = 0;
                    PRAGMA user_version = 2;
                    """)
            }
        }
        if version < 3 {
            try db.transaction {
                try db.script("""
                    CREATE TABLE conversation_groups (
                        id INTEGER PRIMARY KEY,
                        name TEXT NOT NULL UNIQUE COLLATE NOCASE,
                        color TEXT NOT NULL,
                        created_at TEXT NOT NULL DEFAULT (datetime('now'))
                    );
                    CREATE TABLE conversation_group_members (
                        group_id INTEGER NOT NULL REFERENCES conversation_groups(id) ON DELETE CASCADE,
                        conversation TEXT NOT NULL,
                        PRIMARY KEY (group_id, conversation)
                    ) WITHOUT ROWID;
                    PRAGMA user_version = 3;
                    """)
            }
        }
    }

    private static func createFirstTables(in db: SQLiteConnection) throws {
        try db.transaction {
            try db.script("""
                CREATE TABLE exports (
                    id INTEGER PRIMARY KEY,
                    path TEXT NOT NULL UNIQUE,
                    added_at TEXT NOT NULL DEFAULT (datetime('now'))
                );
                CREATE TABLE conversations (
                    id INTEGER PRIMARY KEY,
                    export_id INTEGER NOT NULL REFERENCES exports(id) ON DELETE CASCADE,
                    filename TEXT NOT NULL,
                    title TEXT NOT NULL,
                    message_count INTEGER NOT NULL,
                    first_sent_at TEXT,
                    last_sent_at TEXT,
                    file_size INTEGER NOT NULL,
                    file_modified REAL NOT NULL,
                    UNIQUE (export_id, filename)
                );
                CREATE TABLE messages (
                    id INTEGER PRIMARY KEY,
                    conversation_id INTEGER NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
                    guid TEXT NOT NULL,
                    position INTEGER NOT NULL,
                    sender TEXT NOT NULL,
                    is_from_me INTEGER NOT NULL,
                    sent_at TEXT,
                    date_text TEXT NOT NULL,
                    body TEXT NOT NULL
                );
                CREATE INDEX messages_by_conversation ON messages(conversation_id, position);
                CREATE INDEX messages_by_guid ON messages(guid);

                CREATE VIRTUAL TABLE messages_fts USING fts5(
                    body, content='messages', content_rowid='id',
                    tokenize='unicode61 remove_diacritics 2'
                );
                CREATE TRIGGER messages_after_insert AFTER INSERT ON messages BEGIN
                    INSERT INTO messages_fts(rowid, body) VALUES (new.id, new.body);
                END;
                CREATE TRIGGER messages_after_delete AFTER DELETE ON messages BEGIN
                    INSERT INTO messages_fts(messages_fts, rowid, body)
                    VALUES ('delete', old.id, old.body);
                END;

                CREATE TABLE tags (
                    id INTEGER PRIMARY KEY,
                    name TEXT NOT NULL UNIQUE COLLATE NOCASE,
                    color TEXT NOT NULL,
                    created_at TEXT NOT NULL DEFAULT (datetime('now'))
                );
                -- A copy of every message that has a tag or a note. It keeps them readable
                -- after their export is deleted or made again.
                CREATE TABLE saved_messages (
                    guid TEXT PRIMARY KEY,
                    conversation TEXT NOT NULL,
                    sender TEXT NOT NULL,
                    is_from_me INTEGER NOT NULL,
                    sent_at TEXT,
                    date_text TEXT NOT NULL,
                    body TEXT NOT NULL,
                    note TEXT NOT NULL DEFAULT ''
                );
                CREATE TABLE message_tags (
                    message_guid TEXT NOT NULL REFERENCES saved_messages(guid) ON DELETE CASCADE,
                    tag_id INTEGER NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
                    created_at TEXT NOT NULL DEFAULT (datetime('now')),
                    PRIMARY KEY (message_guid, tag_id)
                ) WITHOUT ROWID;
                CREATE INDEX message_tags_by_tag ON message_tags(tag_id);

                CREATE VIEW tagged_messages AS
                SELECT t.name AS tag, s.conversation, s.sender, s.is_from_me, s.sent_at, s.body,
                       s.note, s.guid AS message_guid, mt.created_at AS tagged_at
                FROM message_tags mt
                JOIN tags t ON t.id = mt.tag_id
                JOIN saved_messages s ON s.guid = mt.message_guid;

                PRAGMA user_version = 1;
                """)
        }
    }

    // MARK: Export folders

    public func exports() throws -> [ExportFolder] {
        try db.rows("SELECT id, path FROM exports ORDER BY added_at DESC, id DESC") {
            ExportFolder(id: $0.int(0), path: $0.text(1))
        }
    }

    /// Add a folder, or return the existing entry for it.
    public func addExport(path: String) throws -> ExportFolder {
        let path = URL(filePath: path).standardizedFileURL.path
        try db.run("INSERT OR IGNORE INTO exports (path) VALUES (?)", [path])
        let id = try db.rows("SELECT id FROM exports WHERE path = ?", [path]) { $0.int(0) }[0]
        return ExportFolder(id: id, path: path)
    }

    /// Forget a folder and its index. Tags, notes and the folder's files are kept.
    public func removeExport(_ id: Int64) throws {
        try db.transaction {
            try db.run(
                "DELETE FROM messages WHERE conversation_id IN (SELECT id FROM conversations WHERE export_id = ?)",
                [id])
            try db.run("DELETE FROM exports WHERE id = ?", [id])
        }
    }

    // MARK: Indexing

    /// Bring the index up to date with the folder's HTML files, reading only new and changed ones.
    ///
    /// Each file is stored in its own short transaction, so the app stays responsive meanwhile.
    public nonisolated func reindex(
        _ export: ExportFolder, progress: @escaping @Sendable (_ done: Int, _ total: Int) -> Void
    ) async throws {
        let folder = URL(filePath: export.path)
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files = try FileManager.default
            .contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
            // A reversed copy or an excerpt repeats messages of the transcript beside it
            .filter {
                $0.pathExtension.lowercased() == "html"
                    && !DerivedTranscript.isDerived($0.deletingPathExtension().lastPathComponent)
            }

        var indexed = try await fileStates(exportID: export.id)
        var changed: [(url: URL, size: Int, modified: Double)] = []
        for file in files {
            let values = try file.resourceValues(forKeys: keys)
            let size = values.fileSize ?? 0
            let modified = values.contentModificationDate?.timeIntervalSince1970 ?? 0
            if let state = indexed.removeValue(forKey: file.lastPathComponent),
                state.size == size, state.modified == modified
            {
                continue
            }
            changed.append((file, size, modified))
        }
        // What remains in `indexed` no longer exists in the folder
        for filename in indexed.keys {
            try await removeConversation(exportID: export.id, filename: filename)
        }

        for (index, file) in changed.enumerated() {
            try Task.checkCancellation()
            progress(index, changed.count)
            let data = try Data(contentsOf: file.url, options: .mappedIfSafe)
            var messages = TranscriptParser.messages(in: data)
            for index in messages.indices where !messages[index].attachments.isEmpty {
                messages[index].attachmentBytes = messages[index].attachments.reduce(0) { total, link in
                    let url = TranscriptParser.file(for: link, in: folder)
                    return total + ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                }
            }
            try await store(
                messages, exportID: export.id, filename: file.url.lastPathComponent,
                size: file.size, modified: file.modified)
        }
        progress(changed.count, changed.count)
    }

    private func fileStates(exportID: Int64) throws -> [String: (size: Int, modified: Double)] {
        let rows = try db.rows(
            "SELECT filename, file_size, file_modified FROM conversations WHERE export_id = ?",
            [exportID]
        ) { ($0.text(0), (size: Int($0.int(1)), modified: $0.double(2))) }
        return Dictionary(rows) { first, _ in first }
    }

    private func removeConversation(exportID: Int64, filename: String) throws {
        try db.transaction {
            let ids = try db.rows(
                "SELECT id FROM conversations WHERE export_id = ? AND filename = ?", [exportID, filename]
            ) { $0.int(0) }
            for id in ids {
                try db.run("DELETE FROM messages WHERE conversation_id = ?", [id])
                try db.run("DELETE FROM conversations WHERE id = ?", [id])
            }
        }
    }

    func store(
        _ messages: [ParsedMessage], exportID: Int64, filename: String, size: Int, modified: Double
    ) throws {
        try removeConversation(exportID: exportID, filename: filename)
        try db.transaction {
            let dates = messages.compactMap(\.sentAt)
            let conversation = try db.run(
                """
                INSERT INTO conversations
                    (export_id, filename, title, message_count, first_sent_at, last_sent_at,
                     file_size, file_modified)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """,
                [
                    exportID, filename, (filename as NSString).deletingPathExtension, messages.count,
                    dates.min(), dates.max(), size, modified,
                ])
            for (position, message) in messages.enumerated() {
                try db.run(
                    """
                    INSERT INTO messages
                        (conversation_id, guid, position, sender, is_from_me, sent_at, date_text, body,
                         attachments, attachment_bytes)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    [
                        conversation, message.guid, position, message.sender, message.isFromMe,
                        message.sentAt, message.dateText, message.body,
                        message.attachments.count, message.attachmentBytes,
                    ])
            }
        }
    }

    // MARK: Browsing

    /// The folder's transcripts that contain messages, most recent first.
    public func conversations(exportID: Int64) throws -> [Conversation] {
        try db.rows(
            """
            SELECT id, export_id, filename, title, message_count, first_sent_at, last_sent_at
            FROM conversations WHERE export_id = ? AND message_count > 0
            ORDER BY last_sent_at DESC, title
            """, [exportID]
        ) {
            Conversation(
                id: $0.int(0), exportID: $0.int(1), filename: $0.text(2), title: $0.text(3),
                messageCount: Int($0.int(4)), firstSentAt: $0.optionalText(5),
                lastSentAt: $0.optionalText(6))
        }
    }

    // MARK: Insights

    /// Totals for every transcript in the folder that contains messages.
    public func stats(exportID: Int64) throws -> [ConversationStats] {
        try db.rows(
            """
            SELECT c.id, c.title, count(*), sum(m.is_from_me), sum(m.attachments),
                   sum(m.attachment_bytes), c.file_size, sum(length(m.body)), max(length(m.body)),
                   sum(m.turn), count(DISTINCT substr(m.sent_at, 1, 10)), c.first_sent_at, c.last_sent_at
            FROM conversations c
            JOIN (
                SELECT conversation_id, is_from_me, attachments, attachment_bytes, body, sent_at,
                       sender <> lag(sender, 1, sender) OVER (PARTITION BY conversation_id ORDER BY position) AS turn
                FROM messages
                WHERE conversation_id IN (SELECT id FROM conversations WHERE export_id = ?)
            ) m ON m.conversation_id = c.id
            GROUP BY c.id ORDER BY c.title COLLATE NOCASE
            """, [exportID]
        ) {
            ConversationStats(
                id: $0.int(0), title: $0.text(1), messages: Int($0.int(2)), sent: Int($0.int(3)),
                attachments: Int($0.int(4)), attachmentBytes: Int($0.int(5)), fileBytes: Int($0.int(6)),
                characters: Int($0.int(7)), longestMessage: Int($0.int(8)), turns: Int($0.int(9)),
                activeDays: Int($0.int(10)), firstSentAt: $0.optionalText(11), lastSentAt: $0.optionalText(12))
        }
    }

    /// Messages per month in the folder, oldest first, or in some of its conversations.
    public func timeline(exportID: Int64, conversationIDs: Set<Int64>? = nil) throws -> [MonthCount] {
        var filter = "c.export_id = ? AND m.sent_at IS NOT NULL"
        if let conversationIDs {
            filter += " AND c.id IN (\(conversationIDs.map(String.init).joined(separator: ",")))"
        }
        return try db.rows(
            """
            SELECT substr(m.sent_at, 1, 7), sum(m.is_from_me), count(*)
            FROM messages m JOIN conversations c ON c.id = m.conversation_id
            WHERE \(filter) GROUP BY 1 ORDER BY 1
            """, [exportID]
        ) {
            MonthCount(month: $0.text(0), sent: Int($0.int(1)), received: Int($0.int(2) - $0.int(1)))
        }
    }

    public func search(_ query: SearchQuery) throws -> SearchResults {
        var results = SearchResults()
        let match = query.matchExpression
        guard match != nil || query.hasFilters else { return results }

        var filters = ["c.export_id = ?"]
        var parameters: [(any SQLBindable)?] = [query.exportID]
        if let match {
            filters.insert("messages_fts MATCH ?", at: 0)
            parameters.insert(match, at: 0)
        }
        if !query.conversationIDs.isEmpty {
            filters.append("m.conversation_id IN (\(query.conversationIDs.map(String.init).joined(separator: ",")))")
        }
        if query.sender != .anyone {
            filters.append("m.is_from_me = ?")
            parameters.append(query.sender == .me)
        }
        if let length = query.minLength, length > 0 {
            filters.append("length(m.body) >= ?")
            parameters.append(length)
        }
        if let day = query.firstDay {
            filters.append("m.sent_at >= ?")
            parameters.append(day + "T00:00:00")
        }
        if let day = query.lastDay {
            filters.append("m.sent_at <= ?")
            parameters.append(day + "T23:59:59")
        }
        if let hours = query.timeOfDay.hours {
            let hour = "CAST(substr(m.sent_at, 12, 2) AS INTEGER)"
            filters.append(
                hours.from < hours.to
                    ? "(\(hour) >= \(hours.from) AND \(hour) < \(hours.to))"
                    : "(\(hour) >= \(hours.from) OR \(hour) < \(hours.to))")
            filters.append("m.sent_at IS NOT NULL")
        }
        if query.hasAttachment { filters.append("m.attachments > 0") }
        if query.hasLink {
            filters.append("(m.body LIKE '%http://%' OR m.body LIKE '%https://%' OR m.body LIKE '%www.%')")
        }
        if query.isSaved { filters.append("m.guid IN (SELECT guid FROM saved_messages)") }

        let table = match == nil
            ? "FROM messages m" : "FROM messages_fts JOIN messages m ON m.id = messages_fts.rowid"
        let from = """
            \(table)
            JOIN conversations c ON c.id = m.conversation_id
            WHERE \(filters.joined(separator: " AND "))
            """
        let order = switch query.sort {
        case .relevance: match == nil ? "m.sent_at DESC, m.id DESC" : "rank, m.sent_at DESC"
        case .newest: "m.sent_at DESC, m.id DESC"
        case .oldest: "m.sent_at, m.id"
        case .longest: "length(m.body) DESC, m.sent_at DESC"
        }
        // Without words to find, show the start of each message
        let snippet = match == nil
            ? "substr(m.body, 1, 300)" : "snippet(messages_fts, 0, char(2), char(3), '…', 40)"

        results.total = Int(try db.rows("SELECT count(*) \(from)", parameters) { $0.int(0) }[0])
        results.hits = try db.rows(
            """
            SELECT m.id, m.guid, m.conversation_id, c.title, m.sender, m.is_from_me, m.sent_at,
                   m.date_text, m.body,
                   \(snippet),
                   (SELECT group_concat(tag_id) FROM message_tags WHERE message_guid = m.guid),
                   (SELECT note FROM saved_messages WHERE guid = m.guid)
            \(from) ORDER BY \(order) LIMIT \(SearchQuery.limit)
            """, parameters
        ) {
            MessageHit(
                id: "m\($0.int(0))", guid: $0.text(1), conversationID: $0.int(2),
                conversation: $0.text(3), sender: $0.text(4), isFromMe: $0.bool(5),
                sentAt: $0.optionalText(6), dateText: $0.text(7), body: $0.text(8),
                snippet: $0.text(9), tagIDs: Self.ids($0.optionalText(10)), note: $0.text(11))
        }
        return results
    }

    private static func ids(_ list: String?) -> [Int64] {
        list?.split(separator: ",").compactMap { Int64($0) } ?? []
    }

    // MARK: Groups of conversations

    public func groups() throws -> [ConversationGroup] {
        let members = try db.rows("SELECT group_id, conversation FROM conversation_group_members") {
            ($0.int(0), $0.text(1))
        }
        let byGroup = Dictionary(grouping: members, by: \.0).mapValues { Set($0.map(\.1)) }
        return try db.rows("SELECT id, name, color FROM conversation_groups ORDER BY name COLLATE NOCASE") {
            ConversationGroup(id: $0.int(0), name: $0.text(1), color: $0.text(2), members: byGroup[$0.int(0)] ?? [])
        }
    }

    /// Create a group, or change the one with the given ID. Returns its ID.
    @discardableResult
    public func saveGroup(id: Int64? = nil, name: String, color: String, members: Set<String>) throws -> Int64 {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw DatabaseError(message: "Enter a name for the group.") }
        let taken = try db.rows("SELECT id FROM conversation_groups WHERE name = ?", [name]) { $0.int(0) }
        guard taken.allSatisfy({ $0 == id }) else {
            throw DatabaseError(message: "A group named “\(name)” already exists.")
        }
        return try db.transaction {
            let group: Int64
            if let id {
                try db.run("UPDATE conversation_groups SET name = ?, color = ? WHERE id = ?", [name, color, id])
                try db.run("DELETE FROM conversation_group_members WHERE group_id = ?", [id])
                group = id
            } else {
                group = try db.run("INSERT INTO conversation_groups (name, color) VALUES (?, ?)", [name, color])
            }
            for member in members {
                try db.run(
                    "INSERT INTO conversation_group_members (group_id, conversation) VALUES (?, ?)",
                    [group, member])
            }
            return group
        }
    }

    /// Put a conversation in a group, or take it out.
    public func setMember(_ conversation: String, of groupID: Int64, on: Bool) throws {
        if on {
            try db.run(
                "INSERT OR IGNORE INTO conversation_group_members (group_id, conversation) VALUES (?, ?)",
                [groupID, conversation])
        } else {
            try db.run(
                "DELETE FROM conversation_group_members WHERE group_id = ? AND conversation = ?",
                [groupID, conversation])
        }
    }

    /// Delete a group. Its conversations are kept.
    public func deleteGroup(_ id: Int64) throws {
        try db.transaction {
            try db.run("DELETE FROM conversation_group_members WHERE group_id = ?", [id])
            try db.run("DELETE FROM conversation_groups WHERE id = ?", [id])
        }
    }

    // MARK: Tags

    public func tags() throws -> [Tag] {
        try db.rows(
            """
            SELECT id, name, color, (SELECT count(*) FROM message_tags WHERE tag_id = tags.id)
            FROM tags ORDER BY name COLLATE NOCASE
            """
        ) { Tag(id: $0.int(0), name: $0.text(1), color: $0.text(2), count: Int($0.int(3))) }
    }

    private func checkName(_ name: String, except id: Int64? = nil) throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw DatabaseError(message: "Enter a name for the tag.") }
        let taken = try db.rows("SELECT id FROM tags WHERE name = ?", [name]) { $0.int(0) }
        guard taken.allSatisfy({ $0 == id }) else {
            throw DatabaseError(message: "A tag named “\(name)” already exists.")
        }
        return name
    }

    @discardableResult
    public func createTag(name: String, color: String) throws -> Int64 {
        try db.run("INSERT INTO tags (name, color) VALUES (?, ?)", [try checkName(name), color])
    }

    public func updateTag(_ id: Int64, name: String, color: String) throws {
        try db.run(
            "UPDATE tags SET name = ?, color = ? WHERE id = ?",
            [try checkName(name, except: id), color, id])
    }

    /// Delete a tag and remove it from every message.
    public func deleteTag(_ id: Int64) throws {
        try db.transaction {
            try db.run("DELETE FROM tags WHERE id = ?", [id])
            try db.run(
                """
                DELETE FROM saved_messages
                WHERE note = '' AND guid NOT IN (SELECT message_guid FROM message_tags)
                """)
        }
    }

    /// Copy the message into `saved_messages`, if it isn't there yet.
    private func save(_ guid: String) throws {
        try db.run(
            """
            INSERT OR IGNORE INTO saved_messages
                (guid, conversation, sender, is_from_me, sent_at, date_text, body)
            SELECT m.guid, c.title, m.sender, m.is_from_me, m.sent_at, m.date_text, m.body
            FROM messages m JOIN conversations c ON c.id = m.conversation_id
            WHERE m.guid = ? ORDER BY m.id DESC LIMIT 1
            """, [guid])
    }

    /// Drop the saved copy once the message has neither tags nor a note.
    private func discardIfUnused(_ guid: String) throws {
        try db.run(
            """
            DELETE FROM saved_messages WHERE guid = ?1 AND note = ''
            AND NOT EXISTS (SELECT 1 FROM message_tags WHERE message_guid = ?1)
            """, [guid])
    }

    /// Put a tag on several messages, or take it off them, in one step.
    public func setTag(_ tagID: Int64, on: Bool, guids: [String]) throws {
        try db.transaction {
            for guid in guids {
                if on {
                    try save(guid)
                    try db.run(
                        "INSERT OR IGNORE INTO message_tags (message_guid, tag_id) VALUES (?, ?)",
                        [guid, tagID])
                } else {
                    try db.run(
                        "DELETE FROM message_tags WHERE message_guid = ? AND tag_id = ?", [guid, tagID])
                    try discardIfUnused(guid)
                }
            }
        }
    }

    /// The notes on the messages of a conversation, by message ID.
    public func notesByMessage(conversationID: Int64) throws -> [String: String] {
        let rows = try db.rows(
            """
            SELECT guid, note FROM saved_messages
            WHERE note <> '' AND guid IN (SELECT guid FROM messages WHERE conversation_id = ?)
            """, [conversationID]
        ) { ($0.text(0), $0.text(1)) }
        return Dictionary(rows, uniquingKeysWith: { first, _ in first })
    }

    public func setTag(_ tagID: Int64, on: Bool, guid: String) throws {
        try db.transaction {
            if on {
                try save(guid)
                try db.run(
                    "INSERT OR IGNORE INTO message_tags (message_guid, tag_id) VALUES (?, ?)",
                    [guid, tagID])
            } else {
                try db.run(
                    "DELETE FROM message_tags WHERE message_guid = ? AND tag_id = ?", [guid, tagID])
                try discardIfUnused(guid)
            }
        }
    }

    public func setNote(_ note: String, guid: String) throws {
        try db.transaction {
            try save(guid)
            try db.run("UPDATE saved_messages SET note = ? WHERE guid = ?", [note, guid])
            try discardIfUnused(guid)
        }
    }

    /// Messages with the given tag, or every message with a tag or note, most recent first.
    public func savedMessages(tagID: Int64?, exportID: Int64?) throws -> [MessageHit] {
        try db.rows(
            """
            SELECT s.guid, s.conversation, s.sender, s.is_from_me, s.sent_at, s.date_text, s.body,
                   s.note,
                   (SELECT group_concat(tag_id) FROM message_tags WHERE message_guid = s.guid),
                   (SELECT m.conversation_id FROM messages m
                    JOIN conversations c ON c.id = m.conversation_id
                    WHERE m.guid = s.guid AND c.export_id = ?1 LIMIT 1)
            FROM saved_messages s
            WHERE ?2 IS NULL
               OR EXISTS (SELECT 1 FROM message_tags WHERE message_guid = s.guid AND tag_id = ?2)
            ORDER BY s.sent_at DESC, s.guid
            """, [exportID, tagID]
        ) {
            MessageHit(
                id: "s\($0.text(0))", guid: $0.text(0), conversationID: $0.optionalInt(9),
                conversation: $0.text(1), sender: $0.text(2), isFromMe: $0.bool(3),
                sentAt: $0.optionalText(4), dateText: $0.text(5), body: $0.text(6),
                snippet: $0.text(6), tagIDs: Self.ids($0.optionalText(8)), note: $0.text(7))
        }
    }

    public func savedMessageCount() throws -> Int {
        Int(try db.rows("SELECT count(*) FROM saved_messages") { $0.int(0) }[0])
    }

    public func detail(guid: String) throws -> MessageDetail? {
        let saved = try db.rows(
            """
            SELECT sender, date_text, body, note,
                   (SELECT group_concat(tag_id) FROM message_tags WHERE message_guid = guid)
            FROM saved_messages WHERE guid = ?
            """, [guid]
        ) {
            MessageDetail(
                guid: guid, sender: $0.text(0), dateText: $0.text(1), body: $0.text(2),
                tagIDs: Set(Self.ids($0.optionalText(4))), note: $0.text(3))
        }
        if let saved = saved.first { return saved }
        return try db.rows(
            "SELECT sender, date_text, body FROM messages WHERE guid = ? ORDER BY id DESC LIMIT 1",
            [guid]
        ) {
            MessageDetail(
                guid: guid, sender: $0.text(0), dateText: $0.text(1), body: $0.text(2), tagIDs: [],
                note: "")
        }.first
    }

    /// The tags of each tagged message in a transcript, keyed by message ID.
    public func tagsByMessage(conversationID: Int64) throws -> [String: [Int64]] {
        let rows = try db.rows(
            """
            SELECT mt.message_guid, mt.tag_id
            FROM message_tags mt JOIN tags t ON t.id = mt.tag_id
            WHERE mt.message_guid IN (SELECT guid FROM messages WHERE conversation_id = ?)
            ORDER BY t.name COLLATE NOCASE
            """, [conversationID]
        ) { ($0.text(0), $0.int(1)) }
        return Dictionary(grouping: rows, by: \.0).mapValues { $0.map(\.1) }
    }
}
