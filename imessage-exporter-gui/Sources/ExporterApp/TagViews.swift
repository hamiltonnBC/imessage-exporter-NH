import ExporterKit
import SwiftUI

/// The colors a tag can have. The library stores the case name.
enum TagColor: String, CaseIterable, Identifiable {
    case red, orange, yellow, green, teal, blue, indigo, purple, pink, brown, gray

    var id: Self { self }

    init(stored: String) {
        self = TagColor(rawValue: stored) ?? .blue
    }

    var color: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .teal: .teal
        case .blue: .blue
        case .indigo: .indigo
        case .purple: .purple
        case .pink: .pink
        case .brown: .brown
        case .gray: .gray
        }
    }

    /// The color for tags drawn inside a transcript, which is always light.
    var hex: String {
        switch self {
        case .red: "#e0383e"
        case .orange: "#e8750a"
        case .yellow: "#b58a00"
        case .green: "#2a9d3c"
        case .teal: "#16899b"
        case .blue: "#0a6fe0"
        case .indigo: "#4f4ad1"
        case .purple: "#9a45c9"
        case .pink: "#dd3a79"
        case .brown: "#8c6a48"
        case .gray: "#6e6e73"
        }
    }
}

/// A tag being created or edited.
struct TagDraft: Identifiable {
    var id: Int64?
    var name = ""
    var color = TagColor.blue
    /// Whether to put a new tag on the selected message.
    var applyToSelection = false

    init(applyToSelection: Bool = false) {
        self.applyToSelection = applyToSelection
    }

    init(_ tag: Tag) {
        id = tag.id
        name = tag.name
        color = TagColor(stored: tag.color)
    }
}

struct TagEditor: View {
    @State var draft: TagDraft
    let save: (TagDraft) async -> String?

    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(draft.id == nil ? "New Tag" : "Edit Tag").font(.headline)
            TextField("Name", text: $draft.name)
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)
                .onSubmit(submit)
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
        .frame(width: 360)
        .onAppear { nameFocused = true }
    }

    private func submit() {
        Task {
            problem = await save(draft)
            if problem == nil { dismiss() }
        }
    }
}

/// A tag's name in a capsule: filled when the tag is on, outlined when it is off.
struct TagChip: View {
    let tag: Tag
    var isOn = true
    var compact = false

    var body: some View {
        let color = TagColor(stored: tag.color).color
        Text(tag.name)
            .font(compact ? .caption2.weight(.semibold) : .callout.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, compact ? 7 : 10)
            .padding(.vertical, compact ? 2 : 4)
            .foregroundStyle(isOn ? .white : .primary)
            .background(isOn ? AnyShapeStyle(color.gradient) : AnyShapeStyle(color.opacity(0.12)), in: .capsule)
            .overlay { Capsule().strokeBorder(color.opacity(isOn ? 0 : 0.6)) }
    }
}

/// Lays out views in rows, wrapping to a new row when one is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(subviews, width: bounds.width)
        for (subview, origin) in zip(subviews, rows.origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (origins: [CGPoint], width: CGFloat, height: CGFloat) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (origins, widest, y + rowHeight)
    }
}
