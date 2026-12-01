import AppKit
import SwiftUI
import InventoryCore

/// A floating, nonmodal player stays usable while another app window scrolls.
@MainActor
final class AudioPlaybackWindowController: NSWindowController, NSWindowDelegate {
    static let shared = AudioPlaybackWindowController(playback: .shared)
    private let playback: AudioPlaybackModel
    init(playback: AudioPlaybackModel) {
        self.playback = playback
        super.init(window: nil)
    }
    required init?(coder: NSCoder) { nil }
    func present() {
        if window == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 540, height: 310),
                                styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.title = "Audio Playback"
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.hidesOnDeactivate = true
            panel.worksWhenModal = true
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            panel.contentView = NSHostingView(rootView: AudioPlaybackPanel(playback: playback, closeWindow: { [weak self] in self?.close() }))
            panel.center()
            window = panel
        }
        window?.orderFront(nil)
    }
    func windowWillClose(_ notification: Notification) { playback.stop() }
}

/// The lab is a normal window, not a sheet attached to the library window.
@MainActor
final class FilenameLabWindowController: NSWindowController, NSWindowDelegate {
    static let shared = FilenameLabWindowController(lab: .shared)
    private let lab: FilenameLabModel
    init(lab: FilenameLabModel) { self.lab = lab; super.init(window: nil) }
    required init?(coder: NSCoder) { nil }
    func present(applyFilename: @escaping (Recording, String) throws -> String) {
        if window == nil {
            let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1280, height: 900)
            let size = NSSize(width: min(900, max(760, screen.width - 60)), height: min(720, max(520, screen.height - 70)))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "Filename Lab"
            window.contentMinSize = NSSize(width: 760, height: 520)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        window?.contentView = NSHostingView(rootView: FilenameLabPanel(lab: lab, applyFilename: applyFilename, closeWindow: { [weak self] in self?.close() }))
        window?.makeKeyAndOrderFront(nil)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if lab.busy { NSSound.beep(); return false }
        return true
    }
}
