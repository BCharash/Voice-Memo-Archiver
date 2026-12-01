import AppKit
import ArchiveCore
import SwiftUI
import TranscriptionCore

struct ProductionArchiveView: View {
  @ObservedObject var workspace: ArchiveWorkspace
  let naming: Bool
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Button("Open Saved Archive…") { workspace.choose() }.disabled(workspace.busy)
          if let root = workspace.archive?.root {
            Button {
              NSWorkspace.shared.open(root)
            } label: {
              Image(systemName: "folder")
            }.help("Show archive in Finder")
          }
        }
        Text(
          workspace.archive?.root.path
            ?? "Export your audio, then optionally transcribe and review filenames here."
        ).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        if let archive = workspace.archive {
          if !archive.pendingRenames.isEmpty {
            Text("A rename needs review or recovery.").font(.headline)
            ForEach(archive.pendingRenames, id: \.self) { folder in
              Button("Review Pending Rename") { workspace.resume(folder) }.disabled(workspace.busy)
            }
          }
          if !archive.warnings.isEmpty {
            DisclosureGroup("Archive warnings (\(archive.warnings.count))") {
              ForEach(archive.warnings, id: \.self) { Text($0).font(.caption) }
            }
            Text(
              "VMA checks this archive folder. Dependencies elsewhere must be reviewed in Memora before renaming."
            ).font(.caption)
          }
          if !naming { transcriptionControls }
          HStack {
            Text("\(archive.audio.count) audio · \(archive.documents.count) transcripts").font(
              .caption)
            Spacer()
            Button("Refresh") { workspace.load(archive.root) }.disabled(workspace.busy)
          }
          List(selection: Binding(get: { workspace.selection }, set: { workspace.select($0) })) {
            ForEach(archive.audio) { item in
              VStack(alignment: .leading, spacing: 3) {
                Text(item.name).lineLimit(2)
                if let issue = item.issue {
                  Label(issue, systemImage: "exclamationmark.triangle").font(.caption)
                } else if archive.documents.contains(where: {
                  $0.transcript.identity.id == item.identity?.id
                }) {
                  Label("Transcript saved", systemImage: "doc.text").font(.caption).foregroundStyle(
                    .secondary)
                }
              }.tag(item.name)
            }
          }.frame(minHeight: 120, idealHeight: 180, maxHeight: 240)
          if let item = workspace.current {
            HStack {
              Button {
                workspace.play()
              } label: {
                Label("Listen", systemImage: "play.circle")
              }
              Text(item.name).font(.caption).lineLimit(1)
            }
            if naming { namingControls }
            if !workspace.documents.isEmpty {
              DisclosureGroup("Transcript") {
                ScrollView {
                  Text(workspace.documents.last?.transcript.body ?? "").textSelection(.enabled)
                    .frame(
                      maxWidth: .infinity, alignment: .leading
                    ).padding(8)
                }.frame(minHeight: 120, maxHeight: 260)
              }
            }
          }
        }
        if workspace.busy {
          ProgressView(value: workspace.progress)
          Button("Stop") { workspace.cancel() }
        }
        if !workspace.lastBackend.isEmpty {
          Text("Last transcription backend: " + workspace.lastBackend).font(.caption)
        }
        Text(workspace.message).font(.caption).textSelection(.enabled)
        if !workspace.failures.isEmpty {
          DisclosureGroup("Batch issues (\(workspace.failures.count))") {
            ForEach(workspace.failures, id: \.self) {
              Text($0).font(.caption).textSelection(.enabled)
            }
          }
        }
        Spacer(minLength: 0)
      }.padding(16)
    }
    .task { await workspace.availability() }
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
  private var transcriptionControls: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Transcribe Saved Archive").font(.headline)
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
      if !workspace.modelReady {
        Button("Download \(workspace.choice.rawValue) (\(workspace.choice.downloadMB) MB)") {
          workspace.download(subject: false)
        }
      }
      Toggle("Suggest filenames after saving each transcript", isOn: $workspace.suggest)
      if workspace.suggest && !workspace.subjectReady {
        Button("Download Subject Model (1.12 GB)") { workspace.download(subject: true) }
        Text(
          "Transcription can run without suggestions. Download the subject model to enable them."
        ).font(.caption)
      }
      Button("Transcribe Archive / Continue") { workspace.transcribe() }.buttonStyle(
        .borderedProminent
      ).disabled(!workspace.modelReady || workspace.archive?.audio.isEmpty != false)
      Text(
        "Saves each TXT immediately in transcription. Existing matching transcripts are skipped. No JSON catalogue is created. Long audio is processed in bounded windows."
      ).font(.caption).foregroundStyle(.secondary)
      if LabBackend.supportsMetal {
        Text(
          "Apple Silicon Metal is available; performance still needs validation on your recipient’s Mac."
        ).font(.caption).foregroundStyle(.secondary)
      }
    }.disabled(workspace.busy)
  }
  private var namingControls: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Audio filename").font(.headline)
      HStack {
        TextField("Current filename", text: $workspace.draft)
        Menu("Suggestions") {
          Button(workspace.current?.name ?? "Current filename") {
            workspace.draft = workspace.current?.name ?? ""
          }
          ForEach(workspace.proposals[workspace.selection ?? ""] ?? [], id: \.self) { name in
            Button(name) { workspace.draft = name }
          }
        }.disabled(workspace.proposals[workspace.selection ?? ""]?.isEmpty != false)
      }
      Button("Suggest Names") { workspace.suggestCurrent() }.disabled(
        !workspace.subjectReady || workspace.documents.isEmpty)
      if !workspace.subjectReady {
        Button("Download Subject Model") { workspace.download(subject: true) }
      }
      Button("Review Rename…") { workspace.reviewRename() }.disabled(
        workspace.draft == workspace.current?.name)
      Text(
        "Renames only the saved audio and linked TXT files. Recording IDs and transcript text are preserved. No changes are made to Voice Memos."
      ).font(.caption).foregroundStyle(.secondary)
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
              Text(plan.documents[index].old + "\n→ " + plan.documents[index].new).font(.caption)
                .textSelection(.enabled)
            }
            if plan.documents.isEmpty { Text("No linked transcripts were found in this archive.") }
          }
        }.frame(maxHeight: 350)
        Text("A temporary recovery folder is retained until every change completes.").font(.caption)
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
