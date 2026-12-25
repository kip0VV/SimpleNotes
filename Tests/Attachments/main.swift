import Foundation

let fm = FileManager.default
let base = fm.temporaryDirectory.appendingPathComponent("SimpleNotes-attachments-test-" + UUID().uuidString).resolvingSymlinksInPath()
let root = base.appendingPathComponent("Library", isDirectory: true)
try fm.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: base) }
let store = AttachmentStore(root: root)
let directory = root.appendingPathComponent(".simplenotes", isDirectory: true)
let document = directory.appendingPathComponent("attachments.json")
var checks = 0
func check(_ value: Bool, _ message: String, line: UInt = #line) {
  guard value else { print("FAIL line \(line): \(message)"); exit(1) }
  checks += 1
}
func rejects(_ message: String, _ body: () throws -> Void) {
  do { try body(); print("FAIL: " + message); exit(1) } catch { checks += 1 }
}
let note = AttachmentSource(kind: .note, id: UUID())
let task = AttachmentSource(kind: .dayTask, id: UUID())
let card = AttachmentSource(kind: .dateCard, id: task.id) // distinct kind, same UUID is safe
let target = UUID()
let targetFile = root.appendingPathComponent("Материал.md")
let content = "# Материал\n\nТекст\n"
try content.write(to: targetFile, atomically: true, encoding: .utf8)
check(try store.all().isEmpty && store.list(for: note).isEmpty && store.usages(of: target).isEmpty, "Read-only browsing before first attachment")
check(!fm.fileExists(atPath: directory.path), "Browse/cancel creates no directory or metadata")
check(try !store.remove(source: note, target: target), "Absent relation is idempotent")
check(!fm.fileExists(atPath: directory.path), "Absent removal doesn't create storage")
rejects("Self attachment is not a relationship") { _ = try store.add(source: note, target: note.id) }
check(!fm.fileExists(atPath: directory.path), "Self attachment fails before write")
check(try store.add(source: note, target: target, sourceTitle: "Заметка", targetTitle: "Материал"), "Attach note to another note")
check(try store.add(source: task, target: target, sourceTitle: "Дело\nсегодня", targetTitle: "Материал"), "Attach independently to day task")
check(try store.add(source: card, target: target, sourceTitle: "Карточка", targetTitle: "Материал"), "Source kind separates coincident UUIDs")
check(try store.list(for: note).count == 1 && store.list(for: task).first?.sourceTitle == "Дело сегодня", "List bound to source identity, normalized display caption")
check(try store.usages(of: target).map(\.source) == [note, task, card], "Explicit reverse usage across all source kinds")
check(try String(contentsOf: targetFile, encoding: .utf8) == content, "No Markdown write from attachment storage")
let before = try Data(contentsOf: document)
check(try !store.add(source: note, target: target, sourceTitle: "New name"), "Duplicate add idempotent, no rename-based duplicate")
check(try Data(contentsOf: document) == before, "Duplicate does not rewrite document")
let fresh = AttachmentStore(root: root)
check(try fresh.all() == store.all(), "Fresh instance/reopen retains attachments")
let renamed = root.appendingPathComponent("Переименованный материал.md")
try fm.moveItem(at: targetFile, to: renamed)
check(try fresh.usages(of: target).count == 3, "Target filename/path is not an identity")
let relocated = base.appendingPathComponent("Relocated", isDirectory: true)
try fm.copyItem(at: root, to: relocated)
let portable = AttachmentStore(root: relocated)
check(try portable.all() == fresh.all(), "Whole-library copy/relocation retains UUID relationships")
check(try fresh.remove(source: task, target: target), "Detach relation")
check(try !fresh.remove(source: task, target: target) && fresh.usages(of: target).map(\.source) == [note, card], "Detach doesn't affect other sources")
check(try String(contentsOf: renamed, encoding: .utf8) == content, "Detaching preserves target file")
check(try portable.usages(of: target).count == 3, "Relocated library updates are isolated")
let permission = try fm.attributesOfItem(atPath: document.path)[.posixPermissions] as? NSNumber
check(permission?.intValue == 0o600, "Portable JSON published with private permissions")

// Concurrent windows each use independent store values. Fresh lock-protected
// read/modify/write guarantees no stale list is written over another update.
let additions = (0..<40).map { _ in UUID() }
let lock = NSLock()
var errors: [String] = []
DispatchQueue.concurrentPerform(iterations: additions.count) { iteration in
  do { _ = try AttachmentStore(root: root).add(source: note, target: additions[iteration]) }
  catch { lock.lock(); errors.append(error.localizedDescription); lock.unlock() }
}
check(errors.isEmpty, "Concurrent independent writer operations complete")
check(try Set(fresh.list(for: note).map(\.target)) == Set(additions + [target]), "No lost relationship from a concurrent window")
let removalTargets = Array(additions.prefix(20))
DispatchQueue.concurrentPerform(iterations: removalTargets.count) { iteration in
  do { _ = try AttachmentStore(root: root).remove(source: note, target: removalTargets[iteration]) }
  catch { lock.lock(); errors.append(error.localizedDescription); lock.unlock() }
}
check(errors.isEmpty, "Concurrent removals complete")
check(try Set(fresh.list(for: note).map(\.target)) == Set(Array(additions.dropFirst(20)) + [target]), "Concurrent detach preserves unrelated attachments")

// Unsupported versions/malformed records must never be treated as an empty
// writable document, even when the caller tries another relation.
let validData = try Data(contentsOf: document)
let corruptData = Data("not JSON".utf8)
try corruptData.write(to: document, options: .atomic)
rejects("Corruption reported on read") { _ = try store.all() }
rejects("Corruption never silently overwritten") { _ = try store.add(source: note, target: UUID()) }
check(try Data(contentsOf: document) == corruptData, "Corruption preserved exactly")
let futureData = Data(#"{"version":99,"attachments":[]}"#.utf8)
try futureData.write(to: document, options: .atomic)
rejects("Future schema cannot be overwritten") { _ = try store.add(source: task, target: UUID()) }
check(try Data(contentsOf: document) == futureData, "Unknown schema preserved")
try validData.write(to: document, options: .atomic)

let outside = base.appendingPathComponent("Outside", isDirectory: true)
try fm.createDirectory(at: outside, withIntermediateDirectories: true)
let outsideDoc = outside.appendingPathComponent("attachments.json")
try Data("outside".utf8).write(to: outsideDoc)
let linkRoot = base.appendingPathComponent("SymlinkLibrary", isDirectory: true)
try fm.createDirectory(at: linkRoot, withIntermediateDirectories: true)
try fm.createSymbolicLink(at: linkRoot.appendingPathComponent(".simplenotes"), withDestinationURL: outside)
rejects("Hidden directory symlink must not be followed on read") { _ = try AttachmentStore(root: linkRoot).all() }
rejects("Hidden directory symlink must not be followed on write") { _ = try AttachmentStore(root: linkRoot).add(source: note, target: UUID()) }
try fm.removeItem(at: document)
try fm.createSymbolicLink(at: document, withDestinationURL: outsideDoc)
rejects("Attachment file symlink rejected") { _ = try store.add(source: note, target: UUID()) }
check(try String(contentsOf: outsideDoc, encoding: .utf8) == "outside", "Outside document unchanged")
print("Attachments model checks passed: \(checks)")
