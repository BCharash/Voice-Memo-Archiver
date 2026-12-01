import AppKit
import ArchiveCore
import InventoryCore
import SwiftUI
import TranscriptionCore

@main
struct VoiceMemoArchiverApp: App {
  @NSApplicationDelegateAdaptor(AppLifecycleDelegate.self) private var lifecycle
  init() { BrandAssets.registerFont() }
  var body: some Scene {
    WindowGroup("Voice Memo Archiver") {
      ArchiveWindow().frame(minWidth: 1260, minHeight: 700)
    }
    .defaultSize(width: 1450, height: 880)
    .windowStyle(.hiddenTitleBar)
  }
}

struct RecordingRow: Identifiable {
  let entry: InventoryEntry
  var id: Int64 { entry.recording.row }
}

@MainActor
final class ArchiveModel: ObservableObject {
  @Published var filenameDrafts: [UUID: String] = FilenameDraftStore().load()
  private var didStart = false
  @Published var entries: [InventoryEntry] = []
  @Published var folders: [Int64: String] = [:]
  @Published var checked: Set<Int64> = []
  @Published var scope = "active"
  @Published var search = ""
  @Published var parent: URL?
  @Published var plan: AllYearsArchivePreview?
  @Published var busy = false
  @Published var loadingAudio = false
  @Published var message = "Preparing your library…"
  @Published var error: String?
  @Published var progress = 0.0
  @Published var result: ExportResult?
  private var previewGeneration = UUID()
  private var previewTask: Task<Void, Never>?
  @Published var preparing = false
  @Published var archiveSearch = ""
  private var exportTask: Task<ExportResult, Error>?
  let reader: LibraryReader
  init(reader: LibraryReader = LibraryReader()) { self.reader = reader }

  var selected: [InventoryEntry] { entries.filter { checked.contains($0.recording.row) } }
  var visible: [RecordingRow] {
    entries.filter { entry in
      let record = entry.recording
      let matches: Bool
      if scope == "deleted" {
        matches = record.status == .recentlyDeleted
      } else if scope == "unknown" {
        matches = record.status == .unknown
      } else if scope.hasPrefix("year:"), let year = Int(scope.dropFirst(5)) {
        matches = record.status == .active && Self.year(record.date) == year
      } else if scope.hasPrefix("folder:"), let id = Int64(scope.dropFirst(7)) {
        matches = record.status == .active && record.folderID == id
      } else {
        matches = record.status == .active
      }
      return matches && (search.isEmpty || (record.title ?? "").localizedStandardContains(search))
    }.sorted { ($0.recording.date ?? .distantPast) > ($1.recording.date ?? .distantPast) }.map {
      RecordingRow(entry: $0)
    }
  }
  var years: [Int] {
    Set(
      entries.filter { $0.recording.status == .active }.compactMap { Self.year($0.recording.date) }
    ).sorted(by: >)
  }
  var destination: URL? { parent }
  var candidates: [ArchivePreviewItem] { plan?.items.filter { $0.reasons.isEmpty } ?? [] }
  var exclusions: [ArchivePreviewItem] { plan?.items.filter { !$0.reasons.isEmpty } ?? [] }
  var warnings: [ArchivePreviewItem] { plan?.items.filter { !$0.warnings.isEmpty } ?? [] }
  static func year(_ date: Date?) -> Int? {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return date.map { calendar.component(.year, from: $0) }
  }
  func invalidate() {
    plan = nil
    result = nil
    previewTask?.cancel()
    previewGeneration = UUID()
    preparing = false
    guard destination != nil, !selected.isEmpty, !busy else { return }
    preparing = true
    let generation = previewGeneration
    previewTask = Task {
      do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
      guard generation == previewGeneration else { return }
      preview(generation: generation)
    }
  }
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
    if panel.runModal() == .OK {
      parent = panel.url
      invalidate()
    }
  }
  func start() {
    guard !didStart else { return }
    didStart = true
    load()
  }
  func filename(for recording: Recording) -> String {
    guard let id = recording.id else { return recording.title ?? "Untitled" }
    return filenameDrafts[id] ?? ((try? ArchiveNaming.filename(for: recording)) ?? "")
  }
  func setFilename(_ name: String, for recording: Recording) {
    guard let id = recording.id else { return }
    filenameDrafts[id] = name
    FilenameDraftStore().save(filenameDrafts)
    invalidate()
  }
  func resetFilename(for recording: Recording) {
    guard let id = recording.id else { return }
    filenameDrafts.removeValue(forKey: id)
    FilenameDraftStore().save(filenameDrafts)
    invalidate()
  }
  func load() {
    guard !busy else { return }
    let previous = entries
    let selection = checked
    busy = true
    loadingAudio = true
    invalidate()
    message = "Loading Audio Files…"
    let reader = reader
    Task {
      do {
        let value = try await Task.detached {
          let inventory = try await Inventory.scan(reader)
          return (inventory.entries, try reader.folderNames())
        }.value
        checked = LibrarySelection.refreshed(
          previous: previous, checked: selection, current: value.0)
        entries = value.0
        folders = value.1
        message =
          "\(entries.filter { $0.recording.status == .active }.count) active recordings · library loaded"
      } catch {
        self.error = error.localizedDescription
        message = "Library could not be loaded."
      }
      loadingAudio = false
      busy = false
      invalidate()
    }
  }
  func preview(generation: UUID? = nil) {
    guard let destination else { return }
    let requested = generation ?? previewGeneration
    preparing = true
    let selection = selected
    let reader = reader
    let filenames = filenameDrafts
    Task {
      do {
        let value = try await Task.detached {
          try AllYearsArchivePreview.make(
            entries: selection, destination: destination, reader: reader, layout: .direct,
            filenames: filenames)
        }.value
        guard requested == previewGeneration else { return }
        plan = value
        preparing = false
      } catch {
        guard requested == previewGeneration else { return }
        self.error = error.localizedDescription
        preparing = false
      }
    }
  }
  func export() {
    guard !ArchiveWorkspace.shared.busy, !FilenameLabModel.shared.busy else {
      error = "Wait for the current analysis to finish."
      return
    }
    guard let plan, let destination else { return }
    busy = true
    progress = 0
    message = "Copying and verifying your recordings…"
    let selection = selected
    let reader = reader
    let filenames = filenameDrafts
    let task = Task.detached {
      try FileExporter.exportSelection(
        plan, entries: selection, destination: destination, reader: reader, layout: .direct,
        filenames: filenames
      ) { done, total in
        Task { @MainActor in self.progress = total == 0 ? 0 : Double(done) / Double(total) }
      }
    }
    exportTask = task
    Task {
      do {
        result = try await task.value
        let verified = result?.receipt.entries.filter { $0.result == "verified" }.count ?? 0
        message = "Finished · \(verified) recordings verified"
        let dates = Dictionary(
          result!.receipt.entries.compactMap { entry -> (String, Date)? in
            guard entry.result == "verified", let path = entry.relativePath,
              let date = entry.recordingDateUTC
            else { return nil }
            return (path, date)
          }, uniquingKeysWith: { first, _ in first })
        ArchiveWorkspace.shared.load(destination, dates: dates)
      } catch {
        self.error =
          error is CancellationError
          ? "Export stopped. Verified copies already saved remain in the selected folder."
          : error.localizedDescription + " Review the selected folder before retrying."
        message = "Export stopped. Review the destination before retrying."
      }
      exportTask = nil
      busy = false
    }
  }
  var exporting: Bool { exportTask != nil }
  func cancel() { exportTask?.cancel() }
}

@MainActor
struct ArchiveWindow: View {
  @StateObject private var model: ArchiveModel
  @StateObject private var playback = AudioPlaybackModel.shared
  @StateObject private var lab = FilenameLabModel.shared
  @StateObject private var workspace: ArchiveWorkspace
  private let startsLibrary: Bool
  init(model: ArchiveModel? = nil, workspace: ArchiveWorkspace? = nil, startsLibrary: Bool = true) {
    _model = StateObject(wrappedValue: model ?? ArchiveModel())
    _workspace = StateObject(wrappedValue: workspace ?? .shared)
    self.startsLibrary = startsLibrary
  }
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
          library.frame(minWidth: 510, idealWidth: 600, maxWidth: .infinity)
          destinationPanel.frame(minWidth: 510, idealWidth: 600, maxWidth: .infinity)
        }
        footer
      }
    }
    .overlay {
      if model.loadingAudio {
        VStack(spacing: 14) {
          ProgressView().controlSize(.large)
          Text("Loading Audio Files…").font(.title3.bold())
          Text("Reading your Voice Memos library and checking local audio.").font(.callout)
            .foregroundStyle(.secondary)
        }.padding(30).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
          .accessibilityElement(children: .combine)
      }
    }
    .tint(accent)
    .toolbar {
      ToolbarItem {
        Button {
          showingAccessHelp = true
        } label: {
          Label("Full Disk Access…", systemImage: "lock.shield")
        }
        .labelStyle(.titleAndIcon)
      }
      ToolbarItem {
        Button {
          playback.stop()
          model.load()
        } label: {
          Label("Refresh", systemImage: "arrow.clockwise")
        }
        .labelStyle(.titleAndIcon)
        .disabled(model.busy)
      }
    }
    .task { if startsLibrary { model.start() } }
    .sheet(isPresented: $showingAccessHelp) { accessHelp }
    .alert(
      "Voice Memo Archiver",
      isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })
    ) {
      Button("Open Full Disk Access Settings") {
        model.error = nil
        openAccessSettings()
      }
      Button("OK") { model.error = nil }
    } message: {
      Text(model.error ?? "")
    }
  }
  private var accessHelp: some View {
    VStack(alignment: .leading, spacing: 18) {
      Label("Connect your Voice Memos library", systemImage: "lock.shield")
        .font(.title2.bold())
      Text(
        "macOS requires you to grant Full Disk Access. Voice Memo Archiver can open Settings, but cannot enable permission for you."
      )
      Text(
        "1. Open Full Disk Access settings.\n2. Add Voice Memo Archiver from Applications with the + button and turn it on.\n3. Quit this app with ⌘Q and reopen it. The library loads automatically."
      )
      Text(
        "The old VoiceMemoInventory tool has been retired. If its entry remains in Full Disk Access, select it and click − to remove its permission."
      )
      .font(.callout).foregroundStyle(.secondary)
      Text(
        "Local development builds may need permission again after an update. Keep the app in Applications. Consistent certificate signing can preserve its identity across builds; it does not grant permission automatically."
      )
      .font(.callout).foregroundStyle(.secondary)
      HStack {
        Button("Open Full Disk Access Settings", action: openAccessSettings).buttonStyle(
          .borderedProminent)
        Spacer()
        Button("Done") { showingAccessHelp = false }.keyboardShortcut(.defaultAction)
      }
    }.padding(28).frame(width: 540)
  }

  private func openAccessSettings() {
    let pane = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    if !NSWorkspace.shared.open(pane) {
      NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }
  }

  private var sidebar: some View {
    List(selection: $model.scope) {
      Section("LIBRARY") {
        nav(
          "All Recordings", icon: "waveform", key: "active",
          count: model.entries.filter { $0.recording.status == .active }.count)
        nav(
          "Recently Deleted", icon: "trash", key: "deleted",
          count: model.entries.filter { $0.recording.status == .recentlyDeleted }.count)
        if model.entries.contains(where: { $0.recording.status == .unknown }) {
          nav(
            "Needs Review", icon: "questionmark.circle", key: "unknown",
            count: model.entries.filter { $0.recording.status == .unknown }.count)
        }
      }
      Section("YEARS · UTC") {
        ForEach(model.years, id: \.self) { year in
          nav(
            String(year), icon: "calendar", key: "year:\(year)",
            count: model.entries.filter {
              $0.recording.status == .active && ArchiveModel.year($0.recording.date) == year
            }.count)
        }
      }
      Section("VOICE MEMOS FOLDERS") {
        ForEach(model.folders.keys.sorted(), id: \.self) { id in
          nav(
            model.folders[id] ?? "Folder \(id)", icon: "folder", key: "folder:\(id)",
            count: model.entries.filter {
              $0.recording.status == .active && $0.recording.folderID == id
            }.count)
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
    HStack {
      Label(title, systemImage: icon)
      Spacer()
      Text(count.formatted()).foregroundStyle(.secondary).monospacedDigit()
    }.tag(key)
  }
  private var header: some View {
    HStack {
      VStack(alignment: .leading, spacing: 5) {
        ArchiverWordmark()
        Text("Browse your library. Choose what to keep. Archive the original audio.")
          .font(.callout).foregroundStyle(.secondary)
      }
      Spacer()
      Picker("Output", selection: $workspace.tab) {
        ForEach(["Archive", "Transcripts", "Naming"], id: \.self) { Text($0).tag($0) }
      }.pickerStyle(.segmented).labelsHidden().frame(width: 330).accessibilityLabel(
        "Archive workflow")
    }.padding(24).background(Color(nsColor: .windowBackgroundColor))
  }
  private var sourceSelectionStatus:SelectionStatus {
    let ids=Set(model.visible.filter{$0.entry.recording.status == .active}.map(\.id))
    return SelectionStatus(total:ids.count,selected:model.checked.intersection(ids).count)
  }
  private var library: some View {
    VStack(alignment: .leading, spacing: 0) {
      ArchiveAreaHeading(
        title: "Voice Memo Source", subtitle: "Browse, listen and choose your recordings",
        symbol: "waveform")
      HStack {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("Search recordings", text: $model.search).textFieldStyle(.plain)
        Text("\(model.visible.count) shown").font(.caption).foregroundStyle(.secondary)
      }.padding(.horizontal, 14).frame(height: 52)
      Divider()
      HStack {
        SelectAllCheckbox(status:sourceSelectionStatus) {model.selectVisible($0)}.fixedSize()
        Spacer()
      }.buttonStyle(.borderless).font(.caption).padding(.horizontal, 12).frame(height: 40)
      if model.entries.isEmpty {
        ContentUnavailableView {
          Label("Start with your library", systemImage: "waveform")
        } description: {
          Text(
            "Open Voice Memos and let it sync, then use Refresh to try again. If access is denied, grant Voice Memo Archiver Full Disk Access in System Settings and reopen it."
          )
        }
      } else {
        AudioFileTable(
          rows: model.visible.map { item in
            AudioFileRow(
              id: String(item.id), name: item.entry.recording.title ?? "Untitled",
              date: item.entry.recording.date, duration: item.entry.audioDuration,
              bytes: item.entry.bytes,
              detail: !item.entry.issues.isEmpty
                ? "Needs review"
                : item.entry.recording.id.flatMap { model.filenameDrafts[$0] }.map {
                  "Save as: \($0)"
                }, selectable: item.entry.recording.status == .active)
          },
          highlighted: Binding(
            get: { focused.map(String.init) }, set: { focused = $0.flatMap(Int64.init) }),
          checked: Set(model.checked.map(String.init)),
          toggle: { id, value in if let row = Int64(id) { model.toggle(row, value) } },
          play: { id in
            guard let entry = model.entries.first(where: { String($0.recording.row) == id }) else {
              return
            }
            playSource(entry)
          }, edit: { id in focused = Int64(id) })
      }
      if let row = model.entries.first(where: { $0.recording.row == focused }) {
        Divider()
        VStack(alignment: .leading, spacing: 5) {
          Text(row.recording.title ?? "Untitled").font(.headline)
          Text(row.recording.status.rawValue).font(.caption).foregroundStyle(.secondary)
          ForEach(row.issues, id: \.self) { Text($0).font(.caption) }
          Button {
            do {
              try lab.select(
                row, reader: model.reader, currentFilename: model.filename(for: row.recording))
              FilenameLabWindowController.shared.present { recording, name in
                let safe = try ArchiveNaming.filename(for: recording, override: name)
                model.setFilename(safe, for: recording)
                return safe
              }
            } catch { model.error = error.localizedDescription }
          } label: {
            Label("Filename Lab…", systemImage: "flask")
          }
          .disabled(
            lab.busy || row.recording.status != .active || row.audioDuration == nil
              || !row.issues.isEmpty)

          if row.recording.status == .active, row.recording.id != nil {
            Text("Save as").font(.caption.bold()).padding(.top, 4)
            HStack {
              TextField(
                "Archive filename",
                text: Binding(
                  get: { model.filename(for: row.recording) },
                  set: { model.setFilename($0, for: row.recording) })
              )
              .textFieldStyle(.roundedBorder)
              .accessibilityLabel("Archive filename")
              Button("Reset") { model.resetFilename(for: row.recording) }
                .disabled(row.recording.id.map { model.filenameDrafts[$0] == nil } ?? true)
            }
            if let actual = try? ArchiveNaming.filename(
              for: row.recording, override: row.recording.id.flatMap { model.filenameDrafts[$0] })
            {
              Text("Will save as: \(actual)").font(.caption).foregroundStyle(.secondary)
                .textSelection(.enabled)
            } else {
              Text("Enter a filename before exporting.").font(.caption).foregroundStyle(.orange)
            }
            Text("This changes the archive copy’s filename. Your Voice Memos title stays the same.")
              .font(.caption).foregroundStyle(.secondary)
          }

        }.padding(14)
      }
    }.background(Color(nsColor: .controlBackgroundColor)).disabled(model.busy)
  }
  private func playSource(_ entry: InventoryEntry) {
    do {
      try playback.open(entry.recording, reader: model.reader)
      AudioPlaybackWindowController.shared.present()
    } catch { model.error = error.localizedDescription }
  }
  private var destinationPanel: some View {
    Group {
      if workspace.tab == "Archive" {
        archivePanel.disabled(workspace.busy)
      } else {
        ProductionArchiveView(workspace: workspace, naming: workspace.tab == "Naming").disabled(
          model.busy)
      }
    }.background(Color(nsColor: .controlBackgroundColor))
  }
  private var archiveRows: [AudioFileRow] {
    model.selected.filter {
      model.archiveSearch.isEmpty
        || model.filename(for: $0.recording).localizedStandardContains(model.archiveSearch)
    }.map { entry in
      let item = model.plan?.items.first { $0.row == entry.recording.row }
      let saved =
        model.result?.receipt.entries.contains {
          $0.row == entry.recording.row && $0.result == "verified"
        } == true
      return AudioFileRow(
        id: String(entry.recording.row), name: model.filename(for: entry.recording),
        date: entry.recording.date, duration: entry.audioDuration, bytes: entry.bytes,
        detail: saved
          ? "Saved and verified"
          : item.map { ($0.reasons + $0.warnings).joined(separator: "; ") }.flatMap {
            $0.isEmpty ? nil : $0
          })
    }
  }
  private var archivePanel: some View {
    VStack(spacing: 0) {
      ArchiveAreaHeading(
        title: "Audio File Destination",
        subtitle: model.parent?.path ?? "Choose where your audio files will be saved",
        symbol: "folder", folderPath: model.parent != nil, actionTitle: "Choose…",
        action: { model.chooseParent() })
      HStack {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("Search recordings", text: $model.archiveSearch).textFieldStyle(.plain)
        if !model.checked.isEmpty {
          Button(
            "Export \(model.candidates.count == 0 ? model.checked.count : model.candidates.count) Recordings"
          ) { model.export() }
          .buttonStyle(PrimaryActionStyle()).disabled(
            model.preparing || model.plan == nil || model.candidates.isEmpty || model.result != nil)
        }
      }.padding(.horizontal, 14).frame(height: 52)
      Divider()
      HStack {
        Text("\(model.selected.count) selected").font(.caption).foregroundStyle(.secondary)
        if model.preparing { ProgressView().controlSize(.small) }
        Spacer()
        if !model.exclusions.isEmpty {
          Label("\(model.exclusions.count) excluded", systemImage: "exclamationmark.triangle").font(
            .caption)
        }
        Button("Clear All") {
          model.checked.removeAll()
          model.invalidate()
        }.buttonStyle(.borderless).font(.caption)
      }.padding(.horizontal, 12).frame(height: 40)
      AudioFileTable(
        rows: archiveRows,
        highlighted: Binding(
          get: { focused.map(String.init) }, set: { focused = $0.flatMap(Int64.init) }),
        checked: Set(model.checked.map(String.init)),
        toggle: { id, value in if let row = Int64(id) { model.toggle(row, value) } },
        play: { id in
          if let entry = model.entries.first(where: { String($0.recording.row) == id }) {
            playSource(entry)
          }
        })
      if let result = model.result {
        HStack {
          Text(
            "\(result.receipt.entries.filter{$0.result=="verified"}.count) verified · \(result.receipt.entries.filter{$0.result=="failed"}.count) failed"
          ).font(.caption)
          Spacer()
          Button("Transcribe…") { workspace.tab = "Transcripts" }
        }.padding(12)
        ForEach(result.receipt.entries.filter { $0.result == "failed" }, id: \.row) { entry in
          Text(entry.reasons.joined(separator: "; ")).font(.caption).padding(.horizontal, 12)
        }
      }
    }.disabled(model.busy)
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
      Text(AppBuild.label).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        .textSelection(.enabled).help("Version and build number")
    }.padding(12).background(.bar)
  }
  private func duration(_ seconds: Double?) -> String {
    guard let seconds else { return "—" }
    let value = Int(seconds)
    return String(format: "%d:%02d", value / 60, value % 60)
  }
}
