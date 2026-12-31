// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "imessage-exporter-gui",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "ExporterKit"),
        .executableTarget(name: "ExporterApp", dependencies: ["ExporterKit"]),
        .testTarget(name: "ExporterKitTests", dependencies: ["ExporterKit"]),
    ]
)
