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
// These checks exercise the preserved freely movable workspace.
ws.setStandardLayout(false); spin()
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
// A group sharing the editor must not shrink or cover the actual drawing area.
let canvasMenu = NSApp.mainMenu!.item(withTitle: "Вставка")!.submenu!
let openCanvasItem = canvasMenu.items.first { $0.action == #selector(NotesApp.showNoteBoardFromMenu) }!
defaults.set("light", forKey: "freeCanvas.background")
defaults.set("none", forKey: "freeCanvas.grid")
check(NSApp.sendAction(openCanvasItem.action!, to: openCanvasItem.target, from: openCanvasItem),
      "Open grouped canvas using the real Insert menu")
spin()
func findView(_ view: NSView, id: String) -> NSView? {
  if view.identifier?.rawValue == id { return view }
  return view.subviews.lazy.compactMap { findView($0, id: id) }.first
}
func canvasRail() -> NSStackView {
  ws.host.layoutSubtreeIfNeeded()
  return findView(ws.main, id: "canvasDockedPanelTabs") as! NSStackView
}
func checkCanvasRailLayout(_ label: String) {
  let rail = canvasRail()
  let canvas = ws.canvasBoard!
  let dock = canvas.subviews.compactMap { $0 as? OverlayThumbScrollView }.first!
  let zoom = findView(canvas, id: "canvasReturnToNote")!
  let overlay = ws.main.convert(rail.bounds, from: rail)
  check(ws.main.bodyLeading.constant == 0 && abs(canvas.frame.minX - ws.main.bounds.minX) < 1 &&
        abs(canvas.frame.width - ws.main.bounds.width) < 1 && dock.frame.minX <= 12,
        "\(label): grouping leaves canvas and tools at the left edge")
  let toolsFrame = ws.main.convert(dock.bounds, from: dock)
  check(rail.arrangedSubviews.count == 2 && rail.orientation == .horizontal && overlay.height <= 34 &&
        ws.main.bounds.insetBy(dx: 8, dy: 8).contains(overlay) &&
        abs(overlay.minX - ws.main.bounds.minX - 10) < 1 &&
        abs(ws.main.bounds.maxY - overlay.maxY - 12) < 1 &&
        overlay.minY >= toolsFrame.maxY + 6 &&
        !overlay.intersects(ws.main.convert(zoom.bounds, from: zoom)) &&
        !overlay.intersects(ws.canvasDragHandle.frame),
        "\(label): the inset fits the upper left without blocking tools, zoom or drag handle")
}
checkCanvasRailLayout("Regular window")
let lightRail = canvasRail()
let lightFill = NSColor(cgColor: lightRail.layer!.backgroundColor!)!.usingColorSpace(.sRGB)!
check(lightFill.redComponent > 0.85 && lightFill.greenComponent > 0.85,
      "A white canvas gets a light tab inset even when the app appearance is dark")
defaults.set("dark", forKey: "freeCanvas.background")
NotificationCenter.default.post(name: FreeCanvasAppearance.notification, object: nil)
let darkFill = NSColor(cgColor: lightRail.layer!.backgroundColor!)!.usingColorSpace(.sRGB)!
check(darkFill.redComponent < 0.30 && darkFill.greenComponent < 0.30 && canvasRail() === lightRail,
      "Changing the canvas background updates the inset without rebuilding the tabs")
defaults.set("light", forKey: "freeCanvas.background")
NotificationCenter.default.post(name: FreeCanvasAppearance.notification, object: nil)
let frameBeforeCanvasResize = notes.window.frame
var narrowCanvasFrame = frameBeforeCanvasResize
narrowCanvasFrame.size = notes.window.minSize
notes.window.setFrame(narrowCanvasFrame, display: false)
spin()
checkCanvasRailLayout("640 × 430 window")
try snapshot(ws.main, "canvas-docked-tabs-light-narrow.png")
notes.window.setFrame(frameBeforeCanvasResize, display: false)
spin()
(canvasRail().arrangedSubviews.first { $0.identifier?.rawValue == "sidebar" } as! NSButton).performClick(nil)
spin()
check(ws.activePanel == "sidebar" && ws.main.isHidden && ws.sidebar.bodyLeading.constant == 40,
      "Clicking the library tab still switches to the familiar library strip")
let sidebarTabs = ws.sidebar.subviews.compactMap { $0 as? NSStackView }.flatMap(\.arrangedSubviews)
(sidebarTabs.first { $0.identifier?.rawValue == "editor" } as! NSButton).performClick(nil)
spin()
check(ws.activePanel == "editor" && !ws.main.isHidden &&
      notes.window.firstResponder === ws.canvasBoard?.subviews.first,
      "The note tab restores the canvas and its keyboard focus")
checkCanvasRailLayout("Returning from library")
let returnMarkdown = findView(ws.canvasBoard!, id: "canvasReturnToNote") as! NSButton
// Since 0.11, new boards are pure canvases; a hidden legacy return control
// must not switch a standalone board into Markdown. Reopen the original
// independent text document via the same note-opening route as the library.
check(ws.canvasBoard?.allowsReturnToNote == false && (!returnMarkdown.isEnabled || returnMarkdown.isHiddenOrHasHiddenAncestor),
      "A standalone board cannot switch into Markdown")
notes.openNote(note)
spin()
check(notes.currentURL == note && notes.currentDocumentKind == .note, "Reopening original grouped note restores text document")
check(ws.canvasBoard == nil && ws.main.bodyLeading.constant == 40 &&
      findView(ws.main, id: "canvasDockedPanelTabs") == nil,
      "Markdown restores its left tab gutter, not the canvas overlay")

ws.setVisible("info",true);spin()
drag(ws.toolsPanel,ws.main,wait: 1.18)
check(ws.groupedPanels.count == 3 && ws.activePanel == "tools","Third tab")
ws.selectPanel("editor");spin()
func verifySquareSelection(in views: [NSView], count: Int) {
  let tabs = views.compactMap { $0 as? PanelTabButton }
  check(tabs.count == count && tabs.filter(\.isCurrentTab).count == 1, "Exactly one tab is selected")
  for tab in tabs {
    let square = tab.selectionRect
    check(square.width == 28 && square.height == 28 && square.midX == tab.bounds.midX && square.midY == tab.bounds.midY,
      "Tab highlight is a centered 28×28 square")
  }
}
let internalTabViews = ws.main.subviews.compactMap { $0 as? NSStackView }.flatMap(\.arrangedSubviews)
verifySquareSelection(in: internalTabViews, count: 3)
let stretched = PanelTabButton(frame: NSRect(x: 0, y: 0, width: 28, height: 38))
check(stretched.selectionRect == NSRect(x: 0, y: 5, width: 28, height: 28), "A taller hit target does not stretch the highlight")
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
// Named layouts still restore freely arranged note/tool panels. Planning is
// deliberately a full workspace page or independent window since 0.11, not
// an editor-side floating pane. Test that current contract, not obsolete UI.
let savedNoteFrame = ws.frames["editor"], savedLibraryFrame = ws.frames["sidebar"]
ws.saveLayout(named: "Учёба")
ws.resetLayout(); spin()
check(ws.groupedPanels.isEmpty && !ws.isFullPlanningVisible, "Reset clears the explicit panel grouping")
ws.applyLayout(named: "Учёба"); spin()
check(ws.frames["editor"] == savedNoteFrame && ws.frames["sidebar"] == savedLibraryFrame && ws.groupedPanels.isEmpty,
      "Named layout restores independent note and library rectangles")
notes.showDateBoard(); notes.showAllReminders(); spin()
let board = notes.dateBoardController!.window!
let reminders = notes.remindersController!.window!
check(ws.isFullPlanningVisible && ws.fullPlanningSection == .board && !board.isVisible && reminders.isVisible &&
      notes.dateBoardController?.scroll.window === notes.window && notes.remindersController?.table.window === reminders,
      "Date board occupies full workspace while reminders use a separate window")
check(ws.main.isHidden && ws.sidebar.isHidden, "Full planning is not mixed with library or editor")
check(ws.panelChoices.contains { $0.0 == "reminders" }, "View menu still opens reminders")
check(!ws.presentEmbedded("reminders") && ws.groupedPanels.isEmpty, "Reminders are not embeddable")
check(!ws.host.subviews.compactMap { $0 as? WorkspacePanelView }.contains { $0.label.stringValue == "Напоминания" },
      "Library workspace contains no reminders panel")
let savedTabGroup = ws.groupedPanels
let savedActivePanel = ws.activePanel
notes.window.orderOut(nil)
notes.openCalendarNoteURL(URL(string: "simplenotes://date-board")!)
spin()
check(board.isVisible && !notes.window.isVisible && notes.dateBoardController?.scroll.window === board,
  "Date-board widget opens only the board over a closed editor")
check(ws.groupedPanels == savedTabGroup && ws.activePanel == savedActivePanel, "Widget pop-out does not change the workspace group")
board.close(); spin()
check(!board.isVisible && !notes.window.isVisible && notes.dateBoardController?.scroll.window === notes.window,
  "Closing the widget board returns it to its original full workspace")
notes.openCalendarNoteURL(URL(string: "simplenotes://day-plan")!)
spin()
let widgetPlan = application.windows.first { $0.isVisible && $0.title == "План на день · knota" }
check(widgetPlan != nil && !notes.window.isVisible && !board.isVisible, "Day-plan widget opens only the day-plan window")
widgetPlan?.close()
notes.window.makeKeyAndOrderFront(nil)
spin()
// The current three-dot command is the explicit replacement for dragging the
// former embedded date pane out. The same controller must survive detaching.
let originalCanvas = notes.dateBoardController!.canvas
check(ws.isFullPlanningVisible && ws.fullPlanningSection == .board, "Returning to main retains full date planning")
ws.detachFullPlanning(); spin()
check(board.isVisible && notes.dateBoardController?.scroll.window === board && notes.dateBoardController?.canvas === originalCanvas && !ws.isFullPlanningVisible,
      "Explicit detach moves the same date board to independent window")
let bFrame = board.frame, rFrame = reminders.frame
ws.windowTabs.combine(board,with: reminders,original: bFrame); spin()
check(board.isVisible && !reminders.isVisible && ws.windowTabs.contains(reminders), "Window group")
let strip = board.childWindows!.first!
check(strip.isVisible && strip.contentView!.subviews.count == 2,"Window strip")
verifySquareSelection(in: strip.contentView!.subviews, count: 2)
try snapshot(strip.contentView!, "windowtabs.png")
(strip.contentView!.subviews.first as! NSButton).performClick(nil); spin()
check(reminders.isVisible && !board.isVisible,"Window switch")
ws.windowTabs.separate(board,closing:false);spin()
check(reminders.isVisible && board.isVisible && !ws.windowTabs.contains(board) && board.frame == bFrame && reminders.frame == rFrame,"Window detach")
ws.windowTabs.combine(board,with:reminders,original:bFrame); spin()
board.close();spin()
check(reminders.isVisible && !ws.windowTabs.contains(reminders),"Close active window")
print("PASS",checks)
