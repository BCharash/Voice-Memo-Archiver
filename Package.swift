// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VoiceMemoArchiver",
    platforms: [.macOS("15.0")],
    products: [
        .executable(name: "VoiceMemoArchiver", targets: ["VoiceMemoArchiver"])
    ],
    targets: [
        .binaryTarget(name: "whisper", url: "https://github.com/ggml-org/whisper.cpp/releases/download/v1.8.2/whisper-v1.8.2-xcframework.zip", checksum: "3ffeec1df254d908f01ee3d87bf0aedb8fbc8f29cbf50dc8702741bb85381385"),
        .target(name: "TranscriptionCore", dependencies: ["whisper"]),
        .systemLibrary(name: "CSQLite"),
        .target(name: "InventoryCore", dependencies: ["CSQLite"]),
        .target(name: "ArchiveCore", dependencies: ["InventoryCore", "TranscriptionCore"]),
        .testTarget(name: "ArchiveCoreTests", dependencies: ["ArchiveCore", "TranscriptionCore"]),
        .executableTarget(name: "VoiceMemoArchiver", dependencies: ["InventoryCore", "TranscriptionCore", "ArchiveCore"], resources: [.process("Resources")]),
        .testTarget(name: "InventoryCoreTests", dependencies: ["InventoryCore", "CSQLite"]),
        .testTarget(name: "TranscriptionCoreTests", dependencies: ["TranscriptionCore"]),
        .testTarget(name: "VoiceMemoArchiverTests", dependencies: ["VoiceMemoArchiver", "InventoryCore", "TranscriptionCore", "ArchiveCore"])
    ]
)
