import ExporterKit
import SwiftUI

@main
struct ExporterApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("iMessage Exporter", id: "main") {
            ContentView(runner: delegate.runner)
        }
        .defaultSize(width: 640, height: 820)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let runner = ExporterRunner(binary: AppDelegate.exporterBinary)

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
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        runner.shutDown()
    }
}
