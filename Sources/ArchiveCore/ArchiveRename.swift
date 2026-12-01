import Foundation
import TranscriptionCore

public struct RenameChange: Codable, Sendable {
  public let old: String
  public let new: String
  public let oldHash: String
  public let newHash: String
  public let stage: String
}
public struct ArchiveRenamePlan: Codable, Sendable {
  public let audio: RenameChange
  public let documents: [RenameChange]
  public let folder: String
  public let recordingID: UUID
  public let warnings: [String]
  public static func prepare(archive: SavedArchive, item: SavedAudio, name: String) throws
    -> ArchiveRenamePlan
  {
    guard archive.pendingRenames.isEmpty else {
      throw ArchiveError("Finish the pending rename first.")
    }
    guard item.issue == nil, let identity = item.identity else {
      throw ArchiveError("Audio identity is not verified.")
    }
    if let before = item.sourceIdentity {
      guard
        before == (try AudioSourceIdentity.capture(archive.root.appendingPathComponent(item.name)))
      else {
        throw ArchiveError("Audio changed since loading. Refresh this archive before renaming.")
      }
    }
    let proposed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !proposed.isEmpty, proposed == MemoraTranscript.sanitize(proposed),
      proposed.utf8.count <= 220, proposed.lowercased().hasSuffix(".m4a"), !proposed.hasPrefix("."),
      proposed != item.name
    else {
      throw ArchiveError(
        "Enter a different filename ending in .m4a, without path separators or reserved characters."
      )
    }
    guard
      !archive.audio.contains(where: {
        $0.name.localizedCaseInsensitiveCompare(proposed) == .orderedSame
      }), !SafeFiles.exists(ScopedFile(path: proposed), roots: [archive.root])
    else { throw ArchiveError("An audio file already uses this name.") }
    guard archive.warnings.isEmpty else {
      throw ArchiveError(
        "Other dependencies were detected. Review or rebuild them in Memora before renaming this archive.\n"
          + archive.warnings.joined(separator: "\n"))
    }
    let roots = [archive.root]
    let hash = try SafeFiles.digest(ScopedFile(path: item.name), roots: roots)
    let folder = ".vma-rename-" + UUID().uuidString.lowercased()
    var changes: [RenameChange] = []
    var reserved = Set<String>()
    let linked = archive.documents.filter { $0.transcript.identity.id == identity.id }
    var staged: [Data] = []
    for (index, document) in linked.enumerated() {
      let oldData = try SafeFiles.read(ScopedFile(path: document.path), roots: roots)
      var transcript = try MemoraTranscript.parse(String(decoding: oldData, as: UTF8.self))
      guard transcript.audioHash.isEmpty || transcript.audioHash == hash else {
        throw ArchiveError("Linked transcript audio checksum differs; review before renaming.")
      }
      transcript.audioName = proposed
      transcript.audioHash = hash
      let parent = (document.path as NSString).deletingLastPathComponent
      let target = MemoraTranscript.unique(
        transcript.filename, folder: parent, roots: roots, reserved: reserved)
      reserved.insert(target.path.lowercased())
      let output = try MemoraTranscript.renamedText(
        String(decoding: oldData, as: UTF8.self), audioName: proposed, transcriptPath: target.path,
        audioHash: hash)
      let data = Data(output.utf8)
      staged.append(data)
      changes.append(
        RenameChange(
          old: document.path, new: target.path, oldHash: SafeFiles.hash(oldData),
          newHash: SafeFiles.hash(data), stage: "\(folder)/\(index).txt"))
    }
    let plan = ArchiveRenamePlan(
      audio: RenameChange(old: item.name, new: proposed, oldHash: hash, newHash: hash, stage: ""),
      documents: changes, folder: folder, recordingID: identity.id, warnings: [])
    // Preparation only creates recovery files. The reviewed plan is applied separately.
    try SafeFiles.mkdir(folder, roots: roots)
    var prepared = false
    defer {
      if !prepared {
        try? FileManager.default.removeItem(at: archive.root.appendingPathComponent(folder))
      }
    }
    for (index, data) in staged.enumerated() {
      try SafeFiles.writeNew(data, to: ScopedFile(path: changes[index].stage), roots: roots)
    }
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .xml
    try SafeFiles.writeNew(
      try encoder.encode(plan), to: ScopedFile(path: folder + "/plan.plist"), roots: roots)
    prepared = true
    return plan
  }
  public static func load(root: URL, folder: String) throws -> ArchiveRenamePlan {
    guard folder.hasPrefix(".vma-rename-"), !folder.contains("/") else {
      throw ArchiveError("Invalid rename recovery folder.")
    }
    let plan = try PropertyListDecoder().decode(
      Self.self, from: SafeFiles.read(ScopedFile(path: folder + "/plan.plist"), roots: [root]))
    guard plan.folder == folder, plan.audio.stage.isEmpty, !plan.audio.old.contains("/"),
      !plan.audio.new.contains("/"), plan.documents.allSatisfy({ $0.stage.hasPrefix(folder + "/") })
    else { throw ArchiveError("Invalid recovery plan.") }
    return plan
  }
  public func apply(root: URL) throws {
    let roots = [root]
    // Check all files before starting; recovery can finish already-completed steps.
    func valid(_ path: String, _ hash: String) -> Bool {
      (try? SafeFiles.digest(ScopedFile(path: path), roots: roots)) == hash
    }
    let oldExists = SafeFiles.exists(ScopedFile(path: audio.old), roots: roots)
    let newExists = SafeFiles.exists(ScopedFile(path: audio.new), roots: roots)
    guard oldExists != newExists, valid(oldExists ? audio.old : audio.new, audio.oldHash) else {
      throw ArchiveError("Audio rename conflict. Recovery files have been retained.")
    }
    for change in documents {
      guard valid(change.stage, change.newHash) else {
        throw ArchiveError("Recovery transcript is missing or damaged.")
      }
      if SafeFiles.exists(ScopedFile(path: change.old), roots: roots),
        !valid(change.old, change.oldHash)
      {
        throw ArchiveError("A transcript changed since review; nothing further was renamed.")
      }
      if SafeFiles.exists(ScopedFile(path: change.new), roots: roots),
        !valid(change.new, change.newHash)
      {
        throw ArchiveError("A transcript target already exists with different contents.")
      }
      guard valid(change.old, change.oldHash) || valid(change.new, change.newHash) else {
        throw ArchiveError("A linked transcript is missing. Recovery has been retained.")
      }
    }
    if oldExists {
      try SafeFiles.move(ScopedFile(path: audio.old), to: ScopedFile(path: audio.new), roots: roots)
    }
    for change in documents {
      if !SafeFiles.exists(ScopedFile(path: change.new), roots: roots) {
        try SafeFiles.writeNew(
          SafeFiles.read(ScopedFile(path: change.stage), roots: roots),
          to: ScopedFile(path: change.new), roots: roots)
      }
      if SafeFiles.exists(ScopedFile(path: change.old), roots: roots) {
        try SafeFiles.remove(
          ScopedFile(path: change.old), expectedHash: change.oldHash, roots: roots)
      }
    }
    try discard(root: root)
  }
  public func discard(root: URL) throws {
    guard
      SafeFiles.exists(ScopedFile(path: audio.old), roots: [root])
        || SafeFiles.exists(ScopedFile(path: audio.new), roots: [root])
    else { throw ArchiveError("Audio is missing; keep recovery files.") }
    // Only remove this exact, validated recovery directory after completion or before any move.
    let directory = root.appendingPathComponent(folder)
    let contents = try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: [.isSymbolicLinkKey])
    let allowed = Set(documents.map { ($0.stage as NSString).lastPathComponent } + ["plan.plist"])
    guard
      contents.allSatisfy({
        allowed.contains($0.lastPathComponent)
          && (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false
      })
    else { throw ArchiveError("Unexpected recovery files; folder preserved.") }
    try FileManager.default.removeItem(at: directory)
  }
  public func cancelReview(root: URL) throws {
    guard try SafeFiles.digest(ScopedFile(path: audio.old), roots: [root]) == audio.oldHash,
      !SafeFiles.exists(ScopedFile(path: audio.new), roots: [root])
    else { throw ArchiveError("Rename already started. Resume it instead.") }
    try discard(root: root)
  }
}
