import Foundation

/// Files the app writes from a transcript: reversed copies and excerpts. They repeat messages
/// of the transcript they came from, so the library and Combine Exports leave them out.
public enum DerivedTranscript {
    /// Whether a file name, without `.html`, is one the app gives a derived copy.
    public static func isDerived(_ name: String) -> Bool {
        name.hasSuffix(TranscriptReverser.suffix) || name.contains(TranscriptExcerpt.suffix)
    }
}

/// Writes chosen messages of a transcript to a new page that looks like the original.
public enum TranscriptExcerpt {
    /// What an excerpt's default name ends in, before `.html`.
    public static let suffix = "_excerpt"

    /// A tag to show on a message: its name and CSS colour.
    public struct Label: Equatable, Sendable {
        public var name: String
        public var color: String

        public init(name: String, color: String) {
            self.name = name
            self.color = color
        }
    }

    public struct Result: Equatable, Sendable {
        public var file: URL
        public var messages = 0
        public var attachmentsCopied = 0
        public var attachmentsMissing = 0
    }

    public enum Failure: LocalizedError, Equatable {
        case nothingSelected

        public var errorDescription: String? {
            "None of the selected messages are in this file."
        }
    }

    /// The page for the messages with the given IDs, in their original order. A line marks each
    /// place where messages were left out, so an excerpt can't pass for the whole conversation.
    public static func page(
        from data: Data, guids: Set<String>, source: String, tags: [String: [Label]] = [:],
        notes: [String: String] = [:], date: Date = Date()
    ) throws -> (html: String, messages: Int) {
        let pieces = Combiner.split(data)
        var body = ""
        var kept = 0, total = 0, skipped = 0
        for raw in pieces.blocks {
            var text = String(decoding: raw, as: UTF8.self)
            guard text.hasPrefix("<div class=\"message\"") else { continue }
            total += 1
            let guid = TranscriptParser.text(in: Substring(text), after: "message-guid=", before: "\"")
                .map(TranscriptParser.decodingEntities)
            guard let guid, guids.contains(guid) else {
                skipped += 1
                continue
            }
            if skipped > 0 { body += gap(skipped) }
            skipped = 0
            kept += 1
            let extras = labels(tags[guid] ?? []) + note(notes[guid] ?? "")
            if !extras.isEmpty, let header = text.range(of: "</p>") {
                text.insert(contentsOf: "\n" + extras, at: header.upperBound)
            }
            body += text.hasSuffix("\n") ? text : text + "\n"
        }
        guard kept > 0 else { throw Failure.nothingSelected }
        if skipped > 0 { body += gap(skipped) }
        let header = String(decoding: pieces.header, as: UTF8.self)
        return (header + notice(kept: kept, total: total, source: source, date: date) + body + "</body></html>", kept)
    }

    /// Write the excerpt to `destination`. Saved outside the transcript's folder, it gets its
    /// attachments in a `<name>_files` folder beside it, so it can be moved or sent on its own.
    public static func export(
        from file: URL, guids: Set<String>, to destination: URL, tags: [String: [Label]] = [:],
        notes: [String: String] = [:]
    ) throws -> Result {
        let files = FileManager.default
        var (html, messages) = try page(
            from: Data(contentsOf: file), guids: guids, source: file.lastPathComponent, tags: tags, notes: notes)
        var result = Result(file: destination, messages: messages)

        let sourceFolder = file.deletingLastPathComponent().standardizedFileURL
        let folder = destination.deletingLastPathComponent().standardizedFileURL
        if folder != sourceFolder {
            let name = destination.deletingPathExtension().lastPathComponent + "_files"
            var copied = Set<String>()
            // The folder's name goes in a link, so it is written as a link needs it
            let prefix = (name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name)
                .replacingOccurrences(of: "&", with: "&amp;") + "/"
            html = Combiner.rewritingAttachments(in: html, prefix: prefix) { path in
                guard !path.components(separatedBy: "/").contains(".."), copied.insert(path).inserted else { return }
                let to = folder.appending(path: name).appending(path: path)
                do {
                    try files.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try files.copyItem(at: sourceFolder.appending(path: "attachments/" + path), to: to)
                    result.attachmentsCopied += 1
                } catch {
                    result.attachmentsMissing += 1
                }
            }
        }
        try Data(html.utf8).write(to: destination, options: .atomic)
        return result
    }

    static func gap(_ count: Int) -> String {
        """
        <div class="excerpt-gap" style="clear: both; margin: 14px auto; text-align: center; color: #6e6e73; \
        font: 13px -apple-system, Helvetica, sans-serif;">⋯ \(count.formatted()) \(count == 1 ? "message" : "messages") not included ⋯</div>

        """
    }

    static func labels(_ labels: [Label]) -> String {
        guard !labels.isEmpty else { return "" }
        let pills = labels.map {
            "<span style=\"font: 600 11px/1.6 -apple-system, Helvetica, sans-serif; padding: 0 8px; "
                + "border-radius: 999px; color: #fff; background: \(TranscriptReverser.escaped($0.color)); "
                + "box-shadow: 0 0 0 1px rgba(255,255,255,.7);\">\(TranscriptReverser.escaped($0.name))</span>"
        }
        return "<div class=\"excerpt-tags\" style=\"display: flex; flex-wrap: wrap; gap: 4px; margin: 2px 0 6px;\">"
            + pills.joined() + "</div>\n"
    }

    static func note(_ note: String) -> String {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { return "" }
        return "<div class=\"excerpt-note\" style=\"margin: 2px 0 6px; padding: 4px 8px; border-radius: 6px; "
            + "background: #fff8d6; color: #1d1d1f; font: italic 12px/1.4 -apple-system, Helvetica, sans-serif;\">"
            + "Note: \(TranscriptReverser.escaped(note))</div>\n"
    }

    static func notice(kept: Int, total: Int, source: String, date: Date) -> String {
        let made = date.formatted(date: .abbreviated, time: .shortened)
        return """

            <div class="excerpt-notice" style="margin: 12px auto 20px; max-width: 720px; padding: 14px 18px; \
            border: 2px solid #0a6fe0; border-radius: 10px; background: #f1f7ff; color: #1d1d1f; \
            font: 14px/1.45 -apple-system, Helvetica, sans-serif;">
            <div style="font-size: 20px; font-weight: 700; letter-spacing: 0.04em; color: #0a6fe0;">EXCERPT</div>
            <p style="margin: 6px 0;">This page has \(kept.formatted()) of the \(total.formatted()) messages in \
            “\(TranscriptReverser.escaped(source))”, in their original order. A line marks each place where \
            messages were left out. Coloured labels and notes on a message were added by the person who made this excerpt.</p>
            <p style="margin: 6px 0; color: #6e6e73;">Made on \(TranscriptReverser.escaped(made)).</p>
            </div>

            """
    }
}
