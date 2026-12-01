import AVFoundation
import SwiftUI
import InventoryCore

@MainActor
final class AudioPlaybackModel: NSObject, ObservableObject, AVAudioPlayerDelegate {
    // One player across app windows. Export selection is unrelated to playback.
    static let shared = AudioPlaybackModel()
    @Published var title = ""
    @Published var playing = false
    @Published var elapsed = 0.0
    @Published var duration = 0.0
    @Published var problem: String?
    private var player: AVAudioPlayer?
    private var timer: Timer?

    func open(_ recording: Recording, reader: LibraryReader) throws {
        try open(url: reader.playbackURL(for: recording), title: recording.title ?? "Untitled recording")
    }
    func open(url: URL, title: String) throws {
        stop()
        let audio = try AVAudioPlayer(contentsOf: url)
        guard audio.prepareToPlay(), audio.duration.isFinite, audio.duration > 0 else {
            throw PlaybackError("This recording cannot be played locally.")
        }
        audio.delegate = self
        player = audio
        self.title = title
        duration = audio.duration
        guard audio.play() else { stop(); throw PlaybackError("Audio playback could not start.") }
        playing = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.player?.isPlaying == true { self.elapsed = self.player?.currentTime ?? 0 }
                self.playing = self.player?.isPlaying ?? false
            }
        }
    }
    func toggle() {
        guard let player else { return }
        if player.isPlaying { player.pause() }
        else {
            if player.currentTime >= duration - 0.05 { player.currentTime = 0 }
            if !player.play() { problem = "Playback could not resume." }
        }
        playing = player.isPlaying
    }
    func seek(_ seconds: Double) {
        guard seconds.isFinite else { return }
        player?.currentTime = min(max(0, seconds), duration)
        elapsed = player?.currentTime ?? 0
    }
    func stop() {
        timer?.invalidate(); timer = nil
        player?.stop(); player = nil
        title = ""; playing = false; elapsed = 0; duration = 0; problem = nil
    }
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard self.player === player else { return }
            self.playing = false
            self.elapsed = self.duration
            if !flag { self.problem = "Playback ended unexpectedly." }
        }
    }
    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in
            guard self.player === player else { return }
            self.playing = false
            self.problem = "The audio could not be decoded."
        }
    }
}

private struct PlaybackError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct AudioPlaybackPanel: View {
    @ObservedObject var playback: AudioPlaybackModel
    let closeWindow: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Label("Recording playback", systemImage: "waveform").font(.headline).foregroundStyle(.secondary)
            Text(playback.title.isEmpty ? "Choose a recording to play" : playback.title).font(.title2.bold()).textSelection(.enabled)
            Slider(value: Binding(get: { playback.elapsed }, set: { playback.seek($0) }), in: 0...max(playback.duration, 0.01))
                .accessibilityLabel("Playback position").disabled(playback.duration <= 0)
            HStack {
                Text(time(playback.elapsed))
                Spacer()
                Text(time(playback.duration))
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            HStack(spacing: 20) {
                Button { playback.seek(playback.elapsed - 10) } label: { Image(systemName: "gobackward.10") }
                    .help("Back 10 seconds").accessibilityLabel("Back 10 seconds")
                Button { playback.toggle() } label: {
                    Label(playback.playing ? "Pause" : "Play", systemImage: playback.playing ? "pause.fill" : "play.fill")
                }.buttonStyle(.borderedProminent).disabled(playback.duration <= 0).keyboardShortcut(.space, modifiers: [])
                Button { playback.seek(playback.elapsed + 10) } label: { Image(systemName: "goforward.10") }
                    .help("Forward 10 seconds").accessibilityLabel("Forward 10 seconds")
                Spacer()
                Button("Close Player") { closeWindow() }.keyboardShortcut(.cancelAction)
            }
            if let problem = playback.problem { Text(problem).foregroundStyle(.orange).font(.callout) }
        }.padding(28).frame(width: 540)
    }
    private func time(_ seconds: Double) -> String {
        let value = Int(max(0, seconds))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}
