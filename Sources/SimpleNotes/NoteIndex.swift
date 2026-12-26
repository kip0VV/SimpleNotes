import Cocoa
import CryptoKit
import Darwin

struct CachedNoteBody {
  let modified: Date?
  let size: Int?
  let changed: Date?
  let identity: NSObject?
  let generation: NSObject?
  let body: String
  var noteID: UUID? = nil
  var documentKind: NoteDocumentKind = .note
  var conflictingNoteIDs: Set<UUID> = []
  var identityIssue: String? = nil
}

extension NotesApp {
  func folderNodes(in folder: URL) throws -> [NoteNode] {
    try orderedNoteEntries(in: folder, root: root, order: customOrder)
      .compactMap { url in
        let attributes = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard attributes.isDirectory == true, attributes.isSymbolicLink != true,
          url.pathExtension.lowercased() != "app"
        else { return nil }
        return NoteNode(url: url, children: try folderNodes(in: url), isFolder: true)
      }
  }

}

struct NoteIndexScanner {
  let root: URL
  let order: [String: [String]]
  var cache: [URL: CachedNoteBody]
  var visited: Set<URL> = []
  var isCancelled: () -> Bool = { false }
  var issues: [String] = []

  mutating func scan() throws -> [NoteNode] {
    visited.removeAll(keepingCapacity: true)
    issues.removeAll(keepingCapacity: true)
    let result = try nodes(in: root)
    cache = cache.filter { visited.contains($0.key) }
    return result
  }
  mutating func nodes(in folder: URL) throws -> [NoteNode] {
    if isCancelled() { throw CancellationError() }
    let entries: [URL]
    do { entries = try orderedNoteEntries(in: folder, root: root, order: order) }
    catch {
      if folder == root { throw error }
      issues.append("\(folder.lastPathComponent): \(error.localizedDescription)")
      return []
    }
    return try entries.compactMap { url in
      if isCancelled() { throw CancellationError() }
      do {
        let values = try url.resourceValues(forKeys: [
          .isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .contentModificationDateKey, .fileSizeKey,
          .attributeModificationDateKey, .fileResourceIdentifierKey, .generationIdentifierKey, .creationDateKey,
        ])
        guard values.isSymbolicLink != true else { return nil }
        if values.isDirectory == true {
          return NoteNode(url: url, children: try nodes(in: url), isFolder: true)
        }
        guard values.isRegularFile == true else { return nil }
        visited.insert(url)
        let node = NoteNode(url: url)
        node.modifiedAt = values.contentModificationDate
        // Sketch xattrs may change independently of the Markdown body cache.
        // Read them only during the background index scan, never search filtering.
        do { node.sketchID = try FreeCanvasStore.id(for: url) }
        catch { issues.append("\(url.lastPathComponent), набросок: \(error.localizedDescription)") }
        node.createdAt = values.creationDate
        let identity = values.fileResourceIdentifier as? NSObject
        let generation = values.generationIdentifier as? NSObject
        if values.contentModificationDate != nil, values.fileSize != nil, identity != nil,
          generation != nil || values.attributeModificationDate != nil,
          let cached = cache[url], cached.modified == values.contentModificationDate,
          cached.size == values.fileSize, cached.identity == identity,
          cached.generation == generation,
          generation != nil || cached.changed == values.attributeModificationDate
        {
          node.searchBody = cached.body
          node.noteID = cached.noteID
          node.documentKind = cached.documentKind
          node.conflictingNoteIDs = cached.conflictingNoteIDs
          if let issue = cached.identityIssue { issues.append("\(url.lastPathComponent): " + issue) }
        } else {
          let raw = try String(contentsOf: url, encoding: .utf8)
          var content = raw
          var identityIssue: String?
          do {
            let parsed = try NoteLinkIdentity.split(raw)
            content = parsed.body; node.noteID = parsed.id
            node.documentKind = NoteLinkIdentity.documentKind(from: raw)
          } catch {
            node.conflictingNoteIDs = NoteLinkIdentity.conflictingIDs(in: raw)
            identityIssue = error.localizedDescription
            issues.append("\(url.lastPathComponent): " + error.localizedDescription)
          }
          let lines = content.components(separatedBy: "\n")
          node.searchBody =
            NoteMetadata.hasHeader(lines)
            ? lines.dropFirst(lines[3].isEmpty ? 4 : 3).joined(separator: "\n") : content
          cache[url] = CachedNoteBody(
            modified: values.contentModificationDate,
            size: values.fileSize, changed: values.attributeModificationDate, identity: identity,
            generation: generation, body: node.searchBody, noteID: node.noteID, documentKind: node.documentKind,
            conflictingNoteIDs: node.conflictingNoteIDs, identityIssue: identityIssue)
        }
        return node
      } catch is CancellationError { throw CancellationError() }
      catch {
        cache.removeValue(forKey: url)
        issues.append("\(url.lastPathComponent): \(error.localizedDescription)")
        // Keep unreadable notes visible by name, but never search stale content.
        let node = NoteNode(url: url)
        node.sketchID = try? FreeCanvasStore.id(for: url)
        return node
      }
    }
  }
}

func orderedNoteEntries(in folder: URL, root: URL, order: [String: [String]]) throws -> [URL] {
  let entries = try FileManager.default.contentsOfDirectory(
    at: folder,
    includingPropertiesForKeys: [
      .isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey,
      .attributeModificationDateKey, .fileResourceIdentifierKey, .generationIdentifierKey, .creationDateKey,
    ],
    options: [.skipsHiddenFiles])
  let saved = order[String(folder.path.dropFirst(root.path.count + 1))] ?? []
  let positions = Dictionary(
    saved.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
  return entries.filter { url in
    guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
      return ["txt", "md", "markdown"].contains(url.pathExtension.lowercased())
    }
    return values.isSymbolicLink != true && url.pathExtension.lowercased() != "app"
      && (values.isDirectory == true
        || ["txt", "md", "markdown"].contains(url.pathExtension.lowercased()))
  }.map { url in
    // Directory enumeration can expand /var into /private/var. Keep every entry
    // relative to the selected library so topic paths and preferences stay consistent.
    folder.appendingPathComponent(
      url.lastPathComponent,
      isDirectory: (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true)
  }.sorted {
    let first = positions[$0.lastPathComponent] ?? Int.max
    let second = positions[$1.lastPathComponent] ?? Int.max
    return first == second
      ? $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
      : first < second
  }
}


/// The legacy text+sketch relationship is separated only by an explicit
/// workspace navigation action, never by NoteIndexScanner. Preserve the source
/// Markdown, xattr, and JSON byte-for-byte; the old drawing is a recovery copy.
/// A library-local receipt prevents a later visit to Boards from reviving a
/// deliberately removed migrated board.
enum LegacyCanvasSeparation {
  struct Report {
    var createdURLs: [URL] = []
    var errors: [String] = []
    var created: Int { createdURLs.count }
  }

  private struct Receipt: Codable, Equatable {
    let version: Int
    let originalCanvas: UUID
    let documentID: UUID
    let drawingID: UUID
  }

  private static func failure(_ text: String) -> NSError {
    NSError(domain: "SimpleNotes.LegacyCanvasSeparation", code: 1,
      userInfo: [NSLocalizedDescriptionKey: text])
  }

  private static func derivedID(_ original: UUID, purpose: String) -> UUID {
    // Separate namespaces for the independent document and drawing identities.
    // Stable IDs let us recover a publication interrupted before its receipt.
    var b = Array(SHA256.hash(data: Data(("SimpleNotes/legacy-split/" + purpose + "/" + original.uuidString).utf8)).prefix(16))
    b[6] = (b[6] & 0x0f) | 0x80 // RFC 9562 custom UUID version 8
    b[8] = (b[8] & 0x3f) | 0x80
    return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                       b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
  }

  private static func receipt(for canvas: UUID) -> Receipt {
    Receipt(version: 1, originalCanvas: canvas,
      documentID: derivedID(canvas, purpose: "document"), drawingID: derivedID(canvas, purpose: "drawing"))
  }

  private static func pathExists(_ url: URL) -> Bool {
    var info = stat()
    return lstat(url.path, &info) == 0
  }

  private static func regularFile(_ url: URL) throws {
    let v = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
    guard v.isRegularFile == true, v.isSymbolicLink != true else {
      throw failure("Небезопасный или отсутствующий файл: " + url.lastPathComponent)
    }
  }

  private static func verifyContainedSource(_ url: URL, root: URL) throws {
    let source = url.standardizedFileURL, base = root.standardizedFileURL
    let prefix = base.path == "/" ? "/" : base.path + "/"
    guard source.path.hasPrefix(prefix), source.path != base.path,
      ["md", "markdown", "txt"].contains(source.pathExtension.lowercased()) else {
      throw failure("Документ вне текущей библиотеки.")
    }
    var cursor = source
    while cursor.path != base.path {
      let v = try cursor.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey])
      guard v.isSymbolicLink != true,
        (cursor.path == source.path ? v.isRegularFile == true : v.isDirectory == true) else {
        throw failure("Нельзя отделить рисунок через символическую ссылку.")
      }
      let parent = cursor.deletingLastPathComponent()
      guard parent.path != cursor.path else { throw failure("Документ вне текущей библиотеки.") }
      cursor = parent
    }
  }

  private static func canvasFolder(_ root: URL) throws -> URL {
    let folder = root.appendingPathComponent(".simplenotes-canvases", isDirectory: true)
    let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard values.isDirectory == true, values.isSymbolicLink != true else {
      throw failure("Папка старых рисунков недоступна.")
    }
    return folder
  }

  private static func receiptURL(_ folder: URL, _ canvas: UUID) -> URL {
    folder.appendingPathComponent(".legacy-split-" + canvas.uuidString + ".json")
  }

  private static func verifiedReceipt(_ url: URL, expected: Receipt) throws -> Bool {
    guard pathExists(url) else { return false }
    try regularFile(url)
    let actual = try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: url))
    guard actual == expected else { throw failure("Запись отделения рисунка повреждена. Исходный рисунок сохранён.") }
    return true
  }

  private static func writeExclusive(_ data: Data, to destination: URL) throws {
    let staged = destination.deletingLastPathComponent().appendingPathComponent(".legacy-stage-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: staged) }
    try data.write(to: staged, options: .withoutOverwriting)
    try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: staged.path)
    try SafeNoteWrite.moveExclusively(staged, to: destination)
  }

  private static func verifyAssets(_ document: FreeCanvasDocument, folder: URL) throws {
    let ids = Set(document.objects.compactMap(\.imageID))
    guard !ids.isEmpty else { return }
    let images = folder.appendingPathComponent("images", isDirectory: true)
    let attributes = try images.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
    guard attributes.isDirectory == true, attributes.isSymbolicLink != true else {
      throw failure("Файлы изображений старого рисунка недоступны.")
    }
    for id in ids {
      try regularFile(images.appendingPathComponent(id.uuidString + ".png"))
    }
    // Images are immutable assets addressed by UUID in the same library.
    // Independent canvas JSON intentionally retains these stable references.
  }

  private static func claims(in folder: URL, root: URL, id: UUID) throws -> [URL] {
    var found: [URL] = []
    for url in try orderedNoteEntries(in: folder, root: root, order: [:]) {
      let v = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
      guard v.isSymbolicLink != true else { continue }
      if v.isDirectory == true { found += try claims(in: url, root: root, id: id) }
      else if v.isRegularFile == true, let raw = try? String(contentsOf: url, encoding: .utf8),
        (try? NoteLinkIdentity.read(from: raw)) == id || NoteLinkIdentity.conflictingIDs(in: raw).contains(id) {
        found.append(url)
      }
    }
    return found
  }

  /// Copying an already separated text note must not duplicate its retained
  /// recovery drawing or cause another board to appear in the future.
  static func isCompleted(source: URL, root: URL) throws -> Bool {
    let raw = try String(contentsOf: source, encoding: .utf8)
    guard NoteLinkIdentity.documentKind(from: raw) == .note,
      let oldID = try FreeCanvasStore.id(for: source) else { return false }
    let folder = root.appendingPathComponent(".simplenotes-canvases", isDirectory: true)
    let marker = receiptURL(folder, oldID)
    guard pathExists(marker) else { return false }
    _ = try canvasFolder(root)
    return try verifiedReceipt(marker, expected: receipt(for: oldID))
  }

  /// Process one source drawing. No existing source file, board, or asset is
  /// overwritten. Intermediate files are hidden and individually published
  /// exclusively. The stable identities support retry after any interruption.
  @discardableResult
  static func migrate(source: URL, root: URL) throws -> URL? {
    try verifyContainedSource(source, root: root)
    let raw = try String(contentsOf: source, encoding: .utf8)
    guard NoteLinkIdentity.documentKind(from: raw) == .note,
      let oldID = try FreeCanvasStore.id(for: source) else { return nil }
    let folder = try canvasFolder(root)
    let record = receipt(for: oldID)
    let receiptPath = receiptURL(folder, oldID)
    if try verifiedReceipt(receiptPath, expected: record) { return nil }

    // Serialize the same drawing across two app processes. A live concurrent
    // migration gets a clear retryable error instead of choosing another name.
    let lockPath = folder.appendingPathComponent(".legacy-split-" + oldID.uuidString + ".lock")
    let fd = open(lockPath.path, O_RDWR | O_CREAT | O_NOFOLLOW, mode_t(0o600))
    guard fd >= 0 else { throw failure("Не удалось защитить отделение рисунка от параллельной записи.") }
    defer { close(fd) }
    var lockInfo = stat()
    guard fstat(fd, &lockInfo) == 0, (lockInfo.st_mode & S_IFMT) == S_IFREG else {
      throw failure("Небезопасный файл блокировки отделения рисунка.")
    }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw failure("Рисунок уже отделяется в другом окне. Повтори позже.") }
    defer { flock(fd, LOCK_UN) }
    if try verifiedReceipt(receiptPath, expected: record) { return nil }

    let original = folder.appendingPathComponent(oldID.uuidString + ".json")
    let drawing = folder.appendingPathComponent(record.drawingID.uuidString + ".json")
    let store = FreeCanvasStore(root: root)
    try regularFile(original)
    let sourceBytes = try Data(contentsOf: original)
    let originalDocument = try store.load(oldID, requirePersisted: true)
    try verifyAssets(originalDocument, folder: folder)

    // A previous try might have published the independent note before writing
    // its receipt. Find it by exact UUID (even after rename/move), not by name.
    let existing = try claims(in: root, root: root, id: record.documentID)
    guard existing.count < 2 else { throw failure("У доски несколько файлов с одним ID. Исходный рисунок сохранён.") }
    if let board = existing.first {
      let boardRaw = try String(contentsOf: board, encoding: .utf8)
      guard NoteLinkIdentity.documentKind(from: boardRaw) == .board,
        try FreeCanvasStore.id(for: board) == record.drawingID else {
        throw failure("Идентификатор отделяемой доски уже занят. Исходный рисунок сохранён.")
      }
      try regularFile(drawing)
      try verifyAssets(store.load(record.drawingID, requirePersisted: true), folder: folder)
      try writeExclusive(JSONEncoder().encode(record), to: receiptPath)
      return board
    }

    // Retain original encoded bytes unchanged, including fields from newer
    // backward-compatible files. Never overwrite an unexpected staged copy.
    if pathExists(drawing) {
      try regularFile(drawing)
      guard try Data(contentsOf: drawing) == sourceBytes else {
        throw failure("Осталась другая версия незавершённого отделения; обе копии сохранены.")
      }
    } else {
      try writeExclusive(sourceBytes, to: drawing)
    }
    try verifyAssets(store.load(record.drawingID, requirePersisted: true), folder: folder)
    guard try Data(contentsOf: original) == sourceBytes,
      try FreeCanvasStore.id(for: source) == oldID,
      NoteLinkIdentity.documentKind(from: try String(contentsOf: source, encoding: .utf8)) == .note else {
      throw failure("Старый рисунок изменился во время отделения. Исходные данные сохранены.")
    }

    let stem = source.deletingPathExtension().lastPathComponent
      .components(separatedBy: .newlines).joined(separator: " ")
    // Leave room for suffix, collision number and extension (APFS filename
    // byte limit), truncating on Character boundaries.
    var shortStem = ""
    for character in stem {
      if (shortStem + String(character)).utf8.count > 180 { break }
      shortStem.append(character)
    }
    if shortStem.isEmpty { shortStem = "Набросок" }
    let parent = source.deletingLastPathComponent()
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "dd.MM.yyyy HH:mm"
    let sourceDate = (try? source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
    let topic = parent.standardizedFileURL.path == root.standardizedFileURL.path ? "Без папки" : parent.lastPathComponent.components(separatedBy: .newlines).joined(separator: " ")
    for number in 1...10000 {
      let title = shortStem + " — доска" + (number == 1 ? "" : " (\(number))")
      let destination = parent.appendingPathComponent(title + ".md")
      if pathExists(destination) { continue }
      let header = title + "\n" + formatter.string(from: sourceDate) + "\nТема — " + topic + "\n\n"
      let content = try NoteLinkIdentity.attachBoard(record.documentID, to: header)
      do {
        try SafeNoteWrite.publish(content, to: destination, canvasID: record.drawingID, permissions: NSNumber(value: 0o600))
      } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(EEXIST) {
        continue
      }
      // Verify the exact independent identity before marking completed. If the
      // receipt cannot be written, the board remains recoverable on retry.
      guard try String(contentsOf: destination, encoding: .utf8) == content,
        try FreeCanvasStore.id(for: destination) == record.drawingID else {
        throw failure("Не удалось подтвердить запись новой доски. Исходный рисунок сохранён.")
      }
      try writeExclusive(JSONEncoder().encode(record), to: receiptPath)
      return destination
    }
    throw failure("Не удалось подобрать имя для отдельной доски. Исходный рисунок сохранён.")
  }

  /// Use existing indexed URLs for eligibility, then re-read each selected
  /// source before publication. A failure in one file never blocks the others.
  static func migrate(nodes: [NoteNode], root: URL) -> Report {
    var report = Report()
    func walk(_ nodes: [NoteNode]) {
      for node in nodes {
        if node.isFolder { walk(node.children); continue }
        guard node.documentKind == .note, node.sketchID != nil else { continue }
        do {
          if let board = try migrate(source: node.url, root: root) { report.createdURLs.append(board) }
        } catch { report.errors.append(node.url.lastPathComponent + ": " + error.localizedDescription) }
      }
    }
    walk(nodes)
    return report
  }
}
