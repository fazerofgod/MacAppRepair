// swift-tools-version:6.0
import PackageDescription
import Foundation

// Avec les seuls Command Line Tools (sans Xcode), SwiftPM ne localise pas le plugin de macros
// de Swift Testing : on le déclare explicitement s'il existe (sans effet avec Xcode).
let clTestingPlugins = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
let testSettings: [SwiftSetting] = FileManager.default.fileExists(atPath: clTestingPlugins)
    ? [.unsafeFlags(["-plugin-path", clTestingPlugins])] : []

let package = Package(
    name: "AppRepair",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "RepairKit", targets: ["RepairKit"]),
        .executable(name: "apprepair", targets: ["apprepair"]),
        .executable(name: "AppRepairGUI", targets: ["AppRepairGUI"]),
    ],
    targets: [
        .target(name: "RepairKit"),
        .executableTarget(name: "apprepair", dependencies: ["RepairKit"]),
        .executableTarget(name: "AppRepairGUI", dependencies: ["RepairKit"]),
        .testTarget(name: "RepairKitTests", dependencies: ["RepairKit"], swiftSettings: testSettings),
    ],
    swiftLanguageModes: [.v5]
)
