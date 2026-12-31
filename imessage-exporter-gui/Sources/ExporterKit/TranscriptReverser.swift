import Foundation

/// Writes a copy of a one-to-one transcript with the two sides swapped, so it reads as it
/// would on the other person's phone.
public enum TranscriptReverser {
    /// What the copy's name ends in, before `.html`. The library and Combine Exports skip
    /// such files, since they repeat the messages of the file beside them.
    public static let suffix = "_reversed"

    public enum Failure: LocalizedError, Equatable {
        case groupChat(people: Int)
        case notATranscript

        public var errorDescription: String? {
            switch self {
            case .groupChat(let people):
                "This conversation has \(people) other people in it. Only a conversation with one other person can be reversed."
            case .notATranscript:
                "This file is not an HTML transcript."
            }
        }
    }

    public static func isReversed(_ file: URL) -> Bool {
        file.deletingPathExtension().lastPathComponent.hasSuffix(suffix)
    }

    /// Where the reversed copy of `file` goes: beside it, as `<name>_reversed.html`.
    public static func destination(for file: URL) -> URL {
        file.deletingLastPathComponent()
            .appending(path: file.deletingPathExtension().lastPathComponent + suffix + ".html")
    }

    /// The names on the messages that were received, stopping once there are more than `limit`.
    /// A reply shown inside another message is not counted, only the reply on its own line.
    public static func otherSenders(in html: String, limit: Int = 1) -> Set<String> {
        let pattern = #"^<div class="message"[^>]*>\s*<div class="received[^"]*">\s*<p>.*?<span class="sender">(.*?)</span>"#
        guard let regex = try? NSRegularExpression(
            pattern: pattern, options: [.dotMatchesLineSeparators, .anchorsMatchLines])
        else {
            return []
        }
        var senders = Set<String>()
        let text = html as NSString
        regex.enumerateMatches(in: html, range: NSRange(location: 0, length: text.length)) { match, _, stop in
            guard let match else { return }
            senders.insert(text.substring(with: match.range(at: 1)))
            if senders.count > limit { stop.pointee = true }
        }
        return senders
    }

    /// Swap the sides of every message and put a notice at the top of the page.
    ///
    /// `myName` replaces `Me` on the messages that move to the left; when empty, `Me` stays.
    public static func reversed(_ html: String, myName: String, source: String, date: Date = Date()) throws -> String {
        let people = otherSenders(in: html)
        if people.count > 1 { throw Failure.groupChat(people: people.count) }

        var page = html
        // Received first, under a stand-in, so the two swaps don't undo each other
        page = page.replacingOccurrences(of: "<div class=\"received", with: "<div class=\"\u{1}")
        page = page.replacingOccurrences(
            of: #"<div class="sent[^"]*?( digital_touch_bubble)?">"#, with: "<div class=\"received$1\">",
            options: .regularExpression)
        page = page.replacingOccurrences(of: "<div class=\"\u{1}", with: "<div class=\"sent iMessage")

        let name = myName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty {
            page = page.replacingOccurrences(
                of: "<span class=\"sender\">Me</span>", with: "<span class=\"sender\">\(escaped(name))</span>")
        }
        guard let body = page.range(of: "<body>") else { throw Failure.notATranscript }
        page.insert(contentsOf: notice(myName: name, source: source, date: date), at: body.upperBound)
        return page
    }

    /// Write the reversed copy of `file` beside it and return where it went.
    public static func export(_ file: URL, myName: String) throws -> URL {
        let html = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        let destination = destination(for: file)
        try Data(try reversed(html, myName: myName, source: file.lastPathComponent).utf8)
            .write(to: destination, options: .atomic)
        return destination
    }

    static func notice(myName: String, source: String, date: Date) -> String {
        let made = date.formatted(date: .abbreviated, time: .shortened)
        let renamed = myName.isEmpty
            ? "" : "<li>Messages labelled “Me” in the original are labelled “\(escaped(myName))” here.</li>"
        return """

            <div class="reversed-notice" style="margin: 12px auto 20px; max-width: 720px; padding: 14px 18px; \
            border: 2px solid #c0392b; border-radius: 10px; background: #fdf3f2; color: #1d1d1f; \
            font: 14px/1.45 -apple-system, Helvetica, sans-serif;">
            <div style="font-size: 20px; font-weight: 700; letter-spacing: 0.04em; color: #c0392b;">REVERSED VERSION</div>
            <p style="margin: 6px 0;">The two sides of this conversation are swapped. Messages the original owner sent \
            are on the left, and messages they received are on the right. The words, names, dates and order are unchanged.</p>
            <ul style="margin: 6px 0; padding-left: 20px;">
            <li>Colour: every bubble on the right is blue. The original does not record whether received messages \
            were iMessage or SMS.</li>
            <li>Small text stays as written: lines such as “Read by you after 5 seconds” and reactions were not \
            rewritten, so they still read from the original owner’s point of view.</li>
            \(renamed)
            </ul>
            <p style="margin: 6px 0; color: #6e6e73;">Made from “\(escaped(source))” on \(escaped(made)).</p>
            </div>

            """
    }

    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
