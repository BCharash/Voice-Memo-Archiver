import AVFoundation
import Foundation
import TranscriptionCore

public struct SavedAudio: Identifiable, Sendable {
  public var id: String { name }
  public var name: String
  public var identity: ArchiveIdentity?
  public var date: Date?
  public var duration: Double
  public var issue: String?
  public var sourceIdentity: AudioSourceIdentity? = nil
}
public struct SavedDocument: Identifiable, Sendable {
  public var id: String { (root?.path ?? "") + "/" + path }
  public let path: String
  public var root: URL? = nil
  public var transcript: MemoraTranscript
}
public struct SavedArchive: Sendable {
  public let root: URL
  public var audio: [SavedAudio]
  public var documents: [SavedDocument]
  public var archiveID: UUID
  public var warnings: [String]
  public var pendingRenames: [String]
  public var transcriptionIssues: [String] {
    warnings.filter { !$0.hasPrefix("External dependency") }
  }
  public static func scan(
    _ folder: URL, dates: [String: Date] = [:], transcriptDestination: URL? = nil
  ) async throws -> SavedArchive {
    let root = try SafeFiles.canonicalRoot(folder)
    let children = try FileManager.default.contentsOfDirectory(
      at: root,
      includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .creationDateKey],
      options: [])
    var audio: [SavedAudio] = []
    var documents: [SavedDocument] = []
    var warnings: [String] = []
    let pending = children.filter { $0.lastPathComponent.hasPrefix(".vma-rename-") }.map(
      \.lastPathComponent)
    for url in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
    where url.pathExtension.lowercased() == "m4a" {
      try Task.checkCancellation()
      let values = try url.resourceValues(forKeys: [
        .isSymbolicLinkKey, .isRegularFileKey, .creationDateKey,
      ])
      guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
      var item = SavedAudio(
        name: url.lastPathComponent, identity: nil, date: dates[url.lastPathComponent], duration: 0,
        issue: nil)
      do {
        let before = try AudioSourceIdentity.capture(url)
        item.sourceIdentity = before
        item.identity = try RecordingIdentity.resolve(url)
        let asset = AVURLAsset(url: url)
        item.duration = try await asset.load(.duration).seconds
        guard item.duration.isFinite, item.duration > 0 else {
          throw ArchiveError("Invalid audio duration.")
        }
        if item.date == nil {
          for metadata in try await asset.load(.commonMetadata)
          where metadata.commonKey == .commonKeyCreationDate {
            if let value = try? await metadata.load(.dateValue) {
              item.date = value
              break
            }
            if let text = try? await metadata.load(.stringValue),
              let value = ISO8601DateFormatter().date(from: text)
            {
              item.date = value
              break
            }
          }
        }
        if item.date == nil { item.date = values.creationDate }
        guard before == (try AudioSourceIdentity.capture(url)) else {
          throw ArchiveError("Audio changed while loading. Refresh this archive.")
        }
      } catch { item.issue = error.localizedDescription }
      audio.append(item)
    }
    var seen = Set<UUID>()
    let duplicateIDs = Set(audio.compactMap(\.identity?.id).filter { !seen.insert($0).inserted })
    for i in audio.indices where audio[i].identity.map({ duplicateIDs.contains($0.id) }) == true {
      audio[i].issue =
        "Duplicate recording identity. Review these audio files before transcribing or renaming."
    }
    if let iterator = FileManager.default.enumerator(
      at: root, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey],
      options: [.skipsHiddenFiles])
    {
      var count = 0
      while let url = iterator.nextObject() as? URL {
        count += 1
        guard count <= 100_000 else {
          throw ArchiveError("Archive dependency scan exceeds 100,000 files.")
        }
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        if values.isSymbolicLink == true {
          iterator.skipDescendants()
          continue
        }
        if url.pathExtension.lowercased() == "txt" {
          let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
          let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
          guard resolved.hasPrefix(prefix) else {
            throw ArchiveError("Dependency is outside the chosen archive.")
          }
          let relative = String(resolved.dropFirst(prefix.count))
          let data = try SafeFiles.read(ScopedFile(path: relative), roots: [root])
          if let text = String(data: data, encoding: .utf8), text.contains("Recording ID:") {
            do {
              documents.append(
                SavedDocument(path: relative, transcript: try MemoraTranscript.parse(text)))
            } catch { warnings.append("\(relative): \(error.localizedDescription)") }
          }
        } else if ["json", "docx", "html", "pdf"].contains(url.pathExtension.lowercased()) {
          warnings.append(
            "External dependency may need rebuilding in Memora: \(url.lastPathComponent)")
        }
      }
    }
    if let transcriptDestination,
      !transcriptDestination.resolvingSymlinksInPath().path.hasPrefix(root.path + "/"),
      transcriptDestination.resolvingSymlinksInPath().path != root.path
    {
      let external = try SafeFiles.canonicalRoot(transcriptDestination)
      for url in try FileManager.default.contentsOfDirectory(
        at: external, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey])
      {
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
        guard url.pathExtension.lowercased() == "txt" else {
          if ["json", "docx", "html", "pdf"].contains(url.pathExtension.lowercased()) {
            warnings.append(
              "External dependency may need rebuilding in Memora: \(url.lastPathComponent)")
          }
          continue
        }
        let data = try SafeFiles.read(ScopedFile(path: url.lastPathComponent), roots: [external])
        if let text = String(data: data, encoding: .utf8), text.contains("Recording ID:") {
          do {
            documents.append(
              SavedDocument(
                path: url.lastPathComponent, root: external,
                transcript: try MemoraTranscript.parse(text)))
          } catch { warnings.append("\(url.lastPathComponent): \(error.localizedDescription)") }
        }
      }
    }
    for index in audio.indices {
      if let id = audio[index].identity?.id,
        let date = documents.first(where: { $0.transcript.identity.id == id })?.transcript.date
      {
        audio[index].date = date
      }
    }
    let archiveIDs = Set(documents.map(\.transcript.archiveID))
    if archiveIDs.count > 1 {
      warnings.append(
        "Multiple transcript archive identities found. Use a separate destination for each collection."
      )
    }
    return SavedArchive(
      root: root, audio: audio, documents: documents, archiveID: archiveIDs.first ?? UUID(),
      warnings: warnings, pendingRenames: pending)
  }
  public func completed(_ item: SavedAudio, model: String, destination: URL? = nil) throws -> Bool {
    guard let identity = item.identity else { return false }
    let targetFolder=(destination ?? root.appendingPathComponent("transcription")).resolvingSymlinksInPath().standardizedFileURL.path
    let matches = documents.filter { document in
      let documentFolder=(document.root ?? root).appendingPathComponent(document.path).deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
      return document.transcript.identity.id == identity.id && document.transcript.model == model && documentFolder == targetFolder
    }
    guard !matches.isEmpty else { return false }
    let digest = try SafeFiles.digest(ScopedFile(path: item.name), roots: [root])
    guard
      matches.allSatisfy({ !$0.transcript.audioHash.isEmpty && $0.transcript.audioHash == digest })
    else {
      throw ArchiveError(
        "An existing transcript for \(item.name) has no matching audio checksum. Review it before retrying."
      )
    }
    return true
  }
  public func save(_ transcript: MemoraTranscript, destination: URL? = nil) throws -> SavedDocument
  {
    guard pendingRenames.isEmpty, transcriptionIssues.isEmpty else {
      throw ArchiveError("Review archive warnings or pending renames before adding transcripts.")
    }
    guard !transcript.audioName.contains(where: { $0.isNewline || $0 == "\0" }),
      !transcript.audioName.contains("/")
    else { throw ArchiveError("Audio identity or filename changed before saving.") }
    guard transcript.extra.allSatisfy({ !$0.contains(where: { $0.isNewline || $0 == "\0" }) })
    else { throw ArchiveError("An archive folder name cannot be represented in TXT metadata.") }
    _ = try MemoraTranscript.parse(transcript.text)
    let targetRoot: URL
    if let destination {
      targetRoot = try SafeFiles.canonicalRoot(destination)
    } else {
      try SafeFiles.mkdir("transcription", roots: [root])
      targetRoot = root.appendingPathComponent("transcription")
    }
    let target = MemoraTranscript.unique(transcript.filename, folder: "", roots: [targetRoot])
    let text = try MemoraTranscript.renamedText(
      transcript.text, audioName: transcript.audioName, transcriptPath: target.path,
      audioHash: transcript.audioHash
    )
    .replacingOccurrences(
      of: "Audio Relative Path: \(transcript.audioName)\n",
      with:
        "Audio Relative Path: \(Self.relativePath(from:targetRoot,to:root.appendingPathComponent(transcript.audioName)))\n"
    )
    try SafeFiles.writeNew(Data(text.utf8), to: target, roots: [targetRoot])
    let prefix = root.path + "/"
    if targetRoot.path.hasPrefix(prefix) {
      return SavedDocument(
        path: String(targetRoot.path.dropFirst(prefix.count)) + "/" + target.path,
        transcript: transcript)
    }
    if targetRoot.path == root.path {
      return SavedDocument(path: target.path, transcript: transcript)
    }
    return SavedDocument(path: target.path, root: targetRoot, transcript: transcript)
  }
  public static func relativePath(from folder: URL, to file: URL) -> String {
    let a = folder.resolvingSymlinksInPath().pathComponents
    let b = file.resolvingSymlinksInPath().pathComponents
    let common = zip(a, b).prefix(while: { $0 == $1 }).count
    return (Array(repeating: "..", count: a.count - common) + b.dropFirst(common)).joined(
      separator: "/")

  }
}
public struct ArchiveTranscription: Sendable {
  public let text: String
  public let tokens: [TimedToken]
  public let backend: String
}
public enum ArchiveTranscriber {
  /// Bounded windows keep long recordings from exhausting memory. Completed files
  /// are persisted by the caller before any subject inference begins.
  public static func transcribe(
    _ item: SavedAudio, root: URL, model: URL, choice: WhisperModelChoice, language: String,
    backend: LabBackend, threads: Int, cancellation: LabCancellation,
    progress: @escaping @Sendable (String) -> Void
  ) async throws -> ArchiveTranscription {
    let url = root.appendingPathComponent(item.name)
    let before = try AudioSourceIdentity.capture(url)
    var text = ""
    var tokens: [TimedToken] = []
    var status = ""
    var start = 0.0
    while start < item.duration {
      if cancellation.isCancelled { throw CancellationError() }
      let end = min(item.duration, start + 900)
      let offset = start
      let result = try await WhisperEngine.shared.transcribe(
        audio: url, model: model, variant: choice, language: language, backend: backend,
        cpuThreads: threads, windowStart: start, windowDuration: end - start,
        cancellation: cancellation
      ) { value in
        switch value {
        case .transcribing(let percent): progress("\(Int(offset/60)) min · \(percent)%")
        case .loadingModel: progress("Loading \(choice.rawValue)…")
        case .validatingModel: progress("Verifying model…")
        case .decoding: break
        }
      }
      text = join(text, result.text)
      status = result.backendStatus
      if start == 0 { tokens = result.tokens }
      if end >= item.duration { break }
      start = end - 2
    }
    guard before == (try AudioSourceIdentity.capture(url)) else {
      throw ArchiveError("Audio changed during transcription. This result was not saved.")
    }
    return ArchiveTranscription(text: text, tokens: tokens, backend: status)
  }
  public static func join(_ existing: String, _ next: String) -> String {
    guard !existing.isEmpty else { return next }
    let old = existing.split(whereSeparator: \.isWhitespace)
    let new = next.split(whereSeparator: \.isWhitespace)
    func key(_ value: Substring) -> String {
      value.lowercased().trimmingCharacters(in: .punctuationCharacters)
    }
    let maximum = min(40, min(old.count, new.count))
    var overlap = 0
    if maximum >= 2 {
      for count in stride(from: maximum, through: 2, by: -1) {
        if old.suffix(count).map(key) == new.prefix(count).map(key) {
          overlap = count
          break
        }
      }
    }
    return existing + "\n" + new.dropFirst(overlap).joined(separator: " ")
  }
  public static func choices(_ suggestions: [FilenameSuggestion], current: String) -> [String] {
    var seen = Set([
      current.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    ])
    let category = FilenameSuggestions.category(in: current)
    return suggestions.compactMap { suggestion in
      guard var name = suggestion.filename else { return nil }
      if let category, FilenameSuggestions.category(in: name) != category {
        name = category + " — " + name
      }
      let key = name.precomposedStringWithCanonicalMapping.folding(
        options: [.caseInsensitive, .diacriticInsensitive], locale: .current
      ).split(whereSeparator: \.isWhitespace).joined(separator: " ")
      return seen.insert(key).inserted ? name : nil
    }
  }
}
