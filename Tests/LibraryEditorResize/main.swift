import Cocoa
setbuf(stdout, nil)
let application = NSApplication.shared
let domain = "io.github.kip0vv.SimpleNotes.library-editor-resize-tests"
precondition(Bundle.main.bundleIdentifier == domain)
let defaults = UserDefaults.standard
let manager = FileManager.default
let fixture = manager.temporaryDirectory.appendingPathComponent("LibraryEditorResize-" + UUID().uuidString)
try manager.createDirectory(at: fixture, withIntermediateDirectories: true)
defaults.removePersistentDomain(forName: domain)
defer { defaults.removePersistentDomain(forName: domain); try? manager.removeItem(at: fixture) }
let note = fixture.appendingPathComponent("Длинная заметка для проверки стабильности редактора.md")
let content = (0..<80).map { "Абзац \($0): Заметка содержит длинную строку для проверки переноса слов при изменении ширины редактора. Текст должен оставаться доступным и не прыгать к началу документа даже при повторном переключении библиотеки." }.joined(separator:"\n\n")
try content.write(to: note, atomically: true, encoding: .utf8)
defaults.set(fixture.path, forKey: "notesDirectory")
defaults.set(false, forKey: "startupShowHome")
defaults.set(false, forKey: "notificationsEnabled")
defaults.set(true, forKey: "noteReadableWidth")
let app = NotesApp(); app.pendingRegularWindow = true
app.applicationDidFinishLaunching(Notification(name:NSApplication.didFinishLaunchingNotification))
func spin(_ seconds: Double = 0.1) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
let deadline = Date().addingTimeInterval(8)
while app.findNode(note, in: app.allNotes) == nil && Date() < deadline { spin() }
app.openNote(note); spin()
let window = app.window!, ws = app.floatingWorkspace!, editor = app.editor
func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
let toggle = window.titlebarAccessoryViewControllers.flatMap { descendants($0.view) }.compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue == "standardListToggle" }!
var checks = 0
func check(_ value: @autoclosure () -> Bool, _ label: String) { precondition(value(), "FAIL: " + label); checks += 1; print("PASS: " + label) }
func layoutText() { window.contentView?.layoutSubtreeIfNeeded(); editor.layoutManager?.ensureLayout(for: editor.textContainer!) }
func topCharacter() -> Int {
  guard let lm = editor.layoutManager, let tc = editor.textContainer, lm.numberOfGlyphs > 0 else { return 0 }
  let visible = editor.visibleRect
  let glyph = lm.glyphIndex(for: CGPoint(x: tc.lineFragmentPadding, y: max(0,visible.minY-editor.textContainerOrigin.y+1)), in: tc)
  return lm.characterIndexForGlyph(at: min(glyph,lm.numberOfGlyphs-1))
}
func showState(_ label:String) {
  layoutText()
  print("\(label): window=\(window.frame), panel=\(ws.main.frame), available=\(app.editorScroll.contentView.bounds.width), inset=\(editor.textContainerInset.width), container=\(editor.textContainer!.containerSize.width), scroll=\(app.editorScroll.contentView.bounds.minY), top=\(topCharacter()), title=\(app.titleHeight.constant)")
}
func verifyGeometry(_ label: String) {
  layoutText()
  let available = app.editorScroll.contentView.bounds.width
  let desired = app.readableNoteWidth ? min(available, 760 * CGFloat(app.noteZoom)) : available
  check(!editor.textContainer!.widthTracksTextView && abs(editor.textContainer!.containerSize.width - desired) < 1, label + ": one bounded final text width")
  check(abs(editor.textContainerInset.width - (available - desired) / 2) < 1, label + ": correct centered margin")
  let titleX = app.titleField.convert(app.titleField.bounds.origin, to: ws.main.body).x
  let bodyX = editor.convert(CGPoint(x: editor.textContainerOrigin.x + editor.textContainer!.lineFragmentPadding, y: 0), to: ws.main.body).x
  check(abs(titleX-bodyX) <= 5, label + ": title and body share the left guide")
}
let midpoint = (content as NSString).range(of:"Абзац 40:").location
for (width, readable, zoom) in [(1300.0,true,1.0),(960.0,true,1.0),(960.0,false,1.0),(1300.0,true,1.5)] {
  window.setContentSize(NSSize(width:width,height:750)); spin(); ws.setSidebarVisible(true); spin()
  if app.readableNoteWidth != readable { app.toggleReadableNoteWidth() }
  app.setNoteZoom(zoom); spin(); layoutText()
  editor.setSelectedRange(NSRange(location: midpoint, length: 0)); editor.scrollRangeToVisible(NSRange(location: midpoint,length:0)); spin()
  let originalWindow=window.frame, initialPanel=ws.main.frame, initialContent=editor.string, initialSelection=editor.selectedRange()
  let initialScroll=app.editorScroll.contentView.bounds.origin, visible=topCharacter()
  check(visible > 2000, "Long document is scrolled well below the top")
  verifyGeometry("\(Int(width)), readable=\(readable), zoom=\(zoom), shown")
  let initialContainer=editor.textContainer!.containerSize.width
  for round in 1...2 {
    toggle.performClick(nil); spin(0.7)
    check(ws.sidebar.isHidden && ws.main.frame.width > initialPanel.width && window.frame == originalWindow, "Hide expands only the editor panel")
    verifyGeometry("hide \(round)")
    let target=topCharacter()
    check(abs(visible-target) < 180, "Hide keeps same visible paragraph instead of jumping to top")
    if abs(initialContainer-editor.textContainer!.containerSize.width)<1 {
      check(abs(app.editorScroll.contentView.bounds.minY-initialScroll.y) < 22, "Unchanged wrapping preserves exact scroll neighborhood")
    }
    let hideInset=editor.textContainerInset.width
    for _ in 0..<4 { ws.layout(); layoutText() }
    check(abs(editor.textContainerInset.width-hideInset)<0.5, "Repeated chrome layout is idempotent")
    toggle.performClick(nil); spin(0.7)
    check(!ws.sidebar.isHidden && ws.main.frame == initialPanel && window.frame == originalWindow, "Show restores original panel geometry exactly")
    verifyGeometry("show \(round)")
    check(abs(topCharacter()-visible)<240, "Show keeps original reading neighborhood")
    check(editor.string==initialContent && editor.selectedRange()==initialSelection && app.currentURL==note && app.noteZoom==zoom && app.readableNoteWidth==readable, "Selection, content, zoom and preference survive")
  }
}
// A narrow overlay must not resize the underlying editor at all.
window.setContentSize(NSSize(width:640,height:650)); spin(); ws.setSidebarVisible(false); spin()
layoutText(); let narrowPanel = ws.main.frame, narrowWidth = editor.textContainer!.containerSize.width
let narrowSelection = editor.selectedRange()
toggle.performClick(nil); spin(0.35)
check(!ws.sidebar.isHidden && ws.main.frame == narrowPanel && editor.textContainer!.containerSize.width == narrowWidth, "Narrow overlay reveals library without resizing editor")
toggle.performClick(nil); spin(0.35)
check(ws.sidebar.isHidden && ws.main.frame == narrowPanel && editor.selectedRange() == narrowSelection, "Narrow overlay closes without changing editor selection")
// Switching to the existing floating workspace restores genuine native
// TextKit width tracking rather than imposing the standard column there.
window.setContentSize(NSSize(width:1100,height:750)); spin()
ws.setStandardLayout(false); spin()
check(editor.textContainer!.widthTracksTextView, "Floating workspace retains native text tracking")
ws.setStandardLayout(true); spin()
check(!editor.textContainer!.widthTracksTextView, "Standard workspace restores stable independent text column")
ws.setSidebarVisible(true); spin()
// Reading mode uses the live preview, not a second editor or a rerendered note.
app.setNoteReading(true); spin(0.4)
let preview=app.preview, frame=window.frame, selected=editor.selectedRange()
toggle.performClick(nil);spin(0.4);toggle.performClick(nil);spin(0.4)
check(app.preview === preview && app.mode.selectedSegment==1 && window.frame==frame && editor.selectedRange()==selected, "Reading-mode shortcut preserves preview, window and selection")
app.setNoteReading(false); spin()
check(editor.string==content && (try? String(contentsOf:note,encoding:.utf8))==content, "No file or document text was changed")
window.orderOut(nil)
print("PASS LibraryEditorResize: \(checks) focused checks")
