import AppKit
import SwiftUI
import XCTest

@testable import ArchiveCore
@testable import VoiceMemoArchiver

final class ProductionArchiveTests: XCTestCase {
  @MainActor
  func testNamingStartsWithActualNameAndRendersBesidePlayer() async throws {
    _ = NSApplication.shared
    let workspace = ArchiveWorkspace()
    let identity = ArchiveIdentity(id: UUID(), method: nil)
    let item = SavedAudio(
      name: "Dream — Old house.m4a", identity: identity, date: nil, duration: 12, issue: nil)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "Synthetic VMA Archive")
    let doc = MemoraTranscript(
      audioName: item.name, archiveID: UUID(), identity: identity, model: "small", date: nil,
      duration: 12, audioHash: "synthetic",
      body: "I was in the old house by the river. We were looking for the garden gate.")
    workspace.archive = SavedArchive(
      root: root, audio: [item],
      documents: [SavedDocument(path: "transcription/Dream - small.txt", transcript: doc)],
      archiveID: doc.archiveID, warnings: [], pendingRenames: [])
    workspace.proposals[item.name] = ["Dream — River garden.m4a"]
    workspace.select(item.name)
    XCTAssertEqual(workspace.draft, item.name)
    let view = NSHostingView(
      rootView: ProductionArchiveView(workspace: workspace, naming: true, automaticallySuggest: false).background(
        Color(nsColor: .controlBackgroundColor)))
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 500, height: 850),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    window.orderFront(nil)
    defer { window.close() }
    try await Task.sleep(nanoseconds: 600_000_000)
    view.layoutSubtreeIfNeeded()
    XCTAssertNil(window.sheetParent)
    XCTAssertNil(NSApp.modalWindow)
    XCTAssertEqual(workspace.documents.count, 1)
    func descendants(_ node: NSView) -> [NSView] { [node] + node.subviews.flatMap(descendants) }
    let table = try XCTUnwrap(descendants(view).compactMap { $0 as? NSTableView }.first)
    XCTAssertGreaterThanOrEqual(
      table.numberOfRows, 1, "The archive list must contain the saved recording")
    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let output = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(
        ".build/production-naming-preview.png")
    try bitmap.representation(using: .png, properties: [:])?.write(to: output)
  }
}
