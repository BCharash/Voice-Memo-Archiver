import Foundation

/// One version source for the UI, packaged Info.plist and shareable ZIP.
enum AppBuild {
    private static let values: [String: String] = {
        guard let url = BrandAssets.bundle.url(forResource: "BuildInfo", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let values = plist as? [String: String] else { return [:] }
        return values
    }()
    static let version = values["Version"] ?? "Unknown"
    static let number = values["Build"] ?? "Unknown"
    static var label: String { "v\(version) · Build \(number)" }
}
