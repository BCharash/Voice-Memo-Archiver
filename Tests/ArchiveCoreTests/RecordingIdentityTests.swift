import XCTest

@testable import ArchiveCore

final class RecordingIdentityTests: XCTestCase {
  private func atom(_ type: String, _ payload: Data) -> Data {
    var size = UInt32(payload.count + 8).bigEndian
    var data = withUnsafeBytes(of: &size) { Data($0) }
    data.append(Data(type.utf8))
    data.append(payload)
    return data
  }
  private func identityFile(_ items: Data, _ action: (URL) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("recording.m4a")
    let data =
      atom("ftyp", Data("M4A \0\0\0\0M4A ".utf8))
      + atom("moov", atom("udta", atom("meta", Data(repeating: 0, count: 4) + atom("ilst", items))))
      + atom("mdat", Data(repeating: 0, count: 20))
    try data.write(to: url)
    try action(url)
  }
  private func apple(_ id: String) -> Data {
    atom(
      "----",
      atom("name", Data(repeating: 0, count: 4) + Data("voice-memo-uuid".utf8))
        + atom("mean", Data(repeating: 0, count: 4) + Data("com.apple.iTunes".utf8))
        + atom("data", Data([0, 0, 0, 1, 0, 0, 0, 0]) + Data(id.utf8)))
  }
  func testEmbeddedIDWinsAndSurvivesRename() throws {
    let id = UUID()
    try identityFile(apple(id.uuidString)) { url in
      XCTAssertEqual(try RecordingIdentity.resolve(url).id, id)
      XCTAssertNil(try RecordingIdentity.resolve(url).method)
      let moved = url.deletingLastPathComponent().appendingPathComponent("Dream.m4a")
      try FileManager.default.moveItem(at: url, to: moved)
      XCTAssertEqual(try RecordingIdentity.resolve(moved).id, id)
    }
  }
  func testInvalidAndDuplicateIDsBlockFallback() throws {
    try identityFile(apple("bad UUID")) { XCTAssertThrowsError(try RecordingIdentity.resolve($0)) }
    let id = UUID().uuidString
    try identityFile(apple(id) + apple(id)) {
      XCTAssertThrowsError(try RecordingIdentity.resolve($0))
    }
  }
  func testPrefixFallbackDoesNotUseFilename() throws {
    try identityFile(Data()) { url in
      let identity = try RecordingIdentity.resolve(url)
      let copy = url.deletingLastPathComponent().appendingPathComponent("Another title.m4a")
      try FileManager.default.copyItem(at: url, to: copy)
      XCTAssertEqual(try RecordingIdentity.resolve(copy), identity)
      XCTAssertEqual(identity.method, RecordingIdentity.prefixMethod)
    }
  }
}
