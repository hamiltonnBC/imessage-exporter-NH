import ExporterKit
import SwiftUI

struct SidebarView: View {
    @Bindable var model: LibraryModel

    @State private var draft: TagDraft?
    @State private var tagToDelete: Tag?
    @State private var groupDraft: GroupDraft?
    @State private var groupToDelete: ConversationGroup?

    var body: some View {
        List(selection: $model.section) {
            Section {
                Label("New Export", systemImage: "square.and.arrow.down.on.square")
                    .tag(LibraryModel.Section.export)
                Label("Combine Exports", systemImage: "arrow.triangle.merge")
                    .tag(LibraryModel.Section.combine)
            }
            Section("Library") {
                Label("Conversations", systemImage: "bubble.left.and.bubble.right")
                    .badge(model.conversations.count)
                    .tag(LibraryModel.Section.conversations)
                Label("Insights", systemImage: "chart.bar.xaxis")
                    .tag(LibraryModel.Section.insights)
                Label("Tagged & Notes", systemImage: "bookmark")
                    .badge(model.savedCount)
                    .tag(LibraryModel.Section.saved)
            }
            Section("Groups") {
                ForEach(model.groups) { group in
                    Label {
                        Text(group.name)
                    } icon: {
                        Image(systemName: "person.2.fill")
                            .foregroundStyle(TagColor(stored: group.color).color)
                    }
                    .badge(model.memberCount(group))
                    .tag(LibraryModel.Section.group(group.id))
                    .contextMenu {
                        Button("Edit Group…") { groupDraft = GroupDraft(group) }
                        Button("Delete Group…", role: .destructive) { groupToDelete = group }
                    }
                }
                Button {
                    groupDraft = GroupDraft()
                } label: {
                    Label("New Group…", systemImage: "plus")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            Section("Tags") {
                ForEach(model.tags) { tag in
                    Label {
                        Text(tag.name)
                    } icon: {
                        Image(systemName: "tag.fill")
                            .foregroundStyle(TagColor(stored: tag.color).color)
                    }
                    .badge(tag.count)
                    .tag(LibraryModel.Section.tag(tag.id))
                    .contextMenu {
                        Button("Edit Tag…") { draft = TagDraft(tag) }
                        Button("Delete Tag…", role: .destructive) { tagToDelete = tag }
                    }
                }
                Button {
                    draft = TagDraft()
                } label: {
                    Label("New Tag…", systemImage: "plus")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ExportSwitcher(model: model)
        }
        .sheet(item: $draft) { draft in
            TagEditor(draft: draft, save: model.save)
        }
        .sheet(item: $groupDraft) { draft in
            GroupEditor(draft: draft, conversations: model.conversations, save: model.save)
        }
        .confirmationDialog(
            "Delete the group “\(groupToDelete?.name ?? "")”?",
            isPresented: .init(get: { groupToDelete != nil }, set: { if !$0 { groupToDelete = nil } }),
            presenting: groupToDelete
        ) { group in
            Button("Delete Group", role: .destructive) {
                Task { await model.delete(group) }
            }
        } message: { _ in
            Text("Its conversations, tags and notes are kept.")
        }
        .confirmationDialog(
            "Delete the tag “\(tagToDelete?.name ?? "")”?",
            isPresented: .init(get: { tagToDelete != nil }, set: { if !$0 { tagToDelete = nil } }),
            presenting: tagToDelete
        ) { tag in
            Button("Delete Tag", role: .destructive) {
                Task { await model.delete(tag) }
            }
        } message: { tag in
            Text(tag.count == 0
                ? "No messages have this tag."
                : "It will be removed from \(tag.count) \(tag.count == 1 ? "message" : "messages"). Their notes are kept.")
        }
    }
}

/// Shows which export is open and switches between exports.
private struct ExportSwitcher: View {
    let model: LibraryModel
    @State private var confirmsRemoval = false

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            Menu {
                ForEach(model.exports) { export in
                    Button {
                        Task { await model.show(export) }
                    } label: {
                        Text((export.path as NSString).abbreviatingWithTildeInPath)
                        if export == model.current { Image(systemName: "checkmark") }
                    }
                }
                if !model.exports.isEmpty { Divider() }
                Button("Open Export Folder…", action: model.chooseFolder)
                if let current = model.current {
                    Button("Check for New Files", action: model.reindex)
                    Button("Show in Finder") { NSWorkspace.shared.open(URL(filePath: current.path)) }
                    Divider()
                    Button("Remove from Library…", role: .destructive) { confirmsRemoval = true }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "folder.fill").foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.current?.name ?? "No Export Open").fontWeight(.medium)
                        if let current = model.current {
                            Text((current.path as NSString).deletingLastPathComponent)
                                .font(.caption2).foregroundStyle(.secondary).truncationMode(.head)
                        }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .accessibilityLabel("Export: \(model.current?.name ?? "none")")
        }
        .background(.bar)
        .confirmationDialog("Remove “\(model.current?.name ?? "")” from the library?", isPresented: $confirmsRemoval) {
            Button("Remove", role: .destructive) {
                Task { await model.removeCurrentExport() }
            }
        } message: {
            Text("The folder and its files stay on disk. Your tags and notes are kept.")
        }
    }
}
