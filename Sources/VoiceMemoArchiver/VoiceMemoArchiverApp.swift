import AppKit
import SwiftUI
import InventoryCore

@main
struct VoiceMemoArchiverApp: App {
    var body: some Scene {
        WindowGroup("Voice Memo Archiver") {
            ArchiveWindow().frame(minWidth: 1050, minHeight: 700)
        }
        .defaultSize(width: 1250, height: 820)
    }
}

struct RecordingRow: Identifiable {
    let entry: InventoryEntry
    var id: Int64 { entry.recording.row }
}

@MainActor
final class ArchiveModel: ObservableObject {
    @Published var entries: [InventoryEntry] = []
    @Published var folders: [Int64: String] = [:]
    @Published var checked: Set<Int64> = []
    @Published var scope = "active"
    @Published var search = ""
    @Published var parent: URL?
    @Published var plan: AllYearsArchivePreview?
    @Published var busy = false
    @Published var message = "Open Voice Memos, then load your library."
    @Published var error: String?
    @Published var progress = 0.0
    @Published var result: ExportResult?
    private var exportTask: Task<ExportResult, Error>?
    let reader = LibraryReader()

    var selected: [InventoryEntry] { entries.filter { checked.contains($0.recording.row) } }
    var visible: [RecordingRow] {
        entries.filter { entry in
            let record = entry.recording
            let matches: Bool
            if scope == "deleted" { matches = record.status == .recentlyDeleted }
            else if scope == "unknown" { matches = record.status == .unknown }
            else if scope.hasPrefix("year:"), let year = Int(scope.dropFirst(5)) {
                matches = record.status == .active && Self.year(record.date) == year
            } else if scope.hasPrefix("folder:"), let id = Int64(scope.dropFirst(7)) {
                matches = record.status == .active && record.folderID == id
            } else { matches = record.status == .active }
            return matches && (search.isEmpty || (record.title ?? "").localizedStandardContains(search))
        }.sorted { ($0.recording.date ?? .distantPast) > ($1.recording.date ?? .distantPast) }.map { RecordingRow(entry: $0) }
    }
    var years: [Int] { Set(entries.filter { $0.recording.status == .active }.compactMap { Self.year($0.recording.date) }).sorted(by: >) }
    var destination: URL? { parent }
    var candidates: [ArchivePreviewItem] { plan?.items.filter { $0.reasons.isEmpty } ?? [] }
    var exclusions: [ArchivePreviewItem] { plan?.items.filter { !$0.reasons.isEmpty } ?? [] }
    var warnings: [ArchivePreviewItem] { plan?.items.filter { !$0.warnings.isEmpty } ?? [] }
    static func year(_ date: Date?) -> Int? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return date.map { calendar.component(.year, from: $0) }
    }
    func invalidate() { plan = nil; result = nil }
    func toggle(_ id: Int64, _ value: Bool) {
        if value { checked.insert(id) } else { checked.remove(id) }
        invalidate()
    }
    func selectVisible(_ value: Bool) {
        let ids = visible.filter { $0.entry.recording.status == .active }.map(\.id)
        if value { checked.formUnion(ids) } else { checked.subtract(ids) }
        invalidate()
    }
    func chooseParent() {
        let panel = NSOpenPanel()
        panel.title = "Choose where to save your recordings"
        panel.prompt = "Choose Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK { parent = panel.url; invalidate() }
    }
    func load() {
        busy = true; invalidate(); checked.removeAll()
        message = "Reading library and checking local audio…"
        let reader = reader
        Task {
            do {
                let value = try await Task.detached {
                    let inventory = try await Inventory.scan(reader)
                    return (inventory.entries, try reader.folderNames())
                }.value
                entries = value.0; folders = value.1
                message = "\(entries.filter { $0.recording.status == .active }.count) active recordings · library loaded"
            } catch { self.error = error.localizedDescription; message = "Library could not be loaded." }
            busy = false
        }
    }
    func preview() {
        guard let destination else { error = "Choose a destination folder."; return }
        busy = true; result = nil; message = "Preparing your archive preview…"
        let selection = selected; let reader = reader
        Task {
            do {
                plan = try await Task.detached {
                    try AllYearsArchivePreview.make(entries: selection, destination: destination, reader: reader, layout: .direct)
                }.value
                message = "Preview ready. Review the selection and exclusions before exporting."
            } catch { self.error = error.localizedDescription; message = "Preview could not be prepared." }
            busy = false
        }
    }
    func export() {
        guard let plan, let destination else { return }
        busy = true; progress = 0; message = "Copying and verifying your recordings…"
        let selection = selected; let reader = reader
        let task = Task.detached {
            try FileExporter.exportSelection(plan, entries: selection, destination: destination, reader: reader, layout: .direct) { done, total in
                Task { @MainActor in self.progress = total == 0 ? 0 : Double(done) / Double(total) }
            }
        }
        exportTask = task
        Task {
            do {
                result = try await task.value
                let verified = result?.receipt.entries.filter { $0.result == "verified" }.count ?? 0
                message = "Finished · \(verified) recordings verified"
            } catch {
                self.error = error is CancellationError
                    ? "Export stopped. Verified copies already saved remain in the selected folder."
                    : error.localizedDescription + " Review the selected folder before retrying."
                message = "Export stopped. Review the destination before retrying."
            }
            exportTask = nil; busy = false
        }
    }
    var exporting: Bool { exportTask != nil }
    func cancel() { exportTask?.cancel() }
}

struct ArchiveWindow: View {
    @StateObject private var model = ArchiveModel()
    @State private var focused: Int64?
    @State private var showingAccessHelp = false
    private let accent = Color.indigo
    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 190, ideal: 215)
        } detail: {
            VStack(spacing: 0) {
                header
                HSplitView {
                    library.frame(minWidth: 430)
                    destinationPanel.frame(minWidth: 310, idealWidth: 355, maxWidth: 410)
                }
                footer
            }
        }
        .tint(accent)
        .toolbar {
            ToolbarItem {
                Button { showingAccessHelp = true } label: { Label("Full Disk Access…", systemImage: "lock.shield") }
                    .labelStyle(.titleAndIcon)
            }
            ToolbarItem {
                Button { model.load() } label: { Label("Load Library", systemImage: "arrow.clockwise") }
                    .labelStyle(.titleAndIcon)
                    .disabled(model.busy)
            }
        }
        .sheet(isPresented: $showingAccessHelp) { accessHelp }
        .alert("Voice Memo Archiver", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("Open Full Disk Access Settings") { model.error = nil; openAccessSettings() }
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
    }
    private var accessHelp: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Connect your Voice Memos library", systemImage: "lock.shield")
                .font(.title2.bold())
            Text("macOS requires you to grant Full Disk Access. Voice Memo Archiver can open Settings, but cannot enable permission for you.")
            Text("1. Open Full Disk Access settings.\n2. Add Voice Memo Archiver from Applications with the + button and turn it on.\n3. Quit this app with ⌘Q, reopen it, then click Load Library.")
            Text("The old VoiceMemoInventory tool has been retired. If its entry remains in Full Disk Access, select it and click − to remove its permission.")
                .font(.callout).foregroundStyle(.secondary)
            Text("Local development builds may need permission again after an update. Keep the app in Applications. Consistent certificate signing can preserve its identity across builds; it does not grant permission automatically.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Open Full Disk Access Settings", action: openAccessSettings).buttonStyle(.borderedProminent)
                Spacer()
                Button("Done") { showingAccessHelp = false }.keyboardShortcut(.defaultAction)
            }
        }.padding(28).frame(width: 540)
    }

    private func openAccessSettings() {
        let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
        if !NSWorkspace.shared.open(pane) {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
        }
    }

    private var sidebar: some View {
        List(selection: $model.scope) {
            Section("LIBRARY") {
                nav("All Recordings", icon: "waveform", key: "active", count: model.entries.filter { $0.recording.status == .active }.count)
                nav("Recently Deleted", icon: "trash", key: "deleted", count: model.entries.filter { $0.recording.status == .recentlyDeleted }.count)
                if model.entries.contains(where: { $0.recording.status == .unknown }) {
                    nav("Needs Review", icon: "questionmark.circle", key: "unknown", count: model.entries.filter { $0.recording.status == .unknown }.count)
                }
            }
            Section("YEARS · UTC") {
                ForEach(model.years, id: \.self) { year in
                    nav(String(year), icon: "calendar", key: "year:\(year)", count: model.entries.filter { $0.recording.status == .active && ArchiveModel.year($0.recording.date) == year }.count)
                }
            }
            Section("VOICE MEMOS FOLDERS") {
                ForEach(model.folders.keys.sorted(), id: \.self) { id in
                    nav(model.folders[id] ?? "Folder \(id)", icon: "folder", key: "folder:\(id)", count: model.entries.filter { $0.recording.status == .active && $0.recording.folderID == id }.count)
                }
            }
        }
        .disabled(model.busy)
        .safeAreaInset(edge: .bottom) {
            Label("Source library is read-only", systemImage: "lock.shield")
                .font(.caption).foregroundStyle(.secondary).padding()
        }
    }
    private func nav(_ title: String, icon: String, key: String, count: Int) -> some View {
        HStack { Label(title, systemImage: icon); Spacer(); Text(count.formatted()).foregroundStyle(.secondary).monospacedDigit() }.tag(key)
    }
    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text("Your recordings, preserved.").font(.system(size: 25, weight: .semibold, design: .rounded))
                Text("Browse your library. Choose what to keep. Archive the original audio.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing) {
                Text("\(model.checked.count)").font(.title2.bold()).monospacedDigit()
                Text("selected across library").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(24).background(accent.opacity(0.055))
    }
    private var library: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search recordings", text: $model.search).textFieldStyle(.plain)
                Text("\(model.visible.count) shown").font(.caption).foregroundStyle(.secondary)
            }.padding(14)
            Divider()
            HStack {
                Button("Select Visible") { model.selectVisible(true) }
                Button("Deselect Visible") { model.selectVisible(false) }
                Spacer()
                Button("Clear All") { model.checked.removeAll(); model.invalidate() }
            }.buttonStyle(.borderless).font(.caption).padding(12)
            if model.entries.isEmpty {
                ContentUnavailableView {
                    Label("Start with your library", systemImage: "waveform")
                } description: {
                    Text("Open Voice Memos and let it sync, then click Load Library. If access is denied, grant Voice Memo Archiver Full Disk Access in System Settings and reopen it.")
                }
            } else {
                Table(model.visible, selection: $focused) {
                    TableColumn("") { row in
                        Toggle("Select recording", isOn: Binding(get: { model.checked.contains(row.id) }, set: { model.toggle(row.id, $0) }))
                            .labelsHidden().disabled(row.entry.recording.status != .active)
                    }.width(28)
                    TableColumn("Recording") { row in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.entry.recording.title ?? "Untitled").lineLimit(1)
                            if !row.entry.issues.isEmpty {
                                Label("Needs review", systemImage: "exclamationmark.triangle").font(.caption2).foregroundStyle(.orange)
                            }
                        }.padding(.vertical, 4)
                    }.width(min: 150, ideal: 260)
                    TableColumn("Recorded") { row in
                        if let date = row.entry.recording.date { Text(date, style: .date).font(.caption) }
                        else { Text("Unknown") }
                    }.width(100)
                    TableColumn("Duration") { row in
                        Text(duration(row.entry.audioDuration)).monospacedDigit().font(.caption)
                    }.width(65)
                    TableColumn("Size") { row in
                        Text(ByteCountFormatter.string(fromByteCount: row.entry.bytes ?? 0, countStyle: .file)).font(.caption)
                    }.width(65)
                }
            }
            if let row = model.entries.first(where: { $0.recording.row == focused }) {
                Divider()
                VStack(alignment: .leading, spacing: 5) {
                    Text(row.recording.title ?? "Untitled").font(.headline)
                    Text("\(row.recording.status.rawValue) · Row \(row.recording.row)").font(.caption).foregroundStyle(.secondary)
                    ForEach(row.issues, id: \.self) { Text($0).font(.caption) }
                }.padding(14)
            }
        }.disabled(model.busy)
    }
    private var destinationPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Label("Build your archive", systemImage: "square.and.arrow.down").font(.title3.bold())
                VStack(alignment: .leading, spacing: 10) {
                    Text("DESTINATION").font(.caption.bold()).foregroundStyle(.secondary)
                    Button { model.chooseParent() } label: { Label("Choose Destination…", systemImage: "folder.badge.plus") }
                    Text(model.parent?.path ?? "Choose a local, external or iCloud Drive folder.")
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    Text("Audio files are saved directly into this folder. Existing files are preserved.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let destination = model.destination {
                    Text(destination.path).font(.caption.monospaced()).textSelection(.enabled)
                }
                Button { model.preview() } label: {
                    Label("Preview \(model.checked.count) Selected", systemImage: "doc.text.magnifyingglass").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).disabled(model.checked.isEmpty || model.destination == nil)
                if let plan = model.plan {
                    Divider()
                    HStack {
                        metric("Ready", value: model.candidates.count)
                        Spacer()
                        metric("Excluded", value: model.exclusions.count)
                        Spacer()
                        metric("Warnings", value: model.warnings.count)
                    }
                    Text(ByteCountFormatter.string(fromByteCount: model.candidates.reduce(0) { $0 + $1.bytes }, countStyle: .file) + " to copy")
                        .font(.headline)
                    ForEach(plan.years, id: \.year) { year in
                        HStack {
                            Text(String(year.year))
                            Spacer()
                            Text("\(year.plan.items.filter { $0.reasons.isEmpty }.count) ready").foregroundStyle(.secondary)
                        }.font(.caption)
                    }
                    ForEach(model.exclusions, id: \.row) { item in
                        reviewItem(item, warning: false)
                    }
                    ForEach(model.warnings, id: \.row) { item in
                        reviewItem(item, warning: true)
                    }
                    Text("Original bytes are copied and checked. Existing archives are preserved. iCloud upload is managed separately by macOS.")
                        .font(.caption).foregroundStyle(.secondary)
                    if model.result == nil {
                        Button { model.export() } label: {
                            Label("Export \(model.candidates.count) Recordings", systemImage: "arrow.down.doc").frame(maxWidth: .infinity)
                        }.buttonStyle(.borderedProminent).disabled(model.candidates.isEmpty)
                    }
                }
                if let result = model.result {
                    Divider()
                    Label("Export report", systemImage: "checkmark.seal").font(.headline)
                    ForEach(["verified", "excluded", "failed"], id: \.self) { status in
                        Text("\(result.receipt.entries.filter { $0.result == status }.count) \(status)")
                    }
                    ForEach(result.receipt.entries.filter { $0.result == "failed" }, id: \.row) { entry in
                        Text("Row \(entry.row): \(entry.reasons.joined(separator: "; "))").font(.caption)
                    }
                    Text("Verification results are shown here. No JSON report is saved in your destination.").font(.caption).foregroundStyle(.secondary)
                    Button("Show Destination in Finder") { NSWorkspace.shared.open(result.destination) }
                }
            }.padding(22).disabled(model.busy)
        }.background(Color(nsColor: .controlBackgroundColor))
    }
    private func metric(_ title: String, value: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) { Text(value.formatted()).font(.title2.bold()); Text(title).font(.caption).foregroundStyle(.secondary) }
    }
    private func reviewItem(_ item: ArchivePreviewItem, warning: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(model.entries.first { $0.recording.row == item.row }?.recording.title ?? "Row \(item.row)",
                  systemImage: warning ? "info.circle" : "exclamationmark.triangle").font(.caption.bold())
            Text((warning ? item.warnings : item.reasons).joined(separator: "\n")).font(.caption).foregroundStyle(.secondary)
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }
    private var footer: some View {
        HStack(spacing: 12) {
            if model.busy { ProgressView().controlSize(.small) }
            Text(model.message).font(.caption).foregroundStyle(.secondary)
            if model.exporting {
                ProgressView(value: model.progress).frame(width: 130)
                Button("Stop Export") { model.cancel() }
            }
            Spacer()
        }.padding(12).background(.bar)
    }
    private func duration(_ seconds: Double?) -> String {
        guard let seconds else { return "—" }
        let value = Int(seconds)
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}
