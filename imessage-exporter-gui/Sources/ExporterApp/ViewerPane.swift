import ExporterKit
import SwiftUI

/// The right half of the library: a transcript, and the selected message's tags and note.
struct ViewerPane: View {
    @Bindable var model: LibraryModel

    @State private var showsFind = false
    @State private var findText = ""
    @State private var findFailed = false
    @FocusState private var findFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if let conversation = model.opened {
                header(conversation)
                if showsFind { findBar }
                Divider()
                TranscriptView(controller: model.viewer)
            } else if let selected = model.selected {
                // A tagged message whose transcript isn't in the open export
                ScrollView {
                    Text(selected.body.isEmpty ? "Attachment" : selected.body)
                        .textSelection(.enabled)
                        .padding(14)
                        .frame(maxWidth: 520, alignment: .leading)
                        .background(.quaternary, in: .rect(cornerRadius: 16))
                        .padding(24)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    "No Conversation Selected", systemImage: "text.bubble",
                    description: Text("Choose a conversation or a search result to read it here. Click a message to tag it. Shift-click or drag across messages to select several."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if model.selection.count > 1 {
                Divider()
                SelectionBar(model: model)
            } else if let selected = model.selected {
                Divider()
                MessageBar(model: model, message: selected)
                    .id(selected.guid)
            }
        }
        .background(.background)
        .sheet(item: $model.fileToReverse) { ReverseSheet(file: $0) }
    }

    private func header(_ conversation: Conversation) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(conversation.title).font(.headline).lineLimit(1)
                Text(subtitle(conversation)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Find in Conversation", systemImage: "magnifyingglass") {
                showsFind.toggle()
                findFocused = showsFind
            }
            .keyboardShortcut("f")
            .help("Find in this conversation (⌘F)")
            Menu("More", systemImage: "ellipsis.circle") {
                let file = model.viewer.webView.url
                Button("Open in Browser") { file.map { _ = NSWorkspace.shared.open($0) } }
                Button("Show in Finder") { file.map { NSWorkspace.shared.activateFileViewerSelecting([$0]) } }
                Divider()
                Button("Export Reversed Copy…", action: model.reverseOpened)
            }
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func subtitle(_ conversation: Conversation) -> String {
        let count = "\(conversation.messageCount.formatted()) \(conversation.messageCount == 1 ? "message" : "messages")"
        let first = DisplayDate.day(conversation.firstSentAt), last = DisplayDate.day(conversation.lastSentAt)
        if first.isEmpty { return count }
        return first == last ? "\(count) · \(first)" : "\(count) · \(first) – \(last)"
    }

    private var findBar: some View {
        HStack(spacing: 8) {
            TextField("Find in this conversation", text: $findText)
                .textFieldStyle(.roundedBorder)
                .focused($findFocused)
                .onSubmit { find() }
                .onChange(of: findText) { findFailed = false }
            if findFailed {
                Text("Not found").font(.callout).foregroundStyle(.secondary)
            }
            Button("Previous", systemImage: "chevron.up") { find(backwards: true) }
            Button("Next", systemImage: "chevron.down") { find() }
            Button("Done") { showsFind = false }
                .keyboardShortcut(.cancelAction)
        }
        .labelStyle(.iconOnly)
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
        .background(.bar)
    }

    private func find(backwards: Bool = false) {
        Task { findFailed = !(await model.viewer.find(findText, backwards: backwards)) }
    }
}

/// Tags and a note for the selected message.
private struct MessageBar: View {
    let model: LibraryModel
    let message: MessageDetail

    @State private var note = ""
    @State private var draft: TagDraft?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(message.sender).fontWeight(.semibold)
                Text(message.dateText).foregroundStyle(.secondary)
                Spacer()
                Button("Copy Text", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(message.body, forType: .string)
                }
                .help("Copy the message’s text")
                Button("Export Excerpt", systemImage: "square.and.arrow.up", action: model.exportExcerpt)
                    .help("Save this message as a page of its own (⌘E)")
                Button("Deselect", systemImage: "xmark", action: model.deselect)
                    .keyboardShortcut(.cancelAction)
                    .help("Deselect the message")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)

            FlowLayout {
                ForEach(Array(model.tags.enumerated()), id: \.element.id) { index, tag in
                    Button {
                        Task { await model.toggle(tag) }
                    } label: {
                        TagChip(tag: tag, isOn: message.tagIDs.contains(tag.id))
                    }
                    .buttonStyle(.plain)
                    .modifier(NumberShortcut(index: index))
                    .accessibilityAddTraits(message.tagIDs.contains(tag.id) ? .isSelected : [])
                }
                Button {
                    draft = TagDraft(applyToSelection: true)
                } label: {
                    Label("New Tag", systemImage: "plus")
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.quaternary, in: .capsule)
                }
                .buttonStyle(.plain)
            }

            TextField("Add a note", text: $note, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
            ExcerptSaved(result: model.lastExcerpt)
        }
        .padding(14)
        .background(.bar)
        .onAppear { note = message.note }
        .task(id: note) {
            guard note != message.note else { return }
            // Save once typing pauses
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await model.setNote(note, guid: message.guid)
        }
        .onDisappear {
            if note != message.note {
                let (note, guid) = (note, message.guid)
                Task { await model.setNote(note, guid: guid) }
            }
        }
        .sheet(item: $draft) { draft in
            TagEditor(draft: draft, save: model.save)
        }
    }
}

/// Tags and export for several selected messages.
private struct SelectionBar: View {
    let model: LibraryModel

    @State private var draft: TagDraft?

    var body: some View {
        let count = model.selection.count
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(count.formatted()) messages selected").fontWeight(.semibold)
                Spacer()
                Button("Export Excerpt…", systemImage: "square.and.arrow.up", action: model.exportExcerpt)
                    .help("Save the selected messages as a page of their own (⌘E)")
                Button("Deselect", systemImage: "xmark", action: model.deselect)
                    .keyboardShortcut(.cancelAction)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Deselect the messages")
            }

            FlowLayout {
                ForEach(Array(model.tags.enumerated()), id: \.element.id) { index, tag in
                    let tagged = model.selectedCount(with: tag)
                    Button {
                        Task { await model.toggle(tag) }
                    } label: {
                        HStack(spacing: 4) {
                            TagChip(tag: tag, isOn: tagged == count)
                            // Some, but not all, of the selected messages have it
                            if tagged > 0 && tagged < count {
                                Text("\(tagged) of \(count)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .modifier(NumberShortcut(index: index))
                    .accessibilityAddTraits(tagged == count ? .isSelected : [])
                }
                Button {
                    draft = TagDraft(applyToSelection: true)
                } label: {
                    Label("New Tag", systemImage: "plus")
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.quaternary, in: .capsule)
                }
                .buttonStyle(.plain)
            }
            Text("A tag goes on all \(count.formatted()) messages. Click it again to take it off them.")
                .font(.caption).foregroundStyle(.secondary)
            ExcerptSaved(result: model.lastExcerpt)
        }
        .padding(14)
        .background(.bar)
        .sheet(item: $draft) { draft in
            TagEditor(draft: draft, save: model.save)
        }
    }
}

/// Says where an excerpt went.
private struct ExcerptSaved: View {
    let result: TranscriptExcerpt.Result?

    var body: some View {
        if let result {
            HStack(spacing: 8) {
                Label(text(result), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .lineLimit(2)
                Spacer(minLength: 0)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([result.file]) }
                Button("Open") { NSWorkspace.shared.open(result.file) }
            }
            .font(.callout)
            .controlSize(.small)
        }
    }

    private func text(_ result: TranscriptExcerpt.Result) -> String {
        var text = "Saved \(result.messages.formatted()) \(result.messages == 1 ? "message" : "messages") as “\(result.file.lastPathComponent)”"
        if result.attachmentsCopied > 0 { text += ", with \(result.attachmentsCopied.formatted()) attachments" }
        if result.attachmentsMissing > 0 { text += ". \(result.attachmentsMissing.formatted()) attachments could not be copied" }
        return text
    }
}

/// Lets ⌘1 to ⌘9 toggle the first nine tags.
private struct NumberShortcut: ViewModifier {
    let index: Int

    func body(content: Content) -> some View {
        if index < 9 {
            content
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                .help("⌘\(index + 1)")
        } else {
            content
        }
    }
}
