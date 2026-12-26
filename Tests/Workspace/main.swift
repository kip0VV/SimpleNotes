import Cocoa
setbuf(stdout, nil)
let application = NSApplication.shared
let domain = "io.github.kip0vv.SimpleNotes.workspace-tests"
precondition(Bundle.main.bundleIdentifier == domain)
let defaults = UserDefaults.standard
let manager = FileManager.default
// Real user-editable synthetic canvas objects, not a painted thumbnail.
func qaSketchDocument() -> FreeCanvasDocument {
  let ink = [0.63, 0.51, 0.92, 1.0], secondary = [0.34, 0.69, 0.83, 1.0]
  return FreeCanvasDocument(objects: [
    FreeCanvasObject(kind: .shape, points: [CGPoint(x: 12, y: 20), CGPoint(x: 165, y: 89)], rgba: ink, width: 5, shape: .rectangle),
    FreeCanvasObject(kind: .text, frame: CGRect(x: 34, y: 38, width: 120, height: 38), text: "Парк", rgba: ink, width: 20),
    FreeCanvasObject(kind: .stroke, points: [CGPoint(x: 165, y: 52), CGPoint(x: 190, y: 40), CGPoint(x: 210, y: 70), CGPoint(x: 240, y: 60)], rgba: ink, width: 5),
    FreeCanvasObject(kind: .shape, points: [CGPoint(x: 240, y: 60), CGPoint(x: 280, y: 60)], rgba: ink, width: 5, shape: .arrow),
    FreeCanvasObject(kind: .shape, points: [CGPoint(x: 284, y: 30), CGPoint(x: 455, y: 105)], rgba: secondary, width: 5, shape: .rectangle),
    FreeCanvasObject(kind: .text, frame: CGRect(x: 305, y: 49, width: 150, height: 40), text: "Кофейня", rgba: secondary, width: 20),
  ])
}
if CommandLine.arguments.contains("--v4-home-volume") {
  let fixture = manager.temporaryDirectory.appendingPathComponent("V4Volume-" + UUID().uuidString)
  try manager.createDirectory(at: fixture, withIntermediateDirectories: true)
  defaults.removePersistentDomain(forName: domain)
  for n in 0..<1000 {
    try ("Синтетическая заметка " + String(n)).write(to: fixture.appendingPathComponent("Заметка \(n).md"), atomically: true, encoding: .utf8)
  }
  defaults.set(fixture.path, forKey: "notesDirectory"); defaults.set(true, forKey: "startupShowHome")
  defaults.set(false, forKey: "notificationsEnabled")
  let start = Date(), app = NotesApp(); app.pendingRegularWindow = true
  app.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
  let deadline = Date().addingTimeInterval(10)
  while (app.noteLinkGraph?.nodes.count != 1000 || app.homeView?.notePreviewLines.isEmpty != false) && Date() < deadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.05))
  }
  precondition(app.isHomeVisible && app.noteLinkGraph?.nodes.count == 1000 && app.homeView?.notePreviewLines.count == 3,
    "1000 actual note entries produce real graph nodes and bounded Home preview")
  let indexed = Date().timeIntervalSince(start)
  let transitionStart = Date()
  for i in 0..<12 {
    app.showWorkArea(); app.showHome()
    app.window.setContentSize(NSSize(width: i.isMultiple(of: 2) ? 900 : 1200, height: 800))
  }
  RunLoop.current.run(until: Date().addingTimeInterval(0.5))
  precondition(app.isHomeVisible && app.noteLinkGraph?.nodes.count == 1000 && app.homeView?.notePreviewLines.count == 3,
    "Repeated route/resize at 1000 notes keeps bounded real preview")
  print(String(format: "PASS V4 1000-note Home and connections: %.3fs startup/index, %.3fs 12 rapid round trips (+0.5s settle)",
    indexed, Date().timeIntervalSince(transitionStart)))
  app.window.orderOut(nil); defaults.removePersistentDomain(forName: domain); try? manager.removeItem(at: fixture)
  exit(0)
}
if CommandLine.arguments.contains("--v4-link-restart") {
  // Child process proves links survive app relaunch. Only accept the parent
  // synthetic fixture, never an arbitrary user library or fallback path.
  let environment = ProcessInfo.processInfo.environment
  guard let path = environment["SIMPLENOTES_QA_LINK_FIXTURE"], let idString = environment["SIMPLENOTES_QA_LINK_ID"],
    let id = UUID(uuidString: idString), let movedPath = environment["SIMPLENOTES_QA_LINK_MOVED"],
    defaults.string(forKey: "notesDirectory") == path,
    URL(fileURLWithPath: path).lastPathComponent.hasPrefix("V4Home-") else { fatalError("Refuse unisolated link restart") }
  let fixture = URL(fileURLWithPath: path, isDirectory: true)
  let moved = URL(fileURLWithPath: movedPath)
  let source = fixture.appendingPathComponent("Идеи.md")
  precondition(moved.path.hasPrefix(fixture.path + "/"))
  let app = NotesApp(); app.pendingRegularWindow = true
  app.pendingCalendarNoteURL = NoteLinkIdentity.url(for: id)
  app.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
  let deadline = Date().addingTimeInterval(6)
  while (app.currentURL != moved || app.noteLinkGraph?.resolve(id: id) != moved) && Date() < deadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.05))
  }
  precondition(app.currentURL == moved && app.noteLinkGraph?.resolve(id: id) == moved && !app.isHomeVisible,
    "Fresh process resolves persisted UUID, bypasses Home, opens moved note")
  precondition(app.noteLinkGraph?.incoming(to: moved).contains(source) == true && !app.editor.string.contains("simplenotes:id="))
  app.window.setContentSize(NSSize(width: 1200, height: 800)); app.showHome()
  RunLoop.current.run(until: Date().addingTimeInterval(0.4))
  func find(_ id: String, _ view: NSView) -> NSView? {
    if view.identifier?.rawValue == id && !view.isHiddenOrHasHiddenAncestor { return view }
    return view.subviews.lazy.compactMap { find(id, $0) }.first
  }
  app.showNoteLinkDetails() // retained subordinate Text Links command, not a fourth Home direction
  RunLoop.current.run(until: Date().addingTimeInterval(0.25))
  precondition(app.homeView?.connectionSourceURL == moved && app.homeView?.connectionIncomingURLs.contains(source) == true)
  if let output = environment["WORKSPACE_SNAPSHOTS"], let body = app.window.contentView {
    body.layoutSubtreeIfNeeded(); body.displayIfNeeded()
    let rep = body.bitmapImageRepForCachingDisplay(in: body.bounds)!
    body.cacheDisplay(in: body.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output).appendingPathComponent("v4-links-restarted-backlinks.png"))
  }
  app.window.orderOut(nil)
  print("PASS V4 real process restart: cold UUID deep link opens renamed/moved note; fresh graph finds original backlink")
  exit(0)
}
if CommandLine.arguments.contains("--v4-home") || CommandLine.arguments.contains("--v4-home-empty") {
  // Native production entry point against isolated synthetic notes/preferences.
  let fixture = manager.temporaryDirectory.appendingPathComponent("V4Home-" + UUID().uuidString)
  try manager.createDirectory(at: fixture, withIntermediateDirectories: true)
  defaults.removePersistentDomain(forName: domain)
  let empty = CommandLine.arguments.contains("--v4-home-empty")
  let bodies = [("Идеи", "Сделать заметки проще и удобнее.\n\n## Что попробовать\n\n- [ ] Оставить больше места для текста\n- [ ] Сохранить свободное расположение панелей\n\nБиблиотеку можно скрыть, когда хочется сосредоточиться."),
    ("Python", "Заметки по изучению, ссылки и идеи."), ("Обзор редизайна", "Что улучшилось, что ещё доработать."),
    ("План на выходные", "Поездка, дела, покупки.")]
  let first = fixture.appendingPathComponent("Идеи.md")
  let sketchNote = fixture.appendingPathComponent("План на выходные.md")
  if !empty {
    for (name, body) in bodies { try body.write(to: fixture.appendingPathComponent(name + ".md"), atomically: true, encoding: .utf8) }
    let existingTarget = fixture.appendingPathComponent("Обзор редизайна.md")
    let existingID = try NoteLinkIdentity.ensure(for: existingTarget, root: fixture)
    let existingSource = fixture.appendingPathComponent("Python.md")
    try (bodies[1].1 + "\n[Обзор редизайна](" + NoteLinkIdentity.url(for: existingID).absoluteString + ")").write(to: existingSource, atomically: true, encoding: .utf8)
    let store = FreeCanvasStore(root: fixture)
    let id = try store.ensureID(for: sketchNote)
    let sketch = qaSketchDocument()
    try store.save(sketch, id: id)
    let roundTrip = try store.load(id)
    precondition(roundTrip == sketch, "Actual sketch JSON round trips before Home preview")
    let day = DateBoardCard.day(Date())
    _ = try DateDayPlanStore(defaults: defaults).save([
      DayPlanTask(day: day, text: "Проверить список", time: "09:00"),
      DayPlanTask(day: day, text: "Позвонить в сервис", time: "14:00")], library: fixture)
  }
  if !empty, let destination = ProcessInfo.processInfo.environment["SIMPLENOTES_QA_DEMO_FIXTURE"] {
    let clean = URL(fileURLWithPath: destination, isDirectory: true)
    precondition(clean.lastPathComponent == "demo-fixture" && clean.deletingLastPathComponent().lastPathComponent.hasPrefix("simplenotes-v4-final."))
    if !manager.fileExists(atPath: clean.path) { try manager.copyItem(at: fixture, to: clean) }
  }
  defaults.set(fixture.path, forKey: "notesDirectory")
  defaults.set(true, forKey: "startupShowHome")
  defaults.set(false, forKey: "notificationsEnabled")
  defaults.set("dark", forKey: "appearance")
  let app = NotesApp(); app.pendingRegularWindow = true
  app.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
  var assertions = 0
  func checkHome(_ condition: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
    guard condition() else { print("FAIL V4 Home \(line): \(message)"); exit(1) }; assertions += 1
  }
  func waitHome(_ duration: Double = 0.25) { RunLoop.current.run(until: Date().addingTimeInterval(duration)) }
  func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
  func homeControl(_ identifier: String) -> NSView? {
    let content = app.window.contentView.map(descendants) ?? []
    let titlebar = app.window.titlebarAccessoryViewControllers.flatMap { descendants($0.view) }
    return (content + titlebar).first { ($0.identifier?.rawValue == identifier || $0.accessibilityIdentifier() == identifier) && !$0.isHiddenOrHasHiddenAncestor && $0.window === app.window }
  }
  func pressHome(_ identifier: String) {
    guard let button = homeControl(identifier) as? NSButton else { fatalError("No visible button " + identifier) }
    checkHome(button.isEnabled && !(button.accessibilityLabel() ?? button.title).isEmpty, "Accessible route " + identifier)
    button.performClick(nil); waitHome()
  }
  func snapHome(_ name: String) throws {
    guard let path = ProcessInfo.processInfo.environment["WORKSPACE_SNAPSHOTS"], let view = app.window.contentView else { return }
    view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path).appendingPathComponent(name))
  }
  waitHome(0.7)
  let workspace = app.floatingWorkspace!, editor = app.editor
  checkHome(homeControl("nativeHomeView") != nil, "Startup setting shows Home")
  let routeIDs = ["nativeHomeNotes", "nativeHomeTaskBoard", "nativeHomePlan"]
  for id in routeIDs { checkHome(homeControl(id) != nil, "One visible navigation card: " + id) }
  checkHome(homeControl("nativeHomeSketches") == nil && homeControl("nativeHomeConnections") == nil,
    "Only the three agreed primary Home directions are visible")
  let graphDeadline = Date().addingTimeInterval(4)
  while app.noteLinkGraph == nil && Date() < graphDeadline { waitHome(0.05) }
  checkHome(app.noteLinkGraph != nil, "Portable text-link model still indexed independently of Home")
  func chooseHomeMenu(_ label: String) {
    let rows = NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(descendants)
      .compactMap { $0 as? NSButton }.filter { String(describing: type(of: $0)) == "DropdownRow" && $0.accessibilityLabel() == label }
    checkHome(rows.count == 1 && rows[0].isEnabled, "Reachable actual dropdown row: " + label)
    rows[0].performClick(nil); waitHome()
  }
  func showTextLinkDetails() {
    app.showWorkArea(); waitHome()
    workspace.setVisible("sidebar", true); waitHome()
    pressHome("libraryListActions"); chooseHomeMenu("Текстовые ссылки")
    checkHome(app.homeView?.isShowingConnections == true, "Text Links subordinate route remains available")
  }
  if !empty {
    let deadline = Date().addingTimeInterval(4)
    while (homeControl("nativeHomePlan")?.accessibilityValue() as? String)?.contains("Проверить список") != true && Date() < deadline { waitHome(0.05) }
    let notesPreview = homeControl("nativeHomeNotes")?.accessibilityValue() as? String ?? ""
    let planPreview = homeControl("nativeHomePlan")?.accessibilityValue() as? String ?? ""
    checkHome(bodies.contains { notesPreview.contains($0.0) }, "Recent preview contains actual indexed note")
    checkHome(planPreview.contains("Проверить список") && planPreview.contains("Позвонить в сервис") &&
      planPreview.contains("Сегодня") && planPreview.contains("09:00") && planPreview.contains("14:00"),
      "Plan preview has real tasks, localized day and actual times")
  }
  for theme in ["dark", "light", "system"] {
    defaults.set(theme, forKey: "appearance"); app.applyTheme()
    for size in [NSSize(width: 1440, height: 900), NSSize(width: 1200, height: 800), NSSize(width: 900, height: 650)] {
      app.window.setContentSize(size); waitHome()
      checkHome(homeControl("nativeHomeView") != nil && homeControl("nativeHomeCapture") != nil, "Home stays operable on resize")
      try snapHome("v4-home\(empty ? "-empty" : "")-\(theme)-\(Int(size.width)).png")
    }
  }
  if empty {
    checkHome(app.allNotes.isEmpty && app.currentURL == nil, "No fake content in empty library")
    checkHome(homeControl("nativeHomeContinue") == nil, "Empty Home has no false recent item")
    showTextLinkDetails()
    checkHome(homeControl("nativeHomeConnectionMap") != nil && app.homeView?.connectionIncomingURLs.isEmpty == true &&
      app.homeView?.connectionOutgoingURLs.isEmpty == true && (homeControl("nativeHomeInsertLink") as? NSButton)?.isEnabled == false,
      "No source and no fake graph in empty Connections section")
    app.showHome(); waitHome()
  } else {
    pressHome("nativeHomeNotes")
    checkHome(homeControl("nativeHomeView") == nil && !workspace.main.isHidden, "Notes card opens real editor")
    app.openNote(first); waitHome()
    checkHome(app.currentURL == first && editor.string == bodies[0].1, "Notes card opens existing file unchanged")
    app.window.makeFirstResponder(editor)
    editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
    editor.insertText("\nПроверка возврата на главную.", replacementRange: editor.selectedRange())
    let originalSelection = editor.selectedRange(), originalSource = editor.string
    let hadUndo = editor.undoManager?.canUndo == true
    checkHome(hadUndo && app.dirty, "Actual typed edit creates undo and dirty state")
    let originalIdentity = ObjectIdentifier(editor)
    let layout = defaults.data(forKey: "dockedWorkspaceLayoutV2")
    pressHome("workspaceHome")
    checkHome(homeControl("nativeHomeContinue") != nil, "Real last document continuation available")
    pressHome("nativeHomeContinue")
    checkHome(ObjectIdentifier(app.editor) == originalIdentity && app.currentURL == first && editor.string == originalSource &&
      editor.selectedRange() == originalSelection && editor.undoManager?.canUndo == hadUndo && defaults.data(forKey: "dockedWorkspaceLayoutV2") == layout,
      "Home and continue preserve dirty source, editor, selection, undo, layout and document identity")
    editor.undoManager?.undo(); app.saveNote()
    let savedDeadline = Date().addingTimeInterval(4)
    while app.saveInProgress && Date() < savedDeadline { waitHome(0.05) }
    checkHome(editor.string == bodies[0].1 && !app.dirty, "Undo after Home round trip restores exact text")
    for i in 0..<6 { app.showHome(); app.window.setContentSize(NSSize(width: i.isMultiple(of: 2) ? 900 : 1200, height: 800)); app.showWorkArea() }
    checkHome(!app.isHomeVisible && app.currentURL == first && editor.string == bodies[0].1, "Rapid alternating Home/Work transitions and resizing settle on last action")
    pressHome("noteReadingToggle")
    checkHome(app.mode.selectedSegment == 1 && app.currentURL == first, "Visible Reading button opens same document renderer")
    try snapHome("v4-reading.png")
    pressHome("noteReadingToggle")
    checkHome(app.mode.selectedSegment == 0 && editor.string == bodies[0].1, "Visible Edit button returns same source")
    app.toggleReadingFocus(); waitHome()
    checkHome(app.readingFocus.isActive && homeControl("readingFocusToggle") != nil, "Focus mode preserves explicit readable return control")
    try snapHome("v4-reading-focus.png")
    pressHome("readingFocusToggle")
    checkHome(!app.readingFocus.isActive && app.mode.selectedSegment == 0 && app.currentURL == first, "Visible focus Edit leaves focus and keeps note")
    pressHome("workspaceHome"); pressHome("nativeHomeNotes")
    pressHome("libraryScopePicker"); chooseHomeMenu("Наброски")
    checkHome(app.nativeLibraryNavigation?.scope == .sketches && app.tree.count == 1 && app.tree.first?.url == sketchNote && app.currentURL == first,
      "Sketch filter uses existing note index without changing active note or allocating objects")
    app.openNote(sketchNote); waitHome()
    let sketchCommand = NSApp.mainMenu?.item(withTitle: "Вставка")?.submenu?.items.first { $0.action == #selector(NotesApp.showNoteBoardFromMenu) }
    checkHome(sketchCommand != nil && NSApp.sendAction(sketchCommand!.action!, to: sketchCommand!.target, from: sketchCommand!),
      "Existing sketch opens through real Insert command")
    waitHome()
    checkHome(homeControl("nativeHomeView") == nil && workspace.canvasBoard != nil && app.currentURL == sketchNote,
      "Sketch row opens the actual same note's native sketch, not a new independent store")
    try snapHome("v4-sketch.png")
    pressHome("noteReadingToggle")
    checkHome(workspace.canvasBoard == nil && app.mode.selectedSegment == 1 && app.currentURL == sketchNote && editor.string == bodies[3].1,
      "Reading while a sketch is open renders the same note text")
    pressHome("noteReadingToggle")
    checkHome(app.mode.selectedSegment == 0 && app.currentURL == sketchNote && editor.string == bodies[3].1,
      "Read to edit keeps original note")
    let beforeID = try FreeCanvasStore.id(for: first)
    checkHome(beforeID == nil, "Preview and section navigation do not allocate a blank sketch")
    workspace.restoreStandardWorkspace(); app.showHome(); waitHome(); pressHome("nativeHomeTaskBoard")
    checkHome(!app.isHomeVisible && app.dateBoardController != nil &&
      (workspace.standardPlanning?.section == .board || app.dateBoardController?.window?.isVisible == true),
      "Home Task Board opens existing DateBoard, not separate note map")
    workspace.restoreStandardWorkspace(); app.showHome(); waitHome(); pressHome("nativeHomePlan")
    checkHome(homeControl("nativeHomeView") == nil &&
      (workspace.standardPlanning?.section == .today || app.dateBoardController?.sharedDayPlanController().window?.isVisible == true),
      "Plan route exits Home into existing day plan")
    app.showHome(); waitHome()
    // Real Quick Note entry bypasses Home, then returns same editor rather than duplicate.
    app.openQuickNote(); waitHome()
    checkHome(app.quickMode && homeControl("nativeHomeView") == nil && app.window.firstResponder === editor, "Direct quick note bypasses Home")
    editor.insertText("Вымышленная быстрая заметка", replacementRange: editor.selectedRange()); waitHome()
    pressHome("quickNoteReadingToggle")
    checkHome(app.quickMode && app.mode.selectedSegment == 1 && editor.string == "Вымышленная быстрая заметка",
      "Mini Reading renders same draft without expanding")
    try snapHome("v4-quick-reading.png")
    pressHome("quickNoteReadingToggle")
    checkHome(app.quickMode && app.mode.selectedSegment == 0 && editor.string == "Вымышленная быстрая заметка", "Mini Edit retains draft")
    try snapHome("v4-quick-edit.png")
    pressHome("quickNoteExpand")
    checkHome(!app.quickMode && editor.string == "Вымышленная быстрая заметка" && homeControl("nativeHomeView") == nil,
      "Quick note expands same draft without Home")
    let quickDeadline = Date().addingTimeInterval(4)
    while app.saveInProgress && Date() < quickDeadline { waitHome(0.05) }
    checkHome(!app.saveInProgress, "Quick save finishes")
    app.showHome(); waitHome()
    // Direct scoped Favorite deep link must bypass Home, select the exact file.
    let star = NSMenuItem(); star.representedObject = ["path": app.relativePath(first)]
    app.contextFavorite(star)
    var link = URLComponents(); link.scheme = "simplenotes"; link.host = "favorite"
    link.queryItems = [URLQueryItem(name: "id", value: app.relativePath(first)),
      URLQueryItem(name: "library", value: WidgetBoardBridge.libraryKey(fixture))]
    app.openCalendarNoteURL(link.url!); waitHome()
    checkHome(homeControl("nativeHomeView") == nil && app.currentURL == first, "Scoped direct deep link bypasses Home")
    // Real native link insertion, with a unique untouched target and an
    // existing canvas xattr. Cancellation must not allocate its ID.
    let targetBefore = try Data(contentsOf: sketchNote)
    let sketchIdentityBefore = try FreeCanvasStore.id(for: sketchNote)
    func awaitGraph(_ description: String, _ condition: () -> Bool) {
      let deadline = Date().addingTimeInterval(5)
      while !condition() && Date() < deadline { waitHome(0.05) }
      checkHome(condition(), description)
    }
    awaitGraph("Graph ready before picker") { app.noteLinkGraph?.nodes.contains(sketchNote) == true }
    func openPicker() {
      let command = NSApp.mainMenu?.item(withTitle: "Вставка")?.submenu?.items.first { $0.action == #selector(NotesApp.showNoteLinkPickerFromMenu) }
      checkHome(command != nil, "Link insertion visible in actual Insert menu")
      checkHome(NSApp.sendAction(command!.action!, to: command!.target, from: command!), "Actual Insert link action")
      waitHome()
      checkHome(app.window.attachedSheet != nil, "Native searchable link picker sheet presented")
    }
    func pickerControl(_ id: String) -> NSView? {
      app.window.attachedSheet?.contentView.map(descendants)?.first { $0.identifier?.rawValue == id }
    }
    func capturePicker(_ name: String) throws {
      guard let output = ProcessInfo.processInfo.environment["WORKSPACE_SNAPSHOTS"],
        let panel = app.window.attachedSheet, let body = panel.contentView else { return }
      body.layoutSubtreeIfNeeded(); body.displayIfNeeded(); let rep = body.bitmapImageRepForCachingDisplay(in: body.bounds)!
      body.cacheDisplay(in: body.bounds, to: rep)
      let image = rep.cgImage!
      let surface = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
      panel.effectiveAppearance.performAsCurrentDrawingAppearance { surface.setFillColor((panel.backgroundColor ?? .windowBackgroundColor).cgColor) }
      let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
      surface.fill(rect); surface.draw(image, in: rect)
      let rendered = NSBitmapImageRep(cgImage: surface.makeImage()!)
      try rendered.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output).appendingPathComponent(name))
    }
    defaults.set("dark", forKey: "appearance"); app.applyTheme(); waitHome()
    openPicker()
    let cancel = pickerControl("noteLinkPicker.cancel") as! NSButton
    let confirm = pickerControl("noteLinkPicker.insert") as! NSButton
    checkHome(cancel.title == "Отмена" && confirm.title == "Вставить ссылку" && !cancel.isHidden && !confirm.isHidden,
      "Picker has real visible signed footer controls")
    try capturePicker("v4-links-picker-dark.png")
    cancel.performClick(nil); waitHome()
    checkHome(app.window.attachedSheet == nil && (try? Data(contentsOf: sketchNote)) == targetBefore && !app.dirty,
      "Cancelling picker has zero source/target writes")
    let previousBody = editor.string
    editor.setSelectedRange(NSRange(location: (previousBody as NSString).length, length: 0))
    defaults.set("light", forKey: "appearance"); app.applyTheme(); waitHome()
    openPicker()
    let field = pickerControl("noteLinkPicker.search") as! NSSearchField
    field.stringValue = "План на выходные"
    checkHome(NSApp.sendAction(field.action!, to: field.target, from: field), "Native picker search action")
    waitHome()
    let table = pickerControl("noteLinkPicker.results") as! NSTableView
    checkHome(table.numberOfRows == 1, "Picker finds exact target and excludes current")
    try capturePicker("v4-links-picker-light.png")
    try capturePicker("v4-links-real-picker.png")
    table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    let insert = pickerControl("noteLinkPicker.insert") as! NSButton
    checkHome(insert.isEnabled, "Filtered target enables Insert")
    insert.performClick(nil); waitHome()
    defaults.set("dark", forKey: "appearance"); app.applyTheme(); waitHome()
    let targetRaw = try String(contentsOf: sketchNote, encoding: .utf8)
    let targetID = try NoteLinkIdentity.read(from: targetRaw)
    checkHome(targetID != nil && (try? NoteLinkIdentity.strip(from: targetRaw)) == bodies[3].1 &&
      (try? FreeCanvasStore.id(for: sketchNote)) == sketchIdentityBefore,
      "Explicit selection writes portable target ID without changing body or canvas identity")
    let destination = NoteLinkIdentity.url(for: targetID!)
    checkHome(editor.string.contains(destination.absoluteString) && app.dirty && editor.undoManager?.canUndo == true,
      "Picker inserted a real undoable Markdown link")
    let insertedBody = editor.string
    editor.undoManager?.undo()
    checkHome(editor.string == previousBody, "Link insertion undo preserves source exactly")
    editor.undoManager?.redo()
    checkHome(editor.string == insertedBody, "Link insertion redo preserves destination")
    app.saveNote(); awaitGraph("Saved real source and backlinks indexed") {
      !app.saveInProgress && app.noteLinkGraph?.outgoing(from: first).contains(sketchNote) == true &&
      app.noteLinkGraph?.incoming(to: sketchNote).contains(first) == true
    }
    pressHome("noteReadingToggle")
    func domLinkState() -> [String]? {
      guard app.previewReady, let preview = app.preview else { return nil }
      var response: [String]?, done = false
      preview.evaluateJavaScript("(()=>{const a=document.querySelector('a[href^=\"simplenotes://note-id?\"]');return a?[a.textContent,a.dataset.noteLinkState||'resolved']:[]})()") { result, _ in
        response = result as? [String]; done = true
      }
      let deadline = Date().addingTimeInterval(1)
      while !done && Date() < deadline { waitHome(0.03) }
      return response
    }
    awaitGraph("Real rendered authored link is resolved") { domLinkState() == ["План на выходные", "resolved"] }
    let renderedGeneration = app.previewRenderGeneration
    try snapHome("v4-links-source-resolved.png")
    let renamed = fixture.appendingPathComponent("Новый план выходных.md")
    try app.moveEntry(sketchNote, to: renamed, newTitle: "Новый план выходных")
    let folder = fixture.appendingPathComponent("Вложенная папка")
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    let moved = folder.appendingPathComponent(renamed.lastPathComponent)
    try app.moveEntry(renamed, to: moved)
    awaitGraph("Rename and move preserve resolved edge/backlink") {
      app.noteLinkGraph?.resolve(id: targetID!) == moved && app.noteLinkGraph?.incoming(to: moved).contains(first) == true
    }
    // App duplicate gets no old portable identity; external same-name file
    // must not steal an existing UUID. Ambiguous pasted IDs stay unresolved.
    let duplicate = try app.duplicateEntry(moved)
    let duplicateBody = try String(contentsOf: duplicate, encoding: .utf8)
    checkHome((try? NoteLinkIdentity.read(from: duplicateBody)) == nil && duplicateBody == bodies[3].1,
      "App duplicate strips copied identity without altering body")
    try "Другая запись с прежним именем".write(to: sketchNote, atomically: true, encoding: .utf8)
    app.refreshTree()
    awaitGraph("Same-name replacement cannot hijack UUID edge") {
      app.noteLinkGraph?.nodes.contains(sketchNote) == true && app.noteLinkGraph?.resolve(id: targetID!) == moved
    }
    let movedRaw = try String(contentsOf: moved, encoding: .utf8)
    let conflicting = fixture.appendingPathComponent("Внешняя неоднозначная копия.md")
    try movedRaw.write(to: conflicting, atomically: true, encoding: .utf8); app.refreshTree()
    awaitGraph("External duplicate marker becomes ambiguous, never redirects") {
      app.noteLinkGraph?.ambiguousIDs.contains(targetID!) == true && app.noteLinkGraph?.resolve(id: targetID!) == nil &&
      app.noteLinkGraph?.unresolved(from: first).contains(targetID!) == true
    }
    app.refreshLinkAvailability()
    awaitGraph("Actual DOM marks ambiguous target without changing authored text or rerendering") {
      domLinkState() == ["План на выходные", "ambiguous"] && app.previewRenderGeneration == renderedGeneration
    }
    try snapHome("v4-links-ambiguous.png")
    showTextLinkDetails()
    try snapHome("v4-connections-ambiguous-warning.png")
    let conflictWarning = homeControl("nativeHomeUnavailableConnection")
    let conflictDetails = app.homeView?.connectionUnavailableLinks
    checkHome(conflictDetails?.contains { $0.id == targetID! && $0.label == "План на выходные" && $0.ambiguous } == true &&
      conflictWarning != nil && !(conflictWarning is NSControl) && conflictWarning?.accessibilityLabel()?.contains("Конфликт идентификаторов") == true &&
      app.homeView?.connectionRenderedWarningEdgeCount == 0 && app.homeView?.connectionRenderedEdgeCount == 0,
      "Text-link details render honest non-actionable conflict warning, authored label, no decorative graph")
    app.showWorkArea(); waitHome()
    try manager.removeItem(at: conflicting); app.refreshTree()
    awaitGraph("Removing ambiguity repairs same edge") { app.noteLinkGraph?.resolve(id: targetID!) == moved }
    let externalBody = "Внешнее атомарное изменение"
    try NoteLinkIdentity.attach(targetID!, to: externalBody).write(to: moved, atomically: true, encoding: .utf8)
    app.refreshTree()
    awaitGraph("External atomic replacement retaining marker remains linked") { app.noteLinkGraph?.resolve(id: targetID!) == moved }
    try externalBody.write(to: moved, atomically: true, encoding: .utf8); app.refreshTree()
    awaitGraph("External removal of marker makes original link invalid, not relinked by path") {
      app.noteLinkGraph?.unresolved(from: first).contains(targetID!) == true && app.noteLinkGraph?.resolve(id: targetID!) == nil
    }
    app.refreshLinkAvailability()
    awaitGraph("Actual DOM marks missing link without rewriting label") { domLinkState() == ["План на выходные", "missing"] }
    showTextLinkDetails()
    try snapHome("v4-connections-missing-warning.png")
    let missingWarning = homeControl("nativeHomeUnavailableConnection")
    checkHome(app.homeView?.connectionUnavailableLinks.contains { $0.id == targetID! && !$0.ambiguous } == true &&
      missingWarning != nil && !(missingWarning is NSControl) && missingWarning?.accessibilityLabel()?.contains("Заметка не найдена") == true &&
      app.homeView?.connectionRenderedWarningEdgeCount == 0, "Missing target is a static text warning, distinct from conflict")
    app.showWorkArea(); waitHome()
    try movedRaw.write(to: moved, atomically: true, encoding: .utf8); app.refreshTree()
    awaitGraph("Restored portable marker resolves again") { app.noteLinkGraph?.resolve(id: targetID!) == moved }
    app.refreshLinkAvailability()
    awaitGraph("Actual DOM restored same authored link without rerender") {
      domLinkState() == ["План на выходные", "resolved"] && app.previewRenderGeneration == renderedGeneration
    }
    try snapHome("v4-links-source-after-target-move.png")
    defaults.synchronize()
    let restart = Process()
    restart.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    restart.arguments = ["--v4-link-restart"]
    var restartEnv = ProcessInfo.processInfo.environment
    restartEnv["SIMPLENOTES_QA_LINK_FIXTURE"] = fixture.path
    restartEnv["SIMPLENOTES_QA_LINK_MOVED"] = moved.path
    restartEnv["SIMPLENOTES_QA_LINK_ID"] = targetID!.uuidString
    restart.environment = restartEnv
    try restart.run(); restart.waitUntilExit()
    checkHome(restart.terminationStatus == 0, "Fresh native child process resolves moved target and backlink from cold deep link")
    app.showHome(); waitHome(); app.openCalendarNoteURL(destination); waitHome()
    checkHome(!app.isHomeVisible && app.currentURL == moved && editor.string == bodies[3].1 && !editor.string.contains("simplenotes:id="),
      "Real UUID deep link follows moved note, metadata remains hidden from editor")
    try snapHome("v4-links-target-after-follow.png")
    showTextLinkDetails()
    checkHome(app.homeView?.isShowingConnections == true && app.homeView?.connectionIncomingURLs.contains(first) == true &&
      app.homeView?.connectionSourceURL == moved, "Actual backlinks view derives incoming edge for moved note")
    try snapHome("v4-connections-backlink.png")
    checkHome(app.homeView?.connectionRenderedEdgeCount == 0 && app.homeView?.connectionRenderedWarningEdgeCount == 0 &&
      (homeControl("nativeHomeIncomingNode") as? NSButton)?.isEnabled == true,
      "Actual text-link details show openable incoming source with no decorative graph")
    pressHome("nativeHomeIncomingNode")
    checkHome(!app.isHomeVisible && app.currentURL == first, "Actual text-link detail opens the linked source note")
    app.showHome(); waitHome(); app.showWorkArea(); app.openNote(first); waitHome()
    checkHome(editor.string == insertedBody, "Renaming/moving target does not rewrite authored link label or source body")

  }
  app.showHome(); waitHome()
  guard let capture = homeControl("nativeHomeCapture") as? NSTextField else { fatalError("Missing native capture text field") }
  capture.stringValue = "Вымышленная мысль из главной"
  pressHome("nativeHomeCaptureButton")
  checkHome(homeControl("nativeHomeView") == nil && app.editor.string.contains("Вымышленная мысль из главной"), "Capture opens real editable draft")
  if !empty {
    let target = fixture.appendingPathComponent("Вложенная папка/Новый план выходных.md")
    let id = try NoteLinkIdentity.read(from: String(contentsOf: target, encoding: .utf8))!
    let length = (app.editor.string as NSString).length
    checkHome(app.currentURL == nil && app.insertNoteLink(to: target, at: NSRange(location: length, length: 0)) &&
      app.editor.string.contains(NoteLinkIdentity.url(for: id).absoluteString), "Unsaved capture draft inserts existing stable target without a duplicate source file")
  }
  app.saveNote(); let deadline = Date().addingTimeInterval(4)
  while app.saveInProgress && Date() < deadline { waitHome(0.05) }
  checkHome(!app.saveInProgress && !app.dirty && app.currentURL != nil, "Capture truthfully saves")
  let saved = try String(contentsOf: app.currentURL!, encoding: .utf8)
  checkHome(saved.contains("Вымышленная мысль из главной"), "Captured text actually reached disk")
  try snapHome("v4-home-capture-editor.png")
  app.window.orderOut(nil)
  print("PASS V4 Home: \(assertions) native checks, synthetic data and route preservation")
  defaults.removePersistentDomain(forName: domain); try? manager.removeItem(at: fixture)
  exit(0)
}
if CommandLine.arguments.contains("--v3-recording") || CommandLine.arguments.contains("--v4-recording") {
  let isV4Recording = CommandLine.arguments.contains("--v4-recording")
  // Capture real AppKit content views of this synthetic application only.
  // No desktop/other-window capture, system pointer events, or screen recording permission.
  guard let framePath = ProcessInfo.processInfo.environment["SIMPLENOTES_QA_VIDEO_FRAMES"] else { fatalError("Missing frame output") }
  let frameDirectory = URL(fileURLWithPath: framePath, isDirectory: true)
  try manager.createDirectory(at: frameDirectory, withIntermediateDirectories: true)
  let demo = manager.temporaryDirectory.appendingPathComponent("QARecording-" + UUID().uuidString)
  try manager.createDirectory(at: demo, withIntermediateDirectories: true)
  defaults.removePersistentDomain(forName: domain)
  defer { defaults.removePersistentDomain(forName: domain); try? manager.removeItem(at: demo) }
  let bodies = [("Идеи", "Сделать заметки проще и удобнее.\n\n## Что попробовать\n\n- [ ] Оставить больше места для текста\n- [ ] Сохранить свободное расположение панелей\n\nБиблиотеку можно скрыть, когда хочется сосредоточиться."),
    ("Python", "Заметки по изучению, ссылки и идеи."), ("Обзор редизайна", "Что улучшилось, что ещё доработать."),
    ("План на выходные", "Поездка, дела, покупки.")]
  for (name, body) in bodies { try body.write(to: demo.appendingPathComponent(name + ".md"), atomically: true, encoding: .utf8) }
  defaults.set(demo.path, forKey: "notesDirectory"); defaults.set("dark", forKey: "appearance")
  defaults.set(isV4Recording, forKey: "startupShowHome")
  defaults.set(false, forKey: "notificationsEnabled")
  if isV4Recording {
    let related = demo.appendingPathComponent("Обзор редизайна.md")
    let identity = try NoteLinkIdentity.ensure(for: related, root: demo)
    try (bodies[1].1 + "\n[Обзор редизайна](" + NoteLinkIdentity.url(for: identity).absoluteString + ")")
      .write(to: demo.appendingPathComponent("Python.md"), atomically: true, encoding: .utf8)
    let store = FreeCanvasStore(root: demo)
    let sketch = demo.appendingPathComponent("Идеи.md")
    let id = try store.ensureID(for: sketch)
    let drawing = qaSketchDocument()
    try store.save(drawing, id: id)
    let roundTrip = try store.load(id)
    precondition(roundTrip == drawing)
  }
  let day = DateBoardCard.day(Date())
  _ = try DateDayPlanStore(defaults: defaults).save([
    DayPlanTask(day: day, text: "Проверить мини-заметку"), DayPlanTask(day: day, text: "Обновить руководство")], library: demo)
  let recording = NotesApp(); recording.pendingRegularWindow = true
  recording.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
  RunLoop.current.run(until: Date().addingTimeInterval(0.35))
  let model = recording.floatingWorkspace!, editor = recording.editor
  model.setPanelTransitionAccessibilityOverride(reduceMotion: false, reduceTransparency: false)
  recording.window.setContentSize(NSSize(width: 1200, height: 800))
  if !isV4Recording { recording.openNote(demo.appendingPathComponent("Идеи.md")) }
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
  if isV4Recording {
    func visibleButton(_ id: String) -> NSButton {
      let all = videoButtons(recording.window.contentView!) + recording.window.titlebarAccessoryViewControllers.flatMap { videoButtons($0.view) }
      let candidates = all.filter { ($0.identifier?.rawValue == id || $0.accessibilityIdentifier() == id) && !$0.isHiddenOrHasHiddenAncestor && $0.window === recording.window }
      guard let button = candidates.first else { fatalError("No real visible recording button: " + id) }
      return button
    }
    func waitVideo() { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
    func dropdownWindow() -> NSWindow? {
      NSApp.windows.first { window in window.isVisible && window !== recording.window &&
        window.contentView.map(videoButtons)?.contains { String(describing: type(of: $0)) == "DropdownRow" } == true }
    }
    precondition(recording.isHomeVisible)
    try record(1.3)
    visibleButton("nativeHomeNotes").performClick(nil); waitVideo()
    recording.openNote(demo.appendingPathComponent("Идеи.md")); try record(1)
    visibleButton("noteReadingToggle").performClick(nil); try record(1.2)
    precondition(recording.mode.selectedSegment == 1)
    visibleButton("noteReadingToggle").performClick(nil); try record(0.8)
    let modes = model.main.subviews.flatMap { $0.subviews }.compactMap { $0 as? NSSegmentedControl }
    _ = modes // use actual Insert menu rather than manipulate hidden segmented control
    let add = NSApp.mainMenu?.item(withTitle: "Вставка")?.submenu?.items.first { $0.action == #selector(NotesApp.showNoteBoardFromMenu) }
    precondition(add != nil && NSApp.sendAction(add!.action!, to: add!.target, from: add!))
    try record(1.2); precondition(model.canvasBoard != nil)
    visibleButton("workspaceHome").performClick(nil); try record(1)
    precondition(recording.isHomeVisible)
    visibleButton("nativeHomeNotes").performClick(nil); waitVideo()
    if model.canvasBoard != nil {
      visibleButton("canvasReturnToNote").performClick(nil); waitVideo()
    }
    visibleButton("libraryScopePicker").performClick(nil); waitVideo()
    if let dropdown = dropdownWindow() { try record(1.1, window: dropdown) }
    else { fatalError("No actual dropdown window") }
    videoMenuChoice("Показать дерево папок"); try record(1.1)
    precondition(model.isVisible("folders"))
    model.setVisible("folders", false); waitVideo()
    recording.window.setContentSize(NSSize(width: 1440, height: 850)); waitVideo()
    videoViewCommand("today"); try record(1)
    visibleButton("auxiliaryPanelMenu").performClick(nil); waitVideo()
    videoMenuChoice("Отделить в окно")
    let external = recording.dateBoardController!.sharedDayPlanController().window!
    waitVideo(); precondition(external.isVisible); try record(1.1, window: external)
    (external.titlebarAccessoryViewControllers.first { $0.view.identifier?.rawValue == "redockWorkspacePanel" }!.view as! NSButton).performClick(nil)
    try record(1); precondition(!external.isVisible && model.dockedPanelIDs.contains("today"))
    recording.openQuickNote(); try record(0.8)
    editor.insertText("Позвонить в сервис ", replacementRange: editor.selectedRange()); try record(0.5)
    editor.insertText("завтра.", replacementRange: editor.selectedRange()); try record(0.8)
    visibleButton("quickNoteReadingToggle").performClick(nil); try record(0.8)
    visibleButton("quickNoteReadingToggle").performClick(nil); try record(0.6)
    visibleButton("quickNoteExpand").performClick(nil); try record(1.4)
    precondition(!recording.quickMode && editor.string.contains("Позвонить в сервис"))
    recording.window.orderOut(nil)
    print("PASS V4 native content recording: \(frameIndex) frames at \(fps) fps, \(Double(frameIndex)/fps)s, no desktop capture")
    defaults.removePersistentDomain(forName: domain); try? manager.removeItem(at: demo)
    exit(0)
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
  model.addDockTab("info"); try record(0.7)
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
  defaults.set(false, forKey: "startupShowHome")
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
    workspace.setVisible("today", true); workspace.addDockTab("info")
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
notes.defaults.set(false, forKey: "startupShowHome")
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
check(settings.theme.numberOfItems == 3 && settings.pdfExport.target != nil && settings.calendarIntegration.superview != nil && settings.calendarIntegration.target != nil && settings.widgetEnabled.target != nil, "Calendar setting and widget setting remain accessible and wired")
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
      control("libraryFoldersMenu", in: ws.sidebar) == nil && control("libraryListActions", in: ws.sidebar) != nil,
      "Unified library has one scope/folder menu, search, one plus and list actions")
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
clickLibraryControl("libraryScopePicker"); spin()
if let dropdown = openDropdownBodies().first { try snapshot(dropdown, "v4-library-scope-dropdown.png") }
clickMenuChoice("Избранное")
check(nav.scope == .favorites && (control("libraryScopePicker", in: ws.sidebar) as? NSButton)?.title == "Избранное",
      "Current scope is visible after choosing it in native menu")
clickLibraryControl("libraryScopePicker"); clickMenuChoice("Все заметки")
check(nav.scope == .all && notes.currentURL == note, "All Notes menu keeps active editor context")
clickLibraryControl("libraryListActions"); clickMenuChoice("Обновить список")
let refreshDeadline = Date().addingTimeInterval(4)
while notes.manualRefreshStarted != nil && Date() < refreshDeadline { spin(0.05) }
check(notes.manualRefreshStarted == nil && notes.refreshButton.title == "✓ Обновлено" &&
      notes.currentURL == note, "Compact refresh command performs indexed refresh and real completion feedback")
clickLibraryControl("libraryScopePicker"); clickMenuChoice("Выбрать папку…"); clickMenuChoice("Без папки")
check(nav.scope == .folder("") && !ws.isVisible("folders"), "Choosing root scope does not open the separate tree panel")
clickLibraryControl("libraryScopePicker"); clickMenuChoice("Все заметки")
clickLibraryControl("libraryScopePicker"); clickMenuChoice("Показать дерево папок")
check(ws.isVisible("folders") && nav.scope == .all, "Separate tree action opens panel without changing scope")
clickLibraryControl("libraryScopePicker"); clickMenuChoice("Скрыть дерево папок")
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
          "Visible rounded columns remain within the workspace")
    let gutter = frames[1].minX - frames[0].maxX
    let margins = [frames[0].minX - ws.host.bounds.minX, ws.host.bounds.maxX - frames[1].maxX,
      frames[0].minY - ws.host.bounds.minY, ws.host.bounds.maxY - frames[0].maxY]
    check((10...14).contains(gutter) && margins.allSatisfy { (10...14).contains($0) } &&
          [ws.main, ws.sidebar].allSatisfy { (14...18).contains($0.layer?.cornerRadius ?? 0) },
          "V4 gutter, external margins and rounded panel radii match reference")
    check(abs(ws.libraryDividerFrame.minX - frames[0].maxX) < 1 && abs(ws.libraryDividerFrame.width - gutter) < 1,
          "Accessible resize region occupies actual gutter")
    print("V2 \(theme) \(size.width): usable=\(ws.host.bounds.width), library=\(ws.sidebar.frame.width), editor=\(ws.main.frame.width)")
    if size.width == 1200 {
      check((230...280).contains(ws.sidebar.frame.width) && ws.main.frame.width >= (ws.host.bounds.width - 36) * 0.75,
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
  check(ws.sidebar.isHidden && ws.main.frame.width >= ws.host.bounds.width - 29 && notes.currentURL == selectedURL &&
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
func checkAuxHeader(_ expectedTitles: [String]) {
  guard let shell = control("auxiliaryPanelSurface", in: ws.host), let header = control("auxiliaryPanelHeader", in: shell),
        let body = control("auxiliaryPanelBody", in: shell), let menu = control("auxiliaryPanelMenu", in: header),
        let close = control("auxiliaryPanelClose", in: header) else { fatalError("Missing common V4 auxiliary header elements") }
  check(ws.isAuxiliaryHeaderVisible && !header.isHiddenOrHasHiddenAncestor && (34...40).contains(header.bounds.height) &&
        (14...18).contains(shell.layer?.cornerRadius ?? 0), "One bounded rounded auxiliary surface/header")
  let headerRect = header.convert(header.bounds, to: shell), bodyRect = body.convert(body.bounds, to: shell)
  check(shell.bounds.insetBy(dx: -1, dy: -1).contains(headerRect) &&
        shell.bounds.insetBy(dx: -1, dy: -1).contains(bodyRect) && abs(headerRect.minY - bodyRect.maxY) < 1,
        "Header owns row above body without protruding/overlapping strip")
  for item in [menu, close] {
    check(header.bounds.insetBy(dx: -1, dy: -1).contains(item.convert(item.bounds, to: header)) && item.frame.height >= 28 && item.frame.width >= 28,
          "Shared menu and close controls are aligned and have usable hit areas")
  }
  let title = control("auxiliaryPanelTitle", in: header) as? NSTextField
  if expectedTitles.count == 1 {
    check(title?.stringValue == expectedTitles[0] && title?.isHiddenOrHasHiddenAncestor == false,
          "Single panel has its own real title, not a gratuitous tab")
  } else {
    check(title == nil || title?.isHiddenOrHasHiddenAncestor == true, "Real group has tabs, not a second title")
    let tabs = buttons(in: header).compactMap { $0.accessibilityLabel() }
    check(expectedTitles.allSatisfy(tabs.contains), "Explicit group tab names are discoverable")
  }
}
notes.window.setContentSize(NSSize(width: 1440, height: 900)); spin()
toggleViewPanel("today")
checkAuxHeader(["План на день"])
check(ws.standardPlanning?.isActive == true && ws.standardPlanning?.section == .today && !ws.main.isHidden &&
      ws.activeDockedPanelID == "today", "Plan is an auxiliary docked panel; editor remains visible")
let todayController = notes.dateBoardController?.sharedDayPlanController()
try snapshot(ws.host, "v2-today.png")
// This earlier fixture directly set allNotes; material picker uses the real
// asynchronous graph. Exercise the actual indexing entry point before opening.
notes.refreshTree()
let planningGraphDeadline=Date().addingTimeInterval(4)
while notes.noteLinkGraph?.nodes.contains(standardOther) != true && Date()<planningGraphDeadline {spin(0.05)}
check(notes.noteLinkGraph?.nodes.contains(standardOther)==true,"Actual index includes newly created synthetic planning material")
let planningMaterialRaw = try String(contentsOf: standardOther,encoding:.utf8)
let planningAttachmentStore=AttachmentStore(root:fixture)
func planningPanel() -> NSWindow? {
  NSApp.windows.first { window in
    window.isVisible && window.contentView.flatMap { control("attachments.list",in:$0) } != nil
  }
}
func attachPlanningMaterial(_ source: AttachmentSource) throws -> UUID {
  spin()
  guard let panel=planningPanel(),let host=panel.contentView,
    let add=control("attachments.add",in:host) as? NSButton else {fatalError("Missing real planning materials panel")}
  check(add.isEnabled,"Planning material picker available")
  add.performClick(nil);spin()
  guard let sheet=panel.attachedSheet,let content=sheet.contentView,
    let search=control("noteLinkPicker.search",in:content) as? NSSearchField,
    let table=control("noteLinkPicker.results",in:content) as? NSTableView,
    let attach=control("noteLinkPicker.insert",in:content) as? NSButton else {fatalError("Missing planning materials searchable picker")}
  search.stringValue=standardOther.deletingPathExtension().lastPathComponent
  check(NSApp.sendAction(search.action!,to:search.target,from:search),"Actual planning picker-search action")
  spin();check(table.numberOfRows==1,"Actual planning picker finds one target")
  table.selectRowIndexes(IndexSet(integer:0),byExtendingSelection:false)
  check(attach.title=="Прикрепить" && attach.isEnabled,"Actual planning picker explicit attach action")
  attach.performClick(nil);spin(0.35)
  let raw=try String(contentsOf:standardOther,encoding:.utf8)
  guard let materialID=try NoteLinkIdentity.read(from:raw) else {fatalError("No portable planning material identity")}
  let relations=try planningAttachmentStore.list(for:source)
  check(relations.count==1 && relations.first?.target==materialID,"Actual planning panel writes stable source relationship")
  let stripped=try NoteLinkIdentity.strip(from:raw)
  check(stripped==planningMaterialRaw,"Planning attach doesn't change Markdown body")
  check((control("attachments.list",in:host) as? NSTableView)?.numberOfRows==1,"Live planning materials list shows attached target")
  (control("attachments.close",in:host) as? NSButton)?.performClick(nil);spin()
  check(planningPanel()==nil,"Materials close preserves planning workspace")
  return materialID
}
guard let livePlan=todayController?.model,let liveTask=livePlan.tasks.first(where:{$0.id==sampleTasks[1].id}) else {fatalError("Missing actual DayPlan model")}
livePlan.showAttachments(for:liveTask)
let actualTaskMaterialID=try attachPlanningMaterial(AttachmentSource(kind:.dayTask,id:liveTask.id))
notes.window.makeKeyAndOrderFront(nil)

toggleViewPanel("info")
check(ws.dockedPanelIDs == ["today"] && ws.detachedDockedPanelIDs.contains("info") && !ws.main.isHidden,
      "Opening outline with an occupied dock keeps it separate, not an automatic mixed group")
func dockMenuChoice(_ label: String) {
  guard let menu = buttons(in: ws.host).first(where: { $0.accessibilityLabel() == "Размещение панели" && !$0.isHiddenOrHasHiddenAncestor && $0.window === notes.window }) else {
    fatalError("Missing dock placement menu")
  }
  menu.performClick(nil); clickMenuChoice(label)
}
dockMenuChoice("Добавить вкладку…"); clickMenuChoice("Оглавление")
check(Set(ws.dockedPanelIDs) == Set(["today", "info"]) && ws.activeDockedPanelID == "info" &&
      !ws.detachedDockedPanelIDs.contains("info") && !ws.main.isHidden,
      "Explicit Add Tab groups the same plan and outline alongside editor")
checkAuxHeader(["План на день", "Оглавление"])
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
let accessibleWidth = ws.dockedLibraryWidth
check(notes.window.makeFirstResponder(libraryDivider) && libraryDivider.acceptsFirstResponder, "Divider can be focused by keyboard")
let rightArrow = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
  windowNumber: notes.window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 124)!
libraryDivider.keyDown(with: rightArrow); spin()
check(abs(ws.dockedLibraryWidth - accessibleWidth - 12) < 1, "Keyboard arrow resizes actual divider")
check(libraryDivider.accessibilityPerformDecrement(), "Divider exposes accessibility decrement action")
spin(); check(abs(ws.dockedLibraryWidth - accessibleWidth) < 1, "AX decrement restores exact width")
notes.window.makeFirstResponder(sourceEditor)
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
check(returnButton != nil && returnButton?.accessibilityLabel() == "Вернуть в основное окно вкладкой", "Detached panel exposes accessible return command")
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
guard let materialCard=notes.dateBoardController?.canvas.subviews.compactMap({$0 as? DateBoardCardView}).first,
  let cardID=UUID(uuidString:materialCard.card.id),
  let cardActions=buttons(in:materialCard).first(where:{$0.accessibilityLabel()=="Действия карточки"}) else {fatalError("Missing actual DateBoard card actions")}
cardActions.performClick(nil);clickMenuChoice("Материалы…")
let actualCardMaterialID=try attachPlanningMaterial(AttachmentSource(kind:.dateCard,id:cardID))
check(actualCardMaterialID==actualTaskMaterialID,"DateBoard and DayPlan attach same UUID without creating duplicate note")
let uses=try planningAttachmentStore.usages(of:actualCardMaterialID)
check(Set(uses.map(\.source.kind)) == Set([.dayTask,.dateCard]),"Actual planning material displays both task and date-card source relationships")
notes.window.makeKeyAndOrderFront(nil)
// Compare resolved surface colors in actual reparented content, not only
// header geometry: static CGColor from a prior theme must never remain white.
func colorMatches(_ color: NSColor?, _ expected: NSColor) -> Bool {
  guard let lhs = color?.usingColorSpace(.sRGB), let rhs = expected.usingColorSpace(.sRGB) else { return false }
  return abs(lhs.redComponent - rhs.redComponent) < 0.02 && abs(lhs.greenComponent - rhs.greenComponent) < 0.02 &&
    abs(lhs.blueComponent - rhs.blueComponent) < 0.02
}
func checkAuxTheme(_ id: String, in actualView: NSView? = nil) {
  if id == "board", let controller = notes.dateBoardController {
    let actualRoot = controller.scroll.superview?.layer?.backgroundColor.flatMap(NSColor.init(cgColor:))
    check(colorMatches(actualRoot, ModernPalette.surface) && colorMatches(controller.scroll.backgroundColor, ModernPalette.canvas),
          "Actual DateBoard live root and scroll colors follow current theme")
    let cards = controller.canvas.subviews.compactMap { $0 as? DateBoardCardView }
    check(!cards.isEmpty && cards.allSatisfy { card in
      colorMatches(card.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)), ModernPalette.surface) &&
      abs((card.layer?.backgroundColor?.alpha ?? 0) - CGFloat(card.card.normalizedBackgroundOpacity ?? 1)) < 0.02 &&
      colorMatches(card.body.textColor, card.card.completed ? ModernPalette.muted : ModernPalette.text)
    }, "Existing DateBoard cards repaint with same opacity and readable foreground")
  } else if id == "reminders" {
    let host = control("remindersContentHost", in: actualView ?? ws.host)
    check(host != nil && colorMatches(host?.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)), ModernPalette.sidebar),
          "Actual Reminders live host paints current semantic surface, without white margins")
  }
}
// Every auxiliary type uses the actual placement menu and visible native
// return accessory. Capture only synthetic controller state and window identity.
for id in ["board", "reminders", "info", "folders"] {
  if ws.activeDockedPanelID != id { toggleViewPanel(id) }
  check(ws.activeDockedPanelID == id && ws.dockedPanelIDs.contains(id), "Auxiliary dock is active: " + id)
  let title = ["board": "Полотно дат", "reminders": "Напоминания", "info": "Оглавление", "folders": "Дерево папок"][id]!
  checkAuxHeader([title]); checkAuxTheme(id); try snapshot(ws.host, "v4-panel-\(id)-light.png")
  defaults.set("dark", forKey: "appearance"); notes.applyTheme(); spin()
  checkAuxHeader([title]); checkAuxTheme(id); try snapshot(ws.host, "v4-panel-\(id)-dark.png")
  defaults.set("light", forKey: "appearance"); notes.applyTheme(); spin()
  let priorWidth = ws.dockedLibraryWidth
  notes.window.setContentSize(NSSize(width: 900, height: 650)); spin()
  ws.setVisible(id, true); spin(); checkAuxHeader([title])
  try snapshot(ws.host, "v4-panel-\(id)-narrow.png")
  notes.window.setContentSize(NSSize(width: 1440, height: 900)); spin()
  check(abs(ws.dockedLibraryWidth - priorWidth) < 1, "Temporary narrow panel overlay does not rewrite saved library width")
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
  if id == "board" || id == "reminders" {
    defaults.set("dark", forKey: "appearance"); notes.applyTheme(); spin()
    checkAuxTheme(id, in: external.contentView)
    defaults.set("light", forKey: "appearance"); notes.applyTheme(); spin()
    checkAuxTheme(id, in: external.contentView)
  }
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
  checkAuxHeader([title]); checkAuxTheme(id)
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
ws.setVisible("today", true); ws.addDockTab("info")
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
