import CryptoKit
import Foundation

// MARK: - Models

public struct CombineOptions: Equatable, Sendable {
    /// Name files after contacts: `Jane Doe (+15558675309)`.
    public var useContactNames = true
    /// Put one contact's phone number and email conversations in one file.
    public var joinSamePerson = false
    /// Treat `Trip - 4` and `Trip - 9` as one group chat when no export has both.
    public var joinRenumberedGroups = true
    /// Copy attachments into the combined folder. Otherwise links point at the original folders.
    public var copyAttachments = true

    public init() {}
}

/// One export folder to combine.
public struct CombineSource: Identifiable, Equatable, Sendable {
    public var url: URL
    /// The names of its transcripts, without `.html`.
    public var files: [String]
    /// When its latest message was sent, as `2023-03-08T15:26:40`.
    public var newest: String?
    /// Whether an earlier combine made this folder.
    public var isCombined: Bool
    public var hasAttachments: Bool

    public var id: URL { url }
    public var name: String { url.lastPathComponent }
}

/// What a combine will write, for review before it runs.
public struct CombinePlan: Equatable, Sendable {
    public struct Part: Equatable, Sendable {
        /// Index into `sources`.
        public var source: Int
        public var file: String
    }

    /// One conversation in the combined folder.
    public struct Item: Identifiable, Equatable, Sendable {
        /// The new file's name, without `.html`.
        public var name: String
        /// The files it is made of, oldest export first.
        public var parts: [Part]
        /// Whether any of its files had another name.
        public var renamed: Bool
        /// Whether files were matched by a rule that can be wrong, not by the same name or address.
        public var joined: Bool

        public var id: String { name }
    }

    /// Oldest export first.
    public var sources: [CombineSource]
    public var items: [Item]

    public init(sources: [CombineSource] = [], items: [Item] = []) {
        self.sources = sources
        self.items = items
    }
}

public struct CombineResult: Equatable, Sendable {
    public var destination: URL
    public var conversations = 0
    public var messages = 0
    public var duplicatesRemoved = 0
    public var attachmentsCopied = 0
    public var attachmentsMissing = 0
}

public enum CombineError: LocalizedError, Equatable {
    case noTranscripts(String)
    case destinationNotEmpty(String)

    public var errorDescription: String? {
        switch self {
        case .noTranscripts(let folder):
            "“\(folder)” has no HTML transcripts. Choose a folder that an HTML export wrote."
        case .destinationNotEmpty(let folder):
            "“\(folder)” already has files in it. Choose a new or empty folder, so nothing is overwritten."
        }
    }
}

// MARK: - Combiner

/// Merges several export folders into one new folder, keeping every message once.
///
/// Exports made since mid-2025 give each message an ID, and those are matched exactly. Older
/// exports have none, so their messages are matched by time, direction and text. A message that
/// cannot be matched for certain is kept, so the result can repeat a message but never lose one.
public enum Combiner {
    static let markerFile = ".combined.json"
    static let legacyPrefix = "legacy-"

    // MARK: Scan

    public static func scan(_ folder: URL) throws -> CombineSource {
        let files = FileManager.default
        let names = (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
        let transcripts = names.filter { $0.hasSuffix(".html") }.map { String($0.dropLast(5)) }
            .filter { !$0.hasSuffix(TranscriptReverser.suffix) }.sorted()
        guard !transcripts.isEmpty else { throw CombineError.noTranscripts(folder.lastPathComponent) }
        return CombineSource(
            url: folder,
            files: transcripts,
            newest: transcripts.compactMap { lastDate(in: folder.appending(path: "\($0).html")) }.max(),
            isCombined: names.contains(markerFile),
            hasAttachments: names.contains("attachments"))
    }

    /// The date of the last message in a transcript, read from the end of the file.
    static func lastDate(in file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 65_536 ? size - 65_536 : 0)
        let tail = String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
        var end = tail.endIndex
        while let span = tail.range(of: timestampOpen, options: .backwards, range: tail.startIndex..<end) {
            if let date = leadingDate(in: tail[span.upperBound...].prefix(400)).sortable { return date }
            end = span.lowerBound
        }
        return nil
    }

    /// Oldest export first, judged by each export's latest message.
    public static func ordered(_ sources: [CombineSource]) -> [CombineSource] {
        sources.sorted { ($0.newest ?? "", $0.url.path) < ($1.newest ?? "", $1.url.path) }
    }

    /// Every phone number and email found in the file names, to look up in Contacts.
    public static func addresses(in sources: [CombineSource]) -> [String] {
        var found = Set<String>()
        for file in sources.flatMap(\.files) {
            found.formUnion(addresses(inName: file))
            found.formUnion(file.components(separatedBy: ", ").filter(looksLikeAddress))
        }
        return found.sorted()
    }

    // MARK: Plan

    public static func plan(
        sources unordered: [CombineSource], options: CombineOptions, contacts: [String: ContactMatch]
    ) -> CombinePlan {
        struct Group {
            var parts: [CombinePlan.Part] = []
            var addresses: [String] = []
            var joined = false
        }
        let sources = ordered(unordered)
        let contacts = options.useContactNames ? contacts : [:]
        var groups: [String: Group] = [:]
        var order: [String] = []
        /// The group that owns each address, so `+1555…` and `Jane Doe (+1555…)` meet.
        var owners: [String: String] = [:]

        for (index, source) in sources.enumerated() {
            for file in source.files {
                let addresses = addresses(inName: file)
                let key = addresses.lazy.compactMap { owners[$0.lowercased()] }.first
                    ?? (addresses.first.map { "address:" + $0.lowercased() } ?? "name:" + file)
                if groups[key] == nil { order.append(key) }
                groups[key, default: Group()].parts.append(.init(source: index, file: file))
                for address in addresses where owners[address.lowercased()] == nil {
                    owners[address.lowercased()] = key
                    groups[key]?.addresses.append(address)
                }
            }
        }

        func merge(_ keys: [String]) {
            guard let first = keys.first else { return }
            for key in keys.dropFirst() {
                guard let other = groups.removeValue(forKey: key) else { continue }
                groups[first]?.parts += other.parts
                groups[first]?.addresses += other.addresses
            }
            groups[first]?.parts.sort { ($0.source, $0.file) < ($1.source, $1.file) }
            groups[first]?.joined = true
        }

        if options.joinRenumberedGroups {
            // A deleted and restarted group chat comes back with a new number after its name
            var byName: [String: [String]] = [:]
            for key in order where key.hasPrefix("name:") {
                let file = String(key.dropFirst(5))
                // `+1555…, sam@x.com` in an old export is `Jane Doe, Sam Lee - 3` in one named after contacts
                let people = file.components(separatedBy: ", ")
                let named = people.map { contacts[$0]?.name ?? $0 }
                if let name = numberedName(file) ?? (named == people ? nil : safeFileName(named.joined(separator: ", "))) {
                    byName[name, default: []].append(key)
                }
            }
            for keys in byName.values where keys.count > 1 {
                let used = keys.flatMap { Set(groups[$0]?.parts.map(\.source) ?? []) }
                // Two of them in one export are two different chats
                if Set(used).count == used.count { merge(keys) }
            }
        }

        if options.joinSamePerson {
            var byRecord: [String: [String]] = [:]
            for key in order {
                guard let group = groups[key], let address = group.addresses.first,
                    let record = contacts[address]?.record
                else { continue }
                byRecord[record, default: []].append(key)
            }
            for keys in byRecord.values where keys.count > 1 { merge(keys) }
        }

        var items: [CombinePlan.Item] = []
        var taken = Set<String>()
        for key in order {
            guard let group = groups[key], let latest = group.parts.last?.file else { continue }
            var name = latest
            if let match = group.addresses.lazy.compactMap({ contacts[$0] }).first {
                name = "\(match.name) (\(group.addresses.joined(separator: ", ")))"
            } else if group.addresses.isEmpty {
                let people = latest.components(separatedBy: ", ")
                name = people.map { contacts[$0]?.name ?? $0 }.joined(separator: ", ")
            }
            name = safeFileName(name)

            // Two different chats must never share a file
            var unique = name
            var copy = 2
            while !taken.insert(unique.lowercased()).inserted {
                unique = "\(name) - \(copy)"
                copy += 1
            }
            items.append(.init(
                name: unique, parts: group.parts, renamed: group.parts.contains { $0.file != unique },
                joined: group.joined))
        }
        items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return CombinePlan(sources: sources, items: items)
    }

    /// The addresses a file name stands for: `+1555…`, `Jane Doe (+1555…)` or `Jane Doe (+1555…, jane@x.com)`.
    static func addresses(inName name: String) -> [String] {
        if looksLikeAddress(name) { return [name] }
        guard name.hasSuffix(")"), let open = name.range(of: " (", options: .backwards) else { return [] }
        let inside = name[open.upperBound..<name.index(before: name.endIndex)].components(separatedBy: ", ")
        return inside.allSatisfy(looksLikeAddress) ? inside : []
    }

    static func looksLikeAddress(_ text: String) -> Bool {
        if text.contains("@") { return !text.contains(" ") }
        let digits = text.hasPrefix("+") ? text.dropFirst() : Substring(text)
        return digits.count >= 5 && digits.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// `Trip` for `Trip - 4`.
    static func numberedName(_ name: String) -> String? {
        guard let dash = name.range(of: " - ", options: .backwards),
            !name[dash.upperBound...].isEmpty, name[dash.upperBound...].allSatisfy(\.isNumber),
            dash.lowerBound > name.startIndex
        else { return nil }
        return String(name[..<dash.lowerBound])
    }

    static func safeFileName(_ name: String) -> String {
        var safe = String(name.map { "/:\0".contains($0) || $0.isNewline ? "_" : $0 })
        while safe.hasPrefix(".") { safe.removeFirst() }
        while safe.utf8.count > 200 { safe.removeLast() }
        return safe.isEmpty ? "Conversation" : safe
    }

    // MARK: Run

    /// Write the combined folder. `progress` gets the number of conversations done and their total.
    public static func run(
        _ plan: CombinePlan, into destination: URL, options: CombineOptions,
        progress: @Sendable (Int, Int) -> Void = { _, _ in }
    ) throws -> CombineResult {
        let files = FileManager.default
        if let existing = try? files.contentsOfDirectory(atPath: destination.path),
            existing.contains(where: { $0 != ".DS_Store" })
        {
            throw CombineError.destinationNotEmpty(destination.lastPathComponent)
        }
        try files.createDirectory(at: destination, withIntermediateDirectories: true)

        let links = attachmentLinks(for: plan.sources, copying: options.copyAttachments)
        var result = CombineResult(destination: destination)
        var copied = Set<String>()

        for (index, item) in plan.items.enumerated() {
            progress(index, plan.items.count)
            var merged = Merged()
            // Newest first, so the newest copy of a repeated message is the one kept
            for (rank, part) in item.parts.enumerated().reversed() {
                let file = plan.sources[part.source].url.appending(path: "\(part.file).html")
                merged.add(try Data(contentsOf: file, options: .mappedIfSafe), rank: rank, source: part.source)
            }
            merged.blocks.sort { ($0.date, $0.rank, $0.position) < ($1.date, $1.rank, $1.position) }

            var page = merged.header ?? Data()
            for block in merged.blocks {
                let link = links[block.source]
                let text = rewritingAttachments(in: block.text, prefix: link.prefix) { path in
                    guard let folder = link.copyTo, !path.components(separatedBy: "/").contains(".."),
                        copied.insert(folder + path).inserted
                    else { return }
                    let from = plan.sources[block.source].url.appending(path: "attachments/" + path)
                    let to = destination.appending(path: folder + path)
                    do {
                        try files.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try files.copyItem(at: from, to: to)
                        result.attachmentsCopied += 1
                    } catch {
                        result.attachmentsMissing += 1
                    }
                }
                page.append(Data(text.utf8))
                if !text.hasSuffix("\n") { page.append(0x0A) }
            }
            page.append(Data("</body></html>".utf8))
            try page.write(to: destination.appending(path: "\(item.name).html"))

            result.conversations += 1
            result.messages += merged.messages
            result.duplicatesRemoved += merged.duplicates
        }

        // A custom style sheet applies to every page
        if let style = plan.sources.last?.url.appending(path: "style.css"), files.fileExists(atPath: style.path) {
            try? files.copyItem(at: style, to: destination.appending(path: "style.css"))
        }
        let marker: [String: Any] = [
            "version": 1,
            "created": ISO8601DateFormatter().string(from: Date()),
            "sources": plan.sources.map(\.url.path),
        ]
        try JSONSerialization.data(withJSONObject: marker, options: [.prettyPrinted, .sortedKeys])
            .write(to: destination.appending(path: markerFile))
        progress(plan.items.count, plan.items.count)
        return result
    }

    // MARK: Attachments

    struct AttachmentLink: Equatable {
        /// What replaces `attachments/` at the start of a link.
        var prefix: String
        /// Where the files go inside the combined folder, or `nil` to leave them where they are.
        var copyTo: String?
    }

    /// Exports number their attachment folders from 1, so each export's files get a folder of
    /// their own. A folder that is already combined keeps its layout, so combining again and
    /// again does not nest folders deeper each time.
    static func attachmentLinks(for sources: [CombineSource], copying: Bool) -> [AttachmentLink] {
        guard copying else {
            return sources.map {
                let folder = $0.url.appending(path: "attachments", directoryHint: .isDirectory)
                let path = folder.path(percentEncoded: true).replacingOccurrences(of: "&", with: "&amp;")
                return AttachmentLink(prefix: path.hasSuffix("/") ? path : path + "/")
            }
        }
        var taken = Set<String>()
        var links = [AttachmentLink?](repeating: nil, count: sources.count)
        for (index, source) in sources.enumerated() where source.isCombined {
            let folders = (try? FileManager.default.contentsOfDirectory(
                atPath: source.url.appending(path: "attachments").path)) ?? []
            if taken.isDisjoint(with: folders.map { $0.lowercased() }) {
                taken.formUnion(folders.map { $0.lowercased() })
                links[index] = AttachmentLink(prefix: "attachments/", copyTo: "attachments/")
            }
        }
        for (index, source) in sources.enumerated() where links[index] == nil {
            let allowed = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_."
            let base = String(source.name.map { allowed.contains($0) ? $0 : "_" })
            var label = base
            var copy = 2
            while !taken.insert(label.lowercased()).inserted {
                label = "\(base)-\(copy)"
                copy += 1
            }
            links[index] = AttachmentLink(prefix: "attachments/\(label)/", copyTo: "attachments/\(label)/")
        }
        return links.compactMap { $0 }
    }

    /// Point every `src="attachments/…"` and `href="attachments/…"` at `prefix`, and report each
    /// path found, without its `attachments/`.
    static func rewritingAttachments(in text: String, prefix: String, found: (String) -> Void) -> String {
        let marker = "=\"attachments/"
        guard text.contains(marker) else { return text }
        var result = ""
        var rest = Substring(text)
        while let link = rest.range(of: marker) {
            result += rest[..<link.lowerBound]
            result += "=\"" + prefix
            rest = rest[link.upperBound...]
            found(TranscriptParser.decodingEntities(rest[..<(rest.firstIndex(of: "\"") ?? rest.endIndex)]))
        }
        return result + rest
    }

    // MARK: Blocks

    static let timestampOpen = "<span class=\"timestamp\">"

    /// A message or an announcement, with everything up to the next one.
    struct Block {
        var text: String
        /// Sortable date; a block without one takes the date of the block before it.
        var date: String
        var rank: Int
        var position: Int
        var source: Int
    }

    /// The blocks of one conversation, gathered from several files.
    struct Merged {
        var header: Data?
        var blocks: [Block] = []
        var messages = 0
        var duplicates = 0
        private var ids = Set<String>()
        private var contents = Set<String>()
        /// Contents of kept messages that have no ID from Messages.
        private var contentsWithoutID = Set<String>()

        mutating func add(_ data: Data, rank: Int, source: Int) {
            let pieces = Combiner.split(data)
            if header == nil { header = pieces.header }
            var repeats: [String: Int] = [:]
            var date = ""
            for (position, raw) in pieces.blocks.enumerated() {
                var parsed = Combiner.parse(String(decoding: raw, as: UTF8.self))
                // Two identical messages in one second are two messages, not a repeat
                let count = repeats[parsed.content, default: 0]
                repeats[parsed.content] = count + 1
                let content = "\(parsed.content)#\(count)"
                if let sent = parsed.date { date = sent }

                let repeated = parsed.id.map { ids.contains($0) || contentsWithoutID.contains(content) }
                    ?? contents.contains(content)
                if repeated {
                    duplicates += 1
                    continue
                }
                contents.insert(content)
                if let id = parsed.id {
                    ids.insert(id)
                } else {
                    contentsWithoutID.insert(content)
                    if parsed.isMessage && !parsed.hasLegacyID {
                        parsed.text = Combiner.addingID(Combiner.legacyID(for: content), to: parsed.text)
                    }
                }
                if parsed.isMessage { messages += 1 }
                blocks.append(Block(text: parsed.text, date: date, rank: rank, position: position, source: source))
            }
        }
    }

    /// Cut a page into its head, and its messages and announcements. The closing tags are dropped.
    static func split(_ data: Data) -> (header: Data, blocks: [Data]) {
        let lineStart = Data("\n<div class".utf8)
        let kinds = ["=\"message\"", "=\"announcement\"", " =\"announcement\""].map { Data($0.utf8) }
        var starts: [Data.Index] = []
        var from = data.startIndex
        while let found = data.range(of: lineStart, in: from..<data.endIndex) {
            let after = data[found.upperBound...]
            if kinds.contains(where: { after.starts(with: $0) }) { starts.append(found.lowerBound + 1) }
            from = found.upperBound
        }
        let end = data.range(of: Data("</body>".utf8), options: .backwards)?.lowerBound ?? data.endIndex
        guard let first = starts.first, first < end else { return (data[..<end], []) }
        var blocks: [Data] = []
        for (index, start) in starts.enumerated() where start < end {
            blocks.append(data[start..<min(index + 1 < starts.count ? starts[index + 1] : end, end)])
        }
        return (data[..<first], blocks)
    }

    struct Parsed {
        var text: String
        var isMessage: Bool
        /// The ID Messages gave it. Exports made before mid-2025 have none.
        var id: String?
        var hasLegacyID = false
        var date: String?
        /// What makes it the same message in another export: time, direction and text.
        var content: String
    }

    static func parse(_ text: String) -> Parsed {
        let block = Substring(text)
        let span = TranscriptParser.text(in: block, after: timestampOpen, before: "</span>")
        let date = span.map { leadingDate(in: $0) }
        guard block.hasPrefix("<div class=\"message\"") else {
            return Parsed(
                text: text, isMessage: false, date: date?.sortable,
                content: "a|" + TranscriptParser.plainText(block))
        }
        var id = TranscriptParser.text(in: block, after: "message-guid=", before: "\"")
            .map(TranscriptParser.decodingEntities)
        let hasLegacyID = id?.hasPrefix(legacyPrefix) ?? false
        if hasLegacyID { id = nil }

        var body = block.range(of: "</p>").map { block[$0.upperBound...] } ?? block
        if body.contains("<div class=\"replies\">") || body.contains("<div class=\"tapbacks\">") {
            body = Substring(TranscriptParser.removingDivs(from: body, classes: ["replies", "tapbacks"]))
        }
        let words = TranscriptParser.plainText(body)
            .replacingOccurrences(of: "This message responded to an earlier message.", with: "")
            .trimmingCharacters(in: .whitespaces)
        let sent = block.prefix(120).contains("<div class=\"sent")
        return Parsed(
            text: text, isMessage: true, id: id, hasLegacyID: hasLegacyID, date: date?.sortable,
            content: "m|\(date?.sortable ?? date?.text ?? "")|\(sent ? "me" : "them")|\(words)")
    }

    /// The date at the start of a timestamp, which may be followed by `(Read by you after…)`.
    static func leadingDate(in span: Substring) -> (text: String, sortable: String?) {
        let text = TranscriptParser.plainText(span).split(separator: " ").prefix(5).joined(separator: " ")
        return (text, TranscriptParser.sortableDate(text))
    }

    static func legacyID(for content: String) -> String {
        let digest = SHA256.hash(data: Data(content.utf8))
        return legacyPrefix + digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// Give a message from an old export the same kind of ID link a new export writes, so the
    /// library can find, select and tag it.
    static func addingID(_ id: String, to text: String) -> String {
        guard let open = text.range(of: timestampOpen),
            let close = text.range(of: "</span>", range: open.upperBound..<text.endIndex)
        else { return text }
        let span = open.upperBound..<close.lowerBound
        let dateEnd = [" AM", " PM"].compactMap { text.range(of: $0, range: span)?.upperBound }.min() ?? span.upperBound
        return text[..<span.lowerBound] + "<a href=\"sms://open?message-guid=\(id)\">"
            + text[span.lowerBound..<dateEnd] + "</a>" + text[dateEnd...]
    }
}
