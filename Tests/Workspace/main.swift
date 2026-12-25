import Cocoa
setbuf(stdout, nil)
let application = NSApplication.shared
let domain = "io.github.kip0vv.SimpleNotes.workspace-tests"
precondition(Bundle.main.bundleIdentifier == domain)
let defaults = UserDefaults.standard
let manager = FileManager.default
if CommandLine.arguments.contains("--v3-recording") {
  // Capture real AppKit content views of this synthetic application only.
  // No desktop/other-window capture, system pointer events, or screen recording permission.
  guard let framePath = ProcessInfo.processInfo.environment["SIMPLENOTES_QA_VIDEO_FRAMES"] else { fatalError("Missing frame output") }
  let frameDirectory = URL(fileURLWithPath: framePath, isDirectory: true)
  try manager.createDirectory(at: frameDirectory, withIntermediateDirectories: true)
  let demo = manager.temporaryDirectory.appendingPathComponent("V3Video-" + UUID().uuidString)
  try manager.createDirectory(at: demo, withIntermediateDirectories: true)
  defaults.removePersistentDomain(forName: domain)
  defer { defaults.removePersistentDomain(forName: domain); try? manager.removeItem(at: demo) }
  let bodies = [("Идеи", "Сделать заметки проще и удобнее.\n\n## Что попробовать\n\n- [ ] Оставить больше места для текста\n- [ ] Сохранить свободное расположение панелей\n\nБиблиотеку можно скрыть, когда хочется сосредоточиться."),
    ("Python", "Заметки по изучению, ссылки и идеи."), ("Обзор редизайна", "Что улучшилось, что ещё доработать."),
    ("План на выходные", "Поездка, дела, покупки.")]
  for (name, body) in bodies { try body.write(to: demo.appendingPathComponent(name + ".md"), atomically: true, encoding: .utf8) }
  defaults.set(demo.path, forKey: "notesDirectory"); defaults.set("dark", forKey: "appearance")
  defaults.set(false, forKey: "notificationsEnabled")
  let recording = NotesApp(); recording.pendingRegularWindow = true
  recording.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
  RunLoop.current.run(until: Date().addingTimeInterval(0.35))
  let model = recording.floatingWorkspace!, editor = recording.editor
  model.setPanelTransitionAccessibilityOverride(reduceMotion: false, reduceTransparency: false)
  recording.window.setContentSize(NSSize(width: 1200, height: 800))
  recording.openNote(demo.appendingPathComponent("Идеи.md"))
  let day = DateBoardCard.day(Date())
  _ = try DateDayPlanStore(defaults: defaults).save([
    DayPlanTask(day: day, text: "Проверить мини-заметку"), DayPlanTask(day: day, text: "Обновить руководство")], library: demo)
  var frameIndex = 0
  let width = 1280, height = 850, fps = 12.0
  func captureWindow(_ window: NSWindow) throws {
    guard let view = window.contentView, view.bounds.width > 0, view.bounds.height > 0 else { fatalError("Invalid real window content") }
    view.displayIfNeeded()
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    let cg = rep.cgImage!
    let surface = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    surface.setFillColor(NSColor(srgbRed: 0.10, green: 0.10, blue: 0.12, alpha: 1).cgColor)
    surface.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let points = view.bounds.size
    let scale = min(1, CGFloat(width - 24) / points.width, CGFloat(height - 24) / points.height)
    let targetSize = CGSize(width: points.width * scale, height: points.height * scale)
    let area = CGRect(x: (CGFloat(width) - targetSize.width) / 2, y: (CGFloat(height) - targetSize.height) / 2,
                      width: targetSize.width, height: targetSize.height)
    window.effectiveAppearance.performAsCurrentDrawingAppearance { surface.setFillColor((window.backgroundColor ?? .windowBackgroundColor).cgColor) }
    surface.fill(area); surface.interpolationQuality = .high; surface.draw(cg, in: area)
    let frame = NSBitmapImageRep(cgImage: surface.makeImage()!)
    let url = frameDirectory.appendingPathComponent(String(format: "frame-%05d.jpg", frameIndex))
    try frame.representation(using: .jpeg, properties: [.compressionFactor: 0.78])!.write(to: url)
    frameIndex += 1
  }
  func record(_ seconds: Double, window: NSWindow? = nil) throws {
    // Run the real event loop between frame samples so animations/notifications
    // advance normally. The frame sequence is encoded only after native execution.
    let origin = Date()
    for i in 0..<max(1, Int((seconds * fps).rounded())) {
      let target = origin.addingTimeInterval(Double(i) / fps)
      if target > Date() { RunLoop.current.run(until: target) }
      try captureWindow(window ?? recording.window)
    }
  }
  func videoButtons(_ view: NSView) -> [NSButton] {
    (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(videoButtons)
  }
  func videoViewCommand(_ id: String) {
    let item = model.viewMenu.items.first { $0.representedObject as? String == id }!
    precondition(NSApp.sendAction(item.action!, to: item.target, from: item))
  }
  func videoTab(_ id: String) {
    videoButtons(model.host).first { $0.identifier?.rawValue == id && !$0.isHidden }!.performClick(nil)
  }
  func videoMenuChoice(_ label: String) {
    // Only the test process's own transient AppKit menu is inspected.
    let choices = NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(videoButtons)
      .filter { $0.accessibilityLabel() == label && String(describing: type(of: $0)) == "DropdownRow" }
    precondition(choices.count == 1); choices[0].performClick(nil)
  }
  try record(0.8)
  recording.openQuickNote()
  precondition(recording.window.firstResponder === editor)
  try record(0.7)
  editor.insertText("Позвонить в сервис ", replacementRange: editor.selectedRange()); try record(0.4)
  editor.insertText("завтра.", replacementRange: editor.selectedRange()); try record(0.8)
  let expansion = videoButtons(recording.window.contentView!).first { $0.identifier?.rawValue == "quickNoteExpand" }!
  expansion.performClick(nil); try record(1.0)
  precondition(!recording.quickMode && recording.window.firstResponder === editor)
  editor.insertText("\nЗаписать время звонка.", replacementRange: editor.selectedRange())
  try record(0.7); recording.saveNote(); try record(0.8)
  let saveEnd = Date().addingTimeInterval(3)
  while recording.saveInProgress && Date() < saveEnd { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
  precondition(!recording.dirty)
  recording.openNote(demo.appendingPathComponent("Идеи.md")); try record(0.8)
  model.setSidebarVisible(false); try record(0.7)
  model.setSidebarVisible(true); try record(0.7)
  recording.window.setContentSize(NSSize(width: 1440, height: 850)); try record(0.35)
  videoViewCommand("today"); try record(0.8)
  videoViewCommand("info"); try record(0.7)
  videoTab("today"); try record(0.7)
  let bottom = model.host.convert(NSPoint(x: model.host.bounds.midX, y: 10), to: nil)
  model.updateDockPreview(atWindowPoint: bottom); try record(0.5)
  model.finishDockPreview(apply: true); try record(0.7)
  let right = model.host.convert(NSPoint(x: model.host.bounds.maxX-12, y: model.host.bounds.midY), to: nil)
  model.updateDockPreview(atWindowPoint: right); try record(0.5)
  model.finishDockPreview(apply: true); try record(0.7)
  let placement = videoButtons(model.host).first { $0.accessibilityLabel() == "Размещение панели" && !$0.isHidden }!
  placement.performClick(nil); RunLoop.current.run(until: Date().addingTimeInterval(0.1))
  videoMenuChoice("Отделить в окно")
  let detached = recording.dateBoardController!.sharedDayPlanController().window!
  RunLoop.current.run(until: Date().addingTimeInterval(0.1))
  precondition(detached.isVisible)
  try record(0.8, window: detached)
  (detached.titlebarAccessoryViewControllers.first { $0.view.identifier?.rawValue == "redockWorkspacePanel" }!.view as! NSButton).performClick(nil)
  try record(0.8)
  model.saveLayout(named: "Демонстрационная раскладка")
  model.restoreStandardWorkspace(); try record(0.6)
  model.applyLayout(named: "Демонстрационная раскладка"); try record(1.0)
  precondition(model.dockedPanelIDs.contains("today") && !model.main.isHidden)
  recording.window.orderOut(nil)
  print("PASS V3 native content recording: \(frameIndex) frames at \(fps) fps, \(Double(frameIndex)/fps)s, no desktop capture")
  defaults.removePersistentDomain(forName: domain); try? manager.removeItem(at: demo)
  exit(0)
}
if CommandLine.arguments.contains("--v2-reference") || CommandLine.arguments.contains("--v2-empty") {
  // Screenshot fixture exactly matches the V1 four-note baseline, not user data.
  let referenceFixture = manager.temporaryDirectory.appendingPathComponent("V2Reference-" + UUID().uuidString)
  try manager.createDirectory(at: referenceFixture, withIntermediateDirectories: true)
  defaults.removePersistentDomain(forName: domain)
  defer { defaults.removePersistentDomain(forName: domain); try? manager.removeItem(at: referenceFixture) }
  let empty = CommandLine.arguments.contains("--v2-empty")
  let sample = [
    ("Идеи", "Сделать заметки проще и удобнее.\n\n## Что попробовать\n\n- [ ] Оставить больше места для текста\n- [ ] Сохранить свободное расположение панелей\n\nБиблиотеку можно скрыть, когда хочется сосредоточиться."),
    ("Python", "Заметки по изучению, ссылки и идеи."),
    ("Обзор редизайна", "Что улучшилось, что ещё доработать."),
    ("План на выходные", "Поездка, дела, покупки.")]
  if !empty {
    for (name, body) in sample { try body.write(to: referenceFixture.appendingPathComponent(name + ".md"), atomically: true, encoding: .utf8) }
  }
  defaults.set(referenceFixture.path, forKey: "notesDirectory")
  defaults.set("dark", forKey: "appearance")
  defaults.set(false, forKey: "notificationsEnabled")
  let reference = NotesApp(); reference.pendingRegularWindow = true
  reference.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
  func waitUI(_ duration: Double = 0.2) { RunLoop.current.run(until: Date().addingTimeInterval(duration)) }
  let selected = referenceFixture.appendingPathComponent("Идеи.md")
  if !empty { reference.openNote(selected) }
  waitUI(0.5)
  let workspace = reference.floatingWorkspace!
  precondition(workspace.standardLayout)
  func captureRef(_ view: NSView, _ name: String) throws {
    guard let output = ProcessInfo.processInfo.environment["WORKSPACE_SNAPSHOTS"] else { return }
    view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output).appendingPathComponent(name))
  }
  if empty {
    reference.window.setContentSize(NSSize(width: 1200, height: 800)); waitUI()
    precondition(reference.tree.isEmpty && reference.currentURL == nil)
    try captureRef(workspace.host, "v2-empty-library.png")
  } else {
    for theme in ["dark", "light", "system"] {
      defaults.set(theme, forKey: "appearance"); reference.applyTheme(); waitUI()
      if theme == "system" { precondition(NSApp.appearance == nil, "System appearance follows macOS without changing it") }
      for size in [NSSize(width: 1440, height: 900), NSSize(width: 1200, height: 800), NSSize(width: 900, height: 650)] {
        reference.window.setContentSize(size); waitUI()
        precondition(reference.currentURL == selected && reference.editor.string == sample[0].1)
        print("V2 reference \(theme) \(size.width): usable=\(workspace.host.bounds.width), library=\(workspace.sidebar.frame.width), editor=\(workspace.main.frame.width)")
        try captureRef(workspace.host, "v2-reference-\(theme)-\(Int(size.width)).png")
      }
      reference.window.setContentSize(NSSize(width: 1200, height: 800)); waitUI()
      workspace.setSidebarVisible(false); waitUI()
      try captureRef(workspace.host, "v2-reference-\(theme)-hidden.png")
      workspace.setSidebarVisible(true); waitUI()
    }
    defaults.set("light", forKey: "appearance"); reference.applyTheme(); waitUI()
    let today = DateBoardCard.day(Date())
    _ = try DateDayPlanStore(defaults: defaults).save([
      DayPlanTask(day: today, text: "Проверить мини-заметку"),
      DayPlanTask(day: today, text: "Обновить руководство")], library: referenceFixture)
    reference.window.setContentSize(NSSize(width: 1440, height: 900)); waitUI()
    workspace.setVisible("today", true); workspace.setVisible("info", true)
    workspace.setVisible("today", true); waitUI()
    precondition(Set(workspace.dockedPanelIDs) == Set(["today", "info"]) && !workspace.main.isHidden)
    try captureRef(workspace.host, "v2-reference-custom.png")
  }
  reference.window.orderOut(nil)
  print("PASS matched V2 synthetic reference fixture")
  // Explicit cleanup before exit bypasses the outer top-level suite.
  defaults.removePersistentDomain(forName: domain); try? manager.removeItem(at: referenceFixture)
  exit(0)
}
if CommandLine.arguments.contains("--v2-restore-layout") {
  guard let path = ProcessInfo.processInfo.environment["SIMPLENOTES_QA_RESTART_FIXTURE"],
    let width = ProcessInfo.processInfo.environment["SIMPLENOTES_QA_RESTART_WIDTH"].flatMap(Double.init),
    defaults.string(forKey: "notesDirectory") == path,
    URL(fileURLWithPath: path).pathComponents.contains(where: { $0.hasPrefix("Workspace-") }) else {
    fatalError("Refuse to start restart test without isolated fixture")
  }
  let relaunched = NotesApp()
  relaunched.pendingRegularWindow = true
  relaunched.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
  RunLoop.current.run(until: Date().addingTimeInterval(0.35))
  guard let reopened = relaunched.floatingWorkspace else { fatalError("No native workspace after restart") }
  relaunched.window.setContentSize(NSSize(width: 1440, height: 900))
  reopened.applyLayout(named: "QA План и оглавление")
  RunLoop.current.run(until: Date().addingTimeInterval(0.25))
  precondition(reopened.standardLayout && Set(reopened.dockedPanelIDs) == Set(["today", "info"]) &&
    reopened.activeDockedPanelID == "today" && reopened.dockedPanelEdge == "right" &&
    abs(Double(reopened.dockedLibraryWidth) - width) < 1 && !reopened.main.isHidden,
    "A fresh process restores named layout members, active tab, edge, geometry and editor")
  relaunched.window.orderOut(nil)
  print("PASS restart: named dock layout persisted across native process restart")
  exit(0)
}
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
check(ws.standardLayout, "A new library starts in the standard workspace")
// Preserve every legacy floating-panel assertion independently of standard mode.
ws.setStandardLayout(false); spin()
check(notes.editorScroll.superview === ws.main.body, "Original editor hosted intact")
check(notes.sidebarView === ws.sidebar.body, "Original sidebar hosted intact")
check(ws.main.superview === notes.window.contentView && ws.sidebar.superview === notes.window.contentView, "Both native panels in workspace")
check(notes.topics.superview?.isHidden == true, "Folder selector omitted from calm regular editor")
check(notes.editorScroll.frame.maxY >= notes.titleField.frame.minY - 24, "Title and body have a compact separator gap")
check(notes.mode.isHidden && notes.workspaceFormattingBar?.isHidden == true, "Compact mode hides redundant persistent tools")
check(NSApp.mainMenu?.items.contains(where: { $0.submenu === ws.viewMenu }) == true, "Native View menu installed")
check(ws.viewMenu.items.filter { $0.representedObject as? String != nil }.count >= ws.panelChoices.count, "Every panel has a menu action")
let settings = NotesSettingsController(app: notes); notes.settingsController = settings; settings.refresh()
let tabs = settings.workspaceTabs!.tabViewItems.compactMap { $0.identifier as? String }
check(!tabs.contains("Боковое меню"), "Legacy sidebar settings removed")
for tab in ["Общие", "Интеграции", "Экспорт PDF", "Горячие клавиши", "Панели"] { check(tabs.contains(tab), "Settings preserved: " + tab) }
check(settings.theme.numberOfItems == 3 && settings.pdfExport.target != nil && settings.calendarIntegration.superview == nil && settings.widgetEnabled.target != nil, "Calendar is not exposed and widget settings remain wired")
check(settings.actionLabels.count == notes.noteActions.count, "All configurable shortcuts preserved")
let before = ws.frames["sidebar"]!
ws.move("sidebar", dx: 36, dy: 0); ws.finishGesture()
check(ws.frames["sidebar"]!.x != before.x, "Native panel moves")
ws.resize("sidebar", dx: 25, dy: -45); ws.finishGesture()
check(ws.frames["sidebar"]!.width == before.width + 25, "Native panel resizes")
let persisted = try JSONDecoder().decode([String: WorkspacePanelFrame].self, from: notes.defaults.data(forKey: "floatingWorkspaceLayout")!)
check(persisted["sidebar"] == ws.frames["sidebar"], "Panel layout saved")
ws.setVisible("lock", true)
let lockedFrame = ws.frames["sidebar"]!
ws.move("sidebar", dx: 100, dy: 20); ws.finishGesture()
check(ws.frames["sidebar"] == lockedFrame, "Layout lock enforced")
ws.setVisible("lock", false)
let resizeSaved = ws.frames["sidebar"]!
ws.resize("sidebar", dx: -25, dy: 0, edges: .left); ws.finishGesture()
check(ws.frames["sidebar"]!.width == resizeSaved.width + 25 && ws.frames["sidebar"]!.x == resizeSaved.x - 25, "Left edge resizes while opposite edge stays fixed")
let restoreSize = ws.frames["sidebar"]!
ws.resize("sidebar", dx: -1000, dy: 0)
check(ws.sidebar.alphaValue < 1, "Strong shrink previews panel collapse")
ws.resize("sidebar", dx: 0, dy: 0); ws.finishGesture()
check(!ws.sidebar.isHidden && ws.sidebar.alphaValue == 1, "Returning drag cancels collapse")
ws.resize("sidebar", dx: -1000, dy: 0); ws.finishGesture()
check(ws.sidebar.isHidden && notes.defaults.bool(forKey: "sidebarHidden"), "Strong shrink hides and persists sidebar")
ws.setVisible("sidebar", true)
check(ws.frames["sidebar"] == restoreSize && !ws.sidebar.isHidden, "Hidden panel returns at its normal saved size")
let nativePanel = ws.sidebar
let edgePoint = nativePanel.convert(NSPoint(x: 2, y: nativePanel.bounds.height / 2), to: nil)
func mouse(_ kind: NSEvent.EventType, _ point: NSPoint) -> NSEvent {
  NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [], timestamp: 0,
    windowNumber: notes.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
}
let edgeWidth = ws.frames["sidebar"]!.width
check(nativePanel.hitTest(nativePanel.convert(NSPoint(x: 2, y: nativePanel.bounds.height / 2), to: nativePanel.superview)) === nativePanel, "Border captures native hit testing")
nativePanel.mouseDown(with: mouse(.leftMouseDown, edgePoint))
nativePanel.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: edgePoint.x - 16, y: edgePoint.y)))
nativePanel.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: edgePoint.x - 16, y: edgePoint.y)))
check(ws.frames["sidebar"]!.width == edgeWidth + 16, "Native down-drag-up resizes without blocking event loop")
for (x, y) in [(CGFloat(10), CGFloat(10)), (nativePanel.bounds.width - 10, CGFloat(10)),
  (CGFloat(10), nativePanel.bounds.height - 10), (nativePanel.bounds.width - 10, nativePanel.bounds.height - 10)] {
  let local = NSPoint(x: x, y: y)
  check(nativePanel.hitTest(nativePanel.convert(local, to: nativePanel.superview)) === nativePanel, "Rounded corner has a reachable diagonal target")
}
let diagonalStart = nativePanel.convert(NSPoint(x: nativePanel.bounds.width - 10, y: 10), to: nil)
let diagonalFrame = ws.frames["sidebar"]!
nativePanel.mouseDown(with: mouse(.leftMouseDown, diagonalStart))
nativePanel.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: diagonalStart.x + 30, y: diagonalStart.y + 40)))
nativePanel.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: diagonalStart.x + 30, y: diagonalStart.y + 40)))
check(ws.frames["sidebar"]!.width == diagonalFrame.width + 30 && ws.frames["sidebar"]!.height == diagonalFrame.height - 40, "Diagonal corner changes width and height in one gesture")
let sourceBeforeCollapse = notes.editor.string
ws.resize("editor", dx: 0, dy: -2000); ws.finishGesture()
check(ws.main.isHidden && notes.editor.string == sourceBeforeCollapse, "Collapsing editor preserves note source")
ws.setVisible("editor", true)
check(!ws.main.isHidden, "Collapsed editor returns through View")
notes.focusNoteFind(); spin()
check(notes.workspaceFindBar?.isHidden == false && notes.workspaceFindBar!.frame.minX == 24, "Expanded search aligns to panel padding")
notes.setNoteFindExpanded(false, animated: false); spin()
check(notes.workspaceFindBar?.isHidden == true && notes.readingFocusButton.isHidden, "No loose search or expand buttons in compact layout")

ws.setVisible("sidebar", false); check(ws.sidebar.isHidden, "Sidebar hidden through View")
ws.setVisible("sidebar", true); check(!ws.sidebar.isHidden, "Sidebar restored")
ws.setVisible("fullTools", true)
check(!notes.mode.isHidden && notes.workspaceFormattingBar?.isHidden == true, "Full editor hides redundant formatting bar")
ws.setVisible("fullTools", false)
let originalText = notes.editor.string
ws.toggleReading(); spin()
check(notes.mode.selectedSegment == 1 && !notes.previewContainer.isHidden, "Quiet Reading opens existing Markdown renderer")
ws.toggleReading(); spin()
check(notes.mode.selectedSegment == 0 && notes.editor.string == originalText, "Reading round trip preserves source")
notes.toggleReadingFocus(); spin()
check(notes.readingFocus.isActive, "Existing full-window render retained")
notes.leaveReadingFocus(); spin()
check(notes.previewContainer.superview === ws.main.body && !ws.main.isHidden, "Full-window exit restores floating editor")
ws.setVisible("info", true); spin()
check(ws.isVisible("info") && ws.toolsTabs.numberOfTabViewItems == 1, "Inspectors open inside workspace")
check(ws.toolsPanel.superview === notes.window.contentView && ws.toolsTabs.numberOfTabViewItems == 1, "One inspector contains both sections")
notes.window.makeKeyAndOrderFront(nil); notes.openNote(note); spin()
check(ws.isVisible("info") && ws.toolsTabs.numberOfTabViewItems == 1, "Selecting a note keeps internal tools open")
check(ws.info!.stack.arrangedSubviews.flatMap { $0.subviews }.contains { ($0 as? NSButton)?.title == "Как это работает" }, "Outline derived from actual note")
check(ws.info!.stack.superview?.isFlipped == true, "Short outline content starts at top of scroll area")
spin()
check(notes.window.contentView?.subviews.last === ws.toolsPanel, "Internal tools stay above either sidebar layout")
ws.activatePanel(containing: notes.editor)
check(notes.window.contentView?.subviews.last === ws.main, "Clicking editor raises it over library and tools")
ws.activatePanel(containing: notes.sidebarView)
check(notes.window.contentView?.subviews.last === ws.sidebar, "Clicking library raises it over editor")
ws.activatePanel(containing: ws.toolsTabs)
check(notes.window.contentView?.subviews.last === ws.toolsPanel, "Clicking tool content raises its panel")
check(notes.sidebarView.subviews.contains { $0.identifier?.rawValue == "libraryListActions" } &&
      (ws.refreshWheel == nil || ws.refreshWheel!.isHidden), "Library actions replace the permanent refresh wheel in V2")
let emptyPoint = NSPoint(x: ws.toolsPanel.bounds.midX, y: 30)
check(ws.toolsPanel.hitTest(ws.toolsPanel.convert(emptyPoint, to: ws.toolsPanel.superview)) != nil, "Empty inspector surface blocks clicks to editor underneath")
let outside = NSPoint(x: -2, y: ws.toolsPanel.bounds.midY)
check(ws.toolsPanel.hitTest(ws.toolsPanel.convert(outside, to: ws.toolsPanel.superview)) == nil, "Inspector does not capture outside its frame")
check(ws.contextFormat.superview === ws.main.body && ws.toolsTabs.numberOfTabViewItems == 1, "Formatting lives in the contextual bar")
ws.setVisible("info", false); ws.setVisible("info", true)
check(ws.toolItems["info"]?.view is NSScrollView, "Reopened inspector retains content")
let titleBefore = notes.titleField.stringValue
notes.titleField.stringValue = String(repeating: "Очень длинное название заметки ", count: 8)
ws.refreshControls(); notes.window.contentView?.layoutSubtreeIfNeeded()
check(notes.titleHeight.constant > 70 && notes.titleField.cell?.isScrollable == false, "Long title wraps and pushes divider down")
notes.titleField.stringValue = titleBefore; ws.refreshControls()
check(ws.main.body.subviews.allSatisfy { !String(describing: type(of: $0)).contains("NoteTabs") },
      "Ordinary notes do not mount a note-tab strip")

let originalFormattingBody = notes.editor.string
let formattingText = "🙂 Слово на строке"
notes.editor.string = formattingText
let formattingSelection = (formattingText as NSString).range(of: "Слово")
notes.formatText(1, range: formattingSelection)
check(notes.editor.string == "🙂 **Слово** на строке", "Bold only changes the selected UTF-16 word")
notes.formatText(2, range: notes.editor.selectedRange())
check(notes.editor.string == "🙂 **_Слово_** на строке", "Italic composes with bold without overlapping delimiters")
notes.formatText(2, range: notes.editor.selectedRange())
notes.formatText(1, range: notes.editor.selectedRange())
check(notes.editor.string == formattingText, "Formatting toggles preserve the original word and line")
notes.editor.string = originalFormattingBody
let actionAnchor = ModernButton.menuTrigger("Действия с заметкой", target: nil, action: nil)
actionAnchor.frame = NSRect(x: 50, y: 30, width: 30, height: 28)
notes.window.contentView!.addSubview(actionAnchor)
notes.window.makeKeyAndOrderFront(nil)
func anchorPixels() -> Data? {
  guard let bitmap = actionAnchor.bitmapImageRepForCachingDisplay(in: actionAnchor.bounds) else { return nil }
  actionAnchor.cacheDisplay(in: actionAnchor.bounds, to: bitmap)
  return bitmap.representation(using: .png, properties: [:])
}
let idleDots = anchorPixels()
let actionsMenu = NSMenu()
actionsMenu.addItem(withTitle: "Действия", action: nil, keyEquivalent: "")
actionsMenu.addItem(withTitle: "Действие", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "")
func dropdownBody(_ view: NSView) -> NSView? {
  if String(describing: type(of: view)) == "DropdownBody", view.acceptsFirstResponder { return view }
  return view.subviews.lazy.compactMap(dropdownBody).first
}
func openDropdownBodies() -> [NSView] {
  NSApp.windows.filter(\.isVisible).compactMap(\.contentView).compactMap(dropdownBody)
}
ModernDropdown.present(menu: actionsMenu, anchor: actionAnchor, skipFirst: true)
spin()
check(openDropdownBodies().count == 1 && !actionAnchor.hasTransientHighlight,
  "Command icon is not painted as selected while its menu is open")
actionAnchor.state = .on
actionAnchor.highlight(true)
check(idleDots != nil && anchorPixels() == idleDots, "Three-dot drawing is identical even with stale native selected and highlighted state")
ModernDropdown.dismiss(anchoredAt: actionAnchor)
spin()
check(openDropdownBodies().isEmpty && !actionAnchor.isHighlighted && anchorPixels() == idleDots,
  "Dismissal restores identical idle pixels")
actionAnchor.removeFromSuperview()
final class DropdownProbeTarget: NSObject {
  var selected = ""
  var invokedItem: NSMenuItem?
  @objc func selectRow(_ button: NSPopUpButton) { selected = button.titleOfSelectedItem ?? "" }
  @objc func takeAction(_ item: NSMenuItem) { invokedItem = item }
}
do {
  let window = NSWindow(contentRect: NSRect(x: -3900, y: -2900, width: 340, height: 320),
    styleMask: [.titled, .closable], backing: .buffered, defer: false)
  window.orderFront(nil)
  let target = DropdownProbeTarget()
  let selection = ModernPopUpButton(frame: NSRect(x: 20,y: 200,width: 130,height: 30), pullsDown: false)
  window.contentView!.addSubview(selection)
  selection.addItems(withTitles: ["Первый", "Недоступно", "Третий"])
  selection.menu!.autoenablesItems = false
  selection.item(at: 1)!.isEnabled = false
  selection.target = target
  selection.action = #selector(DropdownProbeTarget.selectRow(_:))
  func press(_ code: UInt16, _ characters: String = "", modifiers: NSEvent.ModifierFlags = []) {
    let views = openDropdownBodies()
    check(views.count == 1, "Exactly one dropdown is open")
    let view = views[0]
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
      timestamp: 0, windowNumber: view.window!.windowNumber, context: nil,
      characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    view.keyDown(with: event)
  }
  selection.performClick(nil)
  press(125)
  press(36)
  precondition(selection.indexOfSelectedItem == 2 && target.selected == "Третий")
  selection.performClick(nil)
  press(126)
  press(53)
  precondition(selection.indexOfSelectedItem == 2, "Escape never applies")
  selection.performClick(nil)
  press(0, "П")
  press(36)
  precondition(selection.indexOfSelectedItem == 0, "Prefix finds a row")
  selection.appearance = NSAppearance(named: .aqua)
  selection.performClick(nil)
  check(openDropdownBodies().first?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua,
    "Dropdown inherits the anchor’s light appearance")
  press(53)
  let trigger = ModernPopUpButton(frame: NSRect(x: 20,y: 145,width: 120,height: 30), pullsDown: true)
  window.contentView!.addSubview(trigger)
  trigger.addItem(withTitle: "Триггер")
  let parent = NSMenuItem(title: "Подменю", action: nil, keyEquivalent: "")
  let submenu = NSMenu()
  submenu.autoenablesItems = false
  let child = NSMenuItem(title: "Экспорт", action: #selector(DropdownProbeTarget.takeAction(_:)), keyEquivalent: "")
  child.target = target
  child.state = .on
  submenu.addItem(child)
  parent.submenu = submenu
  trigger.menu!.autoenablesItems = false
  trigger.menu!.addItem(parent)
  trigger.performClick(nil)
  press(125)
  press(124)
  press(125)
  press(125)
  press(36)
  precondition(target.invokedItem === child && trigger.item(at: 0)?.title == "Триггер")
  let bare = NSMenu()
  bare.autoenablesItems = false
  bare.addItem(withTitle: "Пропустить заголовок", action: nil, keyEquivalent: "")
  let actual = NSMenuItem(title: "Выполнить", action: #selector(DropdownProbeTarget.takeAction(_:)), keyEquivalent: "e")
  actual.target = target
  bare.addItem(actual)
  ModernDropdown.present(menu: bare, anchor: trigger, skipFirst: true)
  press(14, "e", modifiers: .command)
  precondition(target.invokedItem === actual)
  window.orderOut(nil)
}

let geometry = notes.editorScroll.frame
notes.editor.string = "[слово]{text-blue}"
notes.editor.setSelectedRange(NSRange(location: 3, length: 0)); ws.updateContextFormatting()
check(!ws.contextFormat.isHidden && notes.editorScroll.frame == geometry, "Caret in formatted word reveals fixed controls without moving text")
notes.editor.string = "# Заголовок"; notes.editor.setSelectedRange(NSRange(location: 4, length: 0)); ws.updateContextFormatting()
check(ws.contextFormat.heading.indexOfSelectedItem == 1, "Heading level appears at caret")
notes.editor.string = originalText; notes.editor.setSelectedRange(NSRange(location: 0, length: 0))
notes.showPDFSettings()
check(notes.settingsController?.workspaceTabs?.selectedTabViewItem?.identifier as? String == "Экспорт PDF", "PDF action opens export tab directly")
check(notes.settingsController?.pdfSelection.selectedURL == notes.currentURL, "PDF export selects the current note")
notes.settingsController?.close()
check((notes.refreshButton.isHidden || notes.refreshButton.superview == nil) &&
      notes.sidebarView.subviews.filter { $0.identifier?.rawValue == "libraryListActions" }.count == 1,
      "One compact library actions menu replaces the old refresh button")
let wordRange = (notes.editor.string as NSString).range(of: "мысль")
notes.editor.setSelectedRange(wordRange)
let bold = ModernButton(); bold.tag = 1; notes.formatText(bold)
check(notes.editor.string.contains("**мысль**"), "Formatting changes real Markdown")
check(notes.saveCurrent(preservingExistingFile: true), "Existing safe writer saves")
let saved = try String(contentsOf: note, encoding: .utf8)
check(saved.contains("**мысль**") && saved.contains("- [x]"), "Markdown and tasks preserved on disk")
let originalPanels = ws.frames.mapValues { [$0.x, $0.y, $0.width, $0.height] }
let originalWindow = notes.window.frame
notes.openQuickNote(); spin()
check(!notes.quickTopics.isHidden, "Quick window retains folder selector")
check(notes.quickMode && ws.main.header.isHidden && ws.main.contentTop.constant == 0, "Existing quick mode fits compact window")
notes.editor.string = "Быстрая мысль из нативного окна"; notes.dirty = true
notes.flushQuickSave(); spin()
let quickURL = notes.currentURL
check(quickURL != nil && manager.fileExists(atPath: quickURL!.path), "Quick mode still writes a real note")
notes.expandQuickNote(); spin()
check(notes.window.frame == originalWindow && ws.frames.mapValues { [$0.x, $0.y, $0.width, $0.height] } == originalPanels, "Quick entry restores window and panel geometry")
check(!notes.quickMode && !ws.main.header.isHidden && notes.currentURL == quickURL, "Expand returns same saved quick note")
notes.openNote(note); ws.preset("calm"); spin()
func snapshot(_ view: NSView, _ name: String) throws {
 guard let directory = ProcessInfo.processInfo.environment["WORKSPACE_SNAPSHOTS"] else { return }
 view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
 guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("bitmap") }
 view.cacheDisplay(in: view.bounds, to: rep)
 try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
}
notes.window.setContentSize(NSSize(width: 1450, height: 900)); spin()
ws.preset("calm"); spin()
try snapshot(notes.window.contentView!, "Нативное приложение — рабочее пространство.png")
ws.toggleReading(); spin(0.8)
try snapshot(notes.window.contentView!, "Нативное приложение — чтение.png")
ws.toggleReading()
ws.setVisible("info", true); spin()
try snapshot(notes.window.contentView!, "Нативное приложение — вкладки инструментов.png")
ws.preset("calm")
notes.titleField.stringValue = "Очень длинное название заметки полностью видно: оно переносится на несколько строк и двигает разделитель вниз"
ws.refreshControls(); spin()
try snapshot(notes.window.contentView!, "Нативное приложение — длинное название.png")
notes.titleField.stringValue = "Цвет рядом с курсором"
notes.editor.string = "[Это слово уже оформлено]{text-purple}\n\nПоставь курсор внутрь оформленного слова. Панель появится внизу редактора и не сдвинет текст."
notes.editor.setSelectedRange(NSRange(location: 5, length: 0)); ws.refreshControls(); spin()
try snapshot(notes.window.contentView!, "Нативное приложение — цвет у курсора.png")
settings.showWindow(nil); settings.workspaceTabs?.selectTabViewItem(withIdentifier: "Панели"); spin()
try snapshot(settings.window!.contentView!, "Нативное приложение — настройки панелей.png")
ws.info?.close(); settings.close()

// Standard workspace: use the same editor, library, and note data as above.
let detachedFrames = ws.frames
notes.window.setContentSize(NSSize(width: 1440, height: 900))
ws.setStandardLayout(true); spin()
ws.restoreStandardWorkspace(); spin()
check(ws.standardLayout && ws.frames == detachedFrames, "Standard workspace does not overwrite detached layout frames")
let nav = notes.nativeLibraryNavigation!
check(nav.isEnabledInWorkspace && nav.isHidden && !ws.sidebar.isHidden, "Standard mode opens a combined library; no permanent second navigation column")
notes.dirty = false
notes.loadNote(try String(contentsOf: note, encoding: .utf8), url: note)
notes.synchronizeLibrarySelection()
spin()
let sourceEditor = notes.editor
let standardText = sourceEditor.string
let standardSelection = NSRange(location: min(3, (standardText as NSString).length), length: 0)
sourceEditor.setSelectedRange(standardSelection)
func selectedNoteURL() -> URL? {
  guard notes.outline.selectedRow >= 0 else { return nil }
  return (notes.outline.item(atRow: notes.outline.selectedRow) as? NoteNode)?.url
}
check(selectedNoteURL() == note, "Opening a note synchronizes active URL and list selection")
func control(_ id: String, in view: NSView) -> NSView? {
  if view.identifier?.rawValue == id { return view }
  return view.subviews.lazy.compactMap { control(id, in: $0) }.first
}
check(control("librarySearchField", in: ws.sidebar) != nil &&
      control("libraryNewNote", in: ws.sidebar) != nil && control("libraryScopePicker", in: ws.sidebar) != nil &&
      control("libraryFoldersMenu", in: ws.sidebar) != nil && control("libraryListActions", in: ws.sidebar) != nil,
      "Unified library has visible search/new/scope/folder/actions controls")
check(!ws.isVisible("today") && !ws.isVisible("info") && !ws.isVisible("board"),
      "Fresh default has no auxiliary planning, outline or board panels")
func buttons(in view: NSView) -> [NSButton] {
  (view as? NSButton).map { [$0] } ?? view.subviews.flatMap { buttons(in: $0) }
}
func clickMenuChoice(_ label: String) {
  spin()
  let choices = openDropdownBodies().flatMap { buttons(in: $0) }.filter { $0.accessibilityLabel() == label }
  check(choices.count == 1 && choices[0].isEnabled, "Reachable enabled dropdown choice: " + label)
  choices[0].performClick(nil); spin()
}
func clickLibraryControl(_ id: String) {
  guard let button = control(id, in: ws.sidebar) as? NSButton else { fatalError("No library command " + id) }
  check(button.isEnabled && !button.isHidden && !(button.accessibilityLabel() ?? "").isEmpty,
        "Accessible library command: " + id)
  button.performClick(nil)
}
clickLibraryControl("libraryScopePicker"); clickMenuChoice("Избранное")
check(nav.scope == .favorites && (control("libraryScopePicker", in: ws.sidebar) as? NSButton)?.title == "Избранное",
      "Current scope is visible after choosing it in native menu")
clickLibraryControl("libraryScopePicker"); clickMenuChoice("Все заметки")
check(nav.scope == .all && notes.currentURL == note, "All Notes menu keeps active editor context")
clickLibraryControl("libraryListActions"); clickMenuChoice("Обновить список")
let refreshDeadline = Date().addingTimeInterval(4)
while notes.manualRefreshStarted != nil && Date() < refreshDeadline { spin(0.05) }
check(notes.manualRefreshStarted == nil && notes.refreshButton.title == "✓ Обновлено" &&
      notes.currentURL == note, "Compact refresh command performs indexed refresh and real completion feedback")
clickLibraryControl("libraryFoldersMenu"); clickMenuChoice("Открыть дерево папок")
check(ws.isVisible("folders"), "Folder hierarchy is discoverable without a second permanent navigation column")
ws.setVisible("folders", false); spin()
check(!ws.isVisible("folders") && nav.isHidden && notes.currentURL == note, "Closing folder tree keeps current note")
for theme in ["dark", "light"] {
  // Re-theme a fully visible, already-instantiated row in place: rebuilding a
  // view by resizing after a theme change would hide stale attributed colors.
  notes.window.setContentSize(NSSize(width: 1440, height: 900)); spin()
  defaults.set(theme, forKey: "appearance")
  notes.applyTheme(); spin()
  let visibleRows = (0..<notes.outline.numberOfRows).compactMap { row in
    notes.outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView
  }
  let headings = visibleRows.compactMap(\.textField)
  func luminance(_ color: NSColor?) -> CGFloat? {
    guard let c = color?.usingColorSpace(.sRGB) else { return nil }
    let linear = [c.redComponent, c.greenComponent, c.blueComponent].map {
      $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
  }
  let contrast = headings.map { field -> CGFloat in
    var result: CGFloat = 0
    field.effectiveAppearance.performAsCurrentDrawingAppearance {
      guard field.attributedStringValue.length > 0 else { return }
      let foreground = field.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
      let background = notes.outline.backgroundColor
      guard let a = luminance(foreground ?? field.textColor), let b = luminance(background) else { return }
      result = (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
    return result
  }
  try snapshot(ws.host, "redesign-\(theme)-immediate-theme-change.png")
  print("Library row contrast \(theme): \(contrast)")
  check(!contrast.isEmpty && contrast.allSatisfy { $0 >= 4.5 },
    "Visible library titles update contrast immediately when changing theme")
  check(selectedNoteURL() == note, "Theme switch preserves library selection")
  for size in [NSSize(width: 1440, height: 900), NSSize(width: 1200, height: 800), NSSize(width: 900, height: 650)] {
    notes.window.setContentSize(size); spin()
    let frames = [ws.sidebar.frame, ws.main.frame]
    check(nav.isHidden && !ws.sidebar.isHidden && !ws.main.isHidden,
          "Only library and editor remain visible at \(Int(size.width)) points")
    check(frames[0].maxX <= frames[1].minX + 1 &&
          frames.allSatisfy { ws.host.bounds.insetBy(dx: -1, dy: -1).contains($0) },
          "Visible columns do not overlap and fill the workspace")
    print("V2 \(theme) \(size.width): usable=\(ws.host.bounds.width), library=\(ws.sidebar.frame.width), editor=\(ws.main.frame.width)")
    if size.width == 1200 {
      check((230...280).contains(ws.sidebar.frame.width) && ws.main.frame.width >= ws.host.bounds.width * 0.75,
            "At 1200pt library is compact and editor gets at least three quarters")
    }
    check(ws.main.frame.width > 500, "Editor remains readable")
    try snapshot(ws.host, "redesign-\(theme)-\(Int(size.width)).png")
  }
  var minimum = notes.window.frame
  minimum.size = notes.window.minSize
  notes.window.setFrame(minimum, display: false); spin()
  check(nav.isHidden && ws.sidebar.isHidden && !ws.main.isHidden && ws.main.frame.width >= 560,
        "Minimum window reserves full width for the editor")
  try snapshot(ws.host, "redesign-\(theme)-minimum.png")
  ws.setSidebarVisible(true); spin()
  check(!ws.sidebar.isHidden, "An explicit library command restores the list at minimum size")
  ws.setSidebarVisible(false); spin()
  check(ws.sidebar.isHidden && notes.editor === sourceEditor && sourceEditor.string == standardText,
        "Closing the list at minimum width does not rebuild or clear text")
  notes.window.setContentSize(NSSize(width: 1440, height: 900)); spin()
  ws.restoreStandardWorkspace(); spin()
  check(nav.isHidden && !ws.sidebar.isHidden && !ws.main.isHidden, "Restore standard layout displays the single combined library and editor")
  let libraryWidth = ws.sidebar.frame.width
  let selectedURL = notes.currentURL
  let selection = sourceEditor.selectedRange()
  ws.setSidebarVisible(false); spin()
  check(ws.sidebar.isHidden && ws.main.frame.width >= ws.host.bounds.width - 1 && notes.currentURL == selectedURL &&
        sourceEditor.selectedRange() == selection, "Hiding library expands the same note without moving selection")
  try snapshot(ws.host, "v2-\(theme)-hidden-library.png")
  ws.setSidebarVisible(true); spin()
  check(abs(ws.sidebar.frame.width - libraryWidth) < 1 && notes.currentURL == selectedURL &&
        sourceEditor.selectedRange() == selection, "Reappearing library restores width and note context")
}
notes.window.makeFirstResponder(sourceEditor)
check(notes.window.firstResponder === sourceEditor, "Editor can regain keyboard focus")
let standardOther = fixture.appendingPathComponent("Отдельная тема/Альфа с очень длинным русским названием.md")
let standardNested = fixture.appendingPathComponent("Отдельная тема/Внутри/Бета.md")
try manager.createDirectory(at: standardNested.deletingLastPathComponent(), withIntermediateDirectories: true)
try "Стандартный тест. Уникальный фрагмент для поиска.".write(to: standardOther, atomically: true, encoding: .utf8)
try "Вложенная запись".write(to: standardNested, atomically: true, encoding: .utf8)
var standardScanner = NoteIndexScanner(root: fixture, order: [:], cache: [:])
notes.allNotes = try standardScanner.scan()
nav.selectScope(.all)
notes.setLibrarySortOrder(.title); spin()
check(notes.tree.first?.url == standardOther && notes.tree.allSatisfy { !$0.isFolder }, "All Notes globally sorts flat entries by title")
nav.selectScope(.folder("Отдельная тема")); spin()
check(notes.tree.map(\.url) == [standardOther], "Folder scope shows direct child notes and not unrelated descendants")
notes.searchField.stringValue = "уникальный фрагмент"; notes.applySearch(); spin()
check(notes.tree.map(\.url) == [standardOther] && notes.tree.first?.snippet.contains("фрагмент") == true, "Scoped search returns a cached context fragment")
notes.searchField.stringValue = "вложенная запись"; notes.applySearch()
check(notes.tree.isEmpty, "Scoped search does not show notes from another folder")
notes.window.makeKeyAndOrderFront(nil)
let searchCommand = NSMenuItem(); searchCommand.representedObject = "search"
notes.performNoteAction(searchCommand); spin()
check(nav.scope == .all && notes.tree.map(\.url) == [standardNested], "Global search uses all indexed notes")
if let fieldEditor = notes.searchField.currentEditor() as? NSTextView {
  let originalURL = notes.currentURL
  check(notes.control(notes.searchField, textView: fieldEditor, doCommandBy: #selector(NSResponder.moveDown(_:))) &&
        notes.currentURL == originalURL, "Keyboard candidate navigation does not open a different draft")
  check(notes.control(notes.searchField, textView: fieldEditor, doCommandBy: #selector(NSResponder.insertNewline(_:))),
        "Return invokes the search result action")
  check(notes.currentURL == standardNested && notes.window.firstResponder === notes.editor,
        "Keyboard result opens the exact note and returns focus to the editor")
} else { check(false, "Global search receives a native text field editor") }
notes.performNoteAction(searchCommand); spin()
if let fieldEditor = notes.searchField.currentEditor() as? NSTextView {
  check(notes.control(notes.searchField, textView: fieldEditor, doCommandBy: #selector(NSResponder.cancelOperation(_:))) &&
        notes.searchField.stringValue.isEmpty && selectedNoteURL() == standardNested,
        "Escape clears the query and returns to selected note context")
} else { check(false, "Global search can regain keyboard focus") }
nav.selectScope(.all); spin()
notes.openCalendarNoteURL(NoteCalendarText.link(root: fixture, path: notes.relativePath(standardOther))); spin()
check(notes.currentURL == standardOther && selectedNoteURL() == standardOther, "Deep link opens the exact indexed note and selects it")
let star = NSMenuItem(); star.representedObject = ["path": notes.relativePath(standardOther)]
notes.contextFavorite(star)
nav.selectScope(.favorites); spin()
check(notes.tree.map(\.url).contains(standardOther), "Favorites use the same note identity as library stars")
nav.selectScope(.recent); spin()
check(notes.tree.first?.url == standardOther && notes.tree.count <= 10, "Recent notes preserve most-recent interaction order")
nav.selectScope(.all); spin()
notes.openNote(note); spin()
check(selectedNoteURL() == note, "Returning to a note restores matching selection after scope transitions")
let prePlanningSource = notes.editor.string
let prePlanningSelection = notes.editor.selectedRange()
let demoDay = DateBoardCard.day(Date())
let nextDay = DateBoardCard.day(Calendar.current.date(byAdding: .day, value: 1, to: Date())!)
let sampleTasks = [DayPlanTask(day: demoDay, text: "Проверить черновик", time: "09:30", completed: true),
  DayPlanTask(day: demoDay, text: "Сравнить варианты оформления", time: "12:00"),
  DayPlanTask(day: demoDay, text: "Записать новые идеи")]
_ = try DateDayPlanStore(defaults: defaults).save(sampleTasks, library: fixture)
try DateBoardStore(defaults: defaults).save([
  DateBoardCard(day: demoDay, text: "Подготовить черновик", notePath: notes.relativePath(note), x: 80, y: 70, priority: 1),
  DateBoardCard(day: nextDay, text: "Обсудить идеи", x: 340, y: 220, priority: 2),
], library: fixture)
func toggleViewPanel(_ id: String) {
  guard let item = ws.viewMenu.items.first(where: { $0.representedObject as? String == id }) else {
    fatalError("No View menu command for " + id)
  }
  check(NSApp.sendAction(item.action!, to: item.target, from: item), "View menu routes panel " + id)
  spin()
}
notes.window.setContentSize(NSSize(width: 1440, height: 900)); spin()
toggleViewPanel("today")
check(ws.standardPlanning?.isActive == true && ws.standardPlanning?.section == .today && !ws.main.isHidden &&
      ws.activeDockedPanelID == "today", "Plan is an auxiliary docked panel; editor remains visible")
let todayController = notes.dateBoardController?.sharedDayPlanController()
try snapshot(ws.host, "v2-today.png")
toggleViewPanel("info")
check(Set(ws.dockedPanelIDs) == Set(["today", "info"]) && ws.activeDockedPanelID == "info" &&
      !ws.main.isHidden, "Plan and outline share tabs alongside the same editor")
func chooseDockTab(_ id: String) {
  let candidates = buttons(in: ws.host).filter { $0.identifier?.rawValue == id && !$0.isHidden && $0.window === notes.window }
  check(candidates.count == 1, "One native tab button: " + id)
  candidates[0].performClick(nil); spin()
  check(ws.activeDockedPanelID == id, "Select tab: " + id)
}
chooseDockTab("today")
check(notes.dateBoardController?.sharedDayPlanController() === todayController && !ws.main.isHidden,
      "Tab switching does not recreate day plan or hide note")
try snapshot(ws.host, "v2-custom-plan-outline.png")
func dockMenuChoice(_ label: String) {
  guard let menu = buttons(in: ws.host).first(where: { $0.accessibilityLabel() == "Размещение панели" && !$0.isHidden }) else {
    fatalError("Missing dock placement menu")
  }
  menu.performClick(nil); clickMenuChoice(label)
}
dockMenuChoice("Закрепить снизу"); check(ws.dockedPanelEdge == "bottom", "Dock placement menu changes edge")
dockMenuChoice("Закрепить слева"); check(ws.dockedPanelEdge == "left", "Auxiliary group can dock left")
dockMenuChoice("Закрепить справа"); check(ws.dockedPanelEdge == "right", "Auxiliary group returns right")
// Drag the real divider, not a model setter; the enclosing window must stay put.
let dividers = ws.host.subviews.filter { String(describing: type(of: $0)) == "DockResizeStrip" && !$0.isHidden }
let libraryDivider = dividers.min { $0.frame.midX < $1.frame.midX }!
let beforeDockWidth = ws.dockedLibraryWidth, beforeDockWindow = notes.window.frame
let dividerPoint = libraryDivider.convert(NSPoint(x: libraryDivider.bounds.midX, y: libraryDivider.bounds.midY), to: nil)
libraryDivider.mouseDown(with: mouse(.leftMouseDown, dividerPoint))
libraryDivider.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: dividerPoint.x + 24, y: dividerPoint.y)))
libraryDivider.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: dividerPoint.x + 24, y: dividerPoint.y)))
spin()
check(abs(ws.dockedLibraryWidth - beforeDockWidth - 24) < 1 && notes.window.frame == beforeDockWindow,
      "A real divider drag resizes the library without resizing the whole window")
let customWidth = ws.dockedLibraryWidth
ws.saveLayout(named: "QA План и оглавление")
var persistedLayout = defaults.data(forKey: "namedWorkspaceLayouts")
let persistedDock = defaults.data(forKey: "dockedWorkspaceLayoutV2")
var tiny = notes.window.frame; tiny.size = notes.window.minSize
notes.window.setFrame(tiny, display: true); spin()
check(!ws.main.isHidden && notes.editor === sourceEditor && notes.editor.string == prePlanningSource,
      "Narrow adaptation keeps editor alive")
notes.window.setContentSize(NSSize(width: 1440, height: 900)); spin()
check(ws.dockedPanelIDs.count == 2 && ws.activeDockedPanelID == "today" &&
      abs(ws.dockedLibraryWidth - customWidth) < 1 && defaults.data(forKey: "dockedWorkspaceLayoutV2") == persistedDock,
      "Narrow adaptation does not overwrite the saved custom layout")
// Open the actual placement popover, detach the live shared day plan, then click its titlebar Return.
dockMenuChoice("Отделить в окно")
let detached = todayController?.window
check(detached?.isVisible == true && detached !== notes.window && !ws.dockedPanelIDs.contains("today"),
      "Day plan detaches into its own live native window")
if let external = detached, let content = external.contentView,
  let directory = ProcessInfo.processInfo.environment["WORKSPACE_SNAPSHOTS"] {
  // SwiftUI's transparent NSHostingView cache excludes the real native window
  // backdrop. Composite only this isolated AppKit-rendered bitmap over the
  // actual NSWindow.backgroundColor, rather than inventing a black background.
  content.layoutSubtreeIfNeeded(); content.displayIfNeeded()
  let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds)!
  content.cacheDisplay(in: content.bounds, to: rep)
  let image = rep.cgImage!
  let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
    bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
  external.effectiveAppearance.performAsCurrentDrawingAppearance { context.setFillColor(external.backgroundColor.cgColor) }
  let pixels = CGRect(x: 0, y: 0, width: image.width, height: image.height)
  context.fill(pixels); context.draw(image, in: pixels)
  let composed = NSBitmapImageRep(cgImage: context.makeImage()!)
  try composed.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: directory).appendingPathComponent("v2-detached-plan.png"))
  print("Detached plan capture composited over actual native window background \(String(describing: external.backgroundColor))")
}
check(ws.detachedDockedPanelIDs.contains("today"), "Actual detached panel tracked by layout")
if let external = detached, let screen = external.screen ?? NSScreen.main {
  let frame = NSRect(x: screen.visibleFrame.minX + 64, y: screen.visibleFrame.minY + 64,
                     width: max(540, external.minSize.width), height: max(440, external.minSize.height))
  external.setFrame(frame, display: true); spin()
  let savedExternal = external.frame
  ws.saveLayout(named: "QA Отделённый план")
  persistedLayout = defaults.data(forKey: "namedWorkspaceLayouts")
  ws.restoreStandardWorkspace(); spin()
  check(external.isVisible == false && ws.detachedDockedPanelIDs.isEmpty,
        "Default reset closes detached auxiliary panel without deleting data")
  ws.applyLayout(named: "QA Отделённый план"); spin()
  check(external.isVisible && ws.detachedDockedPanelIDs.contains("today") && !ws.dockedPanelIDs.contains("today") &&
        abs(external.frame.minX - savedExternal.minX) < 1 && abs(external.frame.minY - savedExternal.minY) < 1 &&
        abs(external.frame.width - savedExternal.width) < 1 && abs(external.frame.height - savedExternal.height) < 1,
        "Named layout restores the same detached native window and geometry without duplicating tab")
}
let returnButton = detached?.titlebarAccessoryViewControllers.compactMap { $0.view as? NSButton }
  .first { $0.identifier?.rawValue == "redockWorkspacePanel" }
check(returnButton != nil && returnButton?.accessibilityLabel() == "Вернуть в основное окно", "Detached panel exposes accessible return command")
returnButton!.performClick(nil); spin()
check(detached?.isVisible == false && ws.dockedPanelIDs.contains("today") &&
      notes.dateBoardController?.sharedDayPlanController() === todayController,
      "Returning panel reuses same controller and closes detached window")
try snapshot(ws.host, "v2-returned-plan.png")
ws.restoreStandardWorkspace(); spin()
check(ws.dockedPanelIDs.isEmpty && !ws.sidebar.isHidden && !ws.main.isHidden && defaults.data(forKey: "namedWorkspaceLayouts") == persistedLayout,
      "Reset default hides auxiliary panels but preserves named custom layout")
ws.applyLayout(named: "QA План и оглавление"); spin()
check(Set(ws.dockedPanelIDs) == Set(["today", "info"]) && ws.activeDockedPanelID == "today" &&
      abs(ws.dockedLibraryWidth - customWidth) < 1 && ws.dockedPanelEdge == "right",
      "Named layout restores exact width, members, edge, active tab")
check(notes.editor === sourceEditor && notes.editor.string == prePlanningSource &&
      notes.editor.selectedRange() == prePlanningSelection, "Docking and layout restoration preserve text, selection and editor identity")
ws.restoreStandardWorkspace(); spin()
toggleViewPanel("board")
check(ws.activeDockedPanelID == "board" && notes.dateBoardController != nil && !ws.main.isHidden,
      "Date board is reachable from View without replacing the editor")
try snapshot(ws.host, "v2-date-board.png")
// Every auxiliary type uses the actual placement menu and visible native
// return accessory. Capture only synthetic controller state and window identity.
for id in ["board", "reminders", "info", "folders"] {
  if ws.activeDockedPanelID != id { toggleViewPanel(id) }
  check(ws.activeDockedPanelID == id && ws.dockedPanelIDs.contains(id), "Auxiliary dock is active: " + id)
  let originalController: AnyObject? = id == "board" ? notes.dateBoardController : (id == "reminders" ? notes.remindersController : nil)
  let existing = Set(NSApp.windows.filter { $0.isVisible }.map { ObjectIdentifier($0) })
  dockMenuChoice("Отделить в окно")
  let windows = NSApp.windows.filter { window in
    window.isVisible && window !== notes.window && !existing.contains(ObjectIdentifier(window)) &&
      window.titlebarAccessoryViewControllers.contains { $0.view.identifier?.rawValue == "redockWorkspacePanel" }
  }
  check(windows.count == 1 && ws.detachedDockedPanelIDs.contains(id) && !ws.dockedPanelIDs.contains(id),
        "Exactly one live detached auxiliary and no duplicate dock tab: " + id)
  let external = windows[0]
  let returnAction = external.titlebarAccessoryViewControllers.compactMap { $0.view as? NSButton }
    .first { $0.identifier?.rawValue == "redockWorkspacePanel" }
  check(returnAction != nil, "Actual return accessory: " + id)
  returnAction!.performClick(nil); spin()
  check(!external.isVisible && !ws.detachedDockedPanelIDs.contains(id) && ws.dockedPanelIDs.contains(id) &&
        ws.activeDockedPanelID == id && !ws.main.isHidden, "Detached auxiliary returned to same workspace: " + id)
  if id == "board" { check(notes.dateBoardController === originalController, "Date board controller identity retained") }
  if id == "reminders" { check(notes.remindersController === originalController, "Reminders controller identity retained") }
  check(notes.editor === sourceEditor && notes.editor.string == prePlanningSource,
        "Auxiliary reparent preserves the live note: " + id)
  ws.restoreStandardWorkspace(); spin()
}
// V3 feedback decorates the already committed layout, never delays editing.
ws.setPanelTransitionAccessibilityOverride(reduceMotion: false, reduceTransparency: false)
notes.window.setContentSize(NSSize(width: 1440, height: 900)); spin()
ws.setLibraryBoundaryContrastOverride(false)
check(!ws.libraryBoundaryShowsRestingLine && !ws.sidebar.isHidden, "Normal library seam has no permanent border rail")
let boundaryFrames = (ws.sidebar.frame, ws.main.frame)
ws.setLibraryBoundaryContrastOverride(true)
check(ws.libraryBoundaryShowsRestingLine && boundaryFrames.0 == ws.sidebar.frame && boundaryFrames.1 == ws.main.frame,
      "Increase Contrast shows one divider without changing layout or hit targets")
try snapshot(ws.host, "v3-increase-contrast.png")
ws.setLibraryBoundaryContrastOverride(nil)
// Library/heading planes share the attached palette, but text remains distinct.
let expectedSurface = ModernPalette.surface.usingColorSpace(.sRGB)!
let actualSurface = notes.outline.backgroundColor.usingColorSpace(.sRGB)!
check(abs(actualSurface.redComponent - expectedSurface.redComponent) < 0.01 &&
      abs(actualSurface.greenComponent - expectedSurface.greenComponent) < 0.01 &&
      abs(actualSurface.blueComponent - expectedSurface.blueComponent) < 0.01,
      "Attached library uses actual semantic header surface, with no resting divider")
// Actual native insertion guide is reused and updates synchronously.
let snapOutline = notes.outline
snapOutline.showGuide(at: 20, indent: 8)
let guideView = snapOutline.guide, firstGuideFrame = guideView.frame
snapOutline.showGuide(at: 40, indent: 8)
check(snapOutline.guide === guideView && guideView.frame.minY == firstGuideFrame.minY + 20 &&
      (guideView.layer?.animationKeys()?.isEmpty ?? true), "Library drop guide tracks exact target without tween or rebuilding rows")
guideView.isHidden = true
notes.window.makeFirstResponder(sourceEditor)
let transitionURL = notes.currentURL, transitionSource = sourceEditor.string
let transitionSelection = sourceEditor.selectedRange(), transitionWidth = ws.dockedLibraryWidth
let transitionScroll = sourceEditor.enclosingScrollView!.contentView.bounds.origin
for visible in [false, true, false, true, false, true] {
  ws.setSidebarVisible(visible)
  check(ws.sidebar.isHidden == !visible && notes.editor === sourceEditor &&
        notes.window.firstResponder === sourceEditor && sourceEditor.selectedRange() == transitionSelection &&
        sourceEditor.string == transitionSource && notes.currentURL == transitionURL,
        "Repeated panel command commits final geometry immediately without stealing editing focus")
  check(ws.panelTransitionDecorationCount <= 1, "At most one interruptible transition decoration")
}
check(ws.panelTransitionIsAnimating && abs(ws.dockedLibraryWidth - transitionWidth) < 1,
      "Normal mode has brief feedback, without changing persisted width")
spin(0.35)
check(!ws.panelTransitionIsAnimating && ws.panelTransitionDecorationCount == 0,
      "Last transition completion removes all transient decorations")
ws.setVisible("today", true); ws.setVisible("info", true)
notes.window.makeFirstResponder(sourceEditor)
let planTab = buttons(in: ws.host).first { $0.identifier?.rawValue == "today" }!
let outlineTab = buttons(in: ws.host).first { $0.identifier?.rawValue == "info" }!
for _ in 0..<4 { planTab.performClick(nil); outlineTab.performClick(nil) }
check(ws.activeDockedPanelID == "info" && notes.editor === sourceEditor &&
      buttons(in: ws.host).first { $0.identifier?.rawValue == "today" } === planTab &&
      buttons(in: ws.host).first { $0.identifier?.rawValue == "info" } === outlineTab &&
      ws.panelTransitionDecorationCount <= 1 && sourceEditor.string == transitionSource,
      "Rapid tab changes use original tab views and last active tab, no view-tree recreation")
notes.window.makeFirstResponder(sourceEditor)
sourceEditor.setSelectedRange(NSRange(location: (sourceEditor.string as NSString).length, length: 0))
let beforeTransitionEdit = sourceEditor.string
ws.setSidebarVisible(false)
sourceEditor.insertText("\nПроверка ввода во время перехода", replacementRange: sourceEditor.selectedRange())
sourceEditor.breakUndoCoalescing()
check(sourceEditor.string.hasSuffix("Проверка ввода во время перехода") && sourceEditor.undoManager?.canUndo == true,
      "Actual NSTextView accepts new typing during panel feedback")
sourceEditor.undoManager?.undo()
check(sourceEditor.string == beforeTransitionEdit, "Undo during panel transition restores source")
notes.dirty = false
sourceEditor.setSelectedRange(transitionSelection)
sourceEditor.enclosingScrollView?.contentView.scroll(to: transitionScroll)
ws.setSidebarVisible(true); spin(0.25)
let previewRight = ws.host.convert(NSPoint(x: ws.host.bounds.maxX - 20, y: ws.host.bounds.midY), to: nil)
let previewCenter = ws.host.convert(NSPoint(x: ws.host.bounds.midX, y: ws.host.bounds.midY), to: nil)
let savedDockBeforePreview = defaults.data(forKey: "dockedWorkspaceLayoutV2")
ws.updateDockPreview(atWindowPoint: previewRight)
check(ws.dockPreviewCount == 1 && ws.dockPreviewIsAnimating, "Valid drop zone shows exactly one animated native preview")
for _ in 0..<6 { ws.updateDockPreview(atWindowPoint: previewRight) }
check(ws.dockPreviewCount == 1 && ws.dockedPanelEdge == "right" && defaults.data(forKey: "dockedWorkspaceLayoutV2") == savedDockBeforePreview,
      "Repeated drag hover reuses one preview and never persists temporary geometry")
ws.updateDockPreview(atWindowPoint: previewCenter)
check(ws.dockPreviewCount == 0, "Leaving valid drop zone clears preview immediately")
ws.updateDockPreview(atWindowPoint: previewRight); ws.finishDockPreview(apply: false)
check(ws.dockPreviewCount == 0 && defaults.data(forKey: "dockedWorkspaceLayoutV2") == savedDockBeforePreview,
      "Cancelled drop leaves saved layout unchanged")
ws.setPanelTransitionAccessibilityOverride(reduceMotion: true, reduceTransparency: false)
ws.setSidebarVisible(false); ws.setSidebarVisible(true)
check(!ws.panelTransitionIsAnimating && ws.panelTransitionDecorationCount == 0 && !ws.sidebar.isHidden,
      "Reduce Motion suppresses optional transition while commands remain immediate")
ws.updateDockPreview(atWindowPoint: previewRight)
check(ws.dockPreviewCount == 1 && !ws.dockPreviewIsAnimating, "Reduce Motion retains static drop target without movement")
ws.finishDockPreview(apply: false)
ws.setPanelTransitionAccessibilityOverride(reduceMotion: false, reduceTransparency: true)
ws.setSidebarVisible(false); ws.setSidebarVisible(true)
check(!ws.panelTransitionIsAnimating && ws.panelTransitionDecorationCount <= 1 && !ws.sidebar.isHidden,
      "Reduce Transparency uses opaque/static feedback without dimming live content")
ws.updateDockPreview(atWindowPoint: previewRight)
check(ws.dockPreviewCount == 1 && !ws.dockPreviewIsAnimating, "Reduce Transparency drop preview remains static")
ws.finishDockPreview(apply: false); spin(0.25)
ws.setPanelTransitionAccessibilityOverride(reduceMotion: nil, reduceTransparency: nil)
ws.restoreStandardWorkspace(); spin()
// Search state reflects actual pending index/queued debounce, not fake zero results.
nav.selectScope(.all); spin()
notes.searchField.stringValue = "Несуществующий V3 запрос"; notes.applySearch(); spin()
let feedback = control("libraryFeedback", in: ws.sidebar) as! NSTextField
check(notes.tree.isEmpty && feedback.stringValue.contains("Ничего не найдено"), "Settled miss shows truthful empty state")
let scanGate = DispatchSemaphore(value: 0)
notes.indexQueue.addOperation { scanGate.wait() }
notes.refreshLibrary()
check(feedback.stringValue.contains("Обновление") && !feedback.stringValue.contains("Ничего не найдено"),
      "Actual in-flight index refresh never masquerades as no matches")
scanGate.signal()
let scanDeadline = Date().addingTimeInterval(4)
while notes.manualRefreshStarted != nil && Date() < scanDeadline { spin(0.05) }
notes.searchField.stringValue = "вложенная"
notes.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: notes.searchField))
notes.searchField.stringValue = "уникальный фрагмент"
notes.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: notes.searchField))
spin(0.35)
check(notes.searchWork == nil && notes.tree.map(\.url) == [standardOther], "Rapid search debounce applies only the final query")
notes.searchField.stringValue = ""; notes.applySearch(); spin()
check(notes.currentURL == transitionURL && notes.editor === sourceEditor,
      "Index/search side effects never replace active editor")
// The text-area width changes only presentation, never the source/disk bytes.
let noteBeforeWidth = notes.currentURL, sourceBeforeWidth = sourceEditor.string
notes.window.setContentSize(NSSize(width: 1440, height: 900)); spin()
ws.setSidebarVisible(false); spin()
let originalWidthPreference = notes.readableNoteWidth
if !originalWidthPreference { notes.toggleReadableNoteWidth(); spin() }
let readableInset = sourceEditor.textContainerInset.width
func titleBodyOffset() -> CGFloat {
  let bodyX = sourceEditor.convert(NSPoint(x: sourceEditor.textContainerOrigin.x + (sourceEditor.textContainer?.lineFragmentPadding ?? 0), y: 0), to: ws.main.body).x
  let titleX = notes.titleField.convert(notes.titleField.bounds.origin, to: ws.main.body).x
  return abs(titleX - bodyX)
}
print("Title/body origin delta readable: \(titleBodyOffset())pt")
check(titleBodyOffset() <= 5, "Readable-width title and body share the same left alignment")
notes.toggleReadableNoteWidth(); spin()
print("Title/body origin delta full width: \(titleBodyOffset())pt")
check(titleBodyOffset() <= 5, "Full-width title and body remain aligned")
check(sourceEditor.textContainerInset.width < readableInset && notes.currentURL == noteBeforeWidth &&
      sourceEditor.string == sourceBeforeWidth, "Readable/full-width toggle changes text insets, not note identity or content")
if originalWidthPreference { notes.toggleReadableNoteWidth(); spin() }
ws.setSidebarVisible(true); spin()
// Quick capture uses the actual NSTextView edit path, a real undo registration,
// and an accessible Expand button. No second editor or file may be created.
let regularWindowFrame = notes.window.frame
notes.dirty = false
notes.openQuickNote(); spin()
check(notes.quickMode && notes.window.firstResponder === sourceEditor && notes.editor === sourceEditor &&
      notes.quickStatus.stringValue == "Черновик", "Quick capture starts with immediate editor focus and draft status")
sourceEditor.insertText("Позвонить в сервис завтра.", replacementRange: NSRange(location: 0, length: 0))
sourceEditor.breakUndoCoalescing()
sourceEditor.setSelectedRange(NSRange(location: 9, length: 6))
let quickSelection = sourceEditor.selectedRange(), quickBody = sourceEditor.string
check(sourceEditor.undoManager?.canUndo == true, "Real quick typing registers native undo")
notes.flushQuickSave(); spin(0.5)
let quickDeadline = Date().addingTimeInterval(4)
while notes.currentURL == nil && Date() < quickDeadline { spin(0.05) }
let v2QuickURL = notes.currentURL
check(v2QuickURL != nil && manager.fileExists(atPath: v2QuickURL!.path), "Quick capture saves one real note")
try snapshot(notes.window.contentView!, "v2-quick-note.png")
let expand = control("quickNoteExpand", in: notes.window.contentView!) as? NSButton
check(expand != nil && !expand!.isHidden && expand!.isEnabled, "Quick capture has accessible Expand control")
expand!.performClick(nil); spin()
check(!notes.quickMode && notes.window.frame == regularWindowFrame && notes.currentURL == v2QuickURL &&
      notes.editor === sourceEditor && sourceEditor.string == quickBody &&
      sourceEditor.selectedRange() == quickSelection && notes.window.firstResponder === sourceEditor &&
      sourceEditor.undoManager?.canUndo == true, "Expand restores regular geometry, same note/source/selection/focus/undo")
let sameNamedFiles = (try manager.contentsOfDirectory(at: fixture, includingPropertiesForKeys: nil))
  .filter { $0.lastPathComponent == v2QuickURL!.lastPathComponent }
check(sameNamedFiles.count == 1, "Quick expansion does not create a duplicate file")
try snapshot(ws.host, "v2-quick-expanded.png")
// V3 user-facing Expand is asynchronous: deliberately hold the actual save
// queue while pressing the button, then type more into the same editor.
notes.dirty = false
notes.openQuickNote(); spin()
check(notes.window.firstResponder === sourceEditor && notes.quickStatus.stringValue == "Черновик", "A second capture is immediately ready")
let saveGate = DispatchSemaphore(value: 0)
notes.saveQueue.async { saveGate.wait() }
let pendingQuick = "Вымышленная запись с отложенной записью"
sourceEditor.insertText(pendingQuick, replacementRange: NSRange(location: 0, length: 0))
sourceEditor.breakUndoCoalescing()
check(notes.quickStatus.stringValue == "Изменено · не сохранено" && !notes.saveInProgress,
      "Debounced edit is not labeled as an active write")
sourceEditor.setSelectedRange(NSRange(location: (pendingQuick as NSString).length, length: 0))
let asyncExpand = control("quickNoteExpand", in: notes.window.contentView!) as! NSButton
asyncExpand.performClick(nil)
check(!notes.quickMode && notes.saveInProgress && notes.editor === sourceEditor &&
      notes.window.firstResponder === sourceEditor && sourceEditor.string == pendingQuick && sourceEditor.undoManager?.canUndo == true,
      "Actual Expand action returns regular editor immediately even when disk write is blocked")
sourceEditor.insertText(" — ещё текст", replacementRange: sourceEditor.selectedRange())
let later = sourceEditor.string
saveGate.signal()
let pendingDeadline = Date().addingTimeInterval(5)
while notes.saveInProgress && Date() < pendingDeadline { spin(0.05) }
check(!notes.saveInProgress && notes.currentURL != nil && notes.dirty && sourceEditor.string == later &&
      notes.status.stringValue.contains("не сохранено"), "Older save completion keeps newer edit dirty and status truthful")
let pendingURL = notes.currentURL!
let firstWrite = try String(contentsOf: pendingURL, encoding: .utf8)
check(firstWrite.contains(pendingQuick) && !firstWrite.contains(" — ещё текст"),
      "First queued write saves its actual captured revision only")
check(notes.saveCurrent(preservingExistingFile: true) && notes.currentURL == pendingURL &&
      (try! String(contentsOf: pendingURL, encoding: .utf8)).contains(later) && !notes.dirty,
      "Explicit save writes newer content to the same file without duplicate")
// Verify the named layout survives a genuine second process with the sandboxed
// test domain and fixture. The child does not clear or touch production defaults.
let restart = Process()
restart.executableURL = Bundle.main.executableURL!
restart.arguments = ["--v2-restore-layout"]
var restartEnv = ProcessInfo.processInfo.environment
restartEnv["SIMPLENOTES_QA_RESTART_FIXTURE"] = fixture.path
restartEnv["SIMPLENOTES_QA_RESTART_WIDTH"] = String(Double(customWidth))
restart.environment = restartEnv
notes.window.orderOut(nil); defaults.synchronize()
try restart.run(); restart.waitUntilExit()
check(restart.terminationStatus == 0, "Named layout restores in a new native process")
notes.window.makeKeyAndOrderFront(nil)
func settingsGeometry(_ label: String) {
  let w = settings.window!, content = w.contentView!, tabs = settings.workspaceTabs!
  let scroll = tabs.selectedTabViewItem?.view as? NSScrollView
  print("Settings \(label): window=\(w.frame) content=\(content.bounds) tabs=\(tabs.frame) scroll=\(String(describing: scroll?.frame)) document=\(String(describing: scroll?.documentView?.frame)) fitting=\(String(describing: scroll?.documentView?.fittingSize))")
}
settingsGeometry("before show")
notes.showSettings(); settings.workspaceTabs?.selectTabViewItem(withIdentifier: "Интеграции"); spin()
settingsGeometry("after show")
settings.window!.contentView!.layoutSubtreeIfNeeded()
settingsGeometry("after layout")
check(settings.workspaceTabs?.selectedTabViewItem?.label == "Виджеты" && !settings.widgetEnabled.isEnabled,
      "Reorganized Widgets settings expose the actual unavailable state in the isolated test bundle")
print("Settings geometry: window=\(settings.window!.frame), content=\(settings.window!.contentView!.bounds)")
check(settings.window!.contentView!.bounds.height >= 480, "Settings content has a usable native window height")
try snapshot(settings.window!.contentView!, "redesign-settings-widgets.png")
let settingsFrame = settings.window!.frame
for item in settings.workspaceTabs!.tabViewItems {
  settings.workspaceTabs!.selectTabViewItem(item); spin(0.06)
  check(settings.window!.frame == settingsFrame && (item.view?.bounds.height ?? 0) >= 480,
        "Settings pages preserve the usable window geometry: " + item.label)
}
settings.workspaceTabs!.selectTabViewItem(withIdentifier: "Интеграции")
let settingsMin = settings.window!.contentMinSize
settings.window!.setContentSize(settingsMin); spin()
check(settings.window!.contentView!.bounds.height >= 480, "Settings content minimum prevents collapsed height")
settings.window!.setFrame(settingsFrame, display: true); spin()
check(settings.workspaceTabs!.selectedTabViewItem?.identifier as? String == "Интеграции", "Settings resize keeps selected page")
settings.close()
print("PASS standard workspace: sizes/themes, scopes/search, selection, planning continuity, truthful widget settings")
notes.window.orderOut(nil)
print("PASS: \(checks) native workspace integration checks, standard and detached modes, settings, renderer, quick entry and Markdown safe writes")
