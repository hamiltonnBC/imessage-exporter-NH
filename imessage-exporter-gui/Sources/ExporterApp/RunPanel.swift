import ExporterKit
import SwiftUI

/// The bottom of the window: status, log, and the button that starts everything.
struct RunPanel: View {
    let runner: ExporterRunner
    let settings: ExportSettings
    let password: String
    let onReview: (String) -> Void

    @State private var showsLog = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            status
            if !runner.isRunning, runner.state != .succeeded, let problem = settings.problem {
                Text(problem).foregroundStyle(.secondary)
            }
            if showsLog && !runner.log.isEmpty { LogView(lines: runner.log) }
            HStack {
                Button("Copy Command", systemImage: "terminal", action: copyCommand)
                    .help(settings.command)
                if !runner.log.isEmpty {
                    Button(showsLog ? "Hide Log" : "Show Log") { showsLog.toggle() }
                }
                Spacer()
                if runner.isRunning {
                    Button("Cancel", role: .cancel) { runner.cancel() }
                        .keyboardShortcut(.cancelAction)
                } else {
                    Button(settings.task == .export ? "Export" : "Check") {
                        runner.start(settings, password: password)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(settings.problem != nil)
                }
            }
        }
        .padding()
        .onChange(of: runner.state) {
            // The report is the whole result of a check, so show it without another click
            if runner.state == .succeeded && runner.settings.task == .diagnostics { showsLog = true }
        }
    }

    @ViewBuilder private var status: some View {
        switch runner.state {
        case .idle:
            EmptyView()
        case .running:
            if let progress = runner.progress {
                ProgressView(value: progress.fraction) {
                    Text("Exporting \(progress.done.formatted()) of \(progress.total.formatted()) messages")
                } currentValueLabel: {
                    Text(progress.activity ?? " ")
                }
            } else {
                ProgressView { Text(runner.log.last ?? "Starting…") }
                    .progressViewStyle(.linear)
            }
        case .succeeded:
            HStack {
                Label(
                    runner.settings.task == .export ? "Export finished" : "Check finished",
                    systemImage: "checkmark.circle.fill"
                )
                .foregroundStyle(.green)
                Spacer()
                if runner.settings.task == .export {
                    if runner.settings.format == .html {
                        Button("Review in Library") { onReview(runner.settings.outputPath) }
                            .buttonStyle(.borderedProminent)
                    }
                    Button("Show in Finder") {
                        NSWorkspace.shared.open(URL(filePath: runner.settings.outputPath))
                    }
                }
            }
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon.fill")
                .foregroundStyle(.red)
                .textSelection(.enabled)
        case .cancelled:
            Label("Cancelled. The folder may contain part of the export.", systemImage: "stop.circle.fill")
                .foregroundStyle(.secondary)
        }
    }

    private func copyCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(settings.command, forType: .string)
    }
}

private struct LogView: View {
    let lines: [String]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(lines.indices, id: \.self) { Text(lines[$0]) }
            }
            .font(.caption.monospaced())
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
        .defaultScrollAnchor(.bottom)
        .frame(height: 200)
        .background(.background.secondary, in: .rect(cornerRadius: 6))
    }
}
