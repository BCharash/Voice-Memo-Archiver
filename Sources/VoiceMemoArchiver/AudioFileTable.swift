import SwiftUI

struct AudioFileRow: Identifiable {
  let id: String
  let name: String
  var date: Date?
  var duration: Double?
  var bytes: Int64?
  var detail: String? = nil
  var selectable = true
}

/// Shared column geometry keeps source, archive and transcript lists aligned.
struct AudioFileTable: View {
  let rows: [AudioFileRow]
  @Binding var highlighted: String?
  var checked: Set<String> = []
  var showsCheckboxes = true
  var toggle: (String, Bool) -> Void = { _, _ in }
  var play: (String) -> Void
  var edit: ((String) -> Void)? = nil
  var body: some View {
    Table(rows, selection: $highlighted) {
      TableColumn("") { row in
        if showsCheckboxes {
          Toggle(
            "Select \(row.name)",
            isOn: Binding(get: { checked.contains(row.id) }, set: { toggle(row.id, $0) })
          )
          .labelsHidden().disabled(!row.selectable)
        }
      }.width(28)
      TableColumn("Play") { row in
        Button {
          play(row.id)
        } label: {
          Image(systemName: "play.circle.fill").font(.title3)
        }
        .buttonStyle(.borderless).help("Play \(row.name)")
        .accessibilityLabel("Play \(row.name)")
      }.width(38)
      TableColumn("Recording") { row in
        VStack(alignment: .leading, spacing: 3) {
          HStack {
            Text(row.name).lineLimit(1).help(row.name)
            if let edit {
              Spacer(minLength: 0)
              Button {
                edit(row.id)
              } label: {
                Image(systemName: "pencil")
              }.buttonStyle(.borderless).help("Edit archive filename")
            }
          }
          if let detail = row.detail {
            Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1).help(detail)
          }
        }.frame(height: 38, alignment: .leading).padding(.vertical, 4)
      }.width(min: 120, ideal: 240)
      TableColumn("Recorded") { row in
        if let date = row.date {
          Text(date, style: .date).font(.caption)
        } else {
          Text("—").font(.caption)
        }
      }.width(90)
      TableColumn("Duration") { row in
        Text(row.duration.map { String(format: "%d:%02d", Int($0) / 60, Int($0) % 60) } ?? "—")
          .font(.caption).monospacedDigit()
      }.width(65)
      TableColumn("Size") { row in
        Text(
          row.bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        ).font(.caption)
      }.width(65)
    }
  }
}
