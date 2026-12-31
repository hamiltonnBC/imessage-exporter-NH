import Foundation
import Testing

@testable import ExporterKit

private func temporaryFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "ekt-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct ArgumentTests {
    @Test func defaults() {
        var settings = ExportSettings()
        settings.outputPath = "/out"
        #expect(settings.arguments == [
            "--format=html", "--export-path=/out", "--copy-method=disabled", "--contact-filenames",
        ])
    }

    @Test func everyExportOption() {
        var settings = ExportSettings()
        settings.source = .databaseFile
        settings.databasePath = "/db"
        settings.attachmentRoot = "/att"
        settings.contactsPath = "/contacts"
        settings.outputPath = "/out"
        settings.attachments = .full
        settings.contactFilenames = false
        settings.people = " Jane Doe, ,+1555 ,"
        settings.startDate = DateComponents(calendar: .init(identifier: .gregorian), year: 2020, month: 1, day: 2).date
        settings.endDate = DateComponents(calendar: .init(identifier: .gregorian), year: 2021, month: 11, day: 30).date
        settings.ownerName = .custom
        settings.customName = "-Nick"
        settings.readReceipts = false
        settings.useMessageTimes = true
        settings.lazyLoading = false
        settings.ignoreDiskSpace = true
        #expect(settings.arguments == [
            "--format=html", "--db-path=/db", "--platform=macOS", "--attachment-root=/att",
            "--contacts-path=/contacts", "--export-path=/out", "--copy-method=full",
            "--conversation-filter=Jane Doe,+1555", "--start-date=2020-01-02",
            "--end-date=2021-11-30", "--custom-name=-Nick", "--no-read-receipts",
            "--use-message-times", "--no-lazy", "--ignore-disk-warning",
        ])
    }

    @Test func diagnosticsOmitsExportOptions() {
        var settings = ExportSettings()
        settings.task = .diagnostics
        settings.source = .iPhoneBackup
        settings.backupPath = "/backup"
        settings.attachmentRoot = "/ignored"
        settings.people = "Jane"
        settings.ownerName = .callerID
        #expect(settings.arguments == ["--diagnostics", "--db-path=/backup", "--platform=iOS"])
    }

    @Test func commandIsShellSafe() {
        var settings = ExportSettings()
        settings.outputPath = "/out"
        settings.people = "Conan O'Brien $(x)"
        #expect(settings.command.contains(#"'--conversation-filter=Conan O'\''Brien $(x)'"#))
    }
}

@Suite struct CheckTests {
    @Test func existingTranscriptsOfTheSameFormatBlockExport() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var settings = ExportSettings()
        settings.outputPath = folder.path
        #expect(settings.problem == nil)

        try Data().write(to: folder.appending(path: "a.html"))
        #expect(settings.problem != nil)
        settings.format = .txt
        #expect(settings.problem == nil)
    }

    @Test func freshFolderReplacesEarlierStamp() {
        var settings = ExportSettings()
        settings.outputPath = "/tmp/export"
        let first = settings.freshOutputPath()
        settings.outputPath = first
        let second = settings.freshOutputPath(now: .now.addingTimeInterval(60))
        #expect(first != second)
        #expect(first.count == second.count)
    }

    @Test func rejectsEmptyDateRange() {
        var settings = ExportSettings()
        settings.outputPath = "/nonexistent"
        settings.startDate = .now
        settings.endDate = .now
        #expect(settings.problem != nil)
    }

    @Test func savedSettingsDropFilters() {
        var settings = ExportSettings()
        settings.people = "Jane"
        settings.startDate = .now
        #expect(settings.withoutFilters == ExportSettings())
    }
}

@Suite struct OutputTests {
    @Test func parsesProgress() {
        #expect(OutputLine("progress: 99/250") == .progress(.init(done: 99, total: 250)))
        #expect(OutputLine("progress: 1/2 Converting a.mov")
            == .progress(.init(done: 1, total: 2, activity: "Converting a.mov")))
        #expect(OutputLine("Done!") == .log("Done!"))
    }

    @Test func splitsLinesAcrossReads() {
        var splitter = LineSplitter()
        let bytes = Data("é one\ntwo".utf8)
        #expect(splitter.add(bytes.prefix(1)) == [])
        #expect(splitter.add(bytes.dropFirst(1)) == ["é one"])
        #expect(splitter.finish() == "two")
        #expect(splitter.finish() == nil)
    }

    @Test @MainActor func findsMultilineFailure() {
        let log = ["Building cache...", "Invalid configuration: No access", "Turn it on"]
        #expect(ExporterRunner.failureMessage(in: log) == "No access\nTurn it on")
    }
}

/// Runs shell scripts in place of the exporter.
@Suite @MainActor struct RunnerTests {
    private func runner(_ script: String) throws -> (ExporterRunner, URL) {
        let folder = try temporaryFolder()
        let binary = folder.appending(path: "exporter")
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        return (ExporterRunner(binary: binary), folder)
    }

    private func wait(_ runner: ExporterRunner, until done: (ExporterRunner) -> Bool) async throws {
        for _ in 0..<500 where !done(runner) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(done(runner))
    }

    @Test func reportsProgressAndSuccess() async throws {
        let (runner, folder) = try runner("echo progress: 5/10 >&2; echo Done!")
        defer { try? FileManager.default.removeItem(at: folder) }
        runner.start(ExportSettings())
        try await wait(runner) { !$0.isRunning }
        #expect(runner.state == .succeeded)
        #expect(runner.progress == .init(done: 5, total: 10))
        #expect(runner.log == ["Done!"])
    }

    @Test func passwordArrivesOnStandardInputOnly() async throws {
        let (runner, folder) = try runner(#"read -r line; echo "in:$line"; echo "args:$*""#)
        defer { try? FileManager.default.removeItem(at: folder) }
        var settings = ExportSettings()
        settings.source = .iPhoneBackup
        settings.backupPath = "/backup"
        runner.start(settings, password: "hunter2")
        try await wait(runner) { !$0.isRunning }
        #expect(runner.log.first == "in:hunter2")
        #expect(runner.log.last?.contains("hunter2") == false)
    }

    @Test func survivesExitBeforePasswordIsRead() async throws {
        let (runner, folder) = try runner("exit 1")
        defer { try? FileManager.default.removeItem(at: folder) }
        var settings = ExportSettings()
        settings.source = .iPhoneBackup
        runner.start(settings, password: String(repeating: "x", count: 1_000_000))
        try await wait(runner) { !$0.isRunning }
        #expect(runner.state != .succeeded)
    }

    @Test func cancellingDeletesTemporaryFiles() async throws {
        let (runner, folder) = try runner(
            #"touch "${TMPDIR}decrypted.db"; echo "$TMPDIR"; exec sleep 30"#)
        defer { try? FileManager.default.removeItem(at: folder) }
        runner.start(ExportSettings())
        try await wait(runner) { !$0.log.isEmpty }
        let scratch = try #require(runner.log.first)
        #expect(FileManager.default.fileExists(atPath: scratch + "decrypted.db"))
        runner.cancel()
        try await wait(runner) { !$0.isRunning }
        #expect(runner.state == .cancelled)
        #expect(!FileManager.default.fileExists(atPath: scratch))
    }

    @Test func removesOnlyAbandonedFolders() throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        // Above the largest process ID macOS assigns
        let dead = root.appending(path: "\(ScratchDirectory.prefix)9999999-x")
        let live = root.appending(path: "\(ScratchDirectory.prefix)\(getpid())-x")
        for url in [dead, live] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        ScratchDirectory.removeAbandoned(in: root)
        #expect(!FileManager.default.fileExists(atPath: dead.path))
        #expect(FileManager.default.fileExists(atPath: live.path))
    }
}
