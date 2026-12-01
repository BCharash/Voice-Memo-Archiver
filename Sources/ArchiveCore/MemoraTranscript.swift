import Foundation

/// Memora's portable TXT contract. Recording identity never depends on the filename.
public struct MemoraTranscript: Sendable {
  public var audioName: String
  public var archiveID: UUID
  public var identity: ArchiveIdentity
  public var model: String
  public var date: Date?
  public var duration: Double
  public var audioHash: String
  public var body: String
  public var extra: [String] = []
  public init(
    audioName: String, archiveID: UUID, identity: ArchiveIdentity, model: String, date: Date?,
    duration: Double, audioHash: String, body: String
  ) {
    self.audioName = audioName
    self.archiveID = archiveID
    self.identity = identity
    self.model = model
    self.date = date
    self.duration = duration
    self.audioHash = audioHash
    self.body = body
  }
  public static let separator = String(repeating: "-", count: 50)
  public static func sanitize(_ text: String) -> String {
    text.replacingOccurrences(
      of: "[<>:\"/\\\\|?*\\x00-\\x1F]", with: "_", options: .regularExpression)
  }
  public var filename: String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return (date.map { formatter.string(from: $0) + " - " } ?? "")
      + Self.sanitize((audioName as NSString).deletingPathExtension) + " - " + Self.sanitize(model)
      + ".txt"
  }
  public var text: String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_GB")
    formatter.dateFormat = "EEEE' · 'd MMMM yyyy 'at' HH:mm"
    let seconds = Int(duration.rounded())
    var lines = [
      audioName, "",
      "Recording date: " + (date.map { formatter.string(from: $0) } ?? "Date unknown"),
      "Duration: \(seconds/60):\(String(format:"%02d",seconds%60))", "Whisper model: \(model)",
      "Operation: transcribe", "", "Metadata version: 1",
      "Archive UUID: \(archiveID.uuidString.lowercased())",
      "Recording ID: \(identity.id.uuidString.lowercased())",
    ]
    if let method = identity.method { lines.append("Recording ID method: \(method)") }
    lines += [
      "Audio Relative Path: ../\(audioName)", "VMA Audio SHA256: \(audioHash)", "VMA Complete: yes",
    ]
    if let date { lines.append("VMA Recording ISO: \(ISO8601DateFormatter().string(from:date))") }
    lines += extra
    return lines.joined(separator: "\n") + "\n\n" + Self.separator + "\n\n"
      + body.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
  }
  public static func parse(_ text: String) throws -> MemoraTranscript {
    guard
      let boundary = text.range(
        of: "(?m)^" + separator + "[\t ]*(?:\r?\n|$)", options: .regularExpression)
    else { throw ArchiveError("Not a supported Memora TXT transcript.") }
    let header = String(text[..<boundary.lowerBound]).components(separatedBy: "\n").map {
      $0.hasSuffix("\r") ? String($0.dropLast()) : $0
    }
    var fields: [String: String] = [:]
    for line in header.dropFirst() {
      guard let colon = line.range(of: ": ") else { continue }
      let key = String(line[..<colon.lowerBound])
      let value = String(line[colon.upperBound...])
      guard fields[key] == nil else {
        throw ArchiveError("Duplicate transcript metadata field: \(key).")
      }
      fields[key] = value
    }
    guard fields["Metadata version"] == "1", fields["Operation"] == "transcribe",
      let aid = fields["Archive UUID"].flatMap(UUID.init(uuidString:)),
      let rid = fields["Recording ID"].flatMap(UUID.init(uuidString:)),
      let model = fields["Whisper model"], let name = header.first, !name.isEmpty
    else { throw ArchiveError("Transcript identity or operation is unsupported.") }
    let method = fields["Recording ID method"]
    guard method == nil || method == RecordingIdentity.prefixMethod else {
      throw ArchiveError("Unsupported recording identity method.")
    }
    let durationParts = (fields["Duration"] ?? "0:00").split(separator: ":").compactMap {
      Double($0)
    }
    let duration = durationParts.count == 2 ? durationParts[0] * 60 + durationParts[1] : 0
    var result = MemoraTranscript(
      audioName: name, archiveID: aid, identity: ArchiveIdentity(id: rid, method: method),
      model: model,
      date: fields["VMA Recording ISO"].flatMap { ISO8601DateFormatter().date(from: $0) },
      duration: duration, audioHash: fields["VMA Audio SHA256"] ?? "",
      body: String(text[boundary.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines))
    let known = Set([
      "Recording date", "Duration", "Whisper model", "Operation", "Metadata version",
      "Archive UUID", "Recording ID", "Recording ID method", "Audio Relative Path",
      "VMA Audio SHA256", "VMA Complete", "VMA Recording ISO",
    ])
    // Retain original human date and all other Memora fields when rewriting existing documents.
    result.extra = header.dropFirst().filter { line in
      guard let c = line.range(of: ": ") else { return false }
      return !known.contains(String(line[..<c.lowerBound]))
    }
    if result.date == nil, let value = fields["Recording date"], value != "Date unknown" {
      let f = DateFormatter()
      f.locale = Locale(identifier: "en_GB")
      f.dateFormat = "EEEE' · 'd MMMM yyyy 'at' HH:mm"
      result.date = f.date(from: value)
    }
    return result
  }
  /// Edit only linkage fields, retaining the original body and unrelated header bytes.
  public static func renamedText(
    _ original: String, audioName: String, transcriptPath: String, audioHash: String
  ) throws -> String {
    _ = try parse(original)
    guard
      let boundary = original.range(
        of: "(?m)^" + separator + "[\\t ]*(?:\\r?\\n|$)", options: .regularExpression)
    else { throw ArchiveError("Missing transcript header.") }
    let newline = original.contains("\r\n") ? "\r\n" : "\n"
    var lines = String(original[..<boundary.lowerBound]).components(separatedBy: newline)
    lines[0] = audioName
    let parent = (transcriptPath as NSString).deletingLastPathComponent
    let depth = parent.isEmpty ? 0 : parent.split(separator: "/").count
    let fields = [
      "Audio Relative Path": String(repeating: "../", count: depth) + audioName,
      "VMA Audio SHA256": audioHash,
    ]
    for (key, value) in fields {
      if let index = lines.firstIndex(where: { $0.hasPrefix(key + ": ") }) {
        lines[index] = key + ": " + value
      } else {
        lines.insert(key + ": " + value, at: max(1, lines.count - 1))
      }
    }
    if let index = lines.firstIndex(where: { $0.hasPrefix("Memora edit target: ") }) {
      lines[index] = "Memora edit target: " + (transcriptPath as NSString).lastPathComponent
    }
    return lines.joined(separator: newline) + String(original[boundary.lowerBound...])
  }
  public static func unique(
    _ desired: String, folder: String, roots: [URL], reserved: Set<String> = []
  ) -> ScopedFile {
    var n = 1
    while true {
      let name = n == 1 ? desired : (desired as NSString).deletingPathExtension + "-\(n).txt"
      let path = folder.isEmpty ? name : folder + "/" + name
      if !reserved.contains(path.lowercased()),
        !SafeFiles.exists(ScopedFile(path: path), roots: roots)
      {
        return ScopedFile(path: path)
      }
      n += 1
    }
  }
}
