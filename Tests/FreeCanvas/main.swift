import Cocoa
setbuf(stdout, nil)

try runFreeCanvasChecks()
let _ = NSApplication.shared
let domain = Bundle.main.bundleIdentifier!
let defaults = UserDefaults.standard
defaults.removePersistentDomain(forName: domain)
defer { defaults.removePersistentDomain(forName: domain) }
let fm = FileManager.default
let library = fm.temporaryDirectory.appendingPathComponent("canvas-runtime-" + UUID().uuidString)
try fm.createDirectory(at: library, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: library) }
let file = library.appendingPathComponent("Test.md")
let math = "Текст заметки остаётся на месте"
try math.write(to: file, atomically: true, encoding: .utf8)
for i in 0..<32 {
  let sidebarNote = library.appendingPathComponent(String(format: "Длинное название заметки %02d.md", i))
  try "Тест".write(to: sidebarNote, atomically: true, encoding: .utf8)
}
defaults.set(library.path, forKey: "notesDirectory")
defaults.set(false, forKey: "notificationsEnabled")
let notes = NotesApp()
notes.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
// Standard mode must not allocate a detached board merely by opening a note.
do {
  let boardNote = library.appendingPathComponent("StandardBoard.md")
  let body = "# Стандартная заметка с доской\n\nТекст сохраняется отдельно."
  try body.write(to: boardNote, atomically: true, encoding: .utf8)
  notes.openNote(boardNote)
  let workspace = notes.floatingWorkspace!
  workspace.restoreStandardWorkspace()
  RunLoop.current.run(until: Date().addingTimeInterval(0.15))
  func findControl(_ id: String, _ view: NSView) -> NSView? {
    if view.identifier?.rawValue == id { return view }
    return view.subviews.lazy.compactMap { findControl(id, $0) }.first
  }
  let chrome = findControl("nativeNoteSurfaceSwitch", workspace.main) as! NativeNoteEditorChrome
  let initialID = try FreeCanvasStore.id(for: boardNote)
  precondition(initialID == nil)
  chrome.refresh(forceRead: true)
  let afterRefreshID = try FreeCanvasStore.id(for: boardNote)
  precondition(afterRefreshID == nil, "Rendering Add Board is read-only")
  let modes = findControl("nativeNoteBoardModes", chrome) as! NSSegmentedControl
  precondition(findControl("nativeAddNoteBoard", chrome) == nil && modes.isHidden &&
               chrome.boardCommandTitle == "Добавить набросок", "Absent board does not occupy permanent toolbar space")
  let insertMenu = NSApp.mainMenu?.item(withTitle: "Вставка")?.submenu
  let add = insertMenu?.items.first { $0.action == #selector(NotesApp.showNoteBoardFromMenu) }
  precondition(add != nil, "An empty note exposes Add Board in the actual Insert menu")
  precondition(NSApp.sendAction(add!.action!, to: add!.target, from: add!))
  guard let board = workspace.canvasBoard, let id = try FreeCanvasStore.id(for: boardNote) else {
    fatalError("Add Board did not allocate a board on explicit interaction")
  }
  let originalBoard = board.documentSnapshot
  let pasteboard = NSPasteboard.withUniqueName()
  pasteboard.setString("Вымышленный текст на доске", forType: .string)
  precondition(board.pasteContents(from: pasteboard) && board.documentSnapshot != originalBoard)
  let changedBoard = board.documentSnapshot
  let surface = board.subviews.first!
  precondition(surface.undoManager?.canUndo == true, "Board edit creates real undo state")
  board.dispatchZoom("zoomIn")
  let viewportKey = "freeCanvas.\(id.uuidString).viewport"
  let viewport = defaults.data(forKey: viewportKey)
  let returnToText = findControl("canvasReturnToNote", board) as! NSButton
  returnToText.performClick(nil)
  precondition(workspace.canvasBoard == nil && notes.currentURL == boardNote && notes.editor.string == body)
  precondition(!modes.isHidden && modes.selectedSegment == 0)
  modes.selectedSegment = 1
  precondition(NSApp.sendAction(modes.action!, to: modes.target, from: modes))
  precondition(workspace.canvasBoard === board && board.documentSnapshot == changedBoard &&
               surface.undoManager?.canUndo == true && defaults.data(forKey: viewportKey) == viewport,
               "Text to Board restores the same surface, undo, edited document and viewport")
  surface.undoManager?.undo()
  precondition(board.documentSnapshot == originalBoard, "Undo works after a Text/Board round trip")
  returnToText.performClick(nil)
  let store = FreeCanvasStore(root: library)
  let replacement = FreeCanvasDocument(objects: [FreeCanvasObject(kind: .text,
      frame: CGRect(x: 0, y: 0, width: 120, height: 50), text: "Внешнее изменение доски")])
  try store.save(replacement, id: id)
  modes.selectedSegment = 1
  precondition(NSApp.sendAction(modes.action!, to: modes.target, from: modes))
  precondition(workspace.canvasBoard !== board && workspace.canvasBoard?.documentSnapshot == replacement,
               "A suspended canvas is not reused over updated on-disk content")
  workspace.showRegularNote()
  notes.openNote(file)
  workspace.setStandardLayout(false)
  try fm.removeItem(at: boardNote)
  print("PASS standard Text/Board: explicit allocation, undo, viewport, same note and external change")
}
notes.openNote(file)
do {
  let mode = NSApp.mainMenu?.item(withTitle: "Вид")?.submenu
  let canvasItem = NSApp.mainMenu?.item(withTitle: "Вставка")?.submenu?.items.first {
    $0.action == #selector(NotesApp.showNoteBoardFromMenu)
  }
  precondition(canvasItem != nil)
  let workspace = notes.floatingWorkspace!
  let originalURL = notes.currentURL
  let openCanvas = workspace.main.controls.arrangedSubviews.compactMap { $0 as? NSButton }.first {
    $0.identifier?.rawValue == "editorOpenFreeCanvas"
  }!
  precondition(openCanvas.image != nil && openCanvas.toolTip == nil && openCanvas.accessibilityLabel() == "Открыть набросок")
  let sidebarItem = mode!.items.first { $0.representedObject as? String == "sidebar" }!
  let outer = notes.window.contentView!
  let edge = NSPoint(x: 8, y: outer.bounds.midY)
  workspace.setVisible("sidebar", false)
  notes.suppressHoverUntil = .distantPast
  notes.handleHover(edge, in: outer)
  precondition(notes.pendingVisibility == true, "The editor still schedules edge reveal")
  openCanvas.performClick(nil)
  precondition(workspace.canvasBoard != nil && notes.currentURL == originalURL,
               "The header shortcut opens the canvas of the current note")
  precondition(notes.pendingVisibility == nil, "Opening the canvas cancels the queued edge reveal")
  notes.handleHover(edge, in: outer)
  RunLoop.current.run(until: Date().addingTimeInterval(0.25))
  precondition(notes.pendingVisibility == nil && !workspace.isVisible("sidebar"),
               "The library stays closed while using the canvas near the edge")
  precondition(NSApp.sendAction(sidebarItem.action!, to: sidebarItem.target, from: sidebarItem))
  precondition(workspace.isVisible("sidebar"), "The View menu still opens the library on the canvas")
  try checkExplicitCanvasSidebarClose(notes, workspace: workspace, sidebarMenuItem: sidebarItem, edge: edge)
  print("Canvas sidebar: queued hover canceled, edge reveal blocked, manual opening preserved")
  let deadline = Date().addingTimeInterval(4)
  while notes.outline.numberOfRows < 30 && Date() < deadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.02))
  }
  notes.window.contentView!.layoutSubtreeIfNeeded()
  let libraryScroll = notes.outline.enclosingScrollView as! SidebarNotesScrollView
  let thumb = libraryScroll.overlayThumb
  libraryScroll.tile()
  let initialWidth = libraryScroll.contentView.bounds.width
  precondition(notes.outline.numberOfRows >= 30 && !thumb.isHidden)
  precondition(!libraryScroll.hasVerticalScroller &&
               abs(libraryScroll.contentView.frame.maxX - libraryScroll.bounds.maxX) < 1,
               "There is no native slot or reserved gutter")
  precondition(thumb.thumbRect.width > 0 && thumb.thumbRect.width <= 3.5,
               "Only the narrow accent thumb is drawn")
  precondition(abs(notes.outline.tableColumns[0].width - (initialWidth - 16)) < 6,
               "The notes column fills the clip area")
  let clipView = libraryScroll.contentView
  // Selection may have scrolled to the bottom during the preceding board test.
  // Start the downward thumb gesture from the top of the document.
  clipView.scroll(to: CGPoint(x: clipView.bounds.minX, y: 0))
  libraryScroll.reflectScrolledClipView(clipView)
  let startY = clipView.bounds.minY
  let thumbStart = thumb.thumbRect.minY
  func dragThumb(_ type: NSEvent.EventType, by dy: CGFloat) {
    let point = thumb.convert(CGPoint(x: thumb.thumbRect.midX, y: thumbStart + 10 + dy), to: nil)
    let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
      timestamp: 0, windowNumber: notes.window.windowNumber, context: nil,
      eventNumber: 1, clickCount: 1, pressure: 0)!
    switch type {
    case .leftMouseDown: thumb.mouseDown(with: event)
    case .leftMouseDragged: thumb.mouseDragged(with: event)
    default: thumb.mouseUp(with: event)
    }
  }
  dragThumb(.leftMouseDown, by: 0)
  dragThumb(.leftMouseDragged, by: 28)
  dragThumb(.leftMouseUp, by: 28)
  precondition(clipView.bounds.minY > startY && thumb.thumbRect.minY > thumbStart,
               "The thumb moves the document and follows its scroll offset")
  clipView.scroll(to: CGPoint(x: clipView.bounds.minX, y: startY))
  libraryScroll.reflectScrolledClipView(clipView)
  precondition(abs(thumb.thumbRect.minY - thumbStart) < 1, "The thumb also follows native scrolling")
  workspace.resize("sidebar", dx: 54, dy: 0, edges: .right)
  workspace.finishGesture()
  notes.window.contentView!.layoutSubtreeIfNeeded()
  let wider = libraryScroll.contentView.bounds.width
  precondition(wider >= initialWidth + 32 && abs(notes.outline.tableColumns[0].width - (wider - 16)) < 6,
               "Note names expand with the floating library")
  let clip = libraryScroll.contentView
  let row = notes.outline.view(atColumn: 0, row: 0, makeIfNecessary: true)!
  let firstNote = notes.outline.item(atRow: 0) as! NoteNode
  precondition(row.subviews.compactMap { $0 as? NSButton }.isEmpty, "V2 unstarred notes reserve no empty favorite control")
  let favorite = NSMenuItem(); favorite.representedObject = ["path": notes.relativePath(firstNote.url)]
  notes.contextFavorite(favorite)
  RunLoop.current.run(until: Date().addingTimeInterval(0.15))
  let favoritedRow = (0..<notes.outline.numberOfRows).first { (notes.outline.item(atRow: $0) as? NoteNode)?.url == firstNote.url }!
  let renderedFavorite = notes.outline.view(atColumn: 0, row: favoritedRow, makeIfNecessary: true)!
  renderedFavorite.layoutSubtreeIfNeeded()
  let star = renderedFavorite.subviews.compactMap { $0 as? NSButton }.last!
  let starRight = clip.convert(star.bounds, from: star).maxX
  let scrollHitLeft = clip.convert(thumb.thumbRect.insetBy(dx: -5, dy: -2), from: thumb).minX
  print("Favorite/scrollbar geometry: starRight=\(starRight), thumbHitLeft=\(scrollHitLeft), clipMaxX=\(clip.bounds.maxX)")
  precondition(starRight <= scrollHitLeft - 1 && starRight <= clip.bounds.maxX - 12,
               "The trailing favorite control stays outside the actual scrollbar hit area")
  print("Sidebar runtime: 30+ notes, clip-width layout, expansion, overlay only, and thumb drag passed")
  if let previewPath = ProcessInfo.processInfo.environment["SIMPLENOTES_SIDEBAR_PREVIEW"],
     let bitmap = workspace.sidebar.bitmapImageRepForCachingDisplay(in: workspace.sidebar.bounds) {
    workspace.sidebar.cacheDisplay(in: workspace.sidebar.bounds, to: bitmap)
    try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: previewPath))
  }
  workspace.resize("sidebar", dx: -54, dy: 0, edges: .right)
  workspace.finishGesture()
  let board = workspace.canvasBoard!
  notes.window.contentView!.layoutSubtreeIfNeeded()
  let reading = workspace.main.controls.arrangedSubviews.compactMap { $0 as? NSButton }.first {
    $0.identifier?.rawValue == "noteReadingToggle"
  }!
  precondition(!workspace.main.header.isHidden && workspace.main.contentTop.constant == 42 &&
               !reading.isHiddenOrHasHiddenAncestor && reading.title == "Чтение" &&
               board.frame == workspace.main.body.frame && workspace.canvasDragHandle.isHidden,
               "V4 sketch has a compact signed Reading header; actual board fills the body without duplicate drag chrome")
  let windowGrip = workspace.main.header
  precondition(!windowGrip.isHidden && !windowGrip.stablePosition && windowGrip.frame.height == 42)
  let candidatePoints = [CGFloat(10), 30, 60, 100, windowGrip.bounds.midX].map { x in
    windowGrip.convert(CGPoint(x: x, y: windowGrip.bounds.midY), to: nil)
  }
  let gripPoint = candidatePoints.first { point in
    workspace.main.hitTest(workspace.main.superview!.convert(point, from: nil)) === windowGrip
  }!
  precondition(workspace.main.hitTest(workspace.main.superview!.convert(gripPoint, from: nil)) === windowGrip,
               "The visible header receives mouse events instead of the drawing surface")
  let originalPanel = workspace.frames["editor"]!
  func gripEvent(_ type: NSEvent.EventType, dx: CGFloat, dy: CGFloat) -> NSEvent {
    NSEvent.mouseEvent(with: type, location: CGPoint(x: gripPoint.x + dx, y: gripPoint.y + dy),
      modifierFlags: [], timestamp: 0, windowNumber: notes.window.windowNumber,
      context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
  }
  windowGrip.mouseDown(with: gripEvent(.leftMouseDown, dx: 0, dy: 0))
  windowGrip.mouseDragged(with: gripEvent(.leftMouseDragged, dx: 0, dy: -45))
  windowGrip.mouseUp(with: gripEvent(.leftMouseUp, dx: 0, dy: -45))
  let shiftedPanel = workspace.frames["editor"]!
  precondition(shiftedPanel.y != originalPanel.y &&
               shiftedPanel.width == originalPanel.width && shiftedPanel.height == originalPanel.height,
               "Dragging the handle moves the panel instead of resizing it or panning the drawing")
  workspace.move("editor", dx: originalPanel.x - shiftedPanel.x, dy: originalPanel.y - shiftedPanel.y)
  workspace.finishGesture()
  // Resize the actual NSWindow well below the previous hard minimum, in canvas mode.
  let regularWindow = notes.window.frame
  precondition(notes.window.minSize == NotesApp.regularWindowMinimum
               && notes.window.minSize.width < 850 && notes.window.minSize.height < 500)
  var smallWindow = regularWindow
  smallWindow.size = notes.window.minSize
  notes.window.setFrame(smallWindow, display: false)
  notes.window.contentView!.layoutSubtreeIfNeeded()
  precondition(notes.window.frame.width == 640 && notes.window.frame.height == 430)
  precondition(notes.window.contentView!.bounds.contains(workspace.main.frame)
               && workspace.main.frame.width >= 560
               && !workspace.main.header.isHidden && !reading.isHiddenOrHasHiddenAncestor &&
               workspace.canvasDragHandle.isHidden,
               "The actual smaller window keeps the canvas inside bounds and direct Reading visible")
  let compactDock = board.subviews.compactMap { $0 as? OverlayThumbScrollView }.first!
  precondition(!compactDock.hasVerticalScroller,
               "The tool panel must not show the wide native scroller")
  precondition(!compactDock.overlayThumb.isHidden &&
               compactDock.overlayThumb.thumbRect.width == 2.5,
               "A short window exposes the same thin accent thumb for the tool panel")
  notes.window.setFrame(regularWindow, display: false)
  notes.window.contentView!.layoutSubtreeIfNeeded()
  precondition(workspace.main.body.subviews.allSatisfy { !String(describing: type(of: $0)).contains("NoteTabs") })
  precondition(workspace.main.body.isHidden && board.superview === workspace.main,
               "Canvas and Markdown are exclusive siblings, so hidden text cannot register a cursor")
  let surface = board.subviews.first!
  precondition(surface.bounds.width > 180 && surface.bounds.height > 100)
  let dock = board.subviews.compactMap { $0 as? NSScrollView }.first!
  precondition(dock.frame.width >= 48 && dock.frame.width <= 60 && dock.frame.height > dock.frame.width * 3 &&
               dock.frame.minX < 20 && abs(dock.frame.midY - board.bounds.midY) < 1,
               "Tools form a slim vertical column centered at the left edge")
  func controlIDs(_ view: NSView) -> [String] {
    let own = (view as? NSButton)?.identifier.map { [$0.rawValue] } ?? []
    return own + view.subviews.flatMap(controlIDs)
  }
  let dockIDs = controlIDs(dock)
  checkCanvasMouseShortcut(board: board, surface: surface, defaults: defaults)
  let primary = ["select", "lasso", "pen", "eraser", "text", "shape", "canvasMoreTools"]
  precondition(dockIDs.filter { primary.contains($0) } == primary, "Frequent tools appear first in the correct order")
  precondition(dockIDs.contains("canvasPenOptions") && !dockIDs.contains("canvasSelectionDisclosure"))
  precondition(!dockIDs.contains("hand") && !dockIDs.contains("lock"),
               "Secondary tools do not duplicate primary controls")
  if let previewPath = ProcessInfo.processInfo.environment["SIMPLENOTES_CANVAS_PREVIEW"] {
    defaults.set("squareRegular", forKey: "freeCanvas.grid")
    for theme in ["light", "dark"] {
      defaults.set(theme, forKey: "freeCanvas.background")
      NotificationCenter.default.post(name: FreeCanvasAppearance.notification, object: nil)
      board.layoutSubtreeIfNeeded()
      if let bitmap = board.bitmapImageRepForCachingDisplay(in: board.bounds) {
        board.cacheDisplay(in: board.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(previewPath)-\(theme).png"))
      }
    }
  }
  func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, flags: NSEvent.ModifierFlags = [], clicks: Int = 1) {
    let point = surface.convert(CGPoint(x: x, y: y), to: nil)
    let e = NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: 0,
      windowNumber: notes.window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1)!
    switch type {
    case .leftMouseDown: surface.mouseDown(with: e)
    case .leftMouseDragged: surface.mouseDragged(with: e)
    case .leftMouseUp: surface.mouseUp(with: e)
    default: break
    }
  }
  func tool(_ shortcut: FreeCanvasShortcut) {
    let key = shortcut.binding(notes.defaults)
    surface.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
      windowNumber: notes.window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
      isARepeat: false, keyCode: 0)!)
  }
  let initialPanel = workspace.frames["editor"]!
  mouse(.leftMouseDown, 30, 60, clicks: 2)
  let expanded = workspace.frames["editor"]!
  precondition(expanded.width >= initialPanel.width && expanded.height >= initialPanel.height)
  mouse(.leftMouseDown, 30, 60, clicks: 2)
  precondition(workspace.frames["editor"] == initialPanel, "Second double-click restores the exact former frame")
  func space(_ type: NSEvent.EventType) -> NSEvent {
    NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
      windowNumber: notes.window.windowNumber, context: nil, characters: " ",
      charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!
  }
  tool(.pen)
  surface.keyDown(with: space(.keyDown))
  mouse(.leftMouseDown, 245, 180)
  mouse(.leftMouseDragged, 280, 190)
  mouse(.leftMouseUp, 280, 190)
  let viewportPref = "freeCanvas." + (try FreeCanvasStore.id(for: file)!).uuidString + ".viewport"
  let panned = try JSONDecoder().decode(FreeCanvasViewport.self, from: defaults.data(forKey: viewportPref)!)
  precondition(panned.offset == CGPoint(x: 35, y: 10), "Holding Space temporarily pans instead of drawing")
  mouse(.leftMouseDown, 280, 190)
  mouse(.leftMouseDragged, 245, 180)
  mouse(.leftMouseUp, 245, 180)
  surface.keyUp(with: space(.keyUp))
  mouse(.leftMouseDown, 245, 180)
  mouse(.leftMouseUp, 245, 180)
  let spaceTestStore = FreeCanvasStore(root: library)
  let spaceTestID = try FreeCanvasStore.id(for: file)!
  let afterSpaceRelease = try spaceTestStore.load(spaceTestID)
  precondition(afterSpaceRelease.objects.last?.kind == .stroke, "Releasing Space returns to the previous tool")
  surface.undoManager?.undo()
  func hover(_ x: CGFloat, _ y: CGFloat) {
    let point = surface.convert(CGPoint(x: x, y: y), to: nil)
    let e = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0,
      windowNumber: notes.window.windowNumber, context: nil, eventNumber: 1, clickCount: 0, pressure: 0)!
    surface.mouseMoved(with: e)
  }
  tool(.pen)
  hover(250, 120)
  let penCursor = NSCursor.current
  precondition(penCursor !== NSCursor.iBeam && penCursor.hotSpot == CGPoint(x: 7, y: 7)
               && penCursor.image.size == CGSize(width: 15, height: 15),
               "Pen cursor has exact drawing hotspot and cannot be the old text cursor")
  tool(.lasso)
  hover(250, 120)
  precondition(NSCursor.current === penCursor, "Lasso uses the same badge-free precision cursor")
  for badgeFreeTool in [FreeCanvasShortcut.shape, .lock, .eraser] {
    tool(badgeFreeTool)
    hover(250, 120)
    precondition(NSCursor.current.image.size == CGSize(width: 15, height: 15)
                 && NSCursor.current.hotSpot == CGPoint(x: 7, y: 7),
                 "The tool cursor has no badge and is centered on the target")
  }
  tool(.text)
  hover(250, 120)
  precondition(NSCursor.current !== NSCursor.iBeam, "Text placement is not native text editing")
  mouse(.leftMouseDown, 125, 30)
  hover(130, 35)
  precondition(NSCursor.current === NSCursor.iBeam, "Only the live text block uses the I-beam")
  checkCanvasKeyboardInput(in: notes.window, on: surface)
  board.finishEditing()
  tool(.pen)
  mouse(.leftMouseDown, 40, 100)
  mouse(.leftMouseDragged, 100, 100)
  mouse(.leftMouseUp, 105, 100)
  mouse(.leftMouseDown, 40, 145)
  mouse(.leftMouseDragged, 100, 145)
  mouse(.leftMouseUp, 105, 145)
  let store = FreeCanvasStore(root: library)
  let canvasID = try FreeCanvasStore.id(for: file)!
  let before = try store.load(canvasID)
  precondition(before.objects.count == 3 && before.objects.first?.text == "Подпись к схеме")
  tool(.eraser)
  mouse(.leftMouseDown, 60, 100)
  mouse(.leftMouseUp, 60, 100)
  let erased = try store.load(canvasID)
  precondition(erased.version == 2 && erased.objects.count == 3 && erased.objects[2] == before.objects[2])
  let clipped = erased.objects[1]
  let head = clipped.points.first!
  let visibleInk = clipped.inkArea()!
  precondition(visibleInk.contains(head) && visibleInk.contains(CGPoint(x: head.x + 50, y: head.y))
    && !visibleInk.contains(CGPoint(x: head.x + 20, y: head.y)),
               "A click cuts out only the area below the eraser, keeping both ends")
  surface.undoManager?.undo()
  let restored = try store.load(canvasID)
  precondition(restored == before)
  tool(.lasso)
  mouse(.leftMouseDown, 25, 80)
  mouse(.leftMouseDragged, 125, 80)
  mouse(.leftMouseDragged, 125, 165)
  mouse(.leftMouseDragged, 25, 165)
  mouse(.leftMouseUp, 25, 82)
  mouse(.leftMouseDown, 70, 125)
  mouse(.leftMouseDragged, 110, 147)
  mouse(.leftMouseUp, 110, 147)
  let movedGroup = try store.load(canvasID)
  precondition(movedGroup.objects.count == 3 && movedGroup.objects[0] == before.objects[0])
  for idx in [1, 2] {
    let a = before.objects[idx].points[0], b = movedGroup.objects[idx].points[0]
    precondition(b.x == a.x + 40 && b.y == a.y + 22, "Dragging the empty center moves the entire lasso group")
  }
  surface.undoManager?.undo()
  mouse(.leftMouseDown, 310, 170)
  mouse(.leftMouseDragged, 338, 189)
  mouse(.leftMouseUp, 338, 189)
  let blankPan = try JSONDecoder().decode(FreeCanvasViewport.self, from: defaults.data(forKey: viewportPref)!)
  let documentAfterBlankPan = try store.load(canvasID)
  precondition(blankPan.offset == CGPoint(x: 28, y: 19) && documentAfterBlankPan == before,
               "Dragging blank canvas with the pointer moves viewport without moving any objects")
  mouse(.leftMouseDown, 338, 189)
  mouse(.leftMouseDragged, 310, 170)
  mouse(.leftMouseUp, 310, 170)
  mouse(.leftMouseDown, 70, 125)
  mouse(.leftMouseUp, 70, 125)
  surface.tryToPerform(#selector(NSResponder.deleteBackward(_:)), with: nil)
  let afterBlankClick = try store.load(canvasID)
  precondition(afterBlankClick == before, "Clicking the blank area clears the lasso selection")
  tool(.shape)
  mouse(.leftMouseDown, 320, 40)
  mouse(.leftMouseDragged, 395, 96)
  mouse(.leftMouseUp, 395, 96)
  let beforeResize = try store.load(canvasID)
  guard let shape = beforeResize.objects.last, shape.kind == .shape, shape.points.count == 2 else {
    preconditionFailure("Shapes should be persisted as editable objects")
  }
  tool(.select)
  mouse(.leftMouseDown, 395, 68)
  mouse(.leftMouseUp, 395, 68)
  mouse(.leftMouseDown, 400, 101)
  mouse(.leftMouseDragged, 426, 101)
  mouse(.leftMouseUp, 426, 101)
  let afterResize = try store.load(canvasID)
  guard let resized = afterResize.objects.last, resized.points.count == 2 else {
    preconditionFailure("Resized shape should still be independently editable")
  }
  precondition(resized.id == shape.id && resized.points[1].x > shape.points[1].x + 12
    && abs(resized.points[1].y - shape.points[1].y) < 0.1, "Corner handle can change width without changing height")
  tool(.eraser)
  mouse(.leftMouseDown, 350, 60)
  mouse(.leftMouseDragged, 350, 101)
  mouse(.leftMouseUp, 350, 101)
  let afterShapeCut = try store.load(canvasID)
  let remainingShape = afterShapeCut.objects.last!
  precondition(remainingShape.id == shape.id && remainingShape.cutContour != nil,
               "An erased stripe leaves the rest of the same shape intact")
  surface.undoManager?.undo()
  surface.undoManager?.undo()
  surface.undoManager?.undo()
  let restoredBeforeShape = try store.load(canvasID)
  precondition(restoredBeforeShape == before)
  // The actual lasso gesture must not include an outline around its selection.
  tool(.shape)
  mouse(.leftMouseDown, 230, 160)
  mouse(.leftMouseDragged, 420, 325)
  mouse(.leftMouseUp, 420, 325)
  tool(.pen)
  mouse(.leftMouseDown, 310, 245)
  mouse(.leftMouseDragged, 335, 245)
  mouse(.leftMouseUp, 350, 245)
  let shapeAndDash = try store.load(canvasID)
  precondition(shapeAndDash.objects.count == before.objects.count + 2)
  tool(.lasso)
  mouse(.leftMouseDown, 292, 228)
  mouse(.leftMouseDragged, 372, 228)
  mouse(.leftMouseDragged, 372, 265)
  mouse(.leftMouseDragged, 292, 265)
  mouse(.leftMouseUp, 292, 228)
  surface.tryToPerform(#selector(NSResponder.deleteBackward(_:)), with: nil)
  let afterInteriorLasso = try store.load(canvasID)
  precondition(afterInteriorLasso.objects == Array(shapeAndDash.objects.dropLast()),
               "Lasso inside an outline removes the dash without removing the surrounding shape")
  surface.undoManager?.undo()
  surface.undoManager?.undo()
  surface.undoManager?.undo()
  precondition(try! store.load(canvasID) == before)
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 80, pixelsHigh: 40, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  for y in 0..<40 { for x in 0..<80 { rep.setColor(NSColor(deviceRed: 0.1, green: 0.3, blue: 0.8, alpha: 1), atX: x, y: y) } }
  let png = rep.representation(using: .png, properties: [:])!
  let boardPasteboard = NSPasteboard(name: NSPasteboard.Name("FreeCanvasTests-" + UUID().uuidString))
  defer { boardPasteboard.releaseGlobally() }
  boardPasteboard.clearContents()
  precondition(boardPasteboard.setData(png, forType: .png))
  precondition(board.pasteImage(from: boardPasteboard))
  let pasted = try store.load(canvasID)
  guard let image = pasted.objects.last, image.kind == .image, let asset = image.imageID else {
    preconditionFailure("Pasted image should be a saved, selectable object")
  }
  precondition(store.loadImage(asset) != nil)
  let right = image.frame.maxX + 4
  let centerY = image.frame.maxY + 4
  mouse(.leftMouseDown, right, centerY)
  mouse(.leftMouseDragged, right + 26, centerY)
  mouse(.leftMouseUp, right + 26, centerY)
  let stretched = try store.load(canvasID)
  precondition(stretched.objects.last!.frame.width > image.frame.width + 12
    && stretched.objects.last!.frame.height == image.frame.height, "Image stretches horizontally without changing height")
  let imageFile = library.appendingPathComponent("source.png")
  try png.write(to: imageFile)
  boardPasteboard.clearContents()
  precondition(boardPasteboard.writeObjects([imageFile as NSURL]))
  precondition(board.pasteImage(from: boardPasteboard))
  try fm.removeItem(at: imageFile)
  let durable = try store.load(canvasID)
  precondition(durable.objects.filter { $0.kind == .image }.count == 2
    && durable.objects.compactMap(\.imageID).allSatisfy { store.loadImage($0) != nil })
  surface.undoManager?.undo()
  surface.undoManager?.undo()
  surface.undoManager?.undo()
  let restoredBeforeImages = try store.load(canvasID)
  precondition(restoredBeforeImages == before)
  boardPasteboard.clearContents()
  precondition(boardPasteboard.setData(png, forType: .png))
  precondition(board.pasteImage(from: boardPasteboard))
  let newlyPasted = try store.load(canvasID).objects.last!
  let target = CGPoint(x: 405, y: 200)
  mouse(.leftMouseDown, newlyPasted.frame.midX, newlyPasted.frame.midY)
  mouse(.leftMouseDragged, target.x, target.y)
  mouse(.leftMouseUp, target.x, target.y)
  let placed = try store.load(canvasID)
  let placedImage = placed.objects.last!
  let center = CGPoint(x: placedImage.frame.midX, y: placedImage.frame.midY)
  tool(.lock)
  let lockControl = board.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }.first {
    $0.identifier?.rawValue == "canvasContextualLock"
  }!
  precondition(lockControl.superview?.isHidden == false && lockControl.bounds.width <= 26)
  precondition(lockControl.toolTip == nil && lockControl.accessibilityLabel() == "Закрепить")
  lockControl.performClick(nil)
  precondition(lockControl.toolTip == nil && lockControl.accessibilityLabel() == "Снять замок")
  let locked = try store.load(canvasID)
  precondition(locked.objects.last!.isLocked)
  tool(.select)
  mouse(.leftMouseDown, center.x, center.y)
  mouse(.leftMouseDragged, center.x + 23, center.y + 12)
  mouse(.leftMouseUp, center.x + 23, center.y + 12)
  surface.tryToPerform(#selector(NSResponder.deleteBackward(_:)), with: nil)
  let afterLockedGesture = try store.load(canvasID)
  precondition(lockControl.superview?.isHidden == false && lockControl.toolTip == nil && lockControl.accessibilityLabel() == "Снять замок")
  precondition(afterLockedGesture == locked, "Normal selection, drag and delete ignore locked images")
  tool(.lock)
  mouse(.leftMouseDown, center.x, center.y)
  mouse(.leftMouseUp, center.x, center.y)
  mouse(.leftMouseDown, 54, 100, flags: [.shift])
  mouse(.leftMouseUp, 54, 100, flags: [.shift])
  precondition(!board.applyLockSelection() && lockControl.superview?.isHidden == true,
               "Mixed locked/unlocked selection does not show a toggle")
  mouse(.leftMouseDown, center.x, center.y)
  mouse(.leftMouseUp, center.x, center.y)
  precondition(board.applyLockSelection())
  let unlocked = try store.load(canvasID)
  precondition(!unlocked.objects.last!.isLocked)
  for _ in 0..<4 { surface.undoManager?.undo() }
  let restoredBeforeLock = try store.load(canvasID)
  precondition(restoredBeforeLock == before)
  // Seed the same selection with the pointer before using each non-pointer tool.
  // Delete is an observable check for stale selection, not an internal state inspection.
  func selectExistingStroke() {
    tool(.select)
    mouse(.leftMouseDown, 54, 100)
    mouse(.leftMouseUp, 54, 100)
  }
  func assertNoStaleSelection(_ action: String) throws {
    let beforeDelete = try store.load(canvasID)
    surface.tryToPerform(#selector(NSResponder.deleteBackward(_:)), with: nil)
    let afterDelete = try store.load(canvasID)
    precondition(afterDelete == beforeDelete, "Outside action should clear selection: " + action)
  }
  for action: FreeCanvasShortcut in [.eraser, .lasso, .hand, .lock, .shape, .text, .pen] {
    selectExistingStroke()
    tool(action)
    mouse(.leftMouseDown, 375, 185)
    mouse(.leftMouseUp, 375, 185)
    if action == .text {
      precondition(surface.subviews.contains { $0 is NSTextView }, "Outside click still starts a text block")
      board.finishEditing() // Empty drafts must not change the document.
    }
    let afterAction = try store.load(canvasID)
    if action == .pen {
      precondition(afterAction.objects.count == before.objects.count + 1
        && afterAction.objects.last?.points.first == CGPoint(x: 375, y: 185),
        "Deselecting must not swallow the pen's first point")
    } else {
      precondition(afterAction == before, "Clicking outside should not change objects: " + action.rawValue)
    }
    try assertNoStaleSelection(action.rawValue)
    if action == .pen {
      surface.undoManager?.undo()
      let afterUndo = try store.load(canvasID)
      precondition(afterUndo == before, "Stroke remains one undo operation")
    }
  }
  selectExistingStroke()
  tool(.hand)
  mouse(.leftMouseDown, 375, 185)
  mouse(.leftMouseDragged, 385, 193)
  mouse(.leftMouseUp, 385, 193)
  let handViewport = try JSONDecoder().decode(FreeCanvasViewport.self, from: defaults.data(forKey: viewportPref)!)
  precondition(handViewport.offset == CGPoint(x: 10, y: 8))
  mouse(.leftMouseDown, 385, 193)
  mouse(.leftMouseDragged, 375, 185)
  mouse(.leftMouseUp, 375, 185)
  surface.tryToPerform(#selector(NSResponder.deleteBackward(_:)), with: nil)
  let handAfterDelete = try store.load(canvasID)
  precondition(handAfterDelete.objects.count == before.objects.count - 1, "An actual pan preserves selection")
  surface.undoManager?.undo()
  selectExistingStroke()
  tool(.pen)
  surface.keyDown(with: space(.keyDown))
  mouse(.leftMouseDown, 375, 185)
  mouse(.leftMouseUp, 375, 185)
  surface.keyUp(with: space(.keyUp))
  try assertNoStaleSelection("Ладонь по пробелу")
  func findButton(_ id: String, in view: NSView) -> NSButton? {
    if let button = view as? NSButton, button.identifier?.rawValue == id { return button }
    return view.subviews.lazy.compactMap { findButton(id, in: $0) }.first
  }
  // The key event carries the active Cyrillic layout, while tools use the
  // physical Latin binding unless the user assigned the Cyrillic key itself.
  if let code = (UInt32(0)...UInt32(127)).first(where: { NotesApp.shortcutCharacter(keyCode: $0) == "p" }) {
    let cyrillic = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
      timestamp: 0, windowNumber: notes.window.windowNumber, context: nil,
      characters: "з", charactersIgnoringModifiers: "з", isARepeat: false, keyCode: UInt16(code))!
    surface.keyDown(with: cyrillic)
    precondition(findButton("pen", in: board)?.accessibilityValue() as? String == "Выбран",
                 "Canvas tool bindings also work on the Cyrillic layout")
  }

  let clipboardOriginal = try store.load(canvasID)
  surface.tryToPerform(#selector(NSResponder.selectAll(_:)), with: nil)
  let staleFinderItem = NSPasteboardItem()
  precondition(staleFinderItem.setString(URL(fileURLWithPath: "/Applications/SimpleNotes.app").absoluteString, forType: .fileURL))
  precondition(staleFinderItem.setData(png, forType: .png))
  boardPasteboard.clearContents()
  precondition(boardPasteboard.writeObjects([staleFinderItem]))
  precondition(!board.pasteContents(from: boardPasteboard), "Finder application icons are not images to paste")
  precondition(board.copySelection(to: boardPasteboard), "Copy replaces stale Finder data")
  precondition(boardPasteboard.availableType(from: [.fileURL]) == nil)
  precondition(boardPasteboard.string(forType: .string) == "Подпись к схеме")
  precondition(board.pasteContents(from: boardPasteboard))
  let pastedSelection = try store.load(canvasID)
  precondition(pastedSelection.objects.count == 2 * clipboardOriginal.objects.count)
  precondition(Set(pastedSelection.objects.map(\.id)).count == pastedSelection.objects.count,
               "Duplicated canvas objects must have fresh IDs")
  precondition(pastedSelection.objects.filter { $0.kind == .text }.map(\.text) == ["Подпись к схеме", "Подпись к схеме"])
  surface.undoManager?.undo()
  precondition(try! store.load(canvasID) == clipboardOriginal, "Pasting a selection is one undo operation")
  boardPasteboard.clearContents()
  precondition(boardPasteboard.setString("Обычный текст\nВторая строка", forType: .string))
  precondition(board.pasteContents(from: boardPasteboard))
  let pastedText = try store.load(canvasID).objects.last
  precondition(pastedText?.kind == .text && pastedText?.text == "Обычный текст\nВторая строка")
  surface.undoManager?.undo()
  precondition(try! store.load(canvasID) == clipboardOriginal)
  print("Canvas clipboard: Cyrillic hotkeys, real selection round-trip, stale Finder data rejected, plain text")

  let saveOnCanvas = findButton("canvasSaveNote", in: board)!
  let saveCommand = notes.shortcutMenuItems["save"]!
  precondition(saveOnCanvas.image != nil && saveCommand.keyEquivalent == "s",
               "Canvas has a quiet save icon and the standard Save shortcut")
  saveOnCanvas.performClick(nil)
  precondition(board.saveStatusText == "Сохранено: Test")
  let timerDeadline = Date().addingTimeInterval(3)
  while !board.saveStatusText.isEmpty && Date() < timerDeadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.02))
  }
  precondition(board.saveStatusText.isEmpty && notes.status.stringValue.isEmpty,
               "Save confirmation disappears in both modes")
  let returnToNote = findButton("canvasReturnToNote", in: board)!
  precondition(returnToNote.image != nil && returnToNote.toolTip == nil && returnToNote.accessibilityLabel() == "К тексту")
  returnToNote.performClick(nil)
  precondition(notes.currentURL == originalURL, "Return stays in the same note")
  precondition((notes.saveNoteButton as? ModernButton)?.role == .plain &&
               notes.saveNoteButton?.imagePosition == .imageOnly)
  notes.dirty = true
  precondition(notes.status.stringValue == "Изменено · не сохранено")
  notes.dirty = false
  precondition(workspace.canvasDragHandle.isHidden)
  precondition(workspace.canvasBoard == nil && !workspace.main.body.isHidden && !workspace.main.header.isHidden && notes.editor.string == math)
  workspace.setVisible("sidebar", false)
  notes.handleHover(edge, in: outer)
  precondition(notes.pendingVisibility == true, "Edge reveal is restored when returning to the editor")
  notes.cancelSidebarHover()
  print("Free canvas runtime: View menu, text, pen, eraser, deselection, figures, image paste and resizing, lock and undo passed")

  precondition(NSApp.sendAction(canvasItem!.action!, to: canvasItem!.target, from: canvasItem))
  let reopened = try store.load(canvasID)
  precondition(workspace.canvasBoard != nil && reopened == before)
  guard let reopenedBoard = workspace.canvasBoard else { preconditionFailure("Canvas reopens") }
  reopenedBoard.dispatchZoom("zoomFit")
  let key = "freeCanvas." + canvasID.uuidString + ".viewport"
  let viewport = try JSONDecoder().decode(FreeCanvasViewport.self, from: defaults.data(forKey: key)!)
  precondition(viewport.zoom > 0 && viewport.offset != .zero && (try? store.load(canvasID)) == before,
               "Fit updates viewport not document contents")
  // The library calls openNote even while the previous note is still on its canvas.
  func waitForCanvasTransition(_ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(10)
    while !condition() && Date() < deadline {
      RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
    precondition(condition(), "The canvas-to-note transition did not settle")
  }
  notes.mode.selectedSegment = 1
  notes.changeMode()
  waitForCanvasTransition { notes.previewReady && notes.previewStatus.isHidden }
  let differentNote = library.appendingPathComponent("Следующая заметка.md")
  try "# Следующая заметка\n\nТекст без полотна".write(to: differentNote, atomically: true, encoding: .utf8)
  notes.openNote(differentNote)
  precondition(!notes.previewStatus.isHidden,
               "Switching notes from canvas must cover the stale or unpainted WebKit surface immediately")
  let expectedBackground = EditorStyle.color(notes.editorBackgroundHex)!.cgColor
  precondition(notes.previewStatus.layer?.backgroundColor == expectedBackground,
               "The cover has the destination editor's background, not a white default")
  waitForCanvasTransition { workspace.canvasBoard == nil && notes.previewStatus.isHidden }
  precondition(!workspace.main.body.isHidden && !notes.previewContainer.isHidden)
  precondition(notes.currentURL == differentNote && notes.editor.string.contains("Текст без полотна"))
  print("Canvas transition: next note's reading view is covered until WebKit paints")
  try checkLibraryTransition(notes, workspace: workspace, canvasNote: file, otherNote: differentNote)
  notes.window.orderOut(nil)
}
