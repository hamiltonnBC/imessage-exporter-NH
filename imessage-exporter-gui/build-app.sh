#!/bin/bash
# Build "iMessage Exporter.app" with the exporter inside it, into the repository's output folder.
#
# Set CODESIGN_IDENTITY to a certificate name to keep Full Disk Access across rebuilds. The default
# ad-hoc signature changes with every build, and macOS then treats the result as a different app.
set -euo pipefail
cd "$(dirname "$0")/.."

# The builds share nothing, so run them together
cargo build --release -p imessage-exporter &
cargo_build=$!
swift build -c release --package-path imessage-exporter-gui
wait "$cargo_build"

app="output/iMessage Exporter.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"
cp "$(swift build -c release --package-path imessage-exporter-gui --show-bin-path)/ExporterApp" "$app/Contents/MacOS/"
cp target/release/imessage-exporter "$app/Contents/Helpers/"
cp imessage-exporter-gui/Info.plist "$app/Contents/"
cp imessage-exporter-gui/AppIcon.icns "$app/Contents/Resources/"

codesign --force --sign "${CODESIGN_IDENTITY:--}" "$app/Contents/Helpers/imessage-exporter"
codesign --force --sign "${CODESIGN_IDENTITY:--}" "$app"
echo "Built $app"
