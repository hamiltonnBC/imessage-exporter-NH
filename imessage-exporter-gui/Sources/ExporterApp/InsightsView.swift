import Charts
import ExporterKit
import SwiftUI

/// The ways to rank conversations against each other.
enum Ranking: String, CaseIterable, Identifiable {
    case messages, media, data, characters, averageLength, turns, activeDays

    var id: Self { self }

    var title: String {
        switch self {
        case .messages: "Most messages"
        case .media: "Most photos and files"
        case .data: "Most data"
        case .characters: "Most text"
        case .averageLength: "Longest messages"
        case .turns: "Most back and forth"
        case .activeDays: "Most active days"
        }
    }

    var explanation: String {
        switch self {
        case .messages: "The number of messages in each conversation."
        case .media: "Photos, videos and other files sent in each conversation."
        case .data: "The space each conversation takes on disk: its photos and files, plus its text."
        case .characters: "The characters of text in each conversation."
        case .averageLength: "The average length of a message in each conversation."
        case .turns: "How often each conversation passed from one person to another."
        case .activeDays: "The number of different days with a message."
        }
    }

    func value(_ stats: ConversationStats) -> Double {
        switch self {
        case .messages: Double(stats.messages)
        case .media: Double(stats.attachments)
        case .data: Double(stats.bytes)
        case .characters: Double(stats.characters)
        case .averageLength: stats.averageLength
        case .turns: Double(stats.turns)
        case .activeDays: Double(stats.activeDays)
        }
    }

    func text(_ stats: ConversationStats) -> String {
        switch self {
        case .messages: stats.messages.formatted()
        case .media: stats.attachments.formatted()
        case .data: Self.size(stats.bytes)
        case .characters: stats.characters.formatted(.number.notation(.compactName))
        case .averageLength: stats.averageLength.formatted(.number.precision(.fractionLength(0)))
        case .turns: stats.turns.formatted()
        case .activeDays: stats.activeDays.formatted()
        }
    }

    var unit: String {
        switch self {
        case .messages: "messages"
        case .media: "files"
        case .data: "on disk"
        case .characters: "characters"
        case .averageLength: "characters each"
        case .turns: "exchanges"
        case .activeDays: "days"
        }
    }

    func detail(_ stats: ConversationStats) -> String {
        switch self {
        case .messages: "\(stats.sent.formatted()) from you · \(stats.received.formatted()) from others"
        case .media:
            stats.attachments == 0
                ? "None in \(stats.messages.formatted()) messages"
                : "\(Self.size(stats.attachmentBytes)) in \(stats.messages.formatted()) messages"
        case .data:
            stats.attachmentBytes == 0
                ? "No photos or files · \(Self.size(stats.fileBytes)) of text"
                : "\(Self.size(stats.attachmentBytes)) of photos and files · \(Self.size(stats.fileBytes)) of text"
        case .characters: "\(stats.messages.formatted()) messages"
        case .averageLength: "Longest is \(stats.longestMessage.formatted()) characters"
        case .turns: "\(stats.messages.formatted()) messages"
        case .activeDays: "\(stats.messages.formatted()) messages"
        }
    }

    static func size(_ bytes: Int) -> String {
        Int64(bytes).formatted(.byteCount(style: .file))
    }
}

/// Totals for the open export, and its conversations ranked against each other.
struct InsightsPane: View {
    @Bindable var model: LibraryModel

    var body: some View {
        let stats = model.stats
        if stats.isEmpty, let group = model.groups.first(where: { $0.id == model.insightsGroup }) {
            ContentUnavailableView {
                Label("Nothing in “\(group.name)” Here", systemImage: "person.2")
            } description: {
                Text("None of this group’s conversations are in the open export.")
            } actions: {
                Button("Show All Conversations") { model.insightsGroup = nil }
            }
            .task(id: model.insightsGroup) { try? await model.refreshInsights() }
        } else if stats.isEmpty {
            if model.indexing == nil {
                ContentUnavailableView(
                    "Nothing to Compare Yet", systemImage: "chart.bar.xaxis",
                    description: Text("Open a folder of HTML transcripts to see which conversations are the biggest."))
            } else {
                ProgressView("Reading conversations…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !model.groups.isEmpty {
                        Picker("Show", selection: $model.insightsGroup) {
                            Text("All conversations").tag(Int64?.none)
                            ForEach(model.groups) { Text($0.name).tag(Int64?.some($0.id)) }
                        }
                        .fixedSize()
                    }
                    Totals(stats: stats)
                    if model.timeline.count > 1 {
                        Timeline(months: model.timeline)
                    }
                    RankedList(model: model, stats: stats)
                }
                .padding(16)
            }
            .background(Color(nsColor: .controlBackgroundColor))
            .task(id: model.insightsGroup) { try? await model.refreshInsights() }
        }
    }
}

private struct Totals: View {
    let stats: [ConversationStats]

    var body: some View {
        let messages = stats.reduce(0) { $0 + $1.messages }
        let sent = stats.reduce(0) { $0 + $1.sent }
        let files = stats.reduce(0) { $0 + $1.attachments }
        let fileBytes = stats.reduce(0) { $0 + $1.attachmentBytes }
        let bytes = stats.reduce(0) { $0 + $1.bytes }
        let first = stats.compactMap(\.firstSentAt).min()
        let last = stats.compactMap(\.lastSentAt).max()
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 10)], spacing: 10) {
            Tile(title: "Conversations", value: stats.count.formatted(),
                 caption: "\(DisplayDate.day(first)) – \(DisplayDate.day(last))")
            Tile(title: "Messages", value: messages.formatted(),
                 caption: "\(sent.formatted()) from you · \((messages - sent).formatted()) from others")
            Tile(title: "Photos and files", value: files.formatted(), caption: Ranking.size(fileBytes))
            Tile(title: "Data", value: Ranking.size(bytes), caption: "Photos, files and text on disk")
        }
    }
}

private struct Tile: View {
    let title: String
    let value: String
    let caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            Text(value).font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
            Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.background, in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
        .accessibilityElement(children: .combine)
    }
}

private struct Timeline: View {
    let months: [MonthCount]

    private static let parser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Messages per month").font(.headline)
            Chart {
                ForEach(months) { month in
                    if let date = Self.parser.date(from: month.month) {
                        BarMark(x: .value("Month", date, unit: .month), y: .value("Messages", month.received))
                            .foregroundStyle(by: .value("From", "Others"))
                        BarMark(x: .value("Month", date, unit: .month), y: .value("Messages", month.sent))
                            .foregroundStyle(by: .value("From", "You"))
                    }
                }
            }
            .chartForegroundStyleScale(["You": Color.blue, "Others": Color.gray.opacity(0.55)])
            .chartLegend(position: .top, alignment: .trailing)
            .frame(height: 150)
        }
        .padding(12)
        .background(.background, in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
    }
}

private struct RankedList: View {
    @Bindable var model: LibraryModel
    let stats: [ConversationStats]

    var body: some View {
        let ranking = model.ranking
        let text = model.searchText.trimmingCharacters(in: .whitespaces)
        let ranked = stats
            .filter { text.isEmpty || $0.title.localizedCaseInsensitiveContains(text) }
            .sorted { (ranking.value($0), $1.title) > (ranking.value($1), $0.title) }
        let top = ranked.first.map(ranking.value) ?? 0

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Conversations").font(.headline)
                Spacer()
                Picker("Rank by", selection: $model.ranking) {
                    ForEach(Ranking.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            Text(ranking.explanation).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if ranked.isEmpty {
                ContentUnavailableView.search(text: text).frame(maxWidth: .infinity)
            }
            LazyVStack(spacing: 2) {
                ForEach(Array(ranked.enumerated()), id: \.element.id) { index, item in
                    Button {
                        model.rowSelection = "c\(item.id)"
                    } label: {
                        RankedRow(
                            place: index + 1, stats: item, ranking: ranking,
                            share: top > 0 ? ranking.value(item) / top : 0,
                            isOpen: model.opened?.id == item.id)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .background(.background, in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
        .onChange(of: model.rowSelection) { _, row in
            if let row { Task { await model.activate(row: row) } }
        }
    }
}

private struct RankedRow: View {
    let place: Int
    let stats: ConversationStats
    let ranking: Ranking
    /// This conversation's value as a share of the largest.
    let share: Double
    let isOpen: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text("\(place)")
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 26, alignment: .trailing)
            Avatar(title: stats.title)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(stats.title).fontWeight(.medium).lineLimit(1)
                    Spacer(minLength: 8)
                    (Text(ranking.text(stats)).fontWeight(.semibold).monospacedDigit()
                        + Text(" " + ranking.unit).font(.callout).foregroundStyle(.secondary))
                        .lineLimit(1)
                        .fixedSize()
                        .layoutPriority(1)
                }
                GeometryReader { area in
                    Capsule().fill(.quaternary)
                        .overlay(alignment: .leading) {
                            Capsule().fill(Color.accentColor.gradient)
                                .frame(width: max(share > 0 ? 4 : 0, area.size.width * share))
                        }
                }
                .frame(height: 5)
                Text(ranking.detail(stats)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(isOpen ? AnyShapeStyle(.selection.opacity(0.35)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}
