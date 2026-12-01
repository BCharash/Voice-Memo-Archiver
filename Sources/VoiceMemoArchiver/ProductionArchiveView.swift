import AppKit
import ArchiveCore
import SwiftUI
import TranscriptionCore

struct ProductionArchiveView: View {
  @ObservedObject var workspace: ArchiveWorkspace
  let naming: Bool
  var automaticallySuggest = true
  @State private var automaticallyRequested: Set<String> = []
  @State private var showingSettings = false
  var body: some View {
    VStack(spacing: 0) {
      ArchiveAreaHeading(
        title: naming ? "Transcript Naming" : "Transcript Destination",
        subtitle: (naming ? workspace.archive?.root.path : workspace.transcriptDestination?.path)
          ?? "Open your saved audio archive", symbol: naming ? "text.cursor" : "doc.text",
        folderPath: true, actionTitle: "Open Archive…", action: { workspace.choose() })
      HStack {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("Search recordings", text: $workspace.search).textFieldStyle(.plain)
        if !naming && !workspace.checked.isEmpty {
          Button("Transcribe \(workspace.checked.count) Recordings") { workspace.transcribe() }.buttonStyle(PrimaryActionStyle()).disabled(!workspace.modelReady || workspace.busy)
        }
      }.padding(.horizontal, 14).frame(height: 52)
      Divider()
      HStack(spacing: 10) {
        SelectAllCheckbox(status:selectionStatus) {workspace.selectAll($0,naming:naming)}.fixedSize()
        Spacer(minLength: 0)
        if !naming {
          Button {
            showingSettings.toggle()
          } label: {
            Label("Transcription Settings", systemImage: "slider.horizontal.3")
          }
          .popover(isPresented: $showingSettings, arrowEdge: .bottom) { settings }
        } else {
          Text("\(workspace.visibleAudio(naming:true).count) transcripts").foregroundStyle(
            .secondary)
        }
      }.buttonStyle(.borderless).font(.caption).padding(.horizontal, 12).frame(height: 40).disabled(
        workspace.busy)
      AudioFileTable(
        rows: rows,
        highlighted: Binding(get: { workspace.selection }, set: { workspace.select($0) }),
        checked: workspace.checked,
        toggle: { id, value in
          if value { workspace.checked.insert(id) } else { workspace.checked.remove(id) }
        },
        play: { id in
          workspace.select(id)
          workspace.play()
        })
      if naming, workspace.current != nil, !workspace.documents.isEmpty {
        namingControls.padding(14)
      }
      if workspace.current != nil, !workspace.documents.isEmpty {
        DisclosureGroup("Transcript") {
          ScrollView {
            Text(workspace.documents.last?.transcript.body ?? "").textSelection(.enabled).frame(
              maxWidth: .infinity, alignment: .leading
            ).padding(10)
          }.frame(minHeight: 100, maxHeight: 240)
        }.padding(.horizontal, 14).padding(.bottom, 10)
      }
      status
    }.background(Color(nsColor: .controlBackgroundColor))
      .task { await workspace.availability() }
    .task(id: automaticSuggestionID) {
      guard let name=automaticSuggestionID else{return}
      do { try await Task.sleep(nanoseconds:350_000_000) } catch {return}
      guard name==workspace.selection,!workspace.busy else{return}
      automaticallyRequested.insert(name)
      workspace.suggestCurrent()
    }
      .onChange(of: workspace.choice) { _, _ in Task { await workspace.availability() } }
      .alert(
        "Archive",
        isPresented: Binding(
          get: { workspace.error != nil }, set: { if !$0 { workspace.error = nil } })
      ) {
        Button("OK") { workspace.error = nil }
      } message: {
        Text(workspace.error ?? "")
      }
      .sheet(isPresented: Binding(get: { workspace.renamePlan != nil }, set: { _ in })) {
        renameReview
      }
  }
  private var selectionStatus: SelectionStatus {
    let ids=Set(workspace.visibleAudio(naming:naming).filter{$0.issue==nil}.map(\.name))
    return SelectionStatus(total:ids.count,selected:workspace.checked.intersection(ids).count)
  }
  private var automaticSuggestionID: String? {
    guard automaticallySuggest,naming,workspace.subjectReady,!workspace.busy,
      !workspace.documents.isEmpty,let name=workspace.selection,
      workspace.proposals[name]==nil,!automaticallyRequested.contains(name) else{return nil}
    return name
  }
  private var rows: [AudioFileRow] {
    workspace.visibleAudio(naming: naming).map { item in
      let docs =
        workspace.archive?.documents.filter { $0.transcript.identity.id == item.identity?.id } ?? []
      let url = workspace.archive?.root.appendingPathComponent(item.name)
      let bytes = url.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }.map(
        Int64.init)
      return AudioFileRow(
        id: item.name, name: item.name, date: item.date, duration: item.duration, bytes: bytes,
        detail: item.issue
          ?? (docs.isEmpty
            ? nil : "TXT · " + docs.map { $0.transcript.model }.joined(separator: ", ")),
        selectable: item.issue == nil)
    }
  }
  private var status: some View {
    VStack(alignment: .leading, spacing: 6) {
      if workspace.busy {
        HStack {
          ProgressView(value: workspace.progress)
          Button("Stop") { workspace.cancel() }
        }
      }
      if let archive = workspace.archive {
        if !archive.pendingRenames.isEmpty {
          ForEach(archive.pendingRenames, id: \.self) { folder in
            Button("Review Pending Rename") { workspace.resume(folder) }.disabled(workspace.busy)
          }
        }
        if !archive.warnings.isEmpty {
          DisclosureGroup("Archive warnings (\(archive.warnings.count))") {
            ForEach(archive.warnings, id: \.self) { Text($0).font(.caption) }
          }
        }
      }
      if !naming && !workspace.modelReady {
        Button("Choose / Download Transcription Model…") { showingSettings = true }.buttonStyle(
          .link)
      }
      Text(workspace.message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
      if !workspace.lastBackend.isEmpty {
        Text("Last backend: " + workspace.lastBackend).font(.caption).foregroundStyle(.secondary)
      }
      if !workspace.failures.isEmpty {
        DisclosureGroup("Batch issues (\(workspace.failures.count))") {
          ForEach(workspace.failures, id: \.self) {
            Text($0).font(.caption).textSelection(.enabled)
          }
        }
      }
    }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
  }
  private var settings: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text("Transcription Settings").font(.title2)
        Spacer()
        Button("Done") { showingSettings = false }
      }
      Form {
        Picker("Model", selection: $workspace.choice) {
          ForEach(WhisperModelChoice.allCases) { Text($0.rawValue).tag($0) }
        }
        Picker("Hardware", selection: $workspace.backend) {
          Text("CPU").tag(LabBackend.cpu)
          if LabBackend.supportsMetal { Text("Metal + CPU").tag(LabBackend.metal) }
        }
        Picker("Language", selection: $workspace.language) {
          Text("English").tag("en")
          Text("Portuguese").tag("pt")
          Text("Detect language").tag("auto")
        }
        Stepper(
          "CPU threads: \(workspace.threads)", value: $workspace.threads,
          in: 1...max(1, ProcessInfo.processInfo.activeProcessorCount))
      }
      if !workspace.modelReady {
        Button("Download \(workspace.choice.rawValue) (\(workspace.choice.downloadMB) MB)") {
          workspace.download(subject: false)
        }
      }
      if workspace.choice == .large {
        Text("Large uses more memory and can be slow on an Intel Mac. Download: 3.1 GB.").font(
          .caption
        ).foregroundStyle(.secondary)
      }
      Toggle("Suggest filenames after saving each transcript", isOn: $workspace.suggest)
      if workspace.suggest && !workspace.subjectReady {
        Button("Download Subject Model (1.12 GB)") { workspace.download(subject: true) }
      }
      Divider()
      Text("Save transcripts to").font(.headline)
      Text(workspace.transcriptDestination?.path ?? "The archive’s transcription folder").font(
        .system(size: 14)
      ).textSelection(.enabled)
      HStack {
        Button("Choose Folder…") { workspace.chooseTranscriptDestination() }
        Button("Use transcription Folder") { workspace.useDefaultTranscriptDestination() }.disabled(
          workspace.customTranscriptDestination == nil)
      }
      Text(
        "Settings are remembered. Each completed TXT is saved immediately; existing matching transcripts are skipped."
      ).font(.caption).foregroundStyle(.secondary)
    }.padding(22).frame(width: 450).disabled(workspace.busy)
  }
  private var namingControls: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        TextField("Audio filename", text: $workspace.draft).textFieldStyle(.roundedBorder)
        Menu("Suggested Names") {
          Button(workspace.current?.name ?? "Current filename") {
            workspace.draft = workspace.current?.name ?? ""
          }
          ForEach(workspace.proposals[workspace.selection ?? ""] ?? [], id: \.self) { name in
            Button(name) { workspace.draft = name }
          }
        }
      }
      HStack {
        Button("Suggest Names") { workspace.suggestCurrent() }.disabled(
          !workspace.subjectReady || workspace.documents.isEmpty)
        if !workspace.subjectReady {
          Button("Download Subject Model") { workspace.download(subject: true) }
        }
        Spacer()
        Button("Review Rename…") { workspace.reviewRename() }.disabled(
          workspace.draft == workspace.current?.name)
      }.controlSize(.small)
    }.disabled(workspace.busy)
  }
  private var renameReview: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Review Archive Rename").font(.title2)
      if let plan = workspace.renamePlan {
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            Text(plan.audio.old + "\n→ " + plan.audio.new).textSelection(.enabled)
            ForEach(plan.documents.indices, id: \.self) { index in
              Text(
                (plan.documents[index].rootPath.map { $0 + "/" } ?? "") + plan.documents[index].old
                  + "\n→ " + plan.documents[index].new
              ).font(.caption).textSelection(.enabled)
            }
            if plan.documents.isEmpty { Text("No linked transcripts were found in this archive.") }
          }
        }.frame(maxHeight: 350)
        Text("Recovery files are retained until every change completes.").font(.caption)
        HStack {
          Button("Cancel Before Rename") { workspace.finishRename(apply: false) }
          Spacer()
          Button("Apply / Resume Rename") { workspace.finishRename(apply: true) }.buttonStyle(
            .borderedProminent)
        }.disabled(workspace.busy)
        if workspace.busy { ProgressView() }
        if let error = workspace.error { Text(error).font(.caption).textSelection(.enabled) }
      }
    }.padding(24).frame(width: 580)
  }
}
