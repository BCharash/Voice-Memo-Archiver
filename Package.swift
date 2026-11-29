// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VoiceMemoArchiver",
    platforms: [.macOS("15.0")],
    products: [
        .executable(name: "VoiceMemoArchiver", targets: ["VoiceMemoArchiver"])
    ],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "InventoryCore", dependencies: ["CSQLite"]),
        .executableTarget(name: "VoiceMemoArchiver", dependencies: ["InventoryCore"], resources: [.process("Resources")]),
        .testTarget(name: "InventoryCoreTests", dependencies: ["InventoryCore", "CSQLite"])
    ]
)
