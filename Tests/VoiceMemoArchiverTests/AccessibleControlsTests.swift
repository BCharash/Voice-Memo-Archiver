import AppKit
import SwiftUI
import XCTest
@testable import TranscriptionCore
@testable import ArchiveCore
@testable import VoiceMemoArchiver

@MainActor
private final class SelectionFixture:ObservableObject { @Published var count=0 }
private struct SelectionFixtureView:View {
    @ObservedObject var model:SelectionFixture
    var body:some View {
        SelectAllCheckbox(status:SelectionStatus(total:2,selected:model.count)){model.count=$0 ? 2:0}.fixedSize().padding()
    }
}
final class AccessibleControlsTests:XCTestCase {
    @MainActor
    func testNativeCheckboxMixedStateAndClickBehaviour() async throws {
        _ = NSApplication.shared
        let model=SelectionFixture()
        let view=NSHostingView(rootView:SelectionFixtureView(model:model))
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:200,height:80),styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=view;window.orderFront(nil);defer{window.close()}
        func descendants(_ node:NSView)->[NSView]{[node]+node.subviews.flatMap(descendants)}
        try await Task.sleep(nanoseconds:100_000_000)
        let button=try XCTUnwrap(descendants(view).compactMap{$0 as? NSButton}.first)
        XCTAssertEqual(button.state,.off)
        button.performClick(nil)
        XCTAssertEqual(model.count,2)
        try await Task.sleep(nanoseconds:100_000_000)
        XCTAssertEqual(button.state,.on)
        button.performClick(nil)
        XCTAssertEqual(model.count,0)
        model.count=1
        try await Task.sleep(nanoseconds:100_000_000)
        XCTAssertEqual(button.state,.mixed)
        button.performClick(nil)
        XCTAssertEqual(model.count,2,"A mixed checkbox should select all, just like Memora")
    }
    func testEmptyAndPartialSelectionStates() {
        XCTAssertEqual(SelectionStatus(total:0,selected:0).state,.off)
        XCTAssertEqual(SelectionStatus(total:4,selected:2).state,.mixed)
        XCTAssertEqual(SelectionStatus(total:4,selected:4).state,.on)
        XCTAssertTrue(SelectionStatus(total:4,selected:2).selectOnClick)
        XCTAssertFalse(SelectionStatus(total:4,selected:4).selectOnClick)
    }
    func testLargeOutputUsesOnlyFamilyName() throws {
        XCTAssertEqual(WhisperModelChoice.large.rawValue,"Large")
        let doc=MemoraTranscript(audioName:"Dream.m4a",archiveID:UUID(),identity:ArchiveIdentity(id:UUID(),method:nil),model:WhisperModelChoice.large.transcriptModel,date:nil,duration:12,audioHash:"fixture",body:"A dream about a garden.")
        XCTAssertEqual(doc.filename,"Dream - large.txt")
        XCTAssertTrue(doc.text.contains("Whisper model: large\n"))
    }
    @MainActor
    func testActionStatesRenderWithoutColourDependence() async throws {
        _ = NSApplication.shared
        let content=VStack(spacing:16) {
            Button("Export 3 Recordings"){}.buttonStyle(PrimaryActionStyle())
            Button("Export 3 Recordings"){}.buttonStyle(PrimaryActionStyle()).disabled(true)
            Button("Transcribe 3 Recordings"){}.buttonStyle(PrimaryActionStyle())
            Button("Transcribe 3 Recordings"){}.buttonStyle(PrimaryActionStyle()).disabled(true)
        }.padding(24).frame(width:320,height:240).background(Color.white).environment(\.colorScheme,.light)
        let view=NSHostingView(rootView:content)
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:320,height:240),styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=view;window.orderFront(nil);defer{window.close()}
        try await Task.sleep(nanoseconds:300_000_000)
        view.layoutSubtreeIfNeeded()
        let bitmap=try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in:view.bounds));view.cacheDisplay(in:view.bounds,to:bitmap)
        let output=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".build/build20-action-states.png")
        try bitmap.representation(using:.png,properties:[:])?.write(to:output)
    }
}
