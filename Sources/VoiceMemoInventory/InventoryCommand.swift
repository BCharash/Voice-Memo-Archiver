import Darwin
import Foundation
import InventoryCore

@main
struct InventoryCommand {
    static func main() async {
        do {
            let inventory = try await Inventory.scan(LibraryReader())
            print("Voice Memos inventory")
            print("Database rows: \(inventory.entries.count)")
            print("Rows with inventory issues: \(inventory.entries.filter { !$0.issues.isEmpty }.count)")
            print("Eligibility: \(Inventory.eligibility)")
            print("")
            print("Year (UTC) | Rows | Local MB | Measured audio hours")

            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let years = Dictionary(grouping: inventory.entries) { entry in
                entry.recording.date.map { calendar.component(.year, from: $0) }
            }
            for year in years.keys.sorted(by: { ($0 ?? Int.max) < ($1 ?? Int.max) }) {
                let entries = years[year, default: []]
                let mb = entries.reduce(0.0) { $0 + Double($1.bytes ?? 0) } / 1_000_000
                let hours = entries.reduce(0.0) { $0 + ($1.audioDuration ?? 0) } / 3600
                let label = year.map { String($0) } ?? "Unknown"
                print("\(label) | \(entries.count) | \(String(format: "%.2f", mb)) | \(String(format: "%.2f", hours))")
            }
            for entry in inventory.entries where !entry.issues.isEmpty {
                print("Row \(entry.recording.row): \(entry.issues.joined(separator: "; "))")
            }
        } catch {
            FileHandle.standardError.write(Data("Inventory failed: \(error.localizedDescription)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }
}
