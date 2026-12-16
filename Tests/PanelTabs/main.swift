import Cocoa
setbuf(stdout, nil)
let application = NSApplication.shared
let domain = "io.github.kip0vv.SimpleNotes.workspace-tests"
precondition(Bundle.main.bundleIdentifier == domain)
let defaults = UserDefaults.standard
let manager = FileManager.default
let temporary = manager.temporaryDirectory.appendingPathComponent("Workspace-" + UUID().uuidString)
let fixture = temporary.appendingPathComponent("Мои заметки")
try manager.createDirectory(at: fixture, withIntermediateDirectories: true)
defaults.removePersistentDomain(forName: domain)
defer { defaults.removePersistentDomain(forName: domain); try? manager.removeItem(at: temporary) }
var checks = 0
func check(_ value: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
 guard value() else { print("FAIL \(line): \(message)"); exit(1) }; checks += 1
}
func spin(_ duration: TimeInterval = 0.15) { RunLoop.current.run(until: Date().addingTimeInterval(duration)) }
let note = fixture.appendingPathComponent("Идея небольшого календаря.md")
try "# Идея небольшого календаря\n\nВсе важные даты перед глазами.\n\n## Как это работает\n\nЗаписать мысль и выбрать дату.\n\n- [x] Выбрать дату\n- [ ] Связать с заметкой".write(to: note, atomically: true, encoding: .utf8)
let notes = NotesApp()
notes.defaults.set(fixture.path, forKey: "notesDirectory")
notes.defaults.set("dark", forKey: "appearance")
notes.pendingRegularWindow = true
notes.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
spin(0.3)
notes.window.setContentSize(NSSize(width: 1280, height: 850)); spin()
notes.openNote(note); spin()
guard let ws = notes.floatingWorkspace else { fatalError("No native workspace") }
func snapshot(_ view: NSView, _ name: String) throws {
 guard let directory = ProcessInfo.processInfo.environment["WORKSPACE_SNAPSHOTS"] else { return }
 view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
 guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("bitmap") }
 view.cacheDisplay(in: view.bounds, to: rep)
 try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
}
notes.window.makeKeyAndOrderFront(nil)
ws.preset("calm"); spin()
let original = ws.frames
func mouse(_ kind: NSEvent.EventType, _ point: NSPoint) -> NSEvent {
  NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [], timestamp: 0, windowNumber: notes.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
}
func drag(_ a: WorkspacePanelView, _ b: WorkspacePanelView, wait: Double) {
  let start = a.header.convert(NSPoint(x: 88,y: 20), to: nil)
  let end = b.header.convert(NSPoint(x: 110,y: 20), to: nil)
  ws.activatePanel(containing: a)
  a.header.mouseDown(with: mouse(.leftMouseDown,start))
  a.header.mouseDragged(with: mouse(.leftMouseDragged,end))
  spin(wait)
  a.header.mouseUp(with: mouse(.leftMouseUp,end))
  spin()
}
drag(ws.sidebar,ws.main,wait: 0.1);spin(1.05)
check(ws.groupedPanels.isEmpty,"Early release cancels")
ws.preset("calm"); spin()
drag(ws.sidebar,ws.main,wait: 1.18)
check(ws.groupedPanels.count == 2 && ws.activePanel == "sidebar","Hold to group")
ws.selectPanel("editor");spin()
check(!ws.main.isHidden && ws.sidebar.isHidden,"Switch tab")
ws.setVisible("info",true);spin()
drag(ws.toolsPanel,ws.main,wait: 1.18)
check(ws.groupedPanels.count == 3 && ws.activePanel == "tools","Third tab")
ws.selectPanel("editor");spin()
try snapshot(ws.main,"tabs.png")
check(ws.frames["sidebar"] == ws.frames["editor"],"Same frame")
check(defaults.data(forKey:"workspacePanelGroup") != nil,"Saved group")
ws.setVisible("lock",true)
ws.detachPanel("tools",at:nil)
check(ws.groupedPanels.count == 3,"Locked group")
ws.setVisible("lock",false)
ws.selectPanel("tools")
notes.openQuickNote();spin()
check(!ws.main.isHidden && ws.toolsPanel.isHidden,"Quick entry hides tab strip")
notes.expandQuickNote();spin()
check(ws.activePanel == "tools" && !ws.toolsPanel.isHidden && ws.main.isHidden,"Restore group on expand")
ws.selectPanel("editor")
ws.resize("editor",dx: -25,dy: -30);ws.finishGesture()
check(ws.frames["tools"] == ws.frames["editor"],"Shared resize")
ws.detachPanel("tools",at:nil);spin()
check(ws.groupedPanels.count == 2 && !ws.toolsPanel.isHidden,"Detach")
ws.detachPanel("sidebar",at:nil);spin()
check(ws.groupedPanels.isEmpty && ws.frames["sidebar"] == original["sidebar"] && !ws.main.isHidden,"Independent frames")
notes.showDateBoard(); notes.showAllReminders();spin()
let board = notes.dateBoardController!.window!
let reminders = notes.remindersController!.window!
let bFrame = board.frame, rFrame = reminders.frame
ws.windowTabs.combine(board,with: reminders,original: bFrame); spin()
check(board.isVisible && !reminders.isVisible && ws.windowTabs.contains(reminders), "Window group")
let strip = board.childWindows!.first!
check(strip.isVisible && strip.contentView!.subviews.count == 2,"Window strip")
try snapshot(strip.contentView!, "windowtabs.png")
(strip.contentView!.subviews.first as! NSButton).performClick(nil); spin()
check(reminders.isVisible && !board.isVisible,"Window switch")
ws.windowTabs.separate(board,closing:false);spin()
check(reminders.isVisible && board.isVisible && !ws.windowTabs.contains(board) && board.frame == bFrame && reminders.frame == rFrame,"Window detach")
ws.windowTabs.combine(board,with:reminders,original:bFrame); spin()
board.close();spin()
check(reminders.isVisible && !ws.windowTabs.contains(reminders),"Close active window")
print("PASS",checks)
