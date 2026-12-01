import CryptoKit
import Foundation

public struct ArchiveIdentity: Equatable, Sendable {
  public let id: UUID
  public let method: String?  // nil means embedded, as in Memora's TXT contract.
}

/// The M4A subset of Memora's embedded-ID reader and exact prefix-v1 contract.
/// Invalid/ambiguous metadata blocks fallback. Audio payload is never decoded here.
public enum RecordingIdentity {
  public static let prefixMethod = "memora-recording-prefix-v1"
  public static func prefixID(size: UInt64, prefix: Data) -> UUID {
    var frame = Data("\(prefixMethod)\n\(size)\n256000\n".utf8)
    frame.append(prefix)
    var bytes = Array(SHA256.hash(data: frame).prefix(16))
    bytes[6] = (bytes[6] & 15) | 128
    bytes[8] = (bytes[8] & 63) | 128
    let hex = bytes.map { String(format: "%02x", $0) }.joined()
    let cuts = [0, 8, 12, 16, 20, 32]
    let values = zip(cuts, cuts.dropFirst()).map { a, b in
      String(hex[hex.index(hex.startIndex, offsetBy: a)..<hex.index(hex.startIndex, offsetBy: b)])
    }
    return UUID(uuidString: values.joined(separator: "-"))!
  }
  public static func resolve(_ url: URL) throws -> ArchiveIdentity {
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    let size = try file.seekToEnd()
    func bytes(_ start: UInt64, _ count: UInt64) throws -> Data {
      guard start <= size, count <= size - start, count <= 1_048_576 else {
        throw ArchiveError("Invalid or oversized M4A metadata.")
      }
      try file.seek(toOffset: start)
      let data = try file.read(upToCount: Int(count)) ?? Data()
      guard data.count == count else { throw ArchiveError("Truncated M4A metadata.") }
      return data
    }
    func integer(_ data: Data) -> UInt64 { data.reduce(0) { ($0 << 8) | UInt64($1) } }
    func text(_ data: Data) throws -> String {
      guard let text = String(data: data, encoding: .utf8) else {
        throw ArchiveError("Invalid UTF-8 recording identity.")
      }
      return text
    }
    let head = try bytes(0, min(16, size))
    guard head.count >= 8, String(data: head[4..<8], encoding: .ascii) == "ftyp" else {
      throw ArchiveError("Only supported M4A containers can establish archive recording identity.")
    }
    struct Box {
      let type: String
      let start: UInt64
      let end: UInt64
    }
    var elements = 0
    func boxes(_ start: UInt64, _ end: UInt64) throws -> [Box] {
      var result: [Box] = []
      var offset = start
      while offset < end {
        try Task.checkCancellation()
        elements += 1
        guard elements <= 1_000_000, end - offset >= 8 else {
          throw ArchiveError("Invalid M4A atom structure.")
        }
        let head = try bytes(offset, min(16, end - offset))
        var length = integer(head.prefix(4))
        var header: UInt64 = 8
        if length == 1 {
          guard head.count >= 16 else { throw ArchiveError("Truncated extended M4A atom.") }
          length = integer(head[8..<16])
          header = 16
        }
        if length == 0 { length = end - offset }
        guard length >= header, length <= end - offset else {
          throw ArchiveError("Invalid M4A atom length.")
        }
        result.append(
          Box(
            type: String(data: head[4..<8], encoding: .ascii) ?? "", start: offset + header,
            end: offset + length))
        offset += length
      }
      return result
    }
    var apple: [UUID] = []
    var imuse: [UUID] = []
    var provenance: UUID?
    func parseUUID(_ value: String) throws -> UUID {
      guard value.count == 36, let id = UUID(uuidString: value) else {
        throw ArchiveError("Invalid embedded Recording ID.")
      }
      return id
    }
    func appleItem(_ box: Box) throws {
      var names: [String] = []
      var means: [String] = []
      var values: [Box] = []
      for child in try boxes(box.start, box.end) {
        if child.type == "name" || child.type == "mean" {
          guard child.end - child.start >= 4, child.end - child.start - 4 <= 4096 else {
            throw ArchiveError("Invalid Apple recording identity header.")
          }
          let value = try text(bytes(child.start + 4, child.end - child.start - 4))
          if child.type == "name" { names.append(value) } else { means.append(value) }
        } else if child.type == "data" {
          values.append(child)
        }
      }
      guard names.contains("voice-memo-uuid") else { return }
      guard names.count == 1, means.count <= 1, means.isEmpty || means[0] == "com.apple.iTunes",
        values.count == 1,
        values[0].end - values[0].start >= 8, values[0].end - values[0].start - 8 <= 4096
      else { throw ArchiveError("Ambiguous Apple Recording ID metadata.") }
      let data = values[0]
      guard try integer(bytes(data.start, 4)) == 1 else {
        throw ArchiveError("Unsupported Apple Recording ID data type.")
      }
      apple.append(try parseUUID(text(bytes(data.start + 8, data.end - data.start - 8))))
      guard apple.count == 1 else { throw ArchiveError("Duplicate embedded Apple Recording IDs.") }
    }
    func tree(_ start: UInt64, _ end: UInt64, _ depth: Int) throws {
      guard depth < 8 else { throw ArchiveError("M4A metadata nested too deeply.") }
      for box in try boxes(start, end) {
        if box.type == "----" {
          try appleItem(box)
        } else if ["moov", "udta", "ilst"].contains(box.type) {
          try tree(box.start, box.end, depth + 1)
        } else if box.type == "meta" {
          guard box.end - box.start >= 4, try bytes(box.start, 4).allSatisfy({ $0 == 0 }) else {
            throw ArchiveError("Unsupported M4A metadata version.")
          }
          try tree(box.start + 4, box.end, depth + 1)
        }
      }
    }
    for box in try boxes(0, size) {
      if box.type == "moov" { try tree(box.start, box.end, 0) }
      if box.type == "uuid" {
        guard box.end - box.start >= 16 else { throw ArchiveError("Truncated M4A UUID atom.") }
        let type = try bytes(box.start, 16).map { String(format: "%02x", $0) }.joined()
        if ["91c3892e57a44f78a9833a19947c9c01", "694d757365436f6d62696e6500000001"].contains(type) {
          let maximum: UInt64 = type.hasPrefix("91c") ? 4096 : 1_048_576
          guard box.end - box.start - 16 <= maximum,
            let object = try JSONSerialization.jsonObject(
              with: bytes(box.start + 16, box.end - box.start - 16)) as? [String: Any],
            object["version"] as? Int == 1
          else { throw ArchiveError("Unsupported embedded iMuse metadata.") }
          if type.hasPrefix("91c") {
            guard object["format"] as? String == "imuse-recording",
              let raw = object["recordingId"] as? String
            else { throw ArchiveError("Invalid embedded iMuse identity.") }
            imuse.append(try parseUUID(raw))
            guard imuse.count == 1 else {
              throw ArchiveError("Duplicate embedded iMuse identities.")
            }
          } else {
            guard provenance == nil, object["format"] as? String == "imuse-combined-recording",
              let raw = object["id"] as? String
            else { throw ArchiveError("Invalid combined-recording provenance.") }
            provenance = try parseUUID(raw)
          }
        }
      }
    }
    let ids = Set(apple + imuse)
    guard ids.count <= 1, provenance == nil || ids.isEmpty || ids.contains(provenance!) else {
      throw ArchiveError("Conflicting embedded Recording IDs.")
    }
    if let id = ids.first { return ArchiveIdentity(id: id, method: nil) }
    let prefix = try bytes(0, min(size, 256000))
    return ArchiveIdentity(id: prefixID(size: size, prefix: prefix), method: prefixMethod)
  }
}

public struct ArchiveError: LocalizedError {
  public let message: String
  public init(_ message: String) { self.message = message }
  public var errorDescription: String? { message }
}
