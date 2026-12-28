// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FileConverter",
    platforms: [.macOS(.v14)],
    targets: [
        // Conversion and decision logic. No windows, so it can be tested on its own.
        .target(name: "ConverterCore"),
        // The menu bar app.
        .executableTarget(name: "FileConverter", dependencies: ["ConverterCore"]),
        .testTarget(name: "ConverterCoreTests", dependencies: ["ConverterCore"]),
        .testTarget(name: "FileConverterTests", dependencies: ["FileConverter", "ConverterCore"]),
    ]
)
