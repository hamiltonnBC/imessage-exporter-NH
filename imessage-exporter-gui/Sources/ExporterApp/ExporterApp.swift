import ExporterKit
import SwiftUI

@main
struct ExporterApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("iMessage Exporter", id: "main") {
            RootView(runner: delegate.runner, model: delegate.model, combine: delegate.combine)
        }
        .defaultSize(width: 1240, height: 800)
        .commands {
            CommandGroup(replacing: .importExport) {
                Button("Export Selected Messages…") { delegate.model.exportExcerpt() }
                    .keyboardShortcut("e")
                    .disabled(delegate.model.selection.isEmpty)
                Button("Export Reversed Copy…") { delegate.model.reverseOpened() }
                    .disabled(delegate.model.opened == nil)
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let runner = ExporterRunner(binary: AppDelegate.exporterBinary)
    let model = LibraryModel()
    let combine = CombineModel(binary: AppDelegate.exporterBinary)

    /// The exporter inside the app bundle. `IMESSAGE_EXPORTER_BIN` overrides it for `swift run`.
    private static var exporterBinary: URL {
        if let path = ProcessInfo.processInfo.environment["IMESSAGE_EXPORTER_BIN"] {
            return URL(filePath: path)
        }
        return Bundle.main.bundleURL.appending(path: "Contents/Helpers/imessage-exporter")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ExporterRunner.removeAbandonedFiles()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        // For trying out a combine without choosing folders by hand
        if let folders = ProcessInfo.processInfo.environment["IMESSAGE_EXPORTER_COMBINE"] {
            model.section = .combine
            Task { await combine.add(folders.split(separator: ":").map { URL(filePath: String($0)) }) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        runner.shutDown()
    }
}

struct RootView: View {
    let runner: ExporterRunner
    @Bindable var model: LibraryModel
    let combine: CombineModel

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            if model.section == .export {
                ExportView(runner: runner) { path in
                    Task { await model.addExport(path: path) }
                }
            } else if model.section == .combine {
                CombineView(model: combine) { path in
                    Task { await model.addExport(path: path) }
                }
            } else {
                LibraryView(model: model)
            }
        }
        .frame(minWidth: 980, minHeight: 600)
        .task { await model.load() }
        .alert("Something went wrong", isPresented: .init(
            get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}
