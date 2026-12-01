import AppKit
import ArchiveCore
import InventoryCore
import SwiftUI
import TranscriptionCore

@MainActor
final class ArchiveWorkspace: ObservableObject {
  static let shared = ArchiveWorkspace()
  @Published var archive: SavedArchive?
  @Published var busy = false
  @Published var message = "Open a saved audio archive, or export recordings first."
  @Published var error: String?
  @Published var tab = "Archive"
  @Published var selection: String?
  @Published var draft = ""
  @Published var proposals: [String: [String]] = [:]
  @Published var choice: WhisperModelChoice = .small {
    didSet { defaults.set(choice.rawValue, forKey: "transcription.model") }
  }
  @Published var backend: LabBackend = LabBackend.supportsMetal ? .metal : .cpu {
    didSet { defaults.set(backend.rawValue, forKey: "transcription.backend") }
  }
  @Published var language = "en" {
    didSet { defaults.set(language, forKey: "transcription.language") }
  }
  @Published var threads = min(4, ProcessInfo.processInfo.activeProcessorCount) {
    didSet { defaults.set(threads, forKey: "transcription.threads") }
  }
  @Published var suggest = true {
    didSet { defaults.set(suggest, forKey: "transcription.suggest") }
  }
  @Published var modelReady = false
  @Published var subjectReady = false
  @Published var progress = 0.0
  @Published var lastBackend = ""
  @Published var failures: [String] = []
  @Published var renamePlan: ArchiveRenamePlan?
  @Published var checked: Set<String> = []
  @Published var search = ""
  @Published var customTranscriptDestination: URL? {
    didSet { defaults.set(customTranscriptDestination?.path, forKey: "transcription.destination") }
  }
  private let defaults: UserDefaults
  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    choice =
      defaults.string(forKey: "transcription.model").flatMap(WhisperModelChoice.init(rawValue:))
      ?? .small
    let savedBackend = defaults.string(forKey: "transcription.backend").flatMap(
      LabBackend.init(rawValue:))
    backend = LabBackend.supportsMetal ? (savedBackend ?? .metal) : .cpu
    language =
      ["en", "pt", "auto"].contains(defaults.string(forKey: "transcription.language") ?? "")
      ? defaults.string(forKey: "transcription.language")! : "en"
    let savedThreads = defaults.integer(forKey: "transcription.threads")
    threads = max(
      1, min(savedThreads > 0 ? savedThreads : 4, ProcessInfo.processInfo.activeProcessorCount))
    suggest =
      defaults.object(forKey: "transcription.suggest") == nil
      ? true : defaults.bool(forKey: "transcription.suggest")
    customTranscriptDestination = defaults.string(forKey: "transcription.destination").map {
      URL(fileURLWithPath: $0, isDirectory: true)
    }
  }
  var transcriptDestination: URL? {
    customTranscriptDestination
      ?? archive?.root.appendingPathComponent("transcription", isDirectory: true)
  }
  func chooseTranscriptDestination() {
    guard !busy else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.prompt = "Choose Transcript Destination"
    if panel.runModal() == .OK, let url = panel.url {
      customTranscriptDestination = url
      if let root = archive?.root { load(root, preserveProposals: true) }
    }
  }
  func useDefaultTranscriptDestination() {
    customTranscriptDestination = nil
    if let root = archive?.root { load(root, preserveProposals: true) }
  }
  func selectAll(_ value: Bool, naming: Bool = false) {
    let names = visibleAudio(naming: naming).filter { $0.issue == nil }.map(\.name)
    if value { checked.formUnion(names) } else { checked.subtract(names) }
  }
  func visibleAudio(naming: Bool) -> [SavedAudio] {
    (archive?.audio ?? []).filter { item in
      (!naming || archive!.documents.contains { $0.transcript.identity.id == item.identity?.id })
        && (search.isEmpty || item.name.localizedStandardContains(search))
    }
  }
  private var cancellation: LabCancellation?
  private var task: Task<Void, Never>?
  var current: SavedAudio? { archive?.audio.first { $0.name == selection } }
  var documents: [SavedDocument] {
    guard let id = current?.identity?.id else { return [] }
    return archive?.documents.filter { $0.transcript.identity.id == id } ?? []
  }
  func choose() {
    guard !busy, !FilenameLabModel.shared.busy else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.prompt = "Open Archive"
    if panel.runModal() == .OK, let url = panel.url { load(url) }
  }
  func load(
    _ url: URL, dates: [String: Date] = [:], preserveProposals: Bool = false,
    selecting: String? = nil
  ) {
    guard !busy else { return }
    busy = true
    message = "Loading saved audio and transcripts…"
    selection = nil
    renamePlan = nil
    task = Task {
      do {
        let destination = customTranscriptDestination
        archive = try await Task.detached {
          try await SavedArchive.scan(url, dates: dates, transcriptDestination: destination)
        }.value
        checked.formIntersection(Set(archive?.audio.map(\.name) ?? []))
        if !preserveProposals { proposals = [:] }
        select(selecting ?? archive?.audio.first?.name)
        message =
          "\(archive?.audio.count ?? 0) audio files · \(archive?.documents.count ?? 0) transcripts"
      } catch { self.error = error.localizedDescription }
      busy = false
      await availability()
    }
  }
  func availability() async {
    let selected=choice
    let ready=await ModelStore.whisper(selected).isAvailable()
    guard selected==choice else{return}
    modelReady=ready
    subjectReady = await ModelStore.subject.isAvailable()
  }
  func select(_ name: String?) {
    selection = name
    draft = name ?? ""
  }
  func download(subject: Bool) {
    guard !busy, !FilenameLabModel.shared.busy else { return }
    busy = true
    let store = subject ? ModelStore.subject : ModelStore.whisper(choice)
    task = Task {
      do {
        try await store.download { done, total in
          Task { @MainActor in
            self.progress = Double(done) / Double(total)
            self.message = "Downloading model · \(Int(self.progress*100))%"
          }
        }
        message = "Model ready."
      } catch { self.error = error.localizedDescription }
      busy = false
      await availability()
    }
  }
  func cancel() {
    cancellation?.cancel()
    task?.cancel()
  }
  func transcribe() {
    guard !busy, !FilenameLabModel.shared.busy, let snapshot = archive else { return }
    guard snapshot.pendingRenames.isEmpty, snapshot.transcriptionIssues.isEmpty else {
      error = "Review the archive warnings before transcribing."
      return
    }
    let selectedItems = snapshot.audio.filter { checked.contains($0.name) }
    guard !selectedItems.isEmpty else {
      error = "Select recordings to transcribe."
      return
    }
    let destination = customTranscriptDestination
    let choice = choice
    let backend = backend
    let language = language
    let threads = threads
    let suggest = suggest && subjectReady
    let token = LabCancellation()
    cancellation = token
    busy = true
    progress = 0
    failures = []
    task = Task {
      let weights = await ModelStore.whisper(choice).modelURL
      let qwen = await ModelStore.subject.modelURL
      var completed = 0
      for item in selectedItems {
        if token.isCancelled || Task.isCancelled { break }
        defer {
          completed += 1
          progress = Double(completed) / Double(max(1, selectedItems.count))
        }
        do {
          guard item.issue == nil, let identity = item.identity else {
            throw ArchiveError(item.issue ?? "Unknown audio identity.")
          }
          if try await Task.detached(operation: {
            try snapshot.completed(item, model: choice.transcriptModel, destination: destination)
          }).value {
            message = "Already saved: \(item.name)"
            continue
          }
          message = "Transcribing \(completed+1)/\(selectedItems.count) · \(item.name)"
          let hash = try await Task.detached {
            try SafeFiles.digest(ScopedFile(path: item.name), roots: [snapshot.root])
          }.value
          let output = try await ArchiveTranscriber.transcribe(
            item, root: snapshot.root, model: weights, choice: choice, language: language,
            backend: backend, threads: threads, cancellation: token
          ) { status in Task { @MainActor in self.message = "\(item.name) · \(status)" } }
          if token.isCancelled { throw CancellationError() }
          guard
            hash
              == (try await Task.detached {
                try SafeFiles.digest(ScopedFile(path: item.name), roots: [snapshot.root])
              }.value)
          else { throw ArchiveError("Audio changed; transcript was not saved.") }
          var transcript = MemoraTranscript(
            audioName: item.name, archiveID: snapshot.archiveID, identity: identity,
            model: choice.transcriptModel, date: item.date, duration: item.duration,
            audioHash: hash, body: output.text)
          transcript.extra = [
            "Original Audio Folder: \(snapshot.root.lastPathComponent)",
            "VMA Backend: \(output.backend)",
          ]
          let saved = try await Task.detached {
            try snapshot.save(transcript, destination: destination)
          }.value
          lastBackend = output.backend
          archive?.documents.append(saved)
          message = "Saved \(saved.path) · \(output.backend)"
          if suggest {
            message = "Identifying subjects · \(item.name)"
            let sources = TranscriptInputs.sources(
              text: output.text, tokens: output.tokens, audioSeconds: item.duration)
            let run = try await SubjectEngine.shared.identify(
              sources: sources, originalTitle: item.name, model: qwen, backend: backend,
              cpuThreads: threads, cancellation: token
            ) { _ in }
            proposals[item.name] = ArchiveTranscriber.choices(run.suggestions, current: item.name)
          }
        } catch is CancellationError { break } catch {
          failures.append("\(item.name): \(error.localizedDescription)")
        }
      }
      message =
        token.isCancelled || Task.isCancelled
        ? "Stopped. Completed transcripts are saved; reopen the archive to continue."
        : "Batch finished · \(failures.count) issues. Completed transcripts are saved."
      busy = false
      cancellation = nil
    }
  }
  func suggestCurrent() {
    guard !busy, !FilenameLabModel.shared.busy, let item = current, let document = documents.last
    else { return }
    let token = LabCancellation()
    cancellation = token
    busy = true
    message = "Identifying the subject…"
    let backend = backend
    let threads = threads
    task = Task {
      do {
        let text = document.transcript.body
        // A re-opened TXT has no reliable word timing; do not invent a 30-second cutoff.
        let sources: [SuggestionMethod: String] = [
          .sentences: SubjectPrompt.firstMeaningfulSentence(text),
          .twoSentences: SubjectPrompt.openingSentences(text), .full: text,
        ]
        let run = try await SubjectEngine.shared.identify(
          sources: sources, originalTitle: item.name, model: await ModelStore.subject.modelURL,
          backend: backend, cpuThreads: threads, cancellation: token
        ) { _ in }
        proposals[item.name] = ArchiveTranscriber.choices(run.suggestions, current: item.name)
        message = "Suggestions ready. Choose or edit a filename, then review."
      } catch is CancellationError { message = "Suggestions stopped." } catch {
        self.error = error.localizedDescription
      }
      busy = false
      cancellation = nil
    }
  }
  func reviewRename() {
    guard !busy, let archive, let item = current else { return }
    busy = true
    let name = draft
    task = Task {
      do {
        renamePlan = try await Task.detached {
          try ArchiveRenamePlan.prepare(archive: archive, item: item, name: name)
        }.value
      } catch { self.error = error.localizedDescription }
      busy = false
    }
  }
  func finishRename(apply: Bool) {
    guard let plan = renamePlan, let root = archive?.root, !busy else { return }
    busy = true
    let authorized = customTranscriptDestination.map { [$0] } ?? []
    task = Task {
      do {
        try await Task.detached {
          if apply {
            try plan.apply(root: root, authorizedTranscriptRoots: authorized)
          } else {
            try plan.cancelReview(root: root)
          }
        }.value
        renamePlan = nil
        busy = false
        if apply { proposals.removeValue(forKey: plan.audio.old) }
        load(root, preserveProposals: true, selecting: apply ? plan.audio.new : plan.audio.old)
      } catch {
        self.error = error.localizedDescription
        busy = false
      }
    }
  }
  func resume(_ folder: String) {
    guard let root = archive?.root, !busy else { return }
    do { renamePlan = try ArchiveRenamePlan.load(root: root, folder: folder) } catch {
      self.error = error.localizedDescription
    }
  }
  func play() {
    guard let item = current, let root = archive?.root else { return }
    do {
      try AudioPlaybackModel.shared.open(
        url: root.appendingPathComponent(item.name), title: item.name)
      AudioPlaybackWindowController.shared.present()
    } catch { self.error = error.localizedDescription }
  }
}
