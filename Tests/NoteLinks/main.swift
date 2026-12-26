import Cocoa

setbuf(stdout, nil)
precondition(Bundle.main.bundleIdentifier == "io.github.kip0vv.SimpleNotes.note-links-tests")
let fm = FileManager.default
let fixture = fm.temporaryDirectory.appendingPathComponent("SimpleNotes-note-links-" + UUID().uuidString).resolvingSymlinksInPath()
let root = fixture.appendingPathComponent("Library", isDirectory: true)
try fm.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: fixture) }
let scriptURL = Bundle.main.url(forResource: "markdown-it.min", withExtension: "js")!
let script = try String(contentsOf: scriptURL, encoding: .utf8)
let plugins = try ["markdown-math", "note-colors"].map { name in
  try String(contentsOf: Bundle.main.url(forResource: name, withExtension: "js")!, encoding: .utf8)
}
var checks = 0
func check(_ value: Bool, _ message: String, line: UInt = #line) {
  guard value else { print("FAIL line \(line): \(message)"); exit(1) }
  checks += 1
}
func rejects(_ message: String, _ body: () throws -> Void) {
  do { try body(); print("FAIL: " + message); exit(1) } catch { checks += 1 }
}
func raw(_ file: URL) throws -> String { try String(contentsOf: file, encoding: .utf8) }
@discardableResult func write(_ value: String, _ relative: String, in directory: URL = root) throws -> URL {
  let file = directory.appendingPathComponent(relative)
  try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
  try Data(value.utf8).write(to: file)
  return file
}
func graph(in directory: URL = root) throws -> NoteLinkGraph {
  var scanner = NoteIndexScanner(root: directory, order: [:], cache: [:])
  return try NoteLinkGraph(root: directory, nodes: scanner.scan(), markdownScript: script, pluginScripts: plugins)
}
func link(_ id: UUID) -> String { NoteLinkIdentity.url(for: id).absoluteString }
func marker(_ id: UUID) -> String { "<!-- simplenotes:id=\(id.uuidString) -->" }

let identity = UUID(), different = UUID(), codeOnly = UUID()
for body in ["", "Текст", "Текст\n", "Текст\n\n", "Текст\r\n", "Текст\r", "Кириллица 🎒\nСтрока"] {
  let attached = try NoteLinkIdentity.attach(identity, to: body)
  check(try NoteLinkIdentity.read(from: attached) == identity, "Strict canonical ID roundtrip")
  check(try NoteLinkIdentity.strip(from: attached) == body, "Preserve exact original text/newline")
  check(try NoteLinkIdentity.attach(identity, to: attached) == attached, "Same identity attachment idempotent")
}
let fenced = "```md\n" + marker(codeOnly) + "\n```"
let unclosedFence = "```md\n" + marker(codeOnly) + "\n"
check(try NoteLinkIdentity.read(from: fenced) == nil, "Marker in closed fence not metadata")
check(try NoteLinkIdentity.read(from: unclosedFence) == nil, "Terminal marker in open fence not metadata")
check(NoteLinkIdentity.displayContent(unclosedFence) == unclosedFence, "Code marker remains in display")
let validAfterFence = try NoteLinkIdentity.attach(identity, to: fenced)
check(try NoteLinkIdentity.read(from: validAfterFence) == identity && NoteLinkIdentity.displayContent(validAfterFence) == fenced,
  "Actual trailing ID outside closed fence, example preserved")
rejects("Cannot append ID inside an unfinished fence") { _ = try NoteLinkIdentity.attach(identity, to: unclosedFence) }
let conflicting = "body\n" + marker(identity) + "\n" + marker(different) + "\n"
rejects("Conflicting markers fail rather than guess") { _ = try NoteLinkIdentity.read(from: conflicting) }
check(NoteLinkIdentity.displayContent(conflicting) == conflicting, "Conflicting raw text preserved")
rejects("Malformed marker is not a UUID") { _ = try NoteLinkIdentity.read(from: "body\n<!-- simplenotes:id=BAD -->\n") }
rejects("Do not replace an assigned ID") { _ = try NoteLinkIdentity.attach(different, to: validAfterFence) }
check(NoteLinkIdentity.id(from: NoteLinkIdentity.url(for: identity)) == identity, "Strict URL roundtrip")
for invalid in ["simplenotes://note-id?id=\(identity)&id=\(different)", "simplenotes://note-id?id=\(identity)&library=/elsewhere",
  "simplenotes://note-id/p?id=\(identity)", "simplenotes://note-id?id=\(identity)#anchor", "https://note-id?id=\(identity)"] {
  check(NoteLinkIdentity.id(from: URL(string: invalid)!) == nil, "Reject malformed or cross-root link URL")
}

// Board-only type metadata is explicit and portable; legacy sketch notes
// (including empty ones) remain notes. External prose is never hidden.
let boardID = UUID()
let boardHeader = "Доска\n21.12.2026 10:00\nТема — Без папки\n\n"
let boardRaw = try NoteLinkIdentity.attachBoard(boardID, to: boardHeader)
try check(NoteLinkIdentity.documentKind(from: boardRaw) == .board && (try NoteLinkIdentity.read(from: boardRaw)) == boardID,
  "Explicit board paired UUID/type marker")
check(NoteLinkIdentity.displayContent(boardRaw) == boardHeader, "Board metadata hidden, legacy header byte-identical")
check(try NoteLinkIdentity.attachBoard(boardID, to: boardRaw) == boardRaw, "Board idempotent on same valid UUID")
check(NoteLinkIdentity.documentKind(from: try NoteLinkIdentity.attach(UUID(), to: boardHeader)) == .note,
  "Empty legacy/plain note with UUID is not a board")
rejects("Cannot convert authored prose to board automatically") { _ = try NoteLinkIdentity.attachBoard(UUID(), to: "Пользовательский текст") }
let externalProse = "Доска\n21.12.2026 10:00\nТема — Без папки\n\nВнешний текст\n\n<!-- simplenotes:type=board -->\n" + marker(boardID) + "\n"
check(NoteLinkIdentity.documentKind(from: externalProse) == .note && NoteLinkIdentity.declaredDocumentKind(from: externalProse) == .board,
  "Declared board with externally authored text is a visible text note")
check(NoteVersion.read(externalProse, url: root.appendingPathComponent("External.md")).body.contains("Внешний текст"),
  "External prose survives display/history conversion")
let codeBoard = "```md\n<!-- simplenotes:type=board -->\n" + marker(boardID) + "\n"
check(NoteLinkIdentity.documentKind(from: codeBoard) == .note && NoteLinkIdentity.displayContent(codeBoard) == codeBoard,
  "Board marker examples inside code are not metadata")
let loneType = "<!-- simplenotes:type=board -->"
check(NoteLinkIdentity.documentKind(from: loneType) == .note && NoteLinkIdentity.displayContent(loneType) == loneType,
  "Incomplete type marker is not a board")
rejects("Ordinary ID assignment cannot swallow an authored type-marker example") { _ = try NoteLinkIdentity.attach(UUID(), to: loneType) }
let boardFile = try write(boardRaw, "Board.md")
let legacyEmpty = try write(boardHeader, "LegacyEmpty.md")
try FreeCanvasStore.setID(UUID(), on: legacyEmpty)
var boardScanner = NoteIndexScanner(root: root, order: [:], cache: [:])
let boardNodes = try boardScanner.scan()
check(boardNodes.first(where: { $0.url == boardFile })?.documentKind == .board && boardNodes.first(where: { $0.url == legacyEmpty })?.documentKind == .note,
  "Index separates explicit board and legacy hybrid/empty note")
check(try boardScanner.scan().first(where: { $0.url == boardFile })?.documentKind == .board, "Index cache preserves board type")
let boardSource = try write("[Доска](" + link(boardID) + ")", "BoardSource.md")
check(try graph().outgoing(from: boardSource) == [boardFile], "Board uses the same real UUID link graph")
let boardRenamed = root.appendingPathComponent("BoardRenamed.md")
try fm.moveItem(at: boardFile, to: boardRenamed)
check(try graph().resolve(id: boardID) == boardRenamed, "Rename preserves board identity and type")
let boardCopy = root.appendingPathComponent("BoardCopy.md")
try fm.copyItem(at: boardRenamed, to: boardCopy)
try NoteLinkIdentity.clearCopiedNotes(at: boardCopy, root: root)
let boardCopyRaw = try raw(boardCopy)
let copiedBoardID = try NoteLinkIdentity.read(from: boardCopyRaw)
check(NoteLinkIdentity.documentKind(from: boardCopyRaw) == .board && copiedBoardID != nil && copiedBoardID != boardID,
  "App duplicate stays board with new UUID")
check(try raw(boardRenamed) == boardRaw, "Duplicate preserves original board content and ID")
let exportedBoard = fixture.appendingPathComponent("ExportedBoard.md")
try fm.copyItem(at: boardRenamed, to: exportedBoard)
let exportedBoardRaw = try raw(exportedBoard)
try check(NoteLinkIdentity.documentKind(from: exportedBoardRaw) == .board && (try NoteLinkIdentity.read(from: exportedBoardRaw)) == boardID,
  "Portable copy/export retains board type and UUID")
for url in [boardRenamed, boardCopy, boardSource, legacyEmpty] { try fm.removeItem(at: url) }

// Explicit separation of old hybrids: source text/identity and drawing bytes
// stay untouched, a standalone board receives independent durable identities.
let migrationRoot = fixture.appendingPathComponent("MigrationLibrary", isDirectory: true)
let legacyNoteID = UUID(), legacyDrawingID = UUID(), missingDrawingID = UUID()
let legacyRaw = try NoteLinkIdentity.attach(legacyNoteID, to: "Старый текст, связи и рисунок\n")
let legacyNote = try write(legacyRaw, "Тема/Старая заметка.md", in: migrationRoot)
let occupied = try write("Не перезаписывать", "Тема/Старая заметка — доска.md", in: migrationRoot)
let missingLegacy = try write("Текст с отсутствующим рисунком", "Отсутствует.md", in: migrationRoot)
try FreeCanvasStore.setID(legacyDrawingID, on: legacyNote)
try FreeCanvasStore.setID(missingDrawingID, on: missingLegacy)
let legacyStore = FreeCanvasStore(root: migrationRoot)
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
  bytesPerRow: 0, bitsPerPixel: 0)!
bitmap.setColor(NSColor(deviceRed: 0.55, green: 0.43, blue: 0.87, alpha: 1), atX: 0, y: 0)
let image = try legacyStore.importImage(bitmap.representation(using: .png, properties: [:])!)
let oldDocument = FreeCanvasDocument(objects: [
  FreeCanvasObject(kind: .stroke, points: [CGPoint(x: 0, y: 2), CGPoint(x: 53, y: 28)]),
  FreeCanvasObject(kind: .image, frame: CGRect(x: 20, y: 30, width: 40, height: 50), imageID: image.id)
])
try legacyStore.save(oldDocument, id: legacyDrawingID)
let canvasFolder = migrationRoot.appendingPathComponent(".simplenotes-canvases", isDirectory: true)
let originalDrawing = canvasFolder.appendingPathComponent(legacyDrawingID.uuidString + ".json")
let originalDrawingBytes = try Data(contentsOf: originalDrawing)
var migrationScanner = NoteIndexScanner(root: migrationRoot, order: [:], cache: [:])
let preMigration = try migrationScanner.scan()
check(try orderedNoteEntries(in: legacyNote.deletingLastPathComponent(), root: migrationRoot, order: [:]).count == 2,
  "Index read is not migration and publishes no board")
let migration = LegacyCanvasSeparation.migrate(nodes: preMigration, root: migrationRoot)
check(migration.created == 1 && migration.errors.count == 1, "Batch migrates valid drawing and reports missing drawing without aborting")
let separated = migration.createdURLs[0]
let separatedRaw = try raw(separated)
let separatedID = try NoteLinkIdentity.read(from: separatedRaw)!
let separatedCanvas = try FreeCanvasStore.id(for: separated)!
check(separatedID != legacyNoteID && separatedCanvas != legacyDrawingID, "Standalone board has independent identities")
check(NoteLinkIdentity.documentKind(from: separatedRaw) == .board && separated.deletingLastPathComponent() == legacyNote.deletingLastPathComponent(),
  "Board-only marker and same folder")
try check(separated.lastPathComponent == "Старая заметка — доска (2).md" && raw(occupied) == "Не перезаписывать",
  "Existing filename is never overwritten")
check(try raw(legacyNote) == legacyRaw && (try FreeCanvasStore.id(for: legacyNote)) == legacyDrawingID,
  "Original Markdown, note UUID and recovery xattr remain unchanged")
check(try Data(contentsOf: originalDrawing) == originalDrawingBytes,
  "Original drawing bytes untouched")
check(try Data(contentsOf: canvasFolder.appendingPathComponent(separatedCanvas.uuidString + ".json")) == originalDrawingBytes,
  "Copy preserves exact persisted drawing bytes")
check(try legacyStore.load(separatedCanvas, requirePersisted: true) == oldDocument && legacyStore.loadImageData(image.id) != nil,
  "Independent board retains shapes and actual image asset")
let receipt = canvasFolder.appendingPathComponent(".legacy-split-" + legacyDrawingID.uuidString + ".json")
check(fm.fileExists(atPath: receipt.path), "Durable receipt recorded")
check(try LegacyCanvasSeparation.migrate(source: legacyNote, root: migrationRoot) == nil,
  "Repeat explicit entry creates no duplicate")
let duplicateLegacy = legacyNote.deletingLastPathComponent().appendingPathComponent("Копия текста.md")
try fm.copyItem(at: legacyNote, to: duplicateLegacy)
try legacyStore.cloneIDIfPresent(from: legacyNote, to: duplicateLegacy)
check(try FreeCanvasStore.id(for: duplicateLegacy) == nil && (try raw(duplicateLegacy)) == legacyRaw,
  "Ordinary note duplicate does not inherit separated drawing recovery xattr")
try fm.removeItem(at: duplicateLegacy)

let migrationGraph = try graph(in: migrationRoot)
check(migrationGraph.resolve(id: legacyNoteID) == legacyNote && migrationGraph.resolve(id: separatedID) == separated,
  "Legacy note links and fresh board UUID both resolve")
let renamedSeparate = separated.deletingLastPathComponent().appendingPathComponent("Перемещенная доска.md")
try fm.moveItem(at: separated, to: renamedSeparate)
// Simulate interruption after publishing the board but before its receipt.
try fm.removeItem(at: receipt)
check(try LegacyCanvasSeparation.migrate(source: legacyNote, root: migrationRoot) == renamedSeparate,
  "Interrupted publication recovers exact UUID even after rename")
check(fm.fileExists(atPath: receipt.path), "Recovered board completion recorded")
try fm.removeItem(at: renamedSeparate)
check(try LegacyCanvasSeparation.migrate(source: legacyNote, root: migrationRoot) == nil,
  "A deliberately removed board is never resurrected")
let movedMigrationRoot = fixture.appendingPathComponent("MovedMigrationLibrary", isDirectory: true)
try fm.moveItem(at: migrationRoot, to: movedMigrationRoot)
let movedLegacyNote = movedMigrationRoot.appendingPathComponent("Тема/Старая заметка.md")
check(try LegacyCanvasSeparation.migrate(source: movedLegacyNote, root: movedMigrationRoot) == nil,
  "Receipt moves with the library and prevents duplicates after relocation")
check(try raw(movedLegacyNote) == legacyRaw, "Moved note remains untouched text")


let original = "Целевая заметка\n21.12.2026 10:00\nТема — Учёба\n\nСодержимое\n"
let target = try write(original, "Target.md")
let canvas = UUID()
try FreeCanvasStore.setID(canvas, on: target)
try fm.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: target.path)
var scanner = NoteIndexScanner(root: root, order: [:], cache: [:])
let initial = try scanner.scan()
try check(initial.first?.noteID == nil && (try raw(target)) == original, "Index/read never assigns identity (cancel leaves file untouched)")
let id = try NoteLinkIdentity.ensure(for: target, root: root)
let identified = try raw(target)
check(try NoteLinkIdentity.read(from: identified) == id, "Explicit assignment persisted")
check(try NoteLinkIdentity.strip(from: identified) == original, "Assignment preserves raw legacy header and text")
check(try FreeCanvasStore.id(for: target) == canvas, "Canvas identity preserved by explicit link assignment")
check((try fm.attributesOfItem(atPath: target.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600,
  "Explicit link assignment preserves existing private file permissions")
check(try NoteLinkIdentity.ensure(for: target, root: root) == id && (try raw(target)) == identified, "Existing ID reuse does not rewrite")
check(NoteVersion.read(identified, url: target).body == "Содержимое\n", "Version/PDF/calendar display excludes link metadata")
let updated = try scanner.scan()
check(updated.first?.noteID == id && updated.first?.searchBody == "Содержимое\n", "Index invalidates cache and excludes metadata")
let cached = try scanner.scan()
check(cached.first?.noteID == id && cached.first?.searchBody == "Содержимое\n", "Cache preserves identity and display body")
let readonly = try write("Не изменять", "ReadOnly.md")
try fm.setAttributes([.posixPermissions: NSNumber(value: 0o444)], ofItemAtPath: readonly.path)
rejects("Read-only unidentified target cannot be changed") { _ = try NoteLinkIdentity.ensure(for: readonly, root: root) }
check(try raw(readonly) == "Не изменять", "Read-only target unchanged")
try fm.setAttributes([.posixPermissions: NSNumber(value: 0o444)], ofItemAtPath: target.path)
check(try NoteLinkIdentity.ensure(for: target, root: root) == id && (try raw(target)) == identified, "Read-only identified target accepted without write")
try fm.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: target.path)

let ghost = UUID(), ignored = UUID()
let ignoredURL = link(ignored)
let sourceBody = """
[Прямой](\(link(id))) и [дубликат](\(link(id)))
[Ссылка по имени][ref]

[ref]: \(link(id))

[Удалённая цель](\(link(ghost)))

`[код](\(ignoredURL))`

```md
[блок](\(ignoredURL))
```

\\[экранировано](\(ignoredURL))

![картинка](\(ignoredURL))

$[формула](\(ignoredURL))$

$$
[блок формулы](\(ignoredURL))
$$

[не ссылка](https://example.com)
"""
let source = try write(sourceBody, "Source.md")
var snapshot = try graph()
check(snapshot.resolve(id: id) == target && snapshot.outgoing(from: source) == [target], "Actual repeated/reference links deduplicate to one edge")
check(snapshot.incoming(to: target) == [source] && snapshot.links.count == 1, "Backlinks use original source; source needs no ID")
check(snapshot.unresolved(from: source) == [ghost], "Missing target preserved as unresolved; code/image/escaped links ignored")
check(snapshot.unresolvedDetails(from: source) == [.init(id: ghost, label: "Удалённая цель", ambiguous: false)],
  "Unresolved details preserve authored caption and missing state")
check(try raw(source) == sourceBody, "Graph never rewrites sources")
// Caption extraction from actual text/code/emphasis; bare URL and complex
// labels deliberately fall back to UUID; a later meaningful caption may fill it.
let captionOne = UUID(), captionTwo = UUID(), captionThree = UUID()
let captionNote = try write("<\(link(captionOne))>\n\n[**Очень** `важная` цель](\(link(captionOne)))\n\n[![](https://example.com/image.png)](\(link(captionTwo)))\n\n<\(link(captionThree))>", "Captions.md")
let captions = try graph().unresolvedDetails(from: captionNote)
check(captions == [.init(id: captionOne, label: "Очень важная цель", ambiguous: false),
  .init(id: captionTwo, label: nil, ambiguous: false), .init(id: captionThree, label: nil, ambiguous: false)],
  "Real parsed formatted captions, first meaningful repeated label, safe complex and autolink fallbacks")
try fm.removeItem(at: captionNote)
let conflictFile = try write("conflict\n" + marker(id) + "\n" + marker(UUID()) + "\n", "Conflict.md")
snapshot = try graph()
check(snapshot.ambiguousIDs.contains(id) && snapshot.resolve(id: id) == nil,
  "Malformed file with conflicting valid ID claims blocks arbitrary resolution elsewhere")
try fm.removeItem(at: conflictFile)
let clone = root.appendingPathComponent("ExternalCopy.md")
try fm.copyItem(at: target, to: clone)
snapshot = try graph()
check(snapshot.ambiguousIDs.contains(id) && snapshot.resolve(id: id) == nil, "External duplicate UUID stays ambiguous")
check(snapshot.links.isEmpty && snapshot.unresolved(from: source).contains(id), "No arbitrary backlink target under duplicate ID")
check(snapshot.unresolvedDetails(from: source).first(where: { $0.id == id }) == .init(id: id, label: "Прямой", ambiguous: true),
  "Unresolved duplicate reports ambiguity and first authored label")
try NoteLinkIdentity.clearCopiedNotes(at: clone, root: root)
check(try raw(clone) == original && (try raw(target)) == identified, "App duplicate strips only copied ID, original unchanged")
snapshot = try graph()
check(snapshot.resolve(id: id) == target && snapshot.incoming(to: target) == [source], "After safe duplicate, original remains linked")

let renamed = root.appendingPathComponent("Renamed.md")
try fm.moveItem(at: target, to: renamed)
let nested = root.appendingPathComponent("Folder/Target.md")
try fm.createDirectory(at: nested.deletingLastPathComponent(), withIntermediateDirectories: true)
try fm.moveItem(at: renamed, to: nested)
snapshot = try graph()
check(snapshot.resolve(id: id) == nested && snapshot.outgoing(from: source) == [nested] && snapshot.incoming(to: nested) == [source], "Rename/move preserve forward and backlink")
let relocated = fixture.appendingPathComponent("Relocated", isDirectory: true)
try fm.copyItem(at: root, to: relocated)
let relocatedGraph = try graph(in: relocated)
check(relocatedGraph.resolve(id: id) == relocated.appendingPathComponent("Folder/Target.md"), "Portable raw transfer resolves within new library")
check(relocatedGraph.incoming(to: relocated.appendingPathComponent("Folder/Target.md")) == [relocated.appendingPathComponent("Source.md")], "Portable backlinks follow new root")
let folderCopy = root.appendingPathComponent("FolderCopy", isDirectory: true)
try fm.copyItem(at: root.appendingPathComponent("Folder", isDirectory: true), to: folderCopy)
try NoteLinkIdentity.clearCopiedNotes(at: folderCopy, root: root)
check(try NoteLinkIdentity.read(from: raw(folderCopy.appendingPathComponent("Target.md"))) == nil, "Recursive app folder copy strips duplicate UUID")
try Data(original.utf8).write(to: nested, options: .atomic)
snapshot = try graph()
check(snapshot.resolve(id: id) == nil && snapshot.unresolved(from: source).contains(id), "External replacement missing canonical marker remains unresolved")
try fm.removeItem(at: nested)
snapshot = try graph()
check(snapshot.resolve(id: id) == nil && snapshot.unresolved(from: source).contains(id), "Deleted target stays unresolved without rewriting")
check(try raw(source) == sourceBody, "Rename/move/delete did not rewrite source Markdown")
let outside = try write("outside", "Outside.md", in: fixture)
let symlink = root.appendingPathComponent("Symlink.md")
try fm.createSymbolicLink(at: symlink, withDestinationURL: outside)
check(!NoteLinkIdentity.containedRegularNote(symlink, root: root), "Symlink escape not a contained note")
rejects("Cannot assign ID through a symlink") { _ = try NoteLinkIdentity.ensure(for: symlink, root: root) }
check(try raw(outside) == "outside", "Unrelated outside file unchanged")
check(!NoteLinkIdentity.containedRegularNote(outside, root: root), "Other root cannot resolve or assign target")
var failureScanner = NoteIndexScanner(root: root, order: [:], cache: [:])
let validNodes = try failureScanner.scan()
rejects("Missing renderer parser is an explicit graph failure") { _ = try NoteLinkGraph(root: root, nodes: validNodes, markdownScript: "") }
rejects("Cancelled graph scan stops") { _ = try NoteLinkGraph(root: root, nodes: validNodes, markdownScript: script, isCancelled: { true }) }
let staleTarget = try write("external replacement", "StaleExpected.md", in: root)
rejects("Stale expected target is not overwritten") { _ = try NoteLinkIdentity.ensure(for: staleTarget, root: root, expected: "old baseline") }
check(try raw(staleTarget) == "external replacement", "Stale target bytes unchanged")
print("NoteLinks model checks passed: \(checks)")
