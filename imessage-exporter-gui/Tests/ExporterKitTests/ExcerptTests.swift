import Foundation
import Testing

@testable import ExporterKit

private func message(_ id: String, _ body: String) -> String {
    """
    <div class="message">
        <div class="received">
            <p>
                <span class="timestamp">
                    <a title="Reveal in Messages app" href="sms://open?message-guid=\(id)">Mar 08, 2023  3:26:40 PM</a>
                </span>
                <span class="sender">Jane</span>
            </p>
            <hr>
    <div class="message_part">
        <span class="bubble">\(body)</span>
        </div>
        </div>
    </div>

    """
}

private let transcript = "<html>\n<head>\n<style>\n.message {}\n</style>\n</head>\n<body>\n"
    + message("A", "one") + message("B", "two") + message("C", "<img src=\"attachments/1/5.jpg\">")
    + "\n<div class=\"announcement\"><p>Jane left.</p></div>\n"
    + message("D", "four") + message("E", "five") + "</body></html>"

@Suite struct TranscriptExcerptTests {
    @Test func keepsChosenMessagesAndMarksTheGaps() throws {
        let (html, count) = try TranscriptExcerpt.page(
            from: Data(transcript.utf8), guids: ["B", "C", "E"], source: "Jane.html",
            tags: ["B": [.init(name: "Money <1>", color: "#e0383e")]], notes: ["E": "Ask about this"])
        #expect(count == 3)
        #expect(TranscriptParser.messages(in: Data(html.utf8)).map(\.guid) == ["B", "C", "E"])
        #expect(html.contains(".message {}"))
        #expect(html.contains("EXCERPT"))
        #expect(html.contains("3 of the 5 messages in “Jane.html”"))
        // One before B, one between C and E, and none after E; announcements aren't counted
        #expect(html.components(separatedBy: "⋯ 1 message not included ⋯").count == 3)
        #expect(!html.contains("Jane left."))
        #expect(html.contains("Money &lt;1&gt;</span>") && html.contains("background: #e0383e"))
        #expect(html.contains("Note: Ask about this"))
        #expect(html.hasSuffix("</body></html>"))

        let all = try TranscriptExcerpt.page(from: Data(transcript.utf8), guids: ["A", "B", "C", "D", "E"], source: "a.html")
        #expect(!all.html.contains("not included"))
        #expect(throws: TranscriptExcerpt.Failure.nothingSelected) {
            try TranscriptExcerpt.page(from: Data(transcript.utf8), guids: ["Z"], source: "a.html")
        }
    }

    @Test func takesAttachmentsAlongWhenSavedElsewhere() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "excerpt-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let export = root.appending(path: "export")
        try FileManager.default.createDirectory(at: export.appending(path: "attachments/1"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appending(path: "elsewhere"), withIntermediateDirectories: true)
        let file = export.appending(path: "Jane.html")
        try Data(transcript.utf8).write(to: file)
        try Data("photo".utf8).write(to: export.appending(path: "attachments/1/5.jpg"))

        // Beside the transcript, its links already work
        let beside = try TranscriptExcerpt.export(from: file, guids: ["C"], to: export.appending(path: "Jane_excerpt.html"))
        #expect(beside.messages == 1 && beside.attachmentsCopied == 0)
        #expect(try String(contentsOf: beside.file, encoding: .utf8).contains("src=\"attachments/1/5.jpg\""))
        // The library and Combine Exports leave it out
        #expect(try Combiner.scan(export).files == ["Jane"])
        #expect(DerivedTranscript.isDerived("Jane_excerpt 2") && !DerivedTranscript.isDerived("Jane"))

        let moved = try TranscriptExcerpt.export(from: file, guids: ["C"], to: root.appending(path: "elsewhere/My pick.html"))
        #expect(moved.attachmentsCopied == 1 && moved.attachmentsMissing == 0)
        #expect(try String(contentsOf: moved.file, encoding: .utf8).contains("src=\"My%20pick_files/1/5.jpg\""))
        #expect(try String(contentsOf: root.appending(path: "elsewhere/My pick_files/1/5.jpg"), encoding: .utf8) == "photo")
    }
}
