import Foundation
import CoreGraphics
import Darwin

/// Composition only: note identity continues to be stored by NoteLinkIdentity.
/// A map edge is not a Markdown link, and removing a map card never deletes a file.
struct ConnectionsMapCard: Codable, Equatable, Identifiable {
  var id = UUID()
  let noteID: UUID
  var position: CGPoint
}

struct ConnectionsMapEdge: Codable, Equatable, Identifiable {
  var id = UUID()
  let source: UUID
  let target: UUID
}

struct ConnectionsMapViewport: Codable, Equatable {
  var offset = CGPoint(x: 40, y: 40)
  var zoom: CGFloat = 1
}

struct ConnectionsMapDocument: Codable, Equatable {
  var version = 1
  var cards: [ConnectionsMapCard] = []
  var edges: [ConnectionsMapEdge] = []
  var viewport = ConnectionsMapViewport()

  static func bounded(_ point: CGPoint) -> Bool {
    point.x.isFinite && point.y.isFinite && abs(point.x) <= 10_000_000 && abs(point.y) <= 10_000_000
  }

  func validate() throws {
    guard version == 1, cards.count <= 5_000, edges.count <= 20_000,
      viewport.zoom.isFinite, (0.2...4).contains(viewport.zoom),
      Self.bounded(viewport.offset),
      cards.allSatisfy({ Self.bounded($0.position) }) else { throw ConnectionsMapError.invalid }
    let ids = Set(cards.map(\.id))
    guard ids.count == cards.count, Set(edges.map(\.id)).count == edges.count,
      edges.allSatisfy({ $0.source != $0.target && ids.contains($0.source) && ids.contains($0.target) }),
      Set(edges.map { "\($0.source.uuidString)/\($0.target.uuidString)" }).count == edges.count
    else { throw ConnectionsMapError.invalid }
  }
}

struct ConnectionsMapRecord: Codable, Equatable, Identifiable {
  var id = UUID()
  var name: String
  var revision = 0
  var document = ConnectionsMapDocument()
}

struct ConnectionsMapCatalog: Codable, Equatable {
  var version = 1
  var maps: [ConnectionsMapRecord] = []
  func validate() throws {
    guard version == 1, maps.count <= 200,
      Set(maps.map(\.id)).count == maps.count,
      maps.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && $0.name.count <= 120 && $0.revision >= 0 && $0.revision < Int.max })
    else { throw ConnectionsMapError.invalid }
    for map in maps { try map.document.validate() }
  }
}

enum ConnectionsMapError: LocalizedError {
  case invalid, inaccessible, conflict
  var errorDescription: String? {
    switch self {
    case .invalid: return "Не удалось прочитать карту или её версия не поддерживается. Исходный файл не изменён."
    case .inaccessible: return "Папка карты недоступна или её путь небезопасен. Исходный файл не изменён."
    case .conflict: return "Файл карты изменился вне приложения. Перечитай карту перед повторной записью."
    }
  }
}

/// Explicit per-library file; reads never create the folder or map.
struct ConnectionsMapStore {
  let root: URL
  init(root: URL) { self.root = root.standardizedFileURL.resolvingSymlinksInPath() }
  var folder: URL { root.appendingPathComponent(".simplenotes", isDirectory: true) }
  var file: URL { folder.appendingPathComponent("maps.json") }
  private let fm = FileManager.default

  private func type(_ url: URL) throws -> FileAttributeType? {
    do { return try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType }
    catch let error as NSError where
      (error.domain == NSCocoaErrorDomain && (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError)) ||
      (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT)) { return nil }
  }

  private func validatePath(create: Bool = false) throws -> Bool {
    guard try type(root) == .typeDirectory else { throw ConnectionsMapError.inaccessible }
    let directory = try type(folder)
    if directory == nil {
      if !create { return false }
      try fm.createDirectory(at: folder, withIntermediateDirectories: false,
        attributes: [.posixPermissions: NSNumber(value: 0o700)])
    } else if directory != .typeDirectory { throw ConnectionsMapError.inaccessible }
    guard try type(folder) == .typeDirectory,
      folder.resolvingSymlinksInPath().path == folder.path else { throw ConnectionsMapError.inaccessible }
    if let kind = try type(file), kind != .typeRegular { throw ConnectionsMapError.inaccessible }
    return true
  }

  private func bytes() throws -> Data? {
    guard try validatePath(), try type(file) != nil else { return nil }
    let attrs = try fm.attributesOfItem(atPath: file.path)
    guard let size = (attrs[.size] as? NSNumber)?.intValue, size <= 32 * 1024 * 1024 else { throw ConnectionsMapError.invalid }
    return try Data(contentsOf: file)
  }

  /// Keep cooperating windows/processes on one root serialized throughout
  /// catalog read, revision comparison, and atomic publication. Existing
  /// read-only maps use a shared lock; a new library is not created by viewing.
  private func withLock<T>(write: Bool, _ work: () throws -> T) throws -> T {
    guard try validatePath(create: write) else { return try work() }
    let directory = Darwin.open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard directory >= 0 else { throw ConnectionsMapError.inaccessible }
    defer { Darwin.close(directory) }
    let flags = write ? O_RDWR | O_CREAT | O_NOFOLLOW : O_RDONLY | O_NOFOLLOW
    let descriptor = openat(directory, ".maps.lock", flags, mode_t(0o600))
    if descriptor < 0 {
      // A manually imported old file may lack its lock. A read does not
      // manufacture one; all cooperating writers create it before mutation.
      if !write && errno == ENOENT { return try work() }
      throw ConnectionsMapError.inaccessible
    }
    defer { Darwin.close(descriptor) }
    var info = stat()
    guard fstat(descriptor, &info) == 0,
      (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else { throw ConnectionsMapError.inaccessible }
    let mode = write ? LOCK_EX : LOCK_SH
    while flock(descriptor, mode) != 0 {
      if errno != EINTR { throw ConnectionsMapError.inaccessible }
    }
    defer { _ = flock(descriptor, LOCK_UN) }
    var dirInfo = stat(), pathInfo = stat()
    guard fstat(directory, &dirInfo) == 0, lstat(folder.path, &pathInfo) == 0,
      dirInfo.st_dev == pathInfo.st_dev, dirInfo.st_ino == pathInfo.st_ino else { throw ConnectionsMapError.inaccessible }
    return try work()
  }

  private func loadUnlocked() throws -> (catalog: ConnectionsMapCatalog, baseline: Data?) {
    guard let raw = try bytes() else { return (ConnectionsMapCatalog(), nil) }
    let catalog = try JSONDecoder().decode(ConnectionsMapCatalog.self, from: raw)
    try catalog.validate()
    return (catalog, raw)
  }

  func load() throws -> (catalog: ConnectionsMapCatalog, baseline: Data?) {
    try withLock(write: false) { try loadUnlocked() }
  }

  /// A new file is published exclusively; an existing file is atomically swapped
  /// with staged data and the displaced bytes rechecked. Never silently replace
  /// an external modification. If rollback cannot be performed safely, both
  /// copies are retained below .simplenotes for recovery.
  @discardableResult func save(_ catalog: ConnectionsMapCatalog, expected: Data?) throws -> Data {
    try withLock(write: true) { try saveUnlocked(catalog, expected: expected) }
  }
  private func saveUnlocked(_ catalog: ConnectionsMapCatalog, expected: Data?) throws -> Data {
    try catalog.validate()
    guard try bytes() == expected else { throw ConnectionsMapError.conflict }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let data = try encoder.encode(catalog)
    guard data.count <= 32 * 1024 * 1024 else { throw ConnectionsMapError.invalid }
    _ = try validatePath(create: true)
    let stage = folder.appendingPathComponent(".maps-" + UUID().uuidString + ".tmp")
    var keepStage = false
    defer { if !keepStage { try? fm.removeItem(at: stage) } }
    try data.write(to: stage, options: .withoutOverwriting)
    try fm.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: stage.path)
    guard try bytes() == expected else { throw ConnectionsMapError.conflict }
    let flags = expected == nil ? UInt32(RENAME_EXCL) : UInt32(RENAME_SWAP)
    guard renamex_np(stage.path, file.path, flags) == 0 else {
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: file.path])
    }
    if let expected {
      // The previous live file is now stage. Preserve it until verified.
      keepStage = true
      do {
        guard try Data(contentsOf: stage) == expected else { throw ConnectionsMapError.conflict }
        keepStage = false
      } catch {
        if (try? bytes()) == data, renamex_np(stage.path, file.path, UInt32(RENAME_SWAP)) == 0 {
          keepStage = false // only the rejected candidate remains at stage
        }
        throw ConnectionsMapError.conflict
      }
    }
    return data
  }

  func create(name: String) throws -> ConnectionsMapRecord {
    try withLock(write: true) {
      let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
      let record = ConnectionsMapRecord(name: title)
      let load = try loadUnlocked()
      var catalog = load.catalog
      catalog.maps.append(record)
      _ = try saveUnlocked(catalog, expected: load.baseline)
      return record
    }
  }

  /// Revision compares only the chosen map. Reload the catalog on every
  /// transaction so independent windows on different maps never lose work.
  func update(_ record: ConnectionsMapRecord, document: ConnectionsMapDocument,
              name: String? = nil) throws -> ConnectionsMapRecord {
    try withLock(write: true) {
      let load = try loadUnlocked()
      var catalog = load.catalog
      guard let index = catalog.maps.firstIndex(where: { $0.id == record.id }),
        catalog.maps[index].revision == record.revision else { throw ConnectionsMapError.conflict }
      var next = catalog.maps[index]
      next.document = document
      if let name { next.name = name.trimmingCharacters(in: .whitespacesAndNewlines) }
      next.revision += 1
      catalog.maps[index] = next
      _ = try saveUnlocked(catalog, expected: load.baseline)
      return next
    }
  }

  func remove(_ record: ConnectionsMapRecord) throws {
    try withLock(write: true) {
      let load = try loadUnlocked()
      var catalog = load.catalog
      guard let index = catalog.maps.firstIndex(where: { $0.id == record.id }),
        catalog.maps[index].revision == record.revision else { throw ConnectionsMapError.conflict }
      catalog.maps.remove(at: index)
      _ = try saveUnlocked(catalog, expected: load.baseline)
    }
  }

}

/// Each content transaction is persisted before replacing in-memory state.
/// Undo/redo use composition snapshots, preserving the current viewport.
final class ConnectionsMapSession {
  let store: ConnectionsMapStore
  private(set) var record: ConnectionsMapRecord
  var document: ConnectionsMapDocument { record.document }
  private var past: [ConnectionsMapDocument] = []
  private var future: [ConnectionsMapDocument] = []
  var canUndo: Bool { !past.isEmpty }
  var canRedo: Bool { !future.isEmpty }

  init(root: URL, mapID: UUID) throws {
    store = ConnectionsMapStore(root: root)
    let loaded = try store.load()
    guard let record = loaded.catalog.maps.first(where: { $0.id == mapID }) else { throw ConnectionsMapError.conflict }
    self.record = record
  }

  private func persist(_ candidate: ConnectionsMapDocument) throws {
    record = try store.update(record, document: candidate)
  }
  func rename(_ name: String) throws { record = try store.update(record, document: document, name: name) }
  func reload() throws {
    let loaded = try store.load()
    guard let latest = loaded.catalog.maps.first(where: { $0.id == record.id }) else { throw ConnectionsMapError.conflict }
    record = latest; past.removeAll(); future.removeAll()
  }
  private func mutate(_ edit: (inout ConnectionsMapDocument) -> Void) throws {
    let before = document
    var next = before
    edit(&next)
    guard next != before else { return }
    try persist(next)
    past.append(before)
    if past.count > 80 { past.removeFirst(past.count - 80) }
    future.removeAll()
  }
  @discardableResult func add(noteID: UUID, at position: CGPoint) throws -> UUID {
    // Adding the same document again selects its existing card; a note may
    // still appear independently on several different named maps.
    if let existing = document.cards.first(where: { $0.noteID == noteID }) { return existing.id }
    let card = ConnectionsMapCard(noteID: noteID, position: position)
    try mutate { $0.cards.append(card) }
    return card.id
  }
  func move(_ card: UUID, to position: CGPoint) throws {
    try mutate { doc in
      if let row = doc.cards.firstIndex(where: { $0.id == card }) { doc.cards[row].position = position }
    }
  }
  @discardableResult func connect(from source: UUID, to target: UUID) throws -> UUID? {
    guard source != target, document.cards.contains(where: { $0.id == source }),
      document.cards.contains(where: { $0.id == target }) else { return nil }
    if let existing = document.edges.first(where: { $0.source == source && $0.target == target }) { return existing.id }
    let edge = ConnectionsMapEdge(source: source, target: target)
    try mutate { $0.edges.append(edge) }
    return edge.id
  }
  func remove(card: UUID) throws {
    try mutate {
      $0.cards.removeAll { $0.id == card }
      $0.edges.removeAll { $0.source == card || $0.target == card }
    }
  }
  func remove(edge: UUID) throws { try mutate { $0.edges.removeAll { $0.id == edge } } }
  func setViewport(_ viewport: ConnectionsMapViewport) throws {
    guard viewport != document.viewport else { return }
    var next = document
    next.viewport = viewport
    try persist(next)
  }
  func undo() throws {
    guard var previous = past.last else { return }
    let current = document
    previous.viewport = current.viewport
    try persist(previous)
    past.removeLast(); future.append(current)
  }
  func redo() throws {
    guard var next = future.last else { return }
    let current = document
    next.viewport = current.viewport
    try persist(next)
    future.removeLast(); past.append(current)
  }
}
