// swift-tools-version:5.9
import Foundation
import PackageDescription

// Every folder in Converters/ and Support/ becomes its own module automatically.
// Adding a converter never needs a change here. Build with the scripts in scripts/:
// they write the registry and make SwiftPM look at the folders afresh.

let root = Context.packageDirectory
/// Set to a converter's folder name to build only that one. Used by `scripts/test.sh <Name>`.
let only = Context.environment["FC_ONLY"] ?? ""

func folders(in path: String) -> [String] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: "\(root)/\(path)")) ?? []
    return names.filter { !$0.hasPrefix(".") && !contents(of: "\(path)/\($0)").isEmpty }.sorted()
}

func contents(of path: String) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: "\(root)/\(path)")) ?? []).filter { !$0.hasPrefix(".") }
}

let supportNames = folders(in: "Support")
let shared: [Target.Dependency] = (["ConverterCore"] + supportNames).map { .target(name: $0) }
var targets: [Target] = [
    .target(name: "ConverterCore", path: "Core/Sources"),
    .testTarget(name: "ConverterCoreTests", dependencies: ["ConverterCore", "TestKit"], path: "Core/Tests"),
    .target(name: "TestKit", dependencies: ["ConverterCore"], path: "TestKit"),
]
targets += supportNames.map { .target(name: $0, dependencies: ["ConverterCore"], path: "Support/\($0)") }

let converterNames = folders(in: "Converters").filter { only.isEmpty || $0 == only }
for name in converterNames {
    // Open source code kept inside the converter: Vendor/<Library>, C (with an include folder) or Swift.
    let vendored = folders(in: "Converters/\(name)/Vendor")
    targets += vendored.map { .target(name: "\(name)_\($0)", path: "Converters/\(name)/Vendor/\($0)") }
    targets.append(.target(
        name: "\(name)Converter",
        dependencies: shared + vendored.map { .target(name: "\(name)_\($0)") },
        path: "Converters/\(name)/Sources"))
    targets.append(.testTarget(
        name: "\(name)ConverterTests",
        dependencies: shared + [.target(name: "\(name)Converter"), "TestKit"],
        path: "Converters/\(name)/Tests"))
}

// Generated/Registry is written by scripts/generate-registry.sh and is not in git.
targets.append(.target(
    name: "ConverterRegistry",
    dependencies: ["ConverterCore"] + converterNames.map { .target(name: "\($0)Converter") },
    path: "Generated/Registry"))
targets.append(.executableTarget(
    name: "CheckConverters", dependencies: ["ConverterCore", "ConverterRegistry"], path: "Tools/CheckConverters"))
if only.isEmpty {
    // Updates for the app. Put there by scripts/fetch-sparkle.sh.
    targets.append(.binaryTarget(name: "Sparkle", path: "Generated/Sparkle/Sparkle.xcframework"))
    targets.append(.executableTarget(
        name: "FileConverter", dependencies: ["ConverterCore", "ConverterRegistry", "Sparkle", "TextReading"], path: "App/Sources",
        linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]))
    targets.append(.testTarget(
        name: "FileConverterTests", dependencies: ["FileConverter", "ConverterRegistry", "TestKit"] + shared, path: "App/Tests"))
}

let package = Package(name: "FileConverter", platforms: [.macOS(.v14)], targets: targets)
