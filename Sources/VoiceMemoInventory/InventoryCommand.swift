import Darwin
import Foundation
import InventoryCore

@main
struct InventoryCommand {
    static func main() async {
        do {
            let arguments = Array(CommandLine.arguments.dropFirst())
            guard arguments.isEmpty || arguments == ["--status"] || arguments == ["--review-deleted"] else {
                throw LibraryErrorForCommand()
            }
            if arguments == ["--review-deleted"] {
                let candidates = try LibraryReader().deletionCandidates()
                print("Recently Deleted candidates: \(candidates.count)")
                print("PRIVATE LOCAL REVIEW: titles shown below. Compare with Voice Memos; no deletion rule confirmed.")
                print("Recording dates use this Mac's local time zone (\(TimeZone.current.identifier)).")
                let formatter = DateFormatter()
                formatter.dateStyle = .medium
                formatter.timeStyle = .short
                for recording in candidates {
                    // Render control characters visibly so titles cannot alter terminal output.
                    let title = (recording.title ?? "[missing title]").debugDescription
                    let date = recording.date.map { formatter.string(from: $0) } ?? "Unknown date"
                    print("Row \(recording.row) | \(date) | \(title)")
                }
                return
            }
            if arguments == ["--status"] {
                print(try LibraryReader().statusDiagnostics().joined(separator: "\n"))
                return
            }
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

private struct LibraryErrorForCommand: LocalizedError {
    var errorDescription: String? {
        "Usage: swift run VoiceMemoInventory [--status | --review-deleted]. Use one option at a time."
    }
}
