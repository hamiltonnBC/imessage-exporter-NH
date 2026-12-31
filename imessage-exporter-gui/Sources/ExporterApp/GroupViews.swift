import ExporterKit
import SwiftUI

/// A group of conversations being created or edited.
struct GroupDraft: Identifiable {
    var id: Int64?
    var name = ""
    var color = TagColor.green
    var members: Set<String> = []

    init(members: Set<String> = []) {
        self.members = members
    }

    init(_ group: ConversationGroup) {
        id = group.id
        name = group.name
        color = TagColor(stored: group.color)
        members = group.members
    }
}

/// A sheet for naming a group and choosing its conversations.
struct GroupEditor: View {
    @State var draft: GroupDraft
    /// The conversations of the open export.
    let conversations: [Conversation]
    let save: (GroupDraft) async -> String?

    @State private var text = ""
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool

    var body: some View {
        // Members that the open export doesn't include stay listed, so they aren't lost unseen
        let known = Set(conversations.map(\.title))
        let titles = conversations.map(\.title) + draft.members.subtracting(known).sorted()
        let shown = titles.filter { text.isEmpty || $0.localizedCaseInsensitiveContains(text) }

        VStack(alignment: .leading, spacing: 14) {
            Text(draft.id == nil ? "New Group" : "Edit Group").font(.headline)
            TextField("Name, such as Family or Work", text: $draft.name)
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)
            HStack(spacing: 8) {
                ForEach(TagColor.allCases) { color in
                    Button {
                        draft.color = color
                    } label: {
                        Circle().fill(color.color.gradient)
                            .frame(width: 22, height: 22)
                            .overlay {
                                if draft.color == color {
                                    Image(systemName: "checkmark").font(.caption2.bold()).foregroundStyle(.white)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(color.rawValue.capitalized)
                    .accessibilityAddTraits(draft.color == color ? .isSelected : [])
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Conversations").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(draft.members.count) chosen").font(.callout).foregroundStyle(.secondary)
                }
                TextField("Find a person or group chat", text: $text)
                    .textFieldStyle(.roundedBorder)
                List(shown, id: \.self) { title in
                    Toggle(isOn: binding(for: title)) {
                        HStack {
                            Text(title).lineLimit(1)
                            if !known.contains(title) {
                                Spacer(minLength: 8)
                                Text("Not in this export").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .toggleStyle(.checkbox)
                }
                .listStyle(.bordered)
                .frame(height: 240)
            }

            if let problem {
                Text(problem).font(.callout).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(draft.id == nil ? "Create" : "Save", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { nameFocused = true }
    }

    private func binding(for title: String) -> Binding<Bool> {
        Binding {
            draft.members.contains(title)
        } set: { isOn in
            if isOn { draft.members.insert(title) } else { draft.members.remove(title) }
        }
    }

    private func submit() {
        Task {
            problem = await save(draft)
            if problem == nil { dismiss() }
        }
    }
}

/// A group's name in a small outlined capsule, for a conversation's row.
struct GroupChip: View {
    let group: ConversationGroup

    var body: some View {
        let color = TagColor(stored: group.color).color
        Text(group.name)
            .font(.caption2.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: .capsule)
            .accessibilityLabel("In group \(group.name)")
    }
}
