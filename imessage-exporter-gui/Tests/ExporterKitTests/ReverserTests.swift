import Foundation
import Testing

@testable import ExporterKit

private func bubble(_ side: String, _ sender: String, _ body: String) -> String {
    """
    <div class="message">
        <div class="\(side)">
            <p>
                <span class="timestamp">
                    <a title="Reveal in Messages app" href="sms://open?message-guid=\(body)">Mar 08, 2023  3:26:40 PM</a>
                </span>
                <span class="sender">\(sender)</span>
            </p>
            <hr>
    <div class="message_part">
        <span class="bubble">\(body)</span>
        </div>
        </div>
    </div>

    """
}

private func page(_ blocks: String...) -> String {
    "<html>\n<head>\n<style>\n.sent {} .received {}\n</style>\n</head>\n<body>\n" + blocks.joined() + "</body></html>"
}

@Suite struct TranscriptReverserTests {
    @Test func swapsSidesAndSaysSo() throws {
        let original = page(
            bubble("sent iMessage", "Me", "one"), bubble("received", "Jane Doe", "two"),
            bubble("sent SMS digital_touch_bubble", "Me", "three"), bubble("received digital_touch_bubble", "Jane Doe", "four"))
        let reversed = try TranscriptReverser.reversed(original, myName: "Nick <H>", source: "Jane & Co.html")

        let messages = TranscriptParser.messages(in: Data(reversed.utf8))
        #expect(messages.map(\.body) == ["one", "two", "three", "four"])
        #expect(messages.map(\.isFromMe) == [false, true, false, true])
        #expect(messages.map(\.sender) == ["Nick <H>", "Jane Doe", "Nick <H>", "Jane Doe"])
        #expect(reversed.contains("<div class=\"received digital_touch_bubble\">"))
        #expect(reversed.contains("<div class=\"sent iMessage digital_touch_bubble\">"))
        // The style sheet is left alone
        #expect(reversed.contains(".sent {} .received {}"))

        // The notice comes before the first message
        let notice = try #require(reversed.range(of: "REVERSED VERSION"))
        #expect(notice.lowerBound < reversed.range(of: "<div class=\"message\">")!.lowerBound)
        #expect(reversed.contains("every bubble on the right is blue"))
        #expect(reversed.contains("Read by you after 5 seconds"))
        #expect(reversed.contains("Made from “Jane &amp; Co.html”"))
        #expect(reversed.contains("labelled “Nick &lt;H&gt;” here"))

        // Without a name, “Me” stays
        let unnamed = try TranscriptReverser.reversed(original, myName: " ", source: "a.html")
        #expect(TranscriptParser.messages(in: Data(unnamed.utf8)).first?.sender == "Me")
        #expect(!unnamed.contains("labelled “Me” in the original"))
    }

    @Test func refusesGroupChats() {
        let group = page(bubble("received", "Jane Doe", "one"), bubble("sent iMessage", "Me", "two"), bubble("received", "Sam Lee", "three"))
        #expect(throws: TranscriptReverser.Failure.groupChat(people: 2)) {
            try TranscriptReverser.reversed(group, myName: "", source: "a.html")
        }
        #expect(throws: TranscriptReverser.Failure.notATranscript) {
            try TranscriptReverser.reversed("hello", myName: "", source: "a.html")
        }
    }

    @Test func savesBesideTheOriginalAndStaysOutOfTheWay() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "reverse-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "Jane Doe (+15551111111).html")
        let original = page(bubble("sent iMessage", "Me", "one"), bubble("received", "Jane Doe", "two"))
        try Data(original.utf8).write(to: file)

        let copy = try TranscriptReverser.export(file, myName: "")
        #expect(copy.lastPathComponent == "Jane Doe (+15551111111)_reversed.html")
        #expect(TranscriptReverser.isReversed(copy) && !TranscriptReverser.isReversed(file))
        #expect(try String(contentsOf: file, encoding: .utf8) == original)
        // Combine Exports does not treat the copy as another conversation
        #expect(try Combiner.scan(folder).files == ["Jane Doe (+15551111111)"])
    }
}
