import SwiftUI
import InventoryCore
import TranscriptionCore

@MainActor
final class FilenameLabModel: ObservableObject {
    static let shared = FilenameLabModel()
    @Published var recording: Recording?
    @Published var available = false
    @Published var busy = false
    @Published var downloading = false
    @Published var phase = "Check transcription before experimenting with filename suggestions."
    @Published var fraction: Double?
    @Published var transcript: LabTranscript?
    @Published var problem: String?
    @Published var language = "en"
    @Published var backend: LabBackend = .cpu
    @Published var comparisons: [LabTranscript] = []
    @Published var resident = false
    private var task: Task<Void, Never>?
    private var cancellation: LabCancellation?
    private var operation = UUID()
    private var reader = LibraryReader()

    func select(_ entry: InventoryEntry, reader: LibraryReader) throws {
        guard !busy else { throw LabError("The lab is already working on a recording. Cancel or let it finish first.") }
        guard entry.recording.status == .active, entry.audioDuration != nil, entry.issues.isEmpty else {
            throw LabError("Choose an active recording that passed the local audio checks.")
        }
        if let seconds = entry.audioDuration, seconds > AudioDecoder.maximumSeconds {
            throw LabError("Choose a recording of 30 minutes or less for this first lab checkpoint.")
        }
        self.reader = reader; recording = entry.recording
        transcript = nil; comparisons = []; problem = nil; fraction = nil
        phase = "Ready for a one-recording transcription test."
        Task { available = await ModelStore.shared.isAvailable() }
    }
    func download() {
        guard !busy else { return }
        begin("Downloading Whisper Base…", download: true)
        let id = operation
        task = Task {
            do {
                try await ModelStore.shared.download { done, total in
                    Task { @MainActor in
                        guard self.operation == id else { return }
                        self.fraction = min(1, Double(done) / Double(total))
                        self.phase = "Downloading model: \(done / 1_000_000) / \(total / 1_000_000) MB"
                    }
                }
                available = true
                phase = "Model saved locally. Its checksum will also be checked before loading."
            } catch {
                available = await ModelStore.shared.isAvailable()
                handle(error)
            }
            operation = UUID()
            busy = false; downloading = false; fraction = nil; task = nil
        }
    }
    func analyze() {
        guard !busy, available, let recording else { return }
        begin("Preparing analysis…", download: false)
        transcript = nil
        let id = operation
        let language = language
        let backend = backend
        let flag = LabCancellation(); cancellation = flag
        task = Task {
            do {
                let audio = try reader.playbackURL(for: recording)
                let model = await ModelStore.shared.modelURL
                let result = try await withTaskCancellationHandler(operation: {
                    try await WhisperEngine.shared.transcribe(audio: audio, model: model, language: language, backend: backend, cancellation: flag) { progress in
                        Task { @MainActor in
                            guard self.operation == id else { return }
                            switch progress {
                            case .validatingModel: self.phase = "Checking model integrity…"; self.fraction = nil
                            case .loadingModel: self.phase = "Loading Whisper Base into memory…"; self.fraction = nil
                            case .decoding(let value): self.phase = "Preparing local audio…"; self.fraction = value
                            case .transcribing(let percent): self.phase = "Transcribing locally: \(percent)%"; self.fraction = Double(percent) / 100
                            }
                        }
                    }
                }, onCancel: { flag.cancel() })
                transcript = result; resident = true
                comparisons.append(result)
                if comparisons.count > 6 { comparisons.removeFirst() }
                phase = result.text.isEmpty ? "No transcript was returned. Nothing has been renamed." : "Transcription complete. Compare the text with the audio."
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
        guard !busy else { return }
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
    @StateObject private var playback = AudioPlaybackModel.shared
    @State private var showingPlayback = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Filename Lab", systemImage: "flask").font(.title2.bold())
                Spacer()
                Text("Checkpoint 1 · Transcription").font(.caption).foregroundStyle(.secondary)
                Button("Done") { dismiss() }.disabled(lab.busy)
            }
            Text("First we check what the model hears. Category, date handling and filename suggestions come in later checkpoints.")
                .font(.callout).foregroundStyle(.secondary)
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
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(BaseModel.name).font(.headline)
                    Text(lab.available ? "Downloaded · CPU / Metal · local processing" : "One-time download: about 148 MB · audio stays on this Mac")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if !lab.available { Button("Download Model") { lab.download() }.disabled(lab.busy) }
                else {
                    Button("Download Again") { lab.download() }.disabled(lab.busy)
                    Button("Release Model") { lab.release() }.disabled(lab.busy || !lab.resident)
                }
            }
            HStack {
                Picker("Language", selection: $lab.language) {
                    Text("English").tag("en")
                    Text("Portuguese").tag("pt")
                    Text("Detect automatically").tag("auto")
                }.frame(width: 300).disabled(lab.busy)
                Spacer()
                if lab.busy { Button("Cancel") { lab.cancel() } }
                else { Button("Analyze Recording") { lab.analyze() }.buttonStyle(.borderedProminent).disabled(!lab.available) }
            }
            Picker("Processing", selection: $lab.backend) {
                ForEach(LabBackend.allCases) { backend in Text(backend.rawValue).tag(backend) }
            }.pickerStyle(.segmented).disabled(lab.busy)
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
                            Text("\(run.requestedBackend.rawValue) · \(run.detectedLanguage) · \(run.reusedModel ? "resident" : "loaded")")
                            Text(seconds(run.preparationSeconds)); Text(seconds(run.modelLoadSeconds))
                            Text(seconds(run.transcriptionSeconds)); Text(seconds(run.elapsedSeconds))
                        }
                    }
                }.font(.caption.monospacedDigit())
            }
            if let transcript = lab.transcript {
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
                }.background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            } else {
                ContentUnavailableView("Transcript will appear here", systemImage: "text.alignleft",
                    description: Text("No audio, transcript or filename is uploaded to an AI service. Transcripts stay in this lab view; export names are unchanged."))
            }
            Text(AppBuild.label).font(.caption).foregroundStyle(.secondary)
        }.padding(24).frame(width: 840, height: 760)
        .interactiveDismissDisabled(lab.busy)
        .sheet(isPresented: $showingPlayback, onDismiss: { playback.stop() }) { AudioPlaybackPanel(playback: playback) }
        .onDisappear { playback.stop() }
    }
    private func play(_ recording: Recording, at seconds: Double = 0) {
        do { try playback.open(recording, reader: LibraryReader()); playback.seek(seconds); showingPlayback = true }
        catch { lab.problem = error.localizedDescription }
    }
    private func seconds(_ value: Double) -> String { String(format: "%.2f s", value) }
    private func time(_ seconds: Double) -> String {
        let value = Int(max(0, seconds))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}
