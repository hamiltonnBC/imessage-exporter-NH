import ExporterKit
import SwiftUI

/// The strip above the conversation list: a button that shows the filters, and what is set.
struct FilterBar: View {
    @Bindable var model: LibraryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Toggle(isOn: $model.showsFilters.animation(.easeOut(duration: 0.15))) {
                    Label(
                        model.filters.isActive ? "Filters (\(model.filters.count))" : "Filters",
                        systemImage: "line.3.horizontal.decrease")
                }
                .toggleStyle(.button)
                .help("Narrow messages by person, length, date and more")

                if model.showsResults {
                    Picker("Sort", selection: $model.sort) {
                        Text("Best match").tag(SearchQuery.Sort.relevance)
                        Text("Newest first").tag(SearchQuery.Sort.newest)
                        Text("Oldest first").tag(SearchQuery.Sort.oldest)
                        Text("Longest first").tag(SearchQuery.Sort.longest)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Spacer(minLength: 8)
                if model.filters.isActive {
                    Button("Clear Filters") { model.filters = MessageFilters() }
                        .buttonStyle(.link)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            if model.showsFilters {
                Divider()
                FilterPanel(model: model)
            }
        }
        .controlSize(.small)
        .background(.bar)
    }
}

private struct FilterPanel: View {
    @Bindable var model: LibraryModel
    @State private var choosesPeople = false

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 9) {
            GridRow {
                label("In")
                Button {
                    choosesPeople = true
                } label: {
                    HStack(spacing: 4) {
                        Text(peopleSummary).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                }
                .popover(isPresented: $choosesPeople, arrowEdge: .bottom) {
                    PeoplePicker(model: model)
                }
            }
            GridRow {
                label("From")
                Picker("From", selection: $model.filters.sender) {
                    Text("Anyone").tag(SearchQuery.Sender.anyone)
                    Text("Me").tag(SearchQuery.Sender.me)
                    Text("Others").tag(SearchQuery.Sender.others)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            GridRow {
                label("Length")
                HStack(spacing: 6) {
                    TextField("Any", value: $model.filters.minLength, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 64)
                        .multilineTextAlignment(.trailing)
                        .accessibilityLabel("Fewest characters")
                    Text("characters or more").foregroundStyle(.secondary)
                }
            }
            GridRow {
                label("Sent")
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Toggle("From", isOn: $model.filters.hasFirstDay).fixedSize()
                        DatePicker("First day", selection: $model.filters.firstDay, displayedComponents: .date)
                            .labelsHidden()
                            .disabled(!model.filters.hasFirstDay)
                        Toggle("To", isOn: $model.filters.hasLastDay).fixedSize()
                        DatePicker("Last day", selection: $model.filters.lastDay, displayedComponents: .date)
                            .labelsHidden()
                            .disabled(!model.filters.hasLastDay)
                    }
                    Picker("Time of day", selection: $model.filters.timeOfDay) {
                        Text("Any time of day").tag(SearchQuery.TimeOfDay.any)
                        Text("Morning, 5 AM to noon").tag(SearchQuery.TimeOfDay.morning)
                        Text("Afternoon, noon to 5 PM").tag(SearchQuery.TimeOfDay.afternoon)
                        Text("Evening, 5 to 10 PM").tag(SearchQuery.TimeOfDay.evening)
                        Text("Night, 10 PM to 5 AM").tag(SearchQuery.TimeOfDay.night)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            GridRow {
                label("Only")
                // Wrap onto a second row when the list is narrow
                FlowLayout(spacing: 12) {
                    Toggle("With a photo or file", isOn: $model.filters.hasAttachment)
                    Toggle("With a link", isOn: $model.filters.hasLink)
                    Toggle("Tagged or noted", isOn: $model.filters.isSaved)
                }
            }
        }
        .toggleStyle(.checkbox)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func label(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
    }

    private var peopleSummary: String {
        let chosen = model.conversations.filter { model.filters.conversationIDs.contains($0.id) }
        return switch chosen.count {
        case 0: "All conversations"
        case 1: chosen[0].title
        default: "\(chosen.count) conversations"
        }
    }
}

/// A checklist of the open export's conversations.
private struct PeoplePicker: View {
    @Bindable var model: LibraryModel
    @State private var text = ""

    var body: some View {
        let shown = model.conversations.filter { text.isEmpty || $0.title.localizedCaseInsensitiveContains(text) }
        VStack(alignment: .leading, spacing: 0) {
            TextField("Find a person or group chat", text: $text)
                .textFieldStyle(.roundedBorder)
                .padding(10)
            if !model.groups.isEmpty {
                // Choose everyone in a group at once
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Text("Groups").foregroundStyle(.secondary)
                        ForEach(model.groups) { group in
                            Button {
                                model.filters.conversationIDs = Set(
                                    model.conversations.filter { group.members.contains($0.title) }.map(\.id))
                            } label: {
                                GroupChip(group: group)
                            }
                            .buttonStyle(.plain)
                            .help("Choose the conversations in “\(group.name)”")
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                }
            }
            Divider()
            List(shown) { conversation in
                Toggle(isOn: binding(for: conversation.id)) {
                    HStack(spacing: 8) {
                        Text(conversation.title).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(conversation.messageCount.formatted()).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .toggleStyle(.checkbox)
            }
            .listStyle(.plain)
            Divider()
            HStack {
                if let opened = model.opened {
                    Button("Only “\(opened.title)”") { model.filters.conversationIDs = [opened.id] }
                        .lineLimit(1)
                }
                Spacer()
                Button("Select All Shown") { model.filters.conversationIDs.formUnion(shown.map(\.id)) }
                    .disabled(shown.isEmpty)
                Button("Clear") { model.filters.conversationIDs = [] }
                    .disabled(model.filters.conversationIDs.isEmpty)
            }
            .padding(10)
        }
        .frame(width: 380, height: 380)
    }

    private func binding(for id: Int64) -> Binding<Bool> {
        Binding {
            model.filters.conversationIDs.contains(id)
        } set: { isOn in
            if isOn { model.filters.conversationIDs.insert(id) } else { model.filters.conversationIDs.remove(id) }
        }
    }
}
