import AppKit
import SwiftUI
import UniformTypeIdentifiers
import InventoryCore
import TranscriptionCore

@MainActor
final class FilenameLabModel: ObservableObject {
    static let shared = FilenameLabModel()
    @Published var recording: Recording?
    @Published var downloadedWhisper: Set<WhisperModelChoice> = []
    @Published var whisperModel: WhisperModelChoice = WhisperModelChoice(rawValue: UserDefaults.standard.string(forKey: "lab.whisperModel") ?? "") ?? .base {
        didSet { UserDefaults.standard.set(whisperModel.rawValue, forKey: "lab.whisperModel") }
    }
    var available: Bool { downloadedWhisper.contains(whisperModel) }
    var requiresTranscription: Bool { transcript == nil || transcript?.variant != whisperModel }
    @Published var subjectAvailable = false
    @Published var subjectSources: [SuggestionMethod: String] = [:]
    @Published var subjectRun: SubjectRun?
    @Published var busy = false
    @Published var downloading = false
    @Published var phase = "Check transcription before experimenting with filename suggestions."
    @Published var fraction: Double?
    @Published var transcript: LabTranscript?
    @Published var problem: String?
    @Published var language = "en"
    @Published var backend: LabBackend = .cpu
    @Published var cpuThreads = min(4, ProcessInfo.processInfo.activeProcessorCount)
    @Published var comparisons: [LabTranscript] = []
    @Published var resident = false
    @Published var suggestions: [FilenameSuggestion] = []
    @Published var suggestionDrafts: [SuggestionMethod: String] = [:]
    @Published var currentFilename = ""
    @Published var appliedMessage: String?
    private var task: Task<Void, Never>?
    private var cancellation: LabCancellation?
    private var operation = UUID()
    private var reader = LibraryReader()
    var playbackReader: LibraryReader { reader }

    func select(_ entry: InventoryEntry, reader: LibraryReader, currentFilename: String) throws {
        guard !busy else { throw LabError("The lab is already working on a recording. Cancel or let it finish first.") }
        guard entry.recording.status == .active, entry.audioDuration != nil, entry.issues.isEmpty else {
            throw LabError("Choose an active recording that passed the local audio checks.")
        }
        if let seconds = entry.audioDuration, seconds > AudioDecoder.maximumSeconds {
            throw LabError("Choose a recording of 30 minutes or less for this first lab checkpoint.")
        }
        if let previous = recording, previous.id == entry.recording.id, previous.id != nil,
           previous.relativePath == entry.recording.relativePath, previous.title == entry.recording.title,
           previous.expectedDuration == entry.recording.expectedDuration, previous.localDuration == entry.recording.localDuration,
           let cached = transcript,
           let current = try? AudioSourceIdentity.capture(reader.playbackURL(for: entry.recording)), current == cached.sourceIdentity {
            self.reader = reader; recording = entry.recording; self.currentFilename = currentFilename
            phase = "Using the cached full transcript. Generate all four titles without transcribing again."
            return
        }
        self.reader = reader; recording = entry.recording
        self.currentFilename = currentFilename
        suggestions = []; suggestionDrafts = [:]; appliedMessage = nil
        subjectSources = [:]; subjectRun = nil
        transcript = nil; comparisons = []; problem = nil; fraction = nil
        phase = "Ready for a one-recording transcription test."
        Task {
            var downloaded: Set<WhisperModelChoice> = []
            for choice in WhisperModelChoice.allCases where await ModelStore.whisper(choice).isAvailable() { downloaded.insert(choice) }
            downloadedWhisper = downloaded
            subjectAvailable = await ModelStore.subject.isAvailable()
        }
    }
    func download() {
        guard !busy, !ArchiveWorkspace.shared.busy else { return }
        let choice = whisperModel
        let store = ModelStore.whisper(choice)
        begin("Downloading \(choice.name)…", download: true)
        let id = operation
        task = Task {
            do {
                try await store.download { done, total in
                    Task { @MainActor in
                        guard self.operation == id else { return }
                        self.fraction = min(1, Double(done) / Double(total))
                        self.phase = "Downloading model: \(done / 1_000_000) / \(total / 1_000_000) MB"
                    }
                }
                downloadedWhisper.insert(choice)
                phase = "Model saved locally. Its checksum will also be checked before loading."
            } catch {
                if await store.isAvailable() { downloadedWhisper.insert(choice) } else { downloadedWhisper.remove(choice) }
                handle(error)
            }
            operation = UUID()
            busy = false; downloading = false; fraction = nil; task = nil
        }
    }
    func downloadSubject() {
        guard !busy, !ArchiveWorkspace.shared.busy else { return }
        begin("Downloading subject model…", download: true)
        let id = operation
        task = Task {
            do {
                try await ModelStore.subject.download { done, total in
                    Task { @MainActor in
                        guard self.operation == id else { return }
                        self.fraction = min(1, Double(done) / Double(total))
                        self.phase = "Downloading subject model: \(done / 1_000_000) / \(total / 1_000_000) MB"
                    }
                }
                subjectAvailable = true
                phase = "Subject model verified and saved. Identify subjects from the cached transcripts, or analyze audio."
            } catch { subjectAvailable = await ModelStore.subject.isAvailable(); handle(error) }
            operation = UUID(); busy = false; downloading = false; fraction = nil; task = nil
        }
    }
    func identifyCachedSubjects() {
        guard !busy, !ArchiveWorkspace.shared.busy, subjectAvailable, !subjectSources.isEmpty else { return }
        begin("Identifying subjects from cached transcripts…", download: false)
        let flag = LabCancellation(); cancellation = flag
        let sources = subjectSources, id = operation
        task = Task {
            do { try validateCachedAudio(); try await generateSubjects(sources, cancellation: flag, id: id) }
            catch { handle(error) }
            operation = UUID(); busy = false; fraction = nil; cancellation = nil; task = nil
        }
    }
    private func generateSubjects(_ sources: [SuggestionMethod: String], cancellation: LabCancellation, id: UUID) async throws {
        let model = await ModelStore.subject.modelURL
        let result = try await SubjectEngine.shared.identify(sources: sources, originalTitle: recording?.title ?? "", model: model,
            backend: backend, cpuThreads: cpuThreads, cancellation: cancellation) { message in
                Task { @MainActor in
                    guard self.operation == id else { return }
                    self.phase = message; self.fraction = nil
                }
            }
        try Task.checkCancellation()
        for suggestion in result.suggestions {
            suggestions.removeAll { $0.method == suggestion.method }
            suggestions.append(suggestion)
            suggestionDrafts[suggestion.method] = suggestion.filename ?? ""
        }
        subjectRun = result
        phase = "Subject titles ready. Review the supporting quotes before using a name."
    }
    private func validateCachedAudio() throws {
        guard let recording, let cached = transcript,
              try AudioSourceIdentity.capture(reader.playbackURL(for: recording)) == cached.sourceIdentity else {
            transcript = nil; subjectSources = [:]; suggestions = []; suggestionDrafts = [:]; subjectRun = nil
            throw LabError("The source audio changed or the cache is unavailable. Transcribe Again before generating titles.")
        }
    }
    func saveTranscript() {
        guard !busy, let transcript, let recording else { return }
        let panel = NSSavePanel()
        panel.title = "Save full transcript"
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = ((try? ArchiveNaming.filename(for: recording, override: currentFilename)) ?? "Transcript.m4a").replacingOccurrences(of: #"\.m4a$"#, with: ".txt", options: .regularExpression)
        if panel.runModal() == .OK, let url = panel.url {
            do { try (transcript.text + "\n").write(to: url, atomically: true, encoding: .utf8); appliedMessage = "Full transcript saved." }
            catch { problem = error.localizedDescription }
        }
    }
    func analyze() {
        guard !busy, !ArchiveWorkspace.shared.busy, available, let recording else { return }
        begin("Preparing analysis…", download: false)
        transcript = nil
        subjectSources = [:]; suggestions = []; suggestionDrafts = [:]; subjectRun = nil
        appliedMessage = nil
        let id = operation
        let language = language
        let backend = backend
        let threads = cpuThreads
        let variant = whisperModel
        let flag = LabCancellation(); cancellation = flag
        task = Task {
            do {
                let audio = try reader.playbackURL(for: recording)
                let model = await ModelStore.whisper(variant).modelURL
                let result = try await withTaskCancellationHandler(operation: {
                    try await WhisperEngine.shared.transcribe(audio: audio, model: model, variant: variant, language: language, backend: backend, scope: .full, cpuThreads: threads, cancellation: flag) { progress in
                        Task { @MainActor in
                            guard self.operation == id else { return }
                            switch progress {
                            case .validatingModel: self.phase = "Checking model integrity…"; self.fraction = nil
                            case .loadingModel: self.phase = "Loading \(variant.name) into memory…"; self.fraction = nil
                            case .decoding(let value): self.phase = "Preparing local audio…"; self.fraction = value
                            case .transcribing(let percent): self.phase = "Transcribing locally: \(percent)%"; self.fraction = Double(percent) / 100
                            }
                        }
                    }
                }, onCancel: { flag.cancel() })
                // Late Whisper progress must not overwrite the subject-model stage.
                operation = UUID()
                let subjectOperation = operation
                transcript = result; resident = true
                comparisons.append(result)
                if comparisons.count > 6 { comparisons.removeFirst() }
                let sources = TranscriptInputs.sources(text: result.text, tokens: result.tokens, audioSeconds: result.audioSeconds)
                subjectSources = sources
                suggestions = []; suggestionDrafts = [:]; subjectRun = nil
                if subjectAvailable { try await generateSubjects(sources, cancellation: flag, id: subjectOperation) }
                else { phase = "Transcript ready. Download the subject model, then choose Generate All Four Titles; no need to transcribe again." }
            } catch { handle(error) }
            operation = UUID()
            resident = await WhisperEngine.shared.isResident
            busy = false; fraction = nil; cancellation = nil; task = nil
        }
    }
    private func begin(_ phase: String, download: Bool) {
        operation = UUID(); busy = true; downloading = download
        self.phase = phase; fraction = nil; problem = nil
    }
    private func handle(_ error: Error) {
        phase = error is CancellationError ? "Cancelled. No filename was changed." : "The lab could not complete this operation."
        if !(error is CancellationError) { problem = error.localizedDescription }
    }
    func cancel() {
        operation = UUID()
        cancellation?.cancel(); task?.cancel()
        phase = "Cancelling…"; fraction = nil
    }
    func release() {
        guard !busy, !ArchiveWorkspace.shared.busy else { return }
        busy = true
        Task {
            await WhisperEngine.shared.unload()
            resident = false; busy = false
            phase = "Model released from memory. Its download is kept for next time."
        }
    }
}

struct FilenameLabPanel: View {
    @ObservedObject var lab: FilenameLabModel
    let applyFilename: (Recording, String) throws -> String
    let closeWindow: () -> Void
    @StateObject private var playback = AudioPlaybackModel.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Filename Lab", systemImage: "flask").font(.title2.bold())
                Spacer()
                Text("Four-way filename lab").font(.caption).foregroundStyle(.secondary)
                Button("Done") { closeWindow() }.disabled(lab.busy)
            }
            Text("Transcribe once. Compare four subject titles: first sentence, first two sentences, first 30 seconds, and the full transcript. A local language model proposes names; you choose what to use.")
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
            VStack(alignment: .leading, spacing: 16) {
            if let recording = lab.recording {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(recording.title ?? "Untitled recording").font(.headline)
                        if let date = recording.date { Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Button { play(recording) } label: { Label("Listen", systemImage: "play.circle") }.disabled(lab.downloading)
                }
            }
            Divider()
            Picker("Transcription model", selection: $lab.whisperModel) {
                ForEach(WhisperModelChoice.allCases) { choice in Text(choice.rawValue).tag(choice) }
            }.pickerStyle(.segmented).disabled(lab.busy)
            Text("Base and Small are separate optional downloads. Only one Whisper model is loaded at a time; the subject model is unchanged. Small may improve recognition, with higher memory use and longer inference.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(lab.whisperModel.name).font(.headline)
                    Text(lab.available ? "Downloaded · CPU / Metal · local processing" : "Download: about \(lab.whisperModel.downloadMB) MB · audio stays on this Mac")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if !lab.available { Button("Download Model") { lab.download() }.disabled(lab.busy) }
                else {
                    Button("Download Again") { lab.download() }.disabled(lab.busy)
                    Button("Release Loaded Whisper") { lab.release() }.disabled(lab.busy || !lab.resident)
                }
            }
            subjectControls
            HStack {
                Picker("Language", selection: $lab.language) {
                    Text("English").tag("en")
                    Text("Portuguese").tag("pt")
                    Text("Detect automatically").tag("auto")
                }.frame(width: 300).disabled(lab.busy)
                Spacer()
                if lab.busy { Button("Cancel") { lab.cancel() } }
                else {
                    Button(lab.requiresTranscription ? "Transcribe \(lab.whisperModel.rawValue) & Suggest Four" : "Generate All Four Titles") {
                        if lab.requiresTranscription { lab.analyze() } else { lab.identifyCachedSubjects() }
                    }.buttonStyle(.borderedProminent).disabled(lab.requiresTranscription ? !lab.available : !lab.subjectAvailable)
                    if lab.transcript != nil {
                        Button("Transcribe Again") { lab.analyze() }.disabled(!lab.available)
                    }
                }
            }
            Picker("Processing", selection: $lab.backend) {
                ForEach(LabBackend.allCases) { backend in Text(backend.rawValue).tag(backend) }
            }.pickerStyle(.segmented).disabled(lab.busy)
            Stepper("CPU worker threads: \(lab.cpuThreads) / \(ProcessInfo.processInfo.activeProcessorCount)", value: $lab.cpuThreads, in: 1...max(1, ProcessInfo.processInfo.activeProcessorCount))
                .disabled(lab.busy)
                .help("Applies to both models. More threads are not always faster; compare the timings. Cached transcription is reused unless you choose Transcribe Again.")
            Text("Switching CPU/Metal reloads the model. Run each twice to compare resident transcription times. Metal may fall back to CPU.")
                .font(.caption).foregroundStyle(.secondary)
            if !LabBackend.supportsMetal {
                Text("Metal requires Apple Silicon in this build. On this Intel Mac, selecting Metal uses CPU and labels the fallback.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("This checkpoint supports one recording up to 30 minutes. The model is reused between analyses until released or the app quits.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                if lab.busy {
                    if let fraction = lab.fraction { ProgressView(value: fraction).frame(width: 150) }
                    else { ProgressView().controlSize(.small) }
                }
                Text(lab.phase).font(.callout)
            }
            if let problem = lab.problem { Text(problem).foregroundStyle(.orange).textSelection(.enabled) }
            if !lab.comparisons.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                    GridRow {
                        Text("Recent runs"); Text("Prepare"); Text("Load / check"); Text("Transcribe"); Text("Total")
                    }.fontWeight(.semibold)
                    ForEach(Array(lab.comparisons.enumerated()), id: \.offset) { _, run in
                        GridRow {
                            Text("\(run.variant.rawValue) · \(run.requestedBackend.rawValue) · \(run.cpuThreads) threads · \(run.reusedModel ? "resident" : "loaded")")
                            Text(seconds(run.preparationSeconds)); Text(seconds(run.modelLoadSeconds))
                            Text(seconds(run.transcriptionSeconds)); Text(seconds(run.elapsedSeconds))
                        }
                    }
                }.font(.caption.monospacedDigit())
            }
            suggestionCards
            if let transcript = lab.transcript {
                Button("Save Transcript…") { lab.saveTranscript() }.disabled(lab.busy)
                Text("Cached \(transcript.variant.name) transcript · all four title inputs share this transcription. Changing processing settings takes effect for audio only when you choose Transcribe Again.")
                    .font(.caption).foregroundStyle(.secondary)
                Text(transcript.backendStatus).font(.caption.bold())
                Text(String(format: "Audio %.1f s · Analysis %.1f s · Language %@ · %@", transcript.audioSeconds, transcript.elapsedSeconds,
                            transcript.detectedLanguage, transcript.reusedModel ? "Reused resident model" : "Model loaded this run"))
                    .font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(transcript.segments) { segment in
                            HStack(alignment: .top, spacing: 12) {
                                Button(time(segment.start)) {
                                    if let recording = lab.recording { play(recording, at: segment.start) }
                                }.font(.caption.monospacedDigit()).buttonStyle(.borderless)
                                Text(segment.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }.padding(14)
                }.frame(minHeight: 180, idealHeight: 230, maxHeight: 300).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            } else {
                ContentUnavailableView("Transcript will appear here", systemImage: "text.alignleft",
                    description: Text("No audio, transcript or filename is uploaded to an AI service. Transcripts stay in this lab view; export names are unchanged."))
            }
            }
            }
            Text(AppBuild.label).font(.caption).foregroundStyle(.secondary)
        }.padding(24).frame(minWidth: 760, idealWidth: 900, maxWidth: .infinity, minHeight: 520, idealHeight: 720, maxHeight: .infinity)

    }
    private var subjectControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Subject identification · \(SubjectModel.name)").font(.headline)
            Text(lab.subjectAvailable ? "Downloaded · local language model · released after each pass" : "Separate one-time download: about 1.12 GB. No account or API key.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(lab.subjectAvailable ? "Download Subject Model Again" : "Download Subject Model") { lab.downloadSubject() }.disabled(lab.busy)

            }
            Text("Once downloaded, a single full transcription supplies all four subject titles. Generate All Four Titles retries from cached text. Long transcripts are processed in parts and combined; no filename is applied automatically.")
                .font(.caption).foregroundStyle(.secondary)
            if let run = lab.subjectRun {
                Text(String(format: "Subject analysis: %.1f s · %d passes · %@ · includes model loading", run.seconds, run.passes, run.backend))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(12).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
    }
    private var suggestionCards: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Current archive filename: \(lab.currentFilename)").font(.callout).textSelection(.enabled)
            Text("Sentence-based inputs use one or two meaningful sentences from the full transcript, skipping introductory date/category boilerplate; they are not fixed-duration clips. The 30-second input uses estimated word timing from the same full transcript and excludes words crossing the boundary. Subject titles name the topic or distinctive scene, not a retelling or dream interpretation. Recognized categories such as Dream and Interview are retained. Review for invented details; supporting quotes do not guarantee a correct title.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(SuggestionMethod.allCases) { method in
                VStack(alignment: .leading, spacing: 6) {
                    Text(method.rawValue).font(.headline)
                    if let suggestion = lab.suggestions.first(where: { $0.method == method }) {
                        if suggestion.filename != nil {
                            HStack {
                                TextField("Suggested archive filename", text: Binding(
                                    get: { lab.suggestionDrafts[method] ?? "" },
                                    set: { lab.suggestionDrafts[method] = $0 }))
                                    .textFieldStyle(.roundedBorder)
                                Button("Use Filename") {
                                    guard let recording = lab.recording else { return }
                                    do {
                                        let name = lab.suggestionDrafts[method] ?? ""
                                        let actual = try applyFilename(recording, name)
                                        lab.currentFilename = actual
                                        lab.suggestionDrafts[method] = actual
                                        lab.appliedMessage = "Archive filename updated. Preview before exporting."
                                    } catch { lab.problem = error.localizedDescription }
                                }.disabled(lab.busy || (lab.suggestionDrafts[method] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                            DisclosureGroup("Supporting quote from transcript") { Text(suggestion.evidence).font(.caption).textSelection(.enabled) }
                        } else { Text(suggestion.evidence).font(.caption).foregroundStyle(.secondary) }
                    } else {
                        Text("Transcribe & Suggest All Four fills this title. If a transcript is already cached, download the subject model and choose Generate All Four Titles.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(12).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            }
            if let message = lab.appliedMessage { Text(message).font(.callout) }
        }
    }
    private func play(_ recording: Recording, at seconds: Double = 0) {
        do { try playback.open(recording, reader: lab.playbackReader); playback.seek(seconds); AudioPlaybackWindowController.shared.present() }
        catch { lab.problem = error.localizedDescription }
    }
    private func seconds(_ value: Double) -> String { String(format: "%.2f s", value) }
    private func time(_ seconds: Double) -> String {
        let value = Int(max(0, seconds))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}
