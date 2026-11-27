// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VoiceMemoArchiver",
    platforms: [.macOS("15.0")],
    products: [.executable(name: "VoiceMemoInventory", targets: ["VoiceMemoInventory"])],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "InventoryCore", dependencies: ["CSQLite"]),
        .executableTarget(name: "VoiceMemoInventory", dependencies: ["InventoryCore"]),
        .testTarget(name: "InventoryCoreTests", dependencies: ["InventoryCore", "CSQLite"])
    ]
)
