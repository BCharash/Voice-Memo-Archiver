import CryptoKit
import Darwin
import Foundation

public struct ScopedFile: Sendable, Equatable {
  public let root: Int
  public let path: String
  public init(root: Int = 0, path: String) {
    self.root = root
    self.path = path
  }
}
public enum SafeFiles {
  public static func canonicalRoot(_ url: URL) throws -> URL {
    let keys = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard keys.isDirectory == true, keys.isSymbolicLink != true else {
      throw ArchiveError("Choose a real archive folder, not a symbolic link.")
    }
    return url.resolvingSymlinksInPath().standardizedFileURL
  }
  private static func parent<T>(
    _ file: ScopedFile, _ roots: [URL], _ work: (Int32, String) throws -> T
  ) throws -> T {
    guard roots.indices.contains(file.root), !file.path.isEmpty, !file.path.contains("\0") else {
      throw ArchiveError("Invalid archive path.")
    }
    let parts = file.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\\") }) else {
      throw ArchiveError("Unsafe archive path.")
    }
    var fd = open(roots[file.root].path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard fd >= 0 else { throw ArchiveError("Archive folder is inaccessible.") }
    defer { close(fd) }
    for part in parts.dropLast() {
      let next = openat(fd, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
      guard next >= 0 else { throw ArchiveError("Archive subfolder is inaccessible or is a link.") }
      close(fd)
      fd = next
    }
    return try work(fd, parts.last!)
  }
  public static func read(_ file: ScopedFile, roots: [URL], limit: Int = 16_777_216) throws -> Data
  {
    try parent(file, roots) { dir, name in
      let fd = openat(dir, name, O_RDONLY | O_NOFOLLOW)
      guard fd >= 0 else { throw ArchiveError("Cannot read \(name).") }
      defer { close(fd) }
      var st = stat()
      guard fstat(fd, &st) == 0, st.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), st.st_size <= limit
      else { throw ArchiveError("File is unsafe or exceeds the supported text size.") }
      var result = Data()
      var buffer = [UInt8](repeating: 0, count: 65536)
      while true {
        let n = Darwin.read(fd, &buffer, buffer.count)
        if n == 0 { break }
        if n < 0 {
          if errno == EINTR { continue }
          throw ArchiveError("Cannot read file.")
        }
        result.append(contentsOf: buffer.prefix(n))
        guard result.count <= limit else { throw ArchiveError("File grew while reading.") }
      }
      return result
    }
  }
  public static func hash(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
  public static func digest(_ file: ScopedFile, roots: [URL]) throws -> String {
    try parent(file, roots) { dir, name in
      let fd = openat(dir, name, O_RDONLY | O_NOFOLLOW)
      guard fd >= 0 else { throw ArchiveError("Cannot verify \(name).") }
      defer { close(fd) }
      var st = stat()
      guard fstat(fd, &st) == 0, st.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
        throw ArchiveError("Not a regular archive file.")
      }
      var h = SHA256()
      var buffer = [UInt8](repeating: 0, count: 1_048_576)
      while true {
        try Task.checkCancellation()
        let n = Darwin.read(fd, &buffer, buffer.count)
        if n == 0 { break }
        if n < 0 {
          if errno == EINTR { continue }
          throw ArchiveError("Cannot verify file.")
        }
        h.update(data: Data(buffer.prefix(n)))
      }
      return h.finalize().map { String(format: "%02x", $0) }.joined()
    }
  }
  public static func exists(_ file: ScopedFile, roots: [URL]) -> Bool {
    (try? parent(file, roots) { dir, name in
      var st = stat()
      return fstatat(dir, name, &st, AT_SYMLINK_NOFOLLOW) == 0
    }) ?? false
  }
  public static func writeNew(_ data: Data, to file: ScopedFile, roots: [URL]) throws {
    try parent(file, roots) { dir, name in
      let temp = ".vma-write-" + UUID().uuidString
      let fd = openat(dir, temp, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
      guard fd >= 0 else { throw ArchiveError("Cannot stage \(name).") }
      defer {
        close(fd)
        unlinkat(dir, temp, 0)
      }
      try data.withUnsafeBytes { bytes in
        var offset = 0
        while offset < bytes.count {
          let n = write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
          if n < 0 && errno == EINTR { continue }
          guard n > 0 else {
            throw ArchiveError("Cannot write \(name); check space and permissions.")
          }
          offset += n
        }
      }
      guard fsync(fd) == 0, renameatx_np(dir, temp, dir, name, UInt32(RENAME_EXCL)) == 0 else {
        throw ArchiveError("Cannot save \(name) without overwriting an existing file.")
      }
      guard fsync(dir) == 0 else {
        throw ArchiveError(
          "File saved but folder flush failed; reopen the archive before retrying.")
      }
    }
  }
  public static func move(_ from: ScopedFile, to: ScopedFile, roots: [URL]) throws {
    try parent(from, roots) { oldDir, old in
      try parent(to, roots) { newDir, new in
        var st = stat()
        guard fstatat(oldDir, old, &st, AT_SYMLINK_NOFOLLOW) == 0,
          st.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG)
        else { throw ArchiveError("Rename source is missing or unsafe.") }
        guard renameatx_np(oldDir, old, newDir, new, UInt32(RENAME_EXCL)) == 0 else {
          throw ArchiveError("Rename target already exists or could not be created.")
        }
        guard fsync(oldDir) == 0, fsync(newDir) == 0 else {
          throw ArchiveError("Rename needs recovery: directory flush failed.")
        }
      }
    }
  }
  public static func remove(_ file: ScopedFile, expectedHash: String, roots: [URL]) throws {
    guard try digest(file, roots: roots) == expectedHash else {
      throw ArchiveError(
        "A linked file changed; it was preserved. Resume after reviewing the conflict.")
    }
    try parent(file, roots) { dir, name in
      guard unlinkat(dir, name, 0) == 0, fsync(dir) == 0 else {
        throw ArchiveError("Cannot remove old filename; recovery is retained.")
      }
    }
  }
  public static func mkdir(_ path: String, roots: [URL]) throws {
    try parent(ScopedFile(path: path), roots) { dir, name in
      guard mkdirat(dir, name, 0o700) == 0 || errno == EEXIST else {
        throw ArchiveError("Cannot create archive subfolder.")
      }
      let fd = openat(dir, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
      guard fd >= 0 else { throw ArchiveError("Subfolder is unsafe.") }
      close(fd)
      guard fsync(dir) == 0 else { throw ArchiveError("Cannot flush archive folder.") }
    }
  }
}
