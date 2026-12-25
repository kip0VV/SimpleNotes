import Cocoa

private final class RootNoteDrag: NSObject, NSDraggingInfo {
  let draggingPasteboard = NSPasteboard.withUniqueName()
  let draggingSource: Any?
  let draggingDestinationWindow: NSWindow?
  var draggingLocation = NSPoint.zero
  let draggingSourceOperationMask: NSDragOperation = .move
  let draggedImageLocation = NSPoint.zero
  let draggedImage: NSImage? = nil
  let draggingSequenceNumber = 1
  var draggingFormation: NSDraggingFormation = .none
  var animatesToDestination = false
  var numberOfValidItemsForDrop = 1
  let springLoadingHighlight: NSSpringLoadingHighlight = .none
  init(notes: NotesApp, source: URL) {
    draggingSource = notes.outline
    draggingDestinationWindow = notes.window
    super.init()
    draggingPasteboard.setString(source.path, forType: notes.noteDragType)
  }
  func slideDraggedImage(to screenPoint: NSPoint) {}
  override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
  func resetSpringLoading() {}
  func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?,
    classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
    using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

func runRootDragChecks(notes parentNotes: NotesApp, fixture: URL) throws {
  let notes = NotesApp()
  notes.window = parentNotes.window
  let savedOrder = notes.defaults.dictionary(forKey: "treeOrder")
  let preferenceKeys = ["nativeLibraryScope", "nativeLibraryCollapsedFolders", "nativeLibrarySection", "librarySort"]
  let savedPreferences = Dictionary(uniqueKeysWithValues: preferenceKeys.compactMap { key in
    notes.defaults.object(forKey: key).map { (key, $0) }
  })
  defer {
    for key in preferenceKeys {
      if let value = savedPreferences[key] { notes.defaults.set(value, forKey: key) }
      else { notes.defaults.removeObject(forKey: key) }
    }
    notes.outline.removeFromSuperview()
    if let savedOrder = savedOrder { notes.defaults.set(savedOrder, forKey: "treeOrder") }
    else { notes.defaults.removeObject(forKey: "treeOrder") }
  }
  let library = fixture.appendingPathComponent("root-drag", isDirectory: true).resolvingSymlinksInPath()
  try FileManager.default.createDirectory(at: library.appendingPathComponent("A-folder"), withIntermediateDirectories: true)
  let source = library.appendingPathComponent("Z-note.md")
  try "Keep this content".write(to: source, atomically: true, encoding: .utf8)
  notes.root = library
  notes.indexedRoot = library
  notes.currentURL = nil
  notes.dirty = false
  notes.searchField.stringValue = ""
  notes.defaults.removeObject(forKey: "treeOrder")
  var scanner = NoteIndexScanner(root: library, order: [:], cache: [:])
  notes.allNotes = try scanner.scan()
  if notes.outline.tableColumns.isEmpty {
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("notes"))
    notes.outline.addTableColumn(column)
    notes.outline.outlineTableColumn = column
  }
  notes.outline.dataSource = notes
  notes.outline.delegate = notes
  notes.outline.frame = NSRect(x: 0, y: 0, width: 280, height: 400)
  notes.window.contentView!.addSubview(notes.outline)
  notes.applySearch()
  let info = RootNoteDrag(notes: notes, source: source)
  info.draggingLocation = notes.outline.convert(NSPoint(x: 40, y: notes.outline.rect(ofRow: 0).minY), to: nil)
  precondition(notes.outlineView(notes.outline, validateDrop: info, proposedItem: nil,
                                proposedChildIndex: 0) == .move)
  precondition(notes.outlineView(notes.outline, acceptDrop: info, item: nil, childIndex: 0),
               "Root files must allow reordering without Option")
  let expected = ["Z-note.md", "A-folder"]
  precondition(notes.customOrder[""] == expected)
  precondition(notes.allNotes.map { $0.url.lastPathComponent } == expected)
  let deadline = Date().addingTimeInterval(5)
  while notes.indexQueue.operationCount > 0 && Date() < deadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.02))
  }
  RunLoop.current.run(until: Date().addingTimeInterval(0.1))
  precondition(notes.allNotes.map { $0.url.lastPathComponent } == expected,
               "Async refresh preserves new root order")
  precondition(try! String(contentsOf: source, encoding: .utf8) == "Keep this content")
  print("Root-file drop checks passed — acceptance, persisted order, refresh, unchanged content")
  // Standard navigation accepts actual local drag information and routes it
  // through the existing move operation, not a second file-manipulation path.
  let nav = NativeLibraryNavigation(app: notes)
  notes.nativeLibraryNavigation = nav
  nav.isEnabledInWorkspace = true
  nav.selectScope(.all)
  notes.setLibrarySortOrder(.manual)
  let destination = library.appendingPathComponent("A-folder", isDirectory: true)
  let navigation = nav.navigationOutline
  let folderItem = (0..<navigation.numberOfRows).compactMap { row -> Any? in
    guard let view = navigation.view(atColumn: 0, row: row, makeIfNecessary: true),
      view.toolTip == "A-folder" else { return nil }
    return navigation.item(atRow: row)
  }.first!
  let canvasStore = FreeCanvasStore(root: library)
  let canvasID = try canvasStore.ensureID(for: source)
  let canvasDoc = FreeCanvasDocument(objects: [FreeCanvasObject(kind: .text,
    frame: CGRect(x: 0, y: 0, width: 40, height: 30), text: "Вымышленная диаграмма")])
  try canvasStore.save(canvasDoc, id: canvasID)
  let navigationDrag = RootNoteDrag(notes: notes, source: source)
  precondition(nav.outlineView(navigation, validateDrop: navigationDrag, proposedItem: folderItem,
    proposedChildIndex: NSOutlineViewDropOnItemIndex) == .move, "Folder target advertises a move")
  precondition(nav.outlineView(navigation, acceptDrop: navigationDrag, item: folderItem,
    childIndex: NSOutlineViewDropOnItemIndex), "Drop onto folder performs the transfer")
  let moved = destination.appendingPathComponent(source.lastPathComponent)
  precondition(!FileManager.default.fileExists(atPath: source.path) && FileManager.default.fileExists(atPath: moved.path))
  let movedBody = try String(contentsOf: moved, encoding: .utf8)
  let movedBoardID = try FreeCanvasStore.id(for: moved)
  let movedBoard = try canvasStore.load(canvasID)
  precondition(movedBody == "Keep this content" && movedBoardID == canvasID && movedBoard == canvasDoc,
    "Cross-folder transfer preserves note content and its board identity")
  try "Another note".write(to: source, atomically: true, encoding: .utf8)
  let collidingDrag = RootNoteDrag(notes: notes, source: source)
  precondition(nav.outlineView(navigation, validateDrop: collidingDrag, proposedItem: folderItem,
    proposedChildIndex: NSOutlineViewDropOnItemIndex) == [], "A collision is rejected before releasing the drag")
  let first = destination.appendingPathComponent("A-note.md")
  try "First note".write(to: first, atomically: true, encoding: .utf8)
  var scan = NoteIndexScanner(root: library, order: [:], cache: [:])
  notes.allNotes = try scan.scan()
  nav.selectScope(.folder("A-folder"))
  precondition(notes.tree.count == 2 && notes.tree[0].url == first && notes.tree[1].url == moved)
  let reorder = RootNoteDrag(notes: notes, source: moved)
  precondition(notes.validateNativeLibraryDrop(reorder, childIndex: 0) == .move)
  precondition(notes.acceptNativeLibraryDrop(reorder, childIndex: 0))
  precondition(notes.customOrder["A-folder"] == [moved.lastPathComponent, first.lastPathComponent],
    "Reordering between rows changes order only within the selected folder")
  let reorderDeadline = Date().addingTimeInterval(5)
  while notes.indexQueue.operationCount > 0 && Date() < reorderDeadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.02))
  }
  RunLoop.current.run(until: Date().addingTimeInterval(0.1))
  precondition(notes.tree.first?.url == moved && FileManager.default.fileExists(atPath: moved.path),
    "Asynchronous refresh preserves reordered rows without moving files")
  let rootItem = (0..<navigation.numberOfRows).compactMap { row -> Any? in
    guard let view = navigation.view(atColumn: 0, row: row, makeIfNecessary: true),
      view.toolTip == "" || (view as? NSTableCellView)?.textField?.stringValue == "Без папки" else { return nil }
    return navigation.item(atRow: row)
  }.first!
  let returnToRoot = RootNoteDrag(notes: notes, source: first)
  precondition(nav.outlineView(navigation, validateDrop: returnToRoot, proposedItem: rootItem,
    proposedChildIndex: NSOutlineViewDropOnItemIndex) == .move &&
    nav.outlineView(navigation, acceptDrop: returnToRoot, item: rootItem,
      childIndex: NSOutlineViewDropOnItemIndex), "The explicit root row permits returning a note to no folder")
  let rooted = library.appendingPathComponent(first.lastPathComponent)
  precondition(!FileManager.default.fileExists(atPath: first.path) &&
    (try! String(contentsOf: rooted, encoding: .utf8)) == "First note", "Returning to root preserves note data")
  print("Standard drag checks passed — folder transfer, board identity, collision rejection, sibling ordering, and root return")
  // A malformed history archive must not leave the note renamed after a failed
  // transfer. Use the actual history-remap path on a synthetic note.
  let original = library.appendingPathComponent("Исходный заголовок.md")
  let target = destination.appendingPathComponent("Переименованный заголовок.md")
  let originalBody = "Исходный заголовок\n10.11.2026 12:00\nТема — Разное\n\nТекст для проверки отката."
  try originalBody.write(to: original, atomically: true, encoding: .utf8)
  let versions = library.appendingPathComponent(".simplenotes-history/versions", isDirectory: true)
  try FileManager.default.createDirectory(at: versions, withIntermediateDirectories: true)
  let malformedHistory = versions.appendingPathComponent("malformed.json")
  let malformedBytes = Data("invalid history".utf8)
  try malformedBytes.write(to: malformedHistory)
  var moveFailed = false
  do { try notes.moveEntry(original, to: target) }
  catch { moveFailed = true }
  let restoredBody = try String(contentsOf: original, encoding: .utf8)
  let preservedHistory = try Data(contentsOf: malformedHistory)
  precondition(moveFailed && restoredBody == originalBody && !FileManager.default.fileExists(atPath: target.path) &&
    preservedHistory == malformedBytes, "Failed history remap restores exact source/header and leaves history untouched")
  print("Corrupt history rollback: exact source, no unwanted destination, untouched history")
}
