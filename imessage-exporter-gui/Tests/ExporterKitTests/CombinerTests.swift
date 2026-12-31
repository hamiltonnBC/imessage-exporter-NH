import Foundation
import Testing

@testable import ExporterKit

/// A message as exports have written it since mid-2025, with an ID.
private func message(_ id: String, _ date: String, _ body: String, sent: Bool = false) -> String {
    """
    <div class="message">
        <div class="\(sent ? "sent iMessage" : "received")">
            <p>
                <span class="timestamp">
                    <a title="Reveal in Messages app" href="sms://open?message-guid=\(id)">\(date)</a>
                </span>
                <span class="sender">\(sent ? "Me" : "Jane")</span>
            </p>
            <hr>
    <div class="message_part">
        <span class="bubble">\(body)</span>
        </div>
        </div>
    </div>

    """
}

/// A message as older exports wrote it, without an ID.
private func oldMessage(_ date: String, _ body: String, sent: Bool = false, read: String = "") -> String {
    """
    <div class="message">
    <div class="\(sent ? "sent iMessage" : "received")">
    <p><span class="timestamp">\(date)\(read)</span>
    <span class="sender">\(sent ? "Me" : "+15551111111")</span></p>
    <hr><div class="message_part">
    <span class="bubble">\(body)</span>
    </div>
    </div>
    </div>

    """
}

private func page(_ blocks: [String], style: String = "new") -> String {
    "<html>\n<head>\n<style>\n.\(style) {}\n</style>\n</head>\n<body>\n" + blocks.joined() + "</body></html>"
}

/// A folder of exports that is deleted when the test ends.
private final class Exports {
    let root = FileManager.default.temporaryDirectory.appending(path: "combine-\(UUID().uuidString)")

    deinit { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    func write(_ text: String, to path: String) throws -> URL {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    func source(_ name: String) throws -> CombineSource { try Combiner.scan(root.appending(path: name)) }

    func read(_ path: String) throws -> String {
        try String(contentsOf: root.appending(path: path), encoding: .utf8)
    }

    func combine(
        _ names: [String], options: CombineOptions = .init(), contacts: [String: ContactMatch] = [:]
    ) throws -> (plan: CombinePlan, result: CombineResult) {
        let plan = Combiner.plan(sources: try names.map(source), options: options, contacts: contacts)
        return (plan, try Combiner.run(plan, into: root.appending(path: "out"), options: options))
    }
}

private func bodies(_ html: String) -> [String] {
    TranscriptParser.messages(in: Data(html.utf8)).map(\.body)
}

@Suite struct CombinerTests {
    @Test func keepsEachMessageOnceInDateOrder() throws {
        let exports = Exports()
        try exports.write(page([
            message("A", "Jan 01, 2023  9:00:00 AM", "one"),
            message("B", "Jun 01, 2023  9:00:00 AM", "two"),
            message("C", "Jun 20, 2023  9:00:00 AM", "three"),
        ], style: "old"), to: "2023-06/+15551111111.html")
        try exports.write(page([
            message("B", "Jun 01, 2023  9:00:00 AM", "two, with a reaction"),
            message("C", "Jun 20, 2023  9:00:00 AM", "three"),
            message("D", "Dec 01, 2023  1:00:00 PM", "four", sent: true),
        ]), to: "2023-12/+15551111111.html")

        // The order the folders are given in does not matter
        let (plan, result) = try exports.combine(["2023-12", "2023-06"])
        #expect(plan.sources.map(\.name) == ["2023-06", "2023-12"])
        #expect(result.conversations == 1)
        #expect(result.messages == 4)
        #expect(result.duplicatesRemoved == 2)

        let combined = try exports.read("out/+15551111111.html")
        // A repeated message comes from the newer export, and so does the page's style
        #expect(bodies(combined) == ["one", "two, with a reaction", "three", "four"])
        #expect(combined.contains(".new {}") && !combined.contains(".old {}"))
        #expect(combined.components(separatedBy: "</body></html>").count == 2)
        #expect(combined.hasSuffix("</body></html>"))
    }

    @Test func matchesOldMessagesByTimeAndText() throws {
        let exports = Exports()
        try exports.write(page([
            oldMessage("Jan 01, 2023  9:00:00 AM", "one"),
            oldMessage("Jun 01, 2023  9:00:00 AM", "Ok", sent: true),
            oldMessage("Jun 01, 2023  9:00:00 AM", "Ok", sent: true),
            oldMessage("Jun 02, 2023  9:00:00 AM", "same words"),
            "\n<div class =\"announcement\"><p><span class=\"timestamp\">Jun 03, 2023  9:00:00 AM</span> Jane left.</p></div>\n",
        ]), to: "a/+15551111111.html")
        try exports.write(page([
            // Read later, so the timestamp has more in it
            oldMessage("Jun 01, 2023  9:00:00 AM", "Ok", sent: true, read: " (Read by them after 5 seconds)"),
            oldMessage("Jun 01, 2023  9:00:00 AM", "Ok", sent: true),
            oldMessage("Jun 02, 2023  9:00:00 AM", "same words"),
            "\n<div class =\"announcement\"><p><span class=\"timestamp\">Jun 03, 2023  9:00:00 AM</span> Jane left.</p></div>\n",
            // The same words from the other person are another message
            oldMessage("Jun 02, 2023  9:00:00 AM", "same words", sent: true),
            oldMessage("Jul 01, 2023  9:00:00 AM", "new"),
        ]), to: "b/+15551111111.html")

        let result = try exports.combine(["a", "b"]).result
        let combined = try exports.read("out/+15551111111.html")
        #expect(bodies(combined) == ["one", "Ok", "Ok", "same words", "same words", "new"])
        #expect(result.messages == 6)
        #expect(result.duplicatesRemoved == 4)
        #expect(combined.components(separatedBy: "Jane left.").count == 2)

        // Every old message now has an ID of its own, and its date still reads as a date
        let messages = TranscriptParser.messages(in: Data(combined.utf8))
        #expect(Set(messages.map(\.guid)).count == 6)
        #expect(messages.allSatisfy { $0.guid.hasPrefix("legacy-") && $0.sentAt != nil })
        #expect(combined.contains("AM</a> (Read by them after 5 seconds)</span>"))
    }

    @Test func combiningAgainChangesNothing() throws {
        let exports = Exports()
        let old = [oldMessage("Jan 01, 2023  9:00:00 AM", "one"), oldMessage("Jun 01, 2023  9:00:00 AM", "two")]
        try exports.write(page(old), to: "a/+15551111111.html")
        try exports.write(page([old[1], message("C", "Jul 01, 2023  9:00:00 AM", "three")]), to: "b/+15551111111.html")
        _ = try exports.combine(["a", "b"])
        let first = try exports.read("out/+15551111111.html")
        #expect(bodies(first) == ["one", "two", "three"])

        // The combined folder and a newer export that repeats its last two messages, now with IDs
        try exports.write(page([
            message("B", "Jun 01, 2023  9:00:00 AM", "two"),
            message("C", "Jul 01, 2023  9:00:00 AM", "three"),
            message("D", "Aug 01, 2023  9:00:00 AM", "four"),
        ]), to: "c/+15551111111.html")
        let plan = Combiner.plan(sources: [try exports.source("out"), try exports.source("c")], options: .init(), contacts: [:])
        #expect(plan.sources.first?.isCombined == true)
        let result = try Combiner.run(plan, into: exports.root.appending(path: "out2"), options: .init())
        #expect(bodies(try exports.read("out2/+15551111111.html")) == ["one", "two", "three", "four"])
        #expect(result.duplicatesRemoved == 2)
    }

    @Test func namesFilesAfterContacts() throws {
        let exports = Exports()
        let empty = page([])
        for file in ["+15551111111", "+15552222222", "sam@example.com", "+15559999999",
            "+15551111111, sam@example.com", "Trip - 4"]
        {
            try exports.write(empty, to: "a/\(file).html")
        }
        for file in ["Jane Doe (+15551111111)", "Trip - 9", "Other - 2", "Other - 3", "Jane Doe, Sam_Lee - 7"] {
            try exports.write(empty, to: "b/\(file).html")
        }
        let sources = [try exports.source("a"), try exports.source("b")]
        #expect(Combiner.addresses(in: sources) == ["+15551111111", "+15552222222", "+15559999999", "sam@example.com"])

        let contacts = [
            "+15551111111": ContactMatch(name: "Jane Doe", record: "0"),
            "+15552222222": ContactMatch(name: "Jane Doe", record: "1"),
            "sam@example.com": ContactMatch(name: "Sam/Lee", record: "0"),
        ]
        var plan = Combiner.plan(sources: sources, options: .init(), contacts: contacts)
        #expect(plan.items.map(\.name) == [
            "+15559999999",
            // Two people with one name stay apart
            "Jane Doe (+15551111111)", "Jane Doe (+15552222222)",
            // An export named after contacts numbers its unnamed groups
            "Jane Doe, Sam_Lee - 7",
            // Both in one export, so two chats
            "Other - 2", "Other - 3",
            "Sam_Lee (sam@example.com)",
            "Trip - 9",
        ])
        let jane = try #require(plan.items.first { $0.name == "Jane Doe (+15551111111)" })
        #expect(jane.parts.map(\.file) == ["+15551111111", "Jane Doe (+15551111111)"])
        // The same number is certain; a group whose number changed is a judgement
        #expect(jane.renamed && !jane.joined)
        let trip = try #require(plan.items.first { $0.name == "Trip - 9" })
        #expect(trip.parts.count == 2 && trip.joined)
        #expect(plan.items.first { $0.name == "+15559999999" }?.renamed == false)

        var options = CombineOptions()
        options.joinSamePerson = true
        options.joinRenumberedGroups = false
        plan = Combiner.plan(sources: sources, options: options, contacts: contacts)
        #expect(plan.items.map(\.name).contains("Jane Doe (+15551111111, sam@example.com)"))
        #expect(plan.items.map(\.name).contains("Trip - 4"))
        // What an earlier combine named a file still leads back to the same people
        #expect(Combiner.addresses(inName: "Jane Doe (+15551111111, sam@example.com)") == ["+15551111111", "sam@example.com"])
        #expect(Combiner.addresses(inName: "Trip (2024)") == [])

        options.useContactNames = false
        plan = Combiner.plan(sources: sources, options: options, contacts: contacts)
        #expect(plan.items.map(\.name).contains("+15552222222"))
        #expect(plan.items.map(\.name).contains("sam@example.com"))
    }

    @Test func copiesAttachmentsWithoutMixingExports() throws {
        let exports = Exports()
        func photo(_ id: String, _ date: String) -> String {
            message(id, date, "<img src=\"attachments/1/5.jpg\" loading=\"lazy\"><a href=\"attachments/1/a &amp; b.pdf\">file</a>")
        }
        try exports.write(page([photo("A", "Jan 01, 2023  9:00:00 AM"), photo("B", "Jun 01, 2023  9:00:00 AM")]), to: "My Export/+15551111111.html")
        try exports.write("old five", to: "My Export/attachments/1/5.jpg")
        try exports.write("old pdf", to: "My Export/attachments/1/a & b.pdf")
        try exports.write("never linked", to: "My Export/attachments/1/6.jpg")
        try exports.write(page([photo("B", "Jun 01, 2023  9:00:00 AM"), photo("C", "Dec 01, 2023  9:00:00 AM")]), to: "new/+15551111111.html")
        try exports.write("new five", to: "new/attachments/1/5.jpg")

        let result = try exports.combine(["My Export", "new"]).result
        // The same path in two exports is two different files
        #expect(try exports.read("out/attachments/My_Export/1/5.jpg") == "old five")
        #expect(try exports.read("out/attachments/My_Export/1/a & b.pdf") == "old pdf")
        #expect(try exports.read("out/attachments/new/1/5.jpg") == "new five")
        #expect(!FileManager.default.fileExists(atPath: exports.root.appending(path: "out/attachments/My_Export/1/6.jpg").path))
        #expect(result.attachmentsCopied == 3)
        #expect(result.attachmentsMissing == 1)
        let combined = try exports.read("out/+15551111111.html")
        #expect(combined.components(separatedBy: "src=\"attachments/My_Export/1/5.jpg\"").count == 2)
        #expect(combined.components(separatedBy: "src=\"attachments/new/1/5.jpg\"").count == 3)
        #expect(combined.contains("href=\"attachments/My_Export/1/a &amp; b.pdf\""))

        // A combined folder keeps its layout when it is combined again
        try exports.write(page([photo("D", "Feb 01, 2024  9:00:00 AM")]), to: "My Export 2/+15551111111.html")
        try exports.write("newest five", to: "My Export 2/attachments/1/5.jpg")
        let plan = Combiner.plan(sources: [try exports.source("out"), try exports.source("My Export 2")], options: .init(), contacts: [:])
        _ = try Combiner.run(plan, into: exports.root.appending(path: "out2"), options: .init())
        #expect(try exports.read("out2/attachments/My_Export/1/5.jpg") == "old five")
        #expect(try exports.read("out2/attachments/new/1/5.jpg") == "new five")
        #expect(try exports.read("out2/attachments/My_Export_2/1/5.jpg") == "newest five")

        // Without copying, links lead to the original folders
        var options = CombineOptions()
        options.copyAttachments = false
        let linked = Combiner.plan(sources: [try exports.source("My Export")], options: options, contacts: [:])
        let untouched = try Combiner.run(linked, into: exports.root.appending(path: "out3"), options: options)
        #expect(untouched.attachmentsCopied == 0)
        let folder = exports.root.appending(path: "My Export/attachments").path(percentEncoded: true)
        #expect(try exports.read("out3/+15551111111.html").contains("src=\"\(folder)/1/5.jpg\""))
        #expect(folder.contains("My%20Export"))
    }

    @Test func refusesToWriteIntoAFolderWithFiles() throws {
        let exports = Exports()
        try exports.write(page([]), to: "a/+15551111111.html")
        try exports.write("mine", to: "out/notes.txt")
        #expect(throws: CombineError.destinationNotEmpty("out")) { try exports.combine(["a"]) }
        #expect(try exports.read("out/notes.txt") == "mine")
        #expect(throws: CombineError.noTranscripts("out")) { try exports.source("out") }
    }

    @Test func readsContactLookupOutput() {
        #expect(ContactLookup.parse("+1555\t3\tJane Doe\nsam@example.com\t\tSam Lee\nbroken line\n") == [
            "+1555": ContactMatch(name: "Jane Doe", record: "3"),
            "sam@example.com": ContactMatch(name: "Sam Lee", record: nil),
        ])
    }
}
