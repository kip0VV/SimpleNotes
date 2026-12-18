import Cocoa
import WebKit

let application = NSApplication.shared
let domain = "io.github.kip0vv.SimpleNotes.workspace-tests"
precondition(Bundle.main.bundleIdentifier == domain)
let defaults = UserDefaults.standard
let manager = FileManager.default
let temporary = manager.temporaryDirectory.appendingPathComponent("EditorPolish-" + UUID().uuidString)
try manager.createDirectory(at: temporary, withIntermediateDirectories: true)
defaults.removePersistentDomain(forName: domain)
defer { defaults.removePersistentDomain(forName: domain); try? manager.removeItem(at: temporary) }
func spin(_ seconds: TimeInterval = 0.10) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
func eventually(_ label: String, _ condition: () -> Bool) {
  let limit = Date().addingTimeInterval(8)
  repeat { if condition() { return }; spin() } while Date() < limit
  fatalError(label)
}
let first = temporary.appendingPathComponent("Название.md")
let second = temporary.appendingPathComponent("Другая.md")
let padding = String(repeating: "Длинное содержимое.\n\n", count: 60)
try ("# Название\n\n" + padding + "## Цель перехода\n\n" + padding).write(to: first, atomically: true, encoding: .utf8)
try "Без заголовков.".write(to: second, atomically: true, encoding: .utf8)
let notes = NotesApp()
notes.defaults.set(temporary.path, forKey: "notesDirectory")
notes.defaults.set(true, forKey: "workspaceInspectorManualSize") // Previously persisted on any resize.
notes.pendingRegularWindow = true
notes.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
spin()
notes.window.setContentSize(NSSize(width: 1220, height: 850))
guard let ws = notes.floatingWorkspace else { fatalError("Missing native workspace") }
notes.openNote(first)
ws.setVisible("info", true)
ws.toggleReading()
eventually("Preview readiness") { notes.previewReady && notes.preview != nil }
func js(_ script: String) -> Any? {
  var done = false; var value: Any?
  notes.preview?.evaluateJavaScript(script) { returned, _ in value = returned; done = true }
  let limit = Date().addingTimeInterval(2)
  while !done && Date() < limit { spin(0.02) }
  return value
}
eventually("Duplicate heading not suppressed") { js("document.querySelector('#title').hidden && !!document.querySelector('[data-source-heading]')") as? Bool == true }
precondition(notes.titleField.isHidden && notes.titleHeight.constant == 0, "Reading must not duplicate the title above the preview")
let button = ws.info?.stack.arrangedSubviews.compactMap { $0 as? NSStackView }.flatMap(\.arrangedSubviews)
  .compactMap { $0 as? NSButton }.first { $0.title == "Цель перехода" }
guard let button else { fatalError("Missing real TOC action") }
button.performClick(nil)
let scroll = "document.querySelectorAll('#body h2')[0].getBoundingClientRect().top"
eventually("TOC did not scroll to heading without leaving reading") {
  notes.mode.selectedSegment == 1 && abs((js(scroll) as? Double ?? 100) - 12) < 5
}
notes.editor.string += "\n\nНовая строка снизу."
notes.renderMarkdown()
spin(0.35)
precondition(abs((js(scroll) as? Double ?? 100) - 12) < 5, "Rerender must not jump to a previous position")
guard let inspector = ws.info else { fatalError("Missing inspector") }
func bottomGap() -> CGFloat {
  ws.host.layoutSubtreeIfNeeded()
  guard let doc = inspector.inspectorScroll.documentView else { return .infinity }
  return inspector.inspectorScroll.contentView.bounds.height - doc.bounds.height
}
for count in [6, 14, 3, 6] {
  notes.editor.string = (0..<count).map { "## Раздел \($0): тест переноса длинного заголовка оглавления" }.joined(separator: "\n")
  inspector.refresh()
  let gap = bottomGap()
  precondition(abs(gap) < 12, "Inspector leaves \(gap) points unused for \(count) headings")
}
let sixHeadings = ws.frames["tools"]!.height
let originalWidth = ws.frames["tools"]!.width
ws.resize("tools", dx: 52, dy: 100)
ws.finishGesture()
precondition(ws.frames["tools"]!.width == originalWidth + 52 && abs(ws.frames["tools"]!.height - sixHeadings) < 11 && abs(bottomGap()) < 12, "Resizing changes width without freezing excess height")
notes.editor.string = (0..<50).map { "## Раздел \($0)" }.joined(separator: "\n")
inspector.refresh()
precondition(ws.frames["tools"]!.height <= 570 && bottomGap() < -250, "Long TOC scrolls in a capped panel")
let tall = ws.frames["tools"]!.height
notes.openNote(second)
ws.info?.refresh()
precondition(ws.frames["tools"]!.height < tall, "Inspector fits a note with no headings")
precondition(ws.noteTabs.urls.contains(first) && ws.noteTabs.urls.contains(second))
try manager.removeItem(at: first)
ws.noteTabs.removeDeletedEntries(in: first)
precondition(ws.noteTabs.urls == [second] && !ws.noteTabs.isHidden, "Deleted note is removed while remaining tab is visible")
print("PASS: reading TOC jump, rerender position, deduplicated title, content-fitted inspector and overflow, and deleted tabs")
