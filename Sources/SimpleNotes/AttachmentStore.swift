import Foundation
import Darwin

/// Stable identities only. Names are optional caption snapshots, not keys and
/// never used to repair/rebind a missing source or target.
struct AttachmentSource: Codable, Hashable {
  enum Kind: String, Codable { case note, dayTask, dateCard }
  let kind: Kind
  let id: UUID
}

struct NoteAttachment: Codable, Equatable {
  let source: AttachmentSource
  let target: UUID
  var sourceTitle: String? = nil
  var targetTitle: String? = nil
}

/// Portable relationships, independent of user Markdown and relationship-map
/// view state. Each mutation is a fresh read/modify/atomic publish under a
/// per-library process-independent lock (two open windows cannot lose updates).
struct AttachmentStore {
  let root: URL
  private static let directoryName = ".simplenotes"
  private static let fileName = "attachments.json"
  private static let lockName = ".attachments.lock"
  private static let maxBytes = 32 * 1024 * 1024

  private struct Document: Codable {
    var version = 1
    var attachments: [NoteAttachment] = []
  }
  private struct Key: Hashable { let source: AttachmentSource; let target: UUID }

  private func invalid(_ reason: String) -> NSError {
    NSError(domain: "SimpleNotes.Attachments", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
  }
  private func posix(_ code: Int32 = errno) -> NSError {
    NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: root.path])
  }

  // Descriptor-relative file operations do not follow a symlink substituted
  // for the hidden directory, lock or JSON file. The selected root itself may
  // be a legitimate symlink; canonicalize it once before opening it.
  private func withDirectory<T>(create: Bool, _ operation: (Int32?) throws -> T) throws -> T {
    let rootFD = open(root.standardizedFileURL.resolvingSymlinksInPath().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard rootFD >= 0 else { throw posix() }
    defer { close(rootFD) }
    if create, mkdirat(rootFD, Self.directoryName, 0o700) != 0, errno != EEXIST { throw posix() }
    let fd = openat(rootFD, Self.directoryName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    if fd < 0 {
      let code = errno
      if !create && code == ENOENT { return try operation(nil) }
      throw posix(code)
    }
    defer { close(fd) }
    return try operation(fd)
  }

  private func readData(_ directory: Int32) throws -> Data? {
    let fd = openat(directory, Self.fileName, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
    if fd < 0 {
      if errno == ENOENT { return nil }
      throw posix()
    }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? file.close() }
    var info = stat()
    guard fstat(fd, &info) == 0 else { throw posix() }
    guard (info.st_mode & S_IFMT) == S_IFREG, info.st_size <= Self.maxBytes else {
      throw invalid("Файл прикреплений повреждён или слишком велик. Данные не изменены.")
    }
    let data = try file.read(upToCount: Self.maxBytes + 1) ?? Data()
    guard data.count <= Self.maxBytes else { throw invalid("Файл прикреплений слишком велик. Данные не изменены.") }
    return data
  }

  private func document(from data: Data?) throws -> Document {
    guard let data else { return Document() }
    let document: Document
    do { document = try JSONDecoder().decode(Document.self, from: data) }
    catch { throw invalid("Не удалось прочитать прикрепления. Сохранённые данные не изменены.") }
    guard document.version == 1,
      Set(document.attachments.map { Key(source: $0.source, target: $0.target) }).count == document.attachments.count,
      document.attachments.allSatisfy({ $0.source.kind != .note || $0.source.id != $0.target }) else {
      throw invalid("Версия или содержимое прикреплений не поддерживается. Сохранённые данные не изменены.")
    }
    return document
  }

  func all() throws -> [NoteAttachment] {
    try withDirectory(create: false) { directory in
      guard let directory else { return [] }
      return try document(from: readData(directory)).attachments
    }
  }
  func list(for source: AttachmentSource) throws -> [NoteAttachment] { try all().filter { $0.source == source } }
  func usages(of target: UUID) throws -> [NoteAttachment] { try all().filter { $0.target == target } }

  private static func caption(_ value: String?) -> String? {
    guard let value else { return nil }
    let clean = value.components(separatedBy: .whitespacesAndNewlines.union(.controlCharacters))
      .filter { !$0.isEmpty }.joined(separator: " ")
    return clean.isEmpty ? nil : String(clean.prefix(240))
  }

  @discardableResult func add(source: AttachmentSource, target: UUID,
    sourceTitle: String? = nil, targetTitle: String? = nil) throws -> Bool {
    guard source.kind != .note || source.id != target else { throw invalid("Нельзя прикрепить заметку к самой себе.") }
    return try mutate(create: true) { document in
      guard !document.attachments.contains(where: { $0.source == source && $0.target == target }) else { return false }
      document.attachments.append(NoteAttachment(source: source, target: target,
        sourceTitle: Self.caption(sourceTitle), targetTitle: Self.caption(targetTitle)))
      return true
    }
  }

  @discardableResult func remove(source: AttachmentSource, target: UUID) throws -> Bool {
    try mutate(create: false) { document in
      guard let index = document.attachments.firstIndex(where: { $0.source == source && $0.target == target }) else { return false }
      document.attachments.remove(at: index)
      return true
    }
  }

  private func mutate(create: Bool, _ change: (inout Document) throws -> Bool) throws -> Bool {
    try withDirectory(create: create) { directory in
      guard let directory else { return false }
      let lock = openat(directory, Self.lockName, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
      guard lock >= 0 else { throw posix() }
      defer { close(lock) }
      var info = stat()
      guard fstat(lock, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { throw invalid("Не удалось заблокировать файл прикреплений.") }
      guard flock(lock, LOCK_EX) == 0 else { throw posix() }
      defer { flock(lock, LOCK_UN) }
      let expected = try readData(directory)
      var current = try document(from: expected)
      guard try change(&current) else { return false }
      let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      let bytes = try encoder.encode(current)
      guard bytes.count <= Self.maxBytes else { throw invalid("Слишком много прикреплений.") }
      let temporary = ".attachments-" + UUID().uuidString
      let fd = openat(directory, temporary, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
      guard fd >= 0 else { throw posix() }
      let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
      defer { try? file.close(); unlinkat(directory, temporary, 0) }
      try file.write(contentsOf: bytes)
      guard fsync(fd) == 0 else { throw posix() }
      try file.close()
      // Also detect an uncoordinated edit made before publication. Cooperating
      // writers cannot race: they hold the same flock around the whole CAS.
      guard try readData(directory) == expected else {
        throw invalid("Прикрепления изменились в другом окне. Обнови список и повтори действие.")
      }
      guard renameat(directory, temporary, directory, Self.fileName) == 0 else { throw posix() }
      _ = fsync(directory)
      return true
    }
  }
}
