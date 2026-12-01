import AppKit
import TranscriptionCore

/// App-wide cleanup remains registered even if the library window is closed
/// while the independent lab/player windows are still open.
@MainActor
final class AppLifecycleDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        FilenameLabModel.shared.cancel()
        ArchiveWorkspace.shared.cancel()
        AudioPlaybackModel.shared.stop()
        SubjectEngine.stopHelpers()
    }
}
