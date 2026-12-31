import ExporterKit
import SwiftUI

extension URL: @retroactive Identifiable {
    public var id: URL { self }
}

/// Exports a copy of a conversation with the two sides swapped.
struct ReverseSheet: View {
    let file: URL

    private enum Check: Equatable {
        case checking, ready
        case blocked(String)
    }

    @AppStorage("myName") private var myName = ""
    @State private var check = Check.checking
    @State private var exported: URL?
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Export Reversed Copy").font(.headline)
            Text("Saves a copy of this conversation with the sides swapped: your messages on the left and the other person’s on the right, as it would look on their phone. The original file is not changed.")
                .fixedSize(horizontal: false, vertical: true)

            if let exported {
                Label("Saved as “\(exported.lastPathComponent)”", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                switch check {
                case .checking:
                    ProgressView().controlSize(.small)
                case .blocked(let reason):
                    Label(reason, systemImage: "person.3.fill")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                case .ready:
                    LabeledContent("Your name") {
                        TextField("Your name", text: $myName, prompt: Text("Me")).labelsHidden()
                    }
                    Text("Shown on your messages instead of “Me”. Leave it empty to keep “Me”.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("A notice headed REVERSED VERSION goes at the top of the copy, and says that all bubbles on the right are blue and that small text such as read receipts is not rewritten.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Saves as “\(TranscriptReverser.destination(for: file).lastPathComponent)” in the same folder.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let failure { Text(failure).foregroundStyle(.red) }

            HStack {
                Spacer()
                if let exported {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([exported]) }
                    Button("Open in Browser") { NSWorkspace.shared.open(exported) }
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Export", action: export)
                        .keyboardShortcut(.defaultAction)
                        .disabled(check != .ready)
                }
            }
        }
        .padding(20)
        .frame(width: 460)
        .task {
            let file = file
            let people = await Task.detached {
                TranscriptReverser.otherSenders(
                    in: String(decoding: (try? Data(contentsOf: file)) ?? Data(), as: UTF8.self)).count
            }.value
            check = people > 1
                ? .blocked(TranscriptReverser.Failure.groupChat(people: people).localizedDescription) : .ready
        }
    }

    private func export() {
        let file = file, name = myName
        Task {
            let result = await Task.detached { Result { try TranscriptReverser.export(file, myName: name) } }.value
            switch result {
            case .success(let url): exported = url
            case .failure(let error): failure = error.localizedDescription
            }
        }
    }
}
