import Foundation

/// One message read from an exported HTML transcript.
public struct ParsedMessage: Equatable, Sendable {
    public var guid: String
    public var sender: String
    public var isFromMe: Bool
    /// The date as the transcript shows it, such as `Mar 08, 2023  3:26:40 PM`.
    public var dateText: String
    /// The same date as `2023-03-08T15:26:40`, which sorts correctly as text. It has no time
    /// zone: like the transcript, it is in the zone of the Mac that made the export.
    public var sentAt: String?
    /// The message's text without markup.
    public var body: String
    /// The photos, videos and other files in the message, as the transcript links to them.
    public var attachments: [String] = []
    /// The size of those files on disk, where they could be found.
    public var attachmentBytes = 0
}

/// Reads messages from the HTML that `imessage-exporter` writes.
///
/// The exporter starts every message on its own line with `<div class="message"`, and puts the
/// message's ID in a link in its header. A reply appears twice: on its own line, and inside the
/// message it answers. Only the first form is read, so each message is found once.
public enum TranscriptParser {
    public static func messages(in data: Data) -> [ParsedMessage] {
        let marker = Data("\n<div class=\"message\"".utf8)
        var starts: [Data.Index] = []
        var searchFrom = data.startIndex
        while let found = data.range(of: marker, in: searchFrom..<data.endIndex) {
            starts.append(found.lowerBound + 1)
            searchFrom = found.upperBound
        }

        var seen = Set<String>()
        var messages: [ParsedMessage] = []
        messages.reserveCapacity(starts.count)
        for (index, start) in starts.enumerated() {
            let end = index + 1 < starts.count ? starts[index + 1] : data.endIndex
            let block = String(decoding: data[start..<end], as: UTF8.self)
            if let message = message(in: block), seen.insert(message.guid).inserted {
                messages.append(message)
            }
        }
        return messages
    }

    static func message(in block: String) -> ParsedMessage? {
        var block = Substring(block)
        // An announcement, such as someone leaving a group, is not part of the message before it
        // Older exports wrote it with a space before the equals sign
        for marker in ["\n<div class=\"announcement\">", "\n<div class =\"announcement\">"] {
            if let announcement = block.range(of: marker) { block = block[..<announcement.lowerBound] }
        }
        guard let guid = text(in: block, after: "message-guid=", before: "\""),
            let link = block.range(of: "message-guid="),
            let dateText = text(in: block[link.upperBound...], after: ">", before: "</a>"),
            let sender = text(in: block, after: "<span class=\"sender\">", before: "</span>"),
            let header = block.range(of: "</p>")
        else { return nil }

        var content = block[header.upperBound...]
        if content.contains("<div class=\"replies\">") || content.contains("<div class=\"tapbacks\">") {
            content = Substring(removingDivs(from: content, classes: ["replies", "tapbacks"]))
        }
        let body = plainText(content)
            .replacingOccurrences(of: "This message responded to an earlier message.", with: "")
            .trimmingCharacters(in: .whitespaces)

        let date = dateText.trimmingCharacters(in: .whitespacesAndNewlines)
        return ParsedMessage(
            guid: decodingEntities(guid),
            sender: plainText(sender),
            isFromMe: block.prefix(120).contains("<div class=\"sent"),
            dateText: date.split(separator: " ").joined(separator: " "),
            sentAt: sortableDate(date),
            body: body,
            attachments: attachments(in: content))
    }

    /// The files a message's content shows or links to, leaving out web links.
    static func attachments(in content: Substring) -> [String] {
        var found: [String] = []
        var rest = content
        while let quote = rest.range(of: "=\"") {
            let name = rest[..<quote.lowerBound].suffix(4)
            rest = rest[quote.upperBound...]
            guard name.hasSuffix("src") || name.hasSuffix("href"), let end = rest.firstIndex(of: "\"") else { continue }
            let link = decodingEntities(rest[..<end])
            rest = rest[end...]
            let isFile = link.hasPrefix("attachments/") || link.hasPrefix("/") || link.hasPrefix("~")
                || link.hasPrefix("file:")
            if isFile, !found.contains(link) { found.append(link) }
        }
        return found
    }

    /// Where a transcript's link to a file leads, for a transcript in `folder`.
    static func file(for link: String, in folder: URL) -> URL {
        let path = link.removingPercentEncoding ?? link
        if path.hasPrefix("file:") { return URL(string: link) ?? URL(filePath: path) }
        if path.hasPrefix("/") { return URL(filePath: path) }
        if path.hasPrefix("~") { return URL(filePath: (path as NSString).expandingTildeInPath) }
        return folder.appending(path: path)
    }

    static func text(in text: Substring, after start: String, before end: String) -> Substring? {
        guard let open = text.range(of: start),
            let close = text.range(of: end, range: open.upperBound..<text.endIndex)
        else { return nil }
        return text[open.upperBound..<close.lowerBound]
    }

    /// Remove every `<div class="…">` of the given classes, with everything inside it.
    static func removingDivs(from text: Substring, classes: [String]) -> String {
        var kept = ""
        var rest = text
        while true {
            let opening = classes
                .compactMap { rest.range(of: "<div class=\"\($0)\">") }
                .min { $0.lowerBound < $1.lowerBound }
            guard let opening else { return kept + rest }
            kept += rest[..<opening.lowerBound]

            var depth = 1
            var cursor = opening.upperBound
            while depth > 0 {
                guard let close = rest.range(of: "</div>", range: cursor..<rest.endIndex) else {
                    return kept
                }
                if let open = rest.range(of: "<div", range: cursor..<close.lowerBound) {
                    depth += 1
                    cursor = open.upperBound
                } else {
                    depth -= 1
                    cursor = close.upperBound
                }
            }
            rest = rest[cursor...]
        }
    }

    /// Drop tags, decode entities, and collapse runs of white space.
    static func plainText(_ html: Substring) -> String {
        var text = ""
        var inTag = false
        for character in html {
            switch character {
            case "<":
                inTag = true
                text.append(" ")
            case ">" where inTag: inTag = false
            default: if !inTag { text.append(character) }
            }
        }
        return decodingEntities(Substring(text))
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private static let entities: [Substring: Character] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
    ]

    static func decodingEntities(_ text: Substring) -> String {
        guard text.contains("&") else { return String(text) }
        var result = ""
        var rest = text
        while let ampersand = rest.firstIndex(of: "&") {
            result += rest[..<ampersand]
            let after = rest[rest.index(after: ampersand)...]
            guard let semicolon = after.prefix(10).firstIndex(of: ";") else {
                result.append("&")
                rest = after
                continue
            }
            let name = after[..<semicolon]
            var decoded = entities[name]
            if decoded == nil, name.hasPrefix("#") {
                let digits = name.dropFirst()
                let code = digits.hasPrefix("x") || digits.hasPrefix("X")
                    ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                decoded = code.flatMap(Unicode.Scalar.init).map(Character.init)
            }
            if let decoded {
                result.append(decoded)
                rest = after[after.index(after: semicolon)...]
            } else {
                result.append("&")
                rest = after
            }
        }
        return result + rest
    }

    private static let months = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
    ]

    /// Turn `Mar 08, 2023  3:26:40 PM` into `2023-03-08T15:26:40`.
    static func sortableDate(_ text: String) -> String? {
        let parts = text.split { " ,:".contains($0) }
        guard parts.count == 7,
            let month = months.firstIndex(of: String(parts[0])),
            let day = Int(parts[1]), let year = Int(parts[2]),
            let hour12 = Int(parts[3]), let minute = Int(parts[4]), let second = Int(parts[5]),
            parts[6] == "AM" || parts[6] == "PM"
        else { return nil }
        let hour = hour12 % 12 + (parts[6] == "PM" ? 12 : 0)
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d", year, month + 1, day, hour, minute, second)
    }
}
