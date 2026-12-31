# iMessage Exporter for Mac

A window for the [`imessage-exporter`](../imessage-exporter/README.md) command. It offers every export and diagnostics option, shows progress, and runs the same binary, so the results are identical. It requires macOS 14 or later.

## Build

Building requires Xcode and Rust.

```zsh
imessage-exporter-gui/build-app.sh
```

This creates `output/iMessage Exporter.app`, with the exporter inside it.

## Full Disk Access

macOS blocks access to your messages and contacts until you turn on Full Disk Access for the app in **System Settings > Privacy & Security > Full Disk Access**. The app shows a button that opens this page.

By default, the build has an ad-hoc signature that changes every time, so you may need to remove the app from the list and add it again after a rebuild. To avoid this, set `CODESIGN_IDENTITY` to the name of a code signing certificate when you build.

## Privacy

- The app sends an iPhone backup password to the exporter through a pipe. It never saves the password or puts it in the command line, where other processes could read it.
- To read an encrypted backup, the exporter writes a decrypted copy of its messages database to a temporary folder. The app gives each run its own folder and deletes it afterward, even if you cancel.
- The app remembers your settings, but not the people and date filters.

## Develop

```zsh
swift test --package-path imessage-exporter-gui
```

- `Sources/ExporterKit` turns settings into arguments, runs the exporter, and reads its output.
- `Sources/ExporterApp` is the SwiftUI window.

When you add an option to the exporter, add it to `ExportSettings` too.
