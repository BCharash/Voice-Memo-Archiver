import AppKit
import SwiftUI
import XCTest

@testable import ArchiveCore
@testable import InventoryCore
@testable import VoiceMemoArchiver

final class ArchiveLayoutTests: XCTestCase {
  @MainActor
  func testMatchingSourceAndDestinationTablesWithoutReadingUserLibrary() async throws {
    _ = NSApplication.shared
    let suite = "VMA-layout-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = ArchiveModel()
    let workspace = ArchiveWorkspace(defaults: defaults)
    model.message = "Synthetic layout fixture"
    let date = Date(timeIntervalSince1970: 1_780_000_000)
    for (index, title) in [
      "Dream — Garden by the river", "Interview — Lisbon housing", "Journal — Wednesday morning",
    ].enumerated() {
      let recording = Recording(
        row: Int64(index + 1), id: UUID(), title: title, titleSource: "fixture", date: date,
        expectedDuration: 120, localDuration: 120, relativePath: "fixture.m4a", status: .active)
      model.entries.append(
        InventoryEntry(recording: recording, bytes: 1_200_000, audioDuration: 120, issues: []))
    }
    model.parent = URL(fileURLWithPath: "/Users/Shared/Dream Audio Archive", isDirectory: true)
    model.checked = [1, 2]
    let view = NSHostingView(
      rootView: ArchiveWindow(model: model, workspace: workspace, startsLibrary: false).frame(
        width: 1450, height: 850))
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1450, height: 850),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    window.orderFront(nil)
    defer { window.close() }
    try await Task.sleep(nanoseconds: 800_000_000)
    view.layoutSubtreeIfNeeded()
    func descendants(_ node: NSView) -> [NSView] { [node] + node.subviews.flatMap(descendants) }
    let tables = descendants(view).compactMap { $0 as? NSTableView }.filter {
      $0.tableColumns.count >= 6
    }
    XCTAssertEqual(tables.count, 2)
    XCTAssertEqual(tables.map { $0.numberOfRows }.sorted(), [2, 3])
    let rects = tables.map { $0.convert($0.bounds, to: view) }
    XCTAssertEqual(
      rects[0].minY, rects[1].minY, accuracy: 1, "Column headers and recording rows must align")
    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let output = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(
        ".build/build19-layout.png")
    try bitmap.representation(using: .png, properties: [:])?.write(to: output)
  }
}
