import Foundation
import Testing

@testable import ExporterKit

private func messageHTML(
    guid: String, sender: String = "Jane Doe", sent: Bool = false, date: String = "Mar 08, 2023  3:26:40 PM",
    body: String, extra: String = ""
) -> String {
    """
    <div class="message">
        <div class="\(sent ? "sent iMessage" : "received")">
            <p>
                <span class="timestamp">
                    <a title="Reveal in Messages app" href="sms://open?message-guid=\(guid)">\(date)</a>
                </span>
                <span class="sender">\(sender)</span>
            </p>
            <hr>
    <div class="message_part">
        <span class="bubble">\(body)</span>
        </div>
    \(extra)
        </div>
    </div>

    """
}

private func page(_ messages: String...) -> Data {
    Data(("<html>\n<head>\n<style>\n.message {}\n</style>\n</head>\n<body>\n" + messages.joined() + "</body></html>").utf8)
}

@Suite struct TranscriptParserTests {
    @Test func readsMessageFields() {
        let messages = TranscriptParser.messages(
            in: page(messageHTML(guid: "A-1", sender: "Me", sent: true, body: "Here&apos;s the caf&#233; &amp; <b>bar</b>")))
        #expect(messages == [
            ParsedMessage(
                guid: "A-1", sender: "Me", isFromMe: true, dateText: "Mar 08, 2023 3:26:40 PM",
                sentAt: "2023-03-08T15:26:40", body: "Here's the café & bar")
        ])
    }

    @Test func nestedRepliesAndTapbacksBelongToTheirOwnMessages() {
        let reply = messageHTML(guid: "B-2", body: "the reply")
        let nested = "<div class=\"replies\"><div class=\"reply\" id=\"B-2\">\(reply)</div></div>"
        let tapbacks = "<div class=\"tapbacks\"><hr><p>Tapbacks:</p><div class=\"tapback\"><span class=\"tapback\"><b>Loved</b> by Sam</span></div></div>"
        let messages = TranscriptParser.messages(
            in: page(messageHTML(guid: "B-1", body: "the original", extra: tapbacks + nested + "<span>after</span>"), reply))
        #expect(messages.map(\.guid) == ["B-1", "B-2"])
        #expect(messages.map(\.body) == ["the original after", "the reply"])
    }

    @Test func announcementsAreNotMessageText() {
        let announcement = "<div class=\"announcement\">\n    <p><span class=\"timestamp\">x</span> Sam left the conversation.</p>\n</div>\n"
        let messages = TranscriptParser.messages(in: page(messageHTML(guid: "C-1", body: "hello"), announcement))
        #expect(messages.map(\.body) == ["hello"])
    }

    @Test func convertsDates() {
        #expect(TranscriptParser.sortableDate("Dec 31, 2020 12:00:05 AM") == "2020-12-31T00:00:05")
        #expect(TranscriptParser.sortableDate("Jan 01, 2021 12:30:00 PM") == "2021-01-01T12:30:00")
        #expect(TranscriptParser.sortableDate("yesterday") == nil)
    }
}

@Suite struct SearchQueryTests {
    @Test func quotesTermsSoSyntaxIsLiteral() {
        var query = SearchQuery(text: #"leas OR "the dog" - (x"#, exportID: 1)
        #expect(query.matchExpression == #""leas"* "OR"* "the dog" "(x"*"#)
        query.text = "  ?! "
        #expect(query.matchExpression == nil)
    }
}

@Suite struct LibraryTests {
    private func makeLibrary() throws -> (Library, URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: "lib-\(UUID().uuidString)")
        let export = root.appending(path: "export")
        try FileManager.default.createDirectory(at: export, withIntermediateDirectories: true)
        try page(
            messageHTML(guid: "G-1", body: "Can we talk about the lease?"),
            messageHTML(guid: "G-2", sender: "Me", sent: true, date: "Mar 09, 2023  9:00:00 AM", body: "I paid the deposit")
        ).write(to: export.appending(path: "Jane Doe (+15551111111).html"))
        try page(messageHTML(guid: "G-3", sender: "Sam Lee", body: "Lease signed!"))
            .write(to: export.appending(path: "Sam Lee.html"))
        try page().write(to: export.appending(path: "orphaned.html"))
        return (try Library(path: root.appending(path: "Library.sqlite")), export)
    }

    @Test func indexesAndSearches() async throws {
        let (library, folder) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        let export = try await library.addExport(path: folder.path)
        try await library.reindex(export) { _, _ in }

        let conversations = try await library.conversations(exportID: export.id)
        #expect(conversations.map(\.title) == ["Jane Doe (+15551111111)", "Sam Lee"])
        #expect(conversations[0].messageCount == 2)
        #expect(conversations[0].lastSentAt == "2023-03-09T09:00:00")

        var query = SearchQuery(text: "leas", exportID: export.id)
        query.sort = .oldest
        var results = try await library.search(query)
        #expect(results.total == 2)
        #expect(Set(results.hits.map(\.guid)) == ["G-1", "G-3"])
        #expect(results.hits[0].snippet.contains(SearchQuery.highlightStart))

        query.conversationID = conversations[1].id
        results = try await library.search(query)
        #expect(results.hits.map(\.guid) == ["G-3"])

        query = SearchQuery(text: "deposit", exportID: export.id)
        query.sender = .others
        #expect(try await library.search(query).total == 0)
        query.sender = .me
        #expect(try await library.search(query).total == 1)
    }

    @Test func groupsOfConversations() async throws {
        let (library, folder) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        let family = try await library.saveGroup(name: " Family ", color: "green", members: ["Sam Lee", "Gone"])
        #expect(try await library.groups() == [
            ConversationGroup(id: family, name: "Family", color: "green", members: ["Sam Lee", "Gone"])
        ])
        await #expect(throws: DatabaseError.self) {
            try await library.saveGroup(name: "family", color: "red", members: [])
        }
        try await library.setMember("Jane Doe (+15551111111)", of: family, on: true)
        try await library.setMember("Gone", of: family, on: false)
        try await library.saveGroup(name: "Work", color: "blue", members: ["Sam Lee"])
        #expect(try await library.groups().map(\.members) == [["Sam Lee", "Jane Doe (+15551111111)"], ["Sam Lee"]])
        try await library.saveGroup(id: family, name: "Relatives", color: "teal", members: ["Sam Lee"])
        #expect(try await library.groups().map(\.name) == ["Relatives", "Work"])
        try await library.deleteGroup(family)
        #expect(try await library.groups().map(\.name) == ["Work"])
    }

    @Test func totalsForEachConversation() async throws {
        let (library, folder) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: folder.appending(path: "attachments/1"), withIntermediateDirectories: true)
        try Data(count: 2_000).write(to: folder.appending(path: "attachments/1/a b.jpg"))
        let photo = "<img src=\"attachments/1/a%20b.jpg\" loading=\"lazy\"> <a href=\"https://example.com\">link</a>"
        try page(
            messageHTML(guid: "P-1", body: "one"),
            messageHTML(guid: "P-2", body: photo),
            messageHTML(guid: "P-3", sender: "Me", sent: true, date: "Apr 02, 2023  9:00:00 AM", body: "three!"),
            messageHTML(guid: "P-4", date: "Apr 02, 2023  9:05:00 AM", body: "<a href=\"attachments/1/missing.pdf\">file</a>")
        ).write(to: folder.appending(path: "Photos.html"))
        let export = try await library.addExport(path: folder.path)
        try await library.reindex(export) { _, _ in }

        let stats = try await library.stats(exportID: export.id)
        #expect(stats.map(\.title) == ["Jane Doe (+15551111111)", "Photos", "Sam Lee"])
        let photos = stats[1]
        #expect(photos.messages == 4 && photos.sent == 1 && photos.received == 3)
        #expect(photos.attachments == 2 && photos.attachmentBytes == 2_000)
        #expect(photos.bytes == 2_000 + photos.fileBytes && photos.fileBytes > 0)
        // "one", "link", "three!" and "file"
        #expect(photos.characters == 17 && photos.longestMessage == 6)
        #expect(photos.turns == 2 && photos.activeDays == 2)
        #expect(stats[0].turns == 1)

        // Searching by what a message is, with and without words
        var query = SearchQuery(text: "", exportID: export.id)
        #expect(try await library.search(query).total == 0)
        query.minLength = 6
        #expect(Set(try await library.search(query).hits.map(\.guid)) == ["P-3", "G-1", "G-2", "G-3"])
        query.sort = .longest
        #expect(try await library.search(query).hits.first?.guid == "G-1")
        query.conversationIDs = [photos.id, stats[2].id]
        #expect(Set(try await library.search(query).hits.map(\.guid)) == ["P-3", "G-3"])
        query.text = "lease"
        #expect(try await library.search(query).hits.map(\.guid) == ["G-3"])

        query = SearchQuery(text: "", exportID: export.id)
        query.hasAttachment = true
        #expect(Set(try await library.search(query).hits.map(\.guid)) == ["P-2", "P-4"])
        query.hasAttachment = false
        query.firstDay = "2023-04-01"
        #expect(try await library.search(query).total == 2)
        query.lastDay = "2023-04-01"
        #expect(try await library.search(query).total == 0)
        query.firstDay = nil
        query.lastDay = "2023-03-08"
        query.timeOfDay = .afternoon
        #expect(try await library.search(query).total == 4)
        query.timeOfDay = .night
        #expect(try await library.search(query).total == 0)
        query = SearchQuery(text: "", exportID: export.id)
        query.isSaved = true
        #expect(try await library.search(query).total == 0)
        let tag = try await library.createTag(name: "Keep", color: "red")
        try await library.setTag(tag, on: true, guids: ["P-1", "P-3"])
        #expect(Set(try await library.search(query).hits.map(\.guid)) == ["P-1", "P-3"])
        query.sender = .me
        #expect(try await library.search(query).hits.map(\.guid) == ["P-3"])
        query = SearchQuery(text: "", exportID: export.id)
        query.hasLink = true
        #expect(try await library.search(query).total == 0)

        let months = try await library.timeline(exportID: export.id)
        #expect(months.map(\.month) == ["2023-03", "2023-04"])
        #expect(months[0].sent == 1 && months[0].received == 4)
        #expect(try await library.timeline(exportID: export.id, conversationIDs: [photos.id]).map(\.received) == [2, 1])
    }

    @Test func reindexReadsOnlyChangedFilesAndForgetsDeletedOnes() async throws {
        let (library, folder) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        let export = try await library.addExport(path: folder.path)
        try await library.reindex(export) { _, _ in }

        let counts = Counter()
        try await library.reindex(export) { _, total in counts.set(total) }
        #expect(counts.value == 0)

        try FileManager.default.removeItem(at: folder.appending(path: "Sam Lee.html"))
        try await library.reindex(export) { _, _ in }
        #expect(try await library.conversations(exportID: export.id).count == 1)
        #expect(try await library.search(SearchQuery(text: "signed", exportID: export.id)).total == 0)
    }

    @Test func tagsAndNotesSurviveRemovingTheExport() async throws {
        let (library, folder) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        let export = try await library.addExport(path: folder.path)
        try await library.reindex(export) { _, _ in }

        let tag = try await library.createTag(name: "Money", color: "green")
        await #expect(throws: DatabaseError.self) { try await library.createTag(name: " money ", color: "red") }
        try await library.setTag(tag, on: true, guid: "G-2")
        try await library.setNote("Proof of payment", guid: "G-2")
        try await library.setNote("Follow up", guid: "G-1")

        #expect(try await library.tags().map(\.count) == [1])
        let conversation = try await library.conversations(exportID: export.id)[0]
        #expect(try await library.tagsByMessage(conversationID: conversation.id) == ["G-2": [tag]])
        #expect(try await library.search(SearchQuery(text: "deposit", exportID: export.id)).hits[0].tagIDs == [tag])

        try await library.removeExport(export.id)
        let saved = try await library.savedMessages(tagID: tag, exportID: nil)
        #expect(saved.map(\.body) == ["I paid the deposit"])
        #expect(saved[0].note == "Proof of payment")
        #expect(saved[0].conversationID == nil)
        #expect(try await library.savedMessageCount() == 2)

        // Clearing the last tag and note drops the saved copy
        try await library.setNote("", guid: "G-1")
        try await library.deleteTag(tag)
        #expect(try await library.savedMessages(tagID: nil, exportID: nil).map(\.guid) == ["G-2"])
        try await library.setNote("", guid: "G-2")
        #expect(try await library.savedMessageCount() == 0)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = -1
    var value: Int { lock.withLock { stored } }
    func set(_ new: Int) { lock.withLock { stored = max(stored, new) } }
}
