import AppKit
import XCTest
@testable import VoiceMemoArchiver

final class NonmodalWindowTests: XCTestCase {
    @MainActor
    func testPlayerAndLabAreIndependentNonmodalWindows() async throws {
        _ = NSApplication.shared
        let playback = AudioPlaybackModel.shared
        playback.title = "Synthetic player fixture"
        playback.duration = 10
        let player = AudioPlaybackWindowController(playback: playback)
        let lab = FilenameLabWindowController(lab: FilenameLabModel())
        defer { lab.close(); player.close(); playback.stop() }
        lab.present { _, value in value }
        player.present()
        let labWindow = try XCTUnwrap(lab.window), playerWindow = try XCTUnwrap(player.window)
        XCTAssertTrue(labWindow.isVisible)
        XCTAssertTrue(playerWindow.isVisible)
        XCTAssertNil(labWindow.sheetParent)
        XCTAssertNil(playerWindow.sheetParent)
        XCTAssertNil(labWindow.attachedSheet)
        XCTAssertNil(NSApp.modalWindow)
        XCTAssertTrue((playerWindow as? NSPanel)?.worksWhenModal == true)
        lab.close()
        XCTAssertTrue(playerWindow.isVisible)
        XCTAssertEqual(playback.duration, 10, "Closing the lab must not stop the independent player")
        player.close()
        XCTAssertEqual(playback.duration, 0, "Closing the player stops playback")
    }
}
