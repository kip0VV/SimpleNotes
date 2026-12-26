import Cocoa
setbuf(stdout, nil)
let application = NSApplication.shared
let domain = "io.github.kip0vv.SimpleNotes.library-tree-revision-tests"
precondition(Bundle.main.bundleIdentifier == domain)
let defaults = UserDefaults.standard
let manager = FileManager.default
var checks = 0
func check(_ result: @autoclosure () -> Bool, _ label: String, line: UInt = #line) {
  precondition(result(), "FAIL LibraryTreeRevision \(line): \(label)")
  checks += 1
  print("PASS: " + label)
}
func spin(_ duration: Double = 0.1) { RunLoop.current.run(until: Date().addingTimeInterval(duration)) }
func wait(_ label: String, _ condition: () -> Bool) {
  let deadline = Date().addingTimeInterval(8)
  while !condition() && Date() < deadline { spin() }
  check(condition(), label)
}
let parent = manager.temporaryDirectory.appendingPathComponent("LibraryTreeRevision-" + UUID().uuidString)
let root = parent.appendingPathComponent("Notes", isDirectory: true)
let folder = root.appendingPathComponent("Course", isDirectory: true)
let nested = folder.appendingPathComponent("Week", isDirectory: true)
let empty = root.appendingPathComponent("Empty", isDirectory: true)
let boardOnly = root.appendingPathComponent("BoardsOnly", isDirectory: true)
for dir in [nested, empty, boardOnly] { try manager.createDirectory(at: dir, withIntermediateDirectories: true) }
let ordinary = root.appendingPathComponent("General.md")
let text = folder.appendingPathComponent("Lecture.md")
let deep = nested.appendingPathComponent("Homework.md")
let board = folder.appendingPathComponent("Sketch.md")
let otherBoard = boardOnly.appendingPathComponent("OnlyBoard.md")
try "ordinary".write(to: ordinary, atomically: true, encoding: .utf8)
try "lecture body".write(to: text, atomically: true, encoding: .utf8)
try "unique nested needle".write(to: deep, atomically: true, encoding: .utf8)
try NoteLinkIdentity.attachBoard(UUID(), to: "").write(to: board, atomically: true, encoding: .utf8)
try NoteLinkIdentity.attachBoard(UUID(), to: "").write(to: otherBoard, atomically: true, encoding: .utf8)
defaults.removePersistentDomain(forName: domain)
defer { defaults.removePersistentDomain(forName: domain); try? manager.removeItem(at: parent) }
defaults.set(root.path, forKey: "notesDirectory")
defaults.set(true, forKey: "startupShowHome")
defaults.set(false, forKey: "notificationsEnabled")
defaults.set("dark", forKey: "appearance")
let app = NotesApp()
app.pendingRegularWindow = true
app.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
wait("native index ready") { app.isHomeVisible && app.findNode(deep, in: app.allNotes) != nil }
app.showNotesFromLibrary()
spin()
let nav = app.nativeLibraryNavigation!
let outline = app.outline
func node(_ url: URL) -> NoteNode? { app.findNode(url, in: app.tree) }
func row(_ url: URL) -> Int { node(url).map { outline.row(forItem: $0) } ?? -1 }
func leaves(_ nodes: [NoteNode]) -> [URL] { nodes.flatMap { $0.isFolder ? leaves($0.children) : [$0.url] } }
func paths(_ nodes: [NoteNode]) -> Set<String> { Set(leaves(nodes).map(app.relativePath)) }
check(nav.scope == .all && app.nativeLibraryRowsActive, "actual Notes view is All Notes")
check(paths(app.tree) == ["General.md", "Course/Lecture.md", "Course/Week/Homework.md"], "exactly three normal documents, no board or duplicate")
check(node(folder)?.children.count == 2 && node(nested)?.children.count == 1, "folder contains note and actual nested folder")
check(node(empty)?.isFolder == true && node(empty)?.children.isEmpty == true, "empty folder remains reachable")
check(node(boardOnly)?.isFolder == true && node(boardOnly)?.children.isEmpty == true, "board-only folder remains, but boards do not leak into Notes")
check(outline.level(forRow: row(deep)) == 2 && outline.level(forRow: row(text)) == 1, "actual outline shows proper depth")
check(outline.numberOfRows == 7, "seven actual unique rows without duplicate content")
app.openNote(deep)
check(app.currentURL == node(deep)?.url && outline.selectedRow == row(deep), "open nested ordinary note and synchronize its selection")
check(abs(outline.rect(ofRow: row(deep)).height - outline.rect(ofRow: row(nested)).height) <= 1, "compact aligned single-line rows")
// Exercise the actual AppKit row action and disclosure geometry at fixed width.
app.openNote(ordinary); spin()
let ordinaryContext = NSMenuItem(title: "", action: nil, keyEquivalent: "")
ordinaryContext.representedObject = ["path": "General.md"]
app.contextFavorite(ordinaryContext); spin()
func rootGeometry() -> (CGFloat, CGFloat, CGFloat) {
  outline.enclosingScrollView?.layoutSubtreeIfNeeded()
  outline.layoutSubtreeIfNeeded()
  let cell = outline.view(atColumn: 0, row: row(ordinary), makeIfNecessary: true)!
  cell.layoutSubtreeIfNeeded()
  let star = cell.subviews.compactMap { $0 as? NSButton }.first!
  return (outline.tableColumns[0].width, cell.convert(cell.bounds, to: outline).minX,
          star.convert(star.bounds, to: outline).maxX)
}
let initialGeometry = rootGeometry()
func clickFolderRow(_ url: URL, disclosure: Bool = false) {
  let index = row(url)
  let rect = disclosure ? outline.frameOfOutlineCell(atRow: index) : outline.frameOfCell(atColumn: 0, row: index)
  app.activateLibraryRow(index, disclosurePoint: NSPoint(x: rect.midX, y: rect.midY))
  spin()
}
clickFolderRow(folder)
check(!outline.isItemExpanded(node(folder)!), "folder body row action collapses the native outline")
let collapsedGeometry = rootGeometry()
check(abs(initialGeometry.0-collapsedGeometry.0)<0.5 && abs(initialGeometry.1-collapsedGeometry.1)<0.5 && abs(initialGeometry.2-collapsedGeometry.2)<0.5, "collapse preserves note column and favorite-star positions")
check(app.currentURL == node(ordinary)?.url && outline.selectedRow == row(ordinary), "folder body action keeps active note highlighted")
clickFolderRow(folder)
check(outline.isItemExpanded(node(folder)!) && row(deep)>=0, "folder body row action expands and restores descendants")
let expandedGeometry = rootGeometry()
check(abs(initialGeometry.0-expandedGeometry.0)<0.5 && abs(initialGeometry.2-expandedGeometry.2)<0.5, "expansion preserves column width and favorite position")
clickFolderRow(folder, disclosure: true)
check(outline.isItemExpanded(node(folder)!), "row action leaves native disclosure alone")
outline.collapseItem(node(folder)!); spin()
clickFolderRow(folder, disclosure: true)
check(!outline.isItemExpanded(node(folder)!), "collapsed native disclosure is not toggled by row action")
outline.expandItem(node(folder)!); spin()
app.contextFavorite(ordinaryContext); spin()
app.openNote(deep); spin()
outline.collapseItem(node(folder)!)
spin()
check(row(deep) < 0 && defaults.stringArray(forKey: "collapsedFolders")?.contains("Course") == true, "collapse persists in normal Notes")
app.applySearch()
check(row(deep) < 0, "refresh keeps collapsed parent")
app.searchField.stringValue = "unique nested"
app.applySearch()
check(paths(app.tree) == ["Course/Week/Homework.md"] && row(deep) >= 0, "search keeps only matching note's ancestor chain and expands it")
check(app.searchStatus.stringValue.contains("1"), "search reports one actual matching document")
check(defaults.stringArray(forKey: "collapsedFolders")?.contains("Course") == true, "search expansion does not overwrite preference")
outline.deselectAll(nil)
let editor = NSTextView()
check(app.handleNativeLibrarySearchCommand(#selector(NSResponder.moveDown(_:)), editor: editor), "actual keyboard search command handled")
check(outline.selectedRow == row(deep), "keyboard skips folder ancestors and selects only result")
app.searchField.stringValue = "OnlyBoard"
app.applySearch()
check(app.tree.isEmpty, "search cannot match pure boards in Notes")
app.searchField.stringValue = ""
app.applySearch()
check(row(deep) < 0, "clearing query restores collapsed state")
outline.expandItem(node(folder)!)
check(row(deep) >= 0, "expanding restores nested row")
nav.selectScope(.folder("Course"))
check(paths(app.tree) == ["Course/Lecture.md","Course/Week/Homework.md"], "folder-specific scope remains hierarchical")
nav.selectScope(.folder(""))
check(paths(app.tree) == ["General.md"] && app.tree.count == 1, "Без папки means only immediate root notes")
nav.selectScope(.all)
let context = NSMenuItem(title: "", action: nil, keyEquivalent: "")
context.representedObject = ["path": "Course/Week/Homework.md"]
app.contextFavorite(context)
nav.selectScope(.favorites)
check(app.tree.count == 1 && app.tree.first?.url == deep, "favorites remains a separate flat list")
nav.selectScope(.recent)
check(app.tree.allSatisfy { !$0.isFolder } && app.tree.contains { $0.url == deep }, "recent stays a separate flat list")
nav.selectScope(.boards)
check(paths(app.tree) == ["Course/Sketch.md","BoardsOnly/OnlyBoard.md"], "Boards remains standalone and board-only")
nav.selectScope(.all)
outline.collapseItem(node(folder)!)
let renamed = root.appendingPathComponent("Study", isDirectory: true)
try app.moveEntry(folder, to: renamed)
wait("rename refreshes actual tree") { node(renamed) != nil && node(folder) == nil }
check(defaults.stringArray(forKey: "collapsedFolders")?.contains("Study") == true, "rename remaps collapsed path")
let moved = empty.appendingPathComponent("Study", isDirectory: true)
try app.moveEntry(renamed, to: moved)
wait("move refreshes actual tree") { node(moved) != nil && node(renamed) == nil }
check(defaults.stringArray(forKey: "collapsedFolders")?.contains("Empty/Study") == true, "move remaps collapsed path")
let created = moved.appendingPathComponent("NewFolder", isDirectory: true)
try manager.createDirectory(at: created, withIntermediateDirectories: false)
app.refreshAfterFileOperation()
wait("new folder appears in same hierarchy") { node(created)?.isFolder == true }
outline.expandItem(node(moved)!)
let movedDeep = moved.appendingPathComponent("Week/Homework.md")
app.openNote(movedDeep)
check(app.currentURL?.path == movedDeep.path && row(movedDeep) == outline.selectedRow, "moved nested note selectable from tree")
check((try? String(contentsOf: movedDeep, encoding: .utf8)) == "unique nested needle", "note body untouched by rename/move")
check(app.isFavorite(movedDeep), "favorite remaps through parent rename and move")
func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
func revealLibraryIfNeeded() {
  let ws = app.floatingWorkspace!
  if ws.sidebar.isHidden {
    let controls = app.window.titlebarAccessoryViewControllers.flatMap { descendants($0.view) }
      + (app.window.contentView.map(descendants) ?? [])
    guard let button = controls.compactMap({ $0 as? NSButton }).first(where: {
      $0.identifier?.rawValue == "standardListToggle" && !$0.isHiddenOrHasHiddenAncestor
    }) else { preconditionFailure("Missing actual library titlebar control") }
    button.performClick(nil)
    spin()
  }
  check(!ws.sidebar.isHidden && !outline.isHiddenOrHasHiddenAncestor, "actual library remains visible after explicit toggle")
  let cell = outline.view(atColumn: 0, row: row(movedDeep), makeIfNecessary: true)!
  let stars = descendants(cell).compactMap { $0 as? NSButton }.filter { $0.identifier?.rawValue == app.relativePath(movedDeep) }
  check(stars.count == 1 && !stars[0].isHiddenOrHasHiddenAncestor, "favorite star is present in nested row")
  let frame = stars[0].convert(stars[0].bounds, to: cell)
  check(frame.minX >= 0 && frame.maxX <= cell.bounds.maxX - 10, "favorite star respects real trailing inset")
}
for width in [940.0, 640.0] {
app.window.setContentSize(NSSize(width: width, height: 640))
for theme in ["dark","light"] {
  defaults.set(theme, forKey: "appearance")
  app.applyTheme()
  spin()
  revealLibraryIfNeeded()
  check(outline.numberOfRows >= 7, "tree remains available in \(theme) theme")
  if let output = ProcessInfo.processInfo.environment["LIBRARY_TREE_SNAPSHOTS"],let content = app.window.contentView {
    content.layoutSubtreeIfNeeded(); content.displayIfNeeded()
    let rep = content.bitmapImageRepForCachingDisplay(in:content.bounds)!
    content.cacheDisplay(in:content.bounds,to:rep)
    try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:output).appendingPathComponent("library-tree-\(theme)-\(Int(width)).png"))
  }
}
}
// Use the very same NSMenu and delegate that the outline's rightMouseDown
// builds. Prefer testing the contextual document while another is selected.
app.window.setContentSize(NSSize(width:1120,height:740))
app.showNotesFromLibrary();spin()
app.openNote(movedDeep);spin()
let noteBefore = app.editor.string, activeBefore = app.currentURL
let originalBoardBytes = try Data(contentsOf: otherBoard)
let documentCount = leaves(app.allNotes).count
func graphSubmenu(_ url: URL) -> NSMenu? {
  guard row(url) >= 0 else { preconditionFailure("No actual outline row: " + url.path) }
  let menu = outline.menu!
  // keyboardContextURL is the actual keyboard-context counterpart of the
  // clicked-row override; both feed the same delegate and representedObject.
  app.keyboardContextURL = url
  menu.delegate?.menuNeedsUpdate?(menu)
  app.keyboardContextURL = nil
  return menu.items.first(where: { $0.title == "В граф связей…" })?.submenu
}
func invokeGraphChoice(_ item: NSMenuItem) {
  check(NSApp.sendAction(item.action!, to: item.target, from: item), "actual contextual menu action dispatched")
  spin()
}
func captureGraph(_ name: String) throws {
  guard let output=ProcessInfo.processInfo.environment["LIBRARY_TREE_SNAPSHOTS"],let content=app.window.contentView else {return}
  content.layoutSubtreeIfNeeded(); content.displayIfNeeded()
  let rep=content.bitmapImageRepForCachingDisplay(in:content.bounds)!
  content.cacheDisplay(in:content.bounds,to:rep)
  try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:output).appendingPathComponent(name))
}
check(graphSubmenu(moved) == nil,"folder context omits graph document command")
let newChoice=graphSubmenu(ordinary)!.items.first(where:{$0.title=="Новая карта…"})!
check(newChoice.representedObject as? [String:String] == ["path":"General.md","library":app.root.path,"map":"new"],
  "contextual graph action targets clicked document, not open editor")
var named=false
DispatchQueue.main.asyncAfter(deadline:.now()+0.12) {
  guard let modal=NSApp.modalWindow, let content=modal.contentView,
    let field=descendants(content).compactMap({$0 as? NSTextField}).first(where:{$0.isEditable}),
    let button=descendants(content).compactMap({$0 as? NSButton}).first(where:{$0.title=="Сохранить"}) else {return}
  field.stringValue="Материалы курса";named=true;button.performClick(nil)
}
DispatchQueue.main.asyncAfter(deadline:.now()+2){if !named && NSApp.modalWindow != nil {NSApp.abortModal()}}
invokeGraphChoice(newChoice)
let workspace=app.floatingWorkspace!
wait("new named map opened full-size from library context"){workspace.isFullGraphVisible && workspace.fullGraphController?.session?.record.name=="Материалы курса"}
check(named,"native name dialog accepted")
let graph=workspace.fullGraphController!, firstRecord=graph.session!.record
let noteID=try NoteLinkIdentity.read(from:String(contentsOf:ordinary,encoding:.utf8))!
check(firstRecord.document.cards.count==1 && firstRecord.document.cards[0].noteID==noteID,"new map contains exact ordinary note, not another active document")
check(app.currentURL==activeBefore && app.editor.string==noteBefore,"opening graph preserves existing editor document and text")
try captureGraph("context-graph-new-note.png")
app.showNotesFromLibrary();spin()
let duplicateChoice=graphSubmenu(ordinary)!.items.first(where:{$0.title=="Материалы курса"})!
check(duplicateChoice.state == .on,"existing map menu marks document already present")
invokeGraphChoice(duplicateChoice)
wait("existing map reopens from note context"){workspace.isFullGraphVisible}
check(graph.session?.record==firstRecord && graph.canvas.selectedCard==firstRecord.document.cards[0].id,
  "adding same document again selects existing card, no map write or duplicate")
app.showBoardsFromLibrary();spin()
let boardChoice=graphSubmenu(otherBoard)!.items.first(where:{$0.title=="Материалы курса"})!
check(boardChoice.state == .off,"same named map offered in pure Board context")
invokeGraphChoice(boardChoice)
wait("board added to named map"){workspace.isFullGraphVisible && graph.canvas.document.cards.count==2}
let boardID=try NoteLinkIdentity.read(from:String(contentsOf:otherBoard,encoding:.utf8))!
let combined=graph.session!.record
check(Set(combined.document.cards.map(\.noteID))==Set([noteID,boardID]),"map contains actual text and pure board IDs, no mixed document conversion")
check((try? Data(contentsOf:otherBoard))==originalBoardBytes,"board document bytes untouched")
check((try? NoteLinkIdentity.displayContent(String(contentsOf:ordinary,encoding:.utf8)))=="ordinary","ordinary visible content untouched")
try captureGraph("context-graph-two-documents.png")
app.showBoardsFromLibrary();spin()
let duplicateBoard=graphSubmenu(otherBoard)!.items.first(where:{$0.title=="Материалы курса"})!
invokeGraphChoice(duplicateBoard)
check(graph.session?.record==combined,"duplicate board is idempotent as well")
app.showNotesFromLibrary();spin();app.openNote(movedDeep);spin()
let cancelSourceBytes=try Data(contentsOf:movedDeep)
let cancelChoice=graphSubmenu(movedDeep)!.items.first(where:{$0.title=="Новая карта…"})!
var cancelled=false
DispatchQueue.main.asyncAfter(deadline:.now()+0.12){
  guard let modal=NSApp.modalWindow,let content=modal.contentView,
    let button=descendants(content).compactMap({$0 as? NSButton}).first(where:{$0.title=="Отмена"}) else {return}
  cancelled=true;button.performClick(nil)
}
DispatchQueue.main.asyncAfter(deadline:.now()+2){if !cancelled && NSApp.modalWindow != nil {NSApp.abortModal()}}
invokeGraphChoice(cancelChoice)
let catalog=try ConnectionsMapStore(root:root).load().catalog
check(cancelled && !workspace.isFullGraphVisible && catalog.maps==[combined],"cancelling new map leaves existing library and map unchanged")
check((try? Data(contentsOf:movedDeep))==cancelSourceBytes,"cancelled new map assigns no document ID")
check(leaves(app.allNotes).count==documentCount,"no copied or duplicate document created by contextual graph commands")
app.showNotesFromLibrary();spin();app.openNote(movedDeep);spin()
let beforeDirtyDisk = try String(contentsOf:movedDeep,encoding:.utf8)
app.editor.setSelectedRange(NSRange(location:(app.editor.string as NSString).length,length:0))
app.editor.insertText(" + unsaved paragraph",replacementRange:app.editor.selectedRange())
let dirtyText=app.editor.string, dirtyRange=app.editor.selectedRange()
check(app.dirty && app.editor.undoManager?.canUndo==true,"dirty active document has live editor history before assignment")
let dirtyChoice=graphSubmenu(movedDeep)!.items.first(where:{$0.title=="Материалы курса"})!
invokeGraphChoice(dirtyChoice)
wait("dirty note added after safe identity assignment"){workspace.isFullGraphVisible && graph.canvas.document.cards.count==3}
check(app.currentURL==movedDeep && app.dirty && app.editor.string==dirtyText && app.editor.selectedRange()==dirtyRange && app.editor.undoManager?.canUndo==true,
  "identity allocation retains dirty buffer, selection, and undo")
let afterDirtyDisk = try String(contentsOf:movedDeep,encoding:.utf8)
let newID = try NoteLinkIdentity.read(from:afterDirtyDisk)!
check((try? NoteLinkIdentity.displayContent(afterDirtyDisk))==beforeDirtyDisk,"disk changes only by invisible new document ID; draft isn't silently saved")
let persisted = try ConnectionsMapStore(root:root).load().catalog.maps.first!
check(persisted.document.cards.contains{$0.noteID==newID} && persisted.document.cards.count==3,"new dirty-note card is persisted with assigned stable UUID")
try captureGraph("context-graph-dirty-note.png")
app.showNotesFromLibrary();spin()
check(app.currentURL==movedDeep && app.editor.string==dirtyText && app.dirty,"return to Notes restores unsaved active note")
app.editor.undoManager?.undo()
check(app.editor.string==beforeDirtyDisk,"original undo works after round-trip to graph")
// Drive the actual outline's NSDraggingInfo delegate, not a second move
// implementation. The fixture lives under the same isolated test library.
final class LibraryNoteDrag: NSObject, NSDraggingInfo {
  let draggingPasteboard = NSPasteboard.withUniqueName()
  let draggingSource: Any?
  let draggingDestinationWindow: NSWindow?
  var draggingLocation: NSPoint
  let draggingSourceOperationMask: NSDragOperation = .move
  let draggedImageLocation = NSPoint.zero
  let draggedImage: NSImage? = nil
  let draggingSequenceNumber = 1
  var draggingFormation: NSDraggingFormation = .none
  var animatesToDestination = false
  var numberOfValidItemsForDrop = 1
  let springLoadingHighlight: NSSpringLoadingHighlight = .none
  init(_ app: NotesApp, _ source: URL, at point: NSPoint) {
    draggingSource = app.outline
    draggingDestinationWindow = app.window
    draggingLocation = app.outline.convert(point, to: nil)
    super.init()
    draggingPasteboard.setString(source.path, forType: app.noteDragType)
  }
  func slideDraggedImage(to screenPoint: NSPoint) {}
  override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
  func resetSpringLoading() {}
  func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?,
    classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
    using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

let dragFolder = root.appendingPathComponent("DragCase", isDirectory: true)
let inner = dragFolder.appendingPathComponent("Inner", isDirectory: true)
try manager.createDirectory(at: inner, withIntermediateDirectories: true)
let nestedDrag = inner.appendingPathComponent("Source.md")
let containedDrag = dragFolder.appendingPathComponent("Source.md")
let rootDrag = root.appendingPathComponent("Source.md")
let dragID = UUID()
let dragBody = try NoteLinkIdentity.attach(dragID, to: "Native drag fixture; do not rewrite")
try dragBody.write(to: nestedDrag, atomically: true, encoding: .utf8)
let dragCanvasStore = FreeCanvasStore(root: root)
let dragCanvasID = try dragCanvasStore.ensureID(for: nestedDrag)
let dragCanvas = FreeCanvasDocument(objects: [FreeCanvasObject(kind: .text,
  frame: CGRect(x: 0, y: 0, width: 40, height: 30), text: "Synthetic board")])
try dragCanvasStore.save(dragCanvas, id: dragCanvasID)
app.refreshAfterFileOperation()
wait("drag fixture indexed") { app.findNode(nestedDrag, in: app.allNotes) != nil }
let starDrag = NSMenuItem(title: "", action: nil, keyEquivalent: "")
starDrag.representedObject = ["path": app.relativePath(nestedDrag)]
app.contextFavorite(starDrag)
app.window.setContentSize(NSSize(width: 940, height: 640))
app.setLibrarySortOrder(.manual)
nav.selectScope(.folder("DragCase"))
outline.expandItem(node(inner)!)
spin()
check(outline.numberOfRows == 2 && outline.level(forRow: row(nestedDrag)) == 1, "single expanded folder, child is final visible row")
func dropInfo(_ source: URL, _ pointer: NSPoint) -> LibraryNoteDrag { LibraryNoteDrag(app, source, at: pointer) }
func validate(_ info: LibraryNoteDrag, _ parent: URL?, _ index: Int) -> NSDragOperation {
  app.outlineView(outline, validateDrop: info, proposedItem: parent.flatMap(node), proposedChildIndex: index)
}
func accept(_ info: LibraryNoteDrag, _ parent: URL?, _ index: Int) -> Bool {
  app.outlineView(outline, acceptDrop: info, item: parent.flatMap(node), childIndex: index)
}
let childRect = outline.rect(ofRow: row(nestedDrag))
let gutterDrag = dropInfo(nestedDrag, NSPoint(x: 3, y: childRect.midY))
check(validate(gutterDrag, inner, 1) == .move, "left gutter resolves to displayed root even under the only expanded folder")
check(!outline.guide.isHidden && abs(outline.guide.frame.minX - outline.indentationPerLevel) < 1, "root insertion guide has root indentation")
check(accept(gutterDrag, inner, 1), "root extraction delegate accepts without Option")
wait("extraction appears as sibling of Inner") { node(containedDrag) != nil && node(nestedDrag) == nil }
check(outline.level(forRow: row(containedDrag)) == 0, "extracted note is at displayed root")

app.setLibrarySortOrder(.title)
let folderDrag = dropInfo(containedDrag, NSPoint(x: 100, y: outline.rect(ofRow: row(inner)).midY))
check(validate(folderDrag, inner, NSOutlineViewDropOnItemIndex) == .move, "drop directly on folder accepted in title sort")
check(outline.guide.isHidden, "folder center uses native highlight rather than insertion line")
check(accept(folderDrag, inner, NSOutlineViewDropOnItemIndex), "drop-on-folder moves into folder without Option")
wait("nested note restored under Inner") { node(nestedDrag) != nil && node(containedDrag) == nil }

nav.selectScope(.all)
spin()
let below = outline.rect(ofRow: outline.numberOfRows - 1).maxY + 10
let bottomDrag = dropInfo(nestedDrag, NSPoint(x: 120, y: below))
check(validate(bottomDrag, inner, 1) == .move, "blank space below visible list targets actual library root even in sorted mode")
check(!outline.guide.isHidden && abs(outline.guide.frame.minX - outline.indentationPerLevel) < 1, "below-list extraction shows root-level guide")
check(accept(bottomDrag, inner, 1), "actual library-root extraction succeeds without modifier")
wait("source at real library root") { node(rootDrag) != nil && node(nestedDrag) == nil }
check(outline.level(forRow: row(rootDrag)) == 0, "root note visible at depth zero")
check((try? String(contentsOf: rootDrag, encoding: .utf8)) == dragBody, "extracted Markdown remains byte-identical with identity")
check((try? NoteLinkIdentity.read(from: String(contentsOf: rootDrag, encoding: .utf8))) == dragID, "UUID survives both directions")
check((try? FreeCanvasStore.id(for: rootDrag)) == dragCanvasID && (try? dragCanvasStore.load(dragCanvasID)) == dragCanvas,
  "legacy drawing xattr and actual canvas document remain intact")
check(app.isFavorite(rootDrag), "favorite remains associated with moved document")

let peer = inner.appendingPathComponent("Peer.md")
let hidden = inner.appendingPathComponent("Hidden.md")
try "drag peer".write(to: peer, atomically: true, encoding: .utf8)
try NoteLinkIdentity.attachBoard(UUID(), to: "").write(to: hidden, atomically: true, encoding: .utf8)
app.refreshAfterFileOperation()
wait("target sibling indexed") { node(peer) != nil }
let between = dropInfo(rootDrag, NSPoint(x: 100, y: outline.rect(ofRow: row(peer)).minY))
check(validate(between, inner, 0) == .move, "between nested rows transfers to their parent in title sort")
check(!outline.guide.isHidden && outline.guide.frame.minX > outline.indentationPerLevel, "nested insertion guide is indented to destination level")
check(accept(between, inner, 0), "cross-parent sorted transfer accepted")
wait("sorted transfer displays inside target folder") { node(nestedDrag) != nil && node(rootDrag) == nil }
check(node(inner)?.children.map(\.url) == [peer, nestedDrag], "title sorting determines sibling order after transfer")
let nonmanual = dropInfo(nestedDrag, NSPoint(x: 100, y: outline.rect(ofRow: row(peer)).minY))
check(validate(nonmanual, inner, 0) == [] && !accept(nonmanual, inner, 0), "same-parent reorder rejected in sorted mode")

app.setLibrarySortOrder(.manual)
var manualOrder = app.customOrder
manualOrder[app.relativePath(inner)] = ["Peer.md", "Hidden.md", "Source.md"]
defaults.set(manualOrder, forKey: "treeOrder")
app.refreshTree()
wait("manual fixture order indexed") { node(inner)?.children.map(\.url) == [peer, nestedDrag] }
let reorder = dropInfo(nestedDrag, NSPoint(x: 100, y: outline.rect(ofRow: row(peer)).minY))
check(validate(reorder, inner, 0) == .move && accept(reorder, inner, 0), "manual same-parent reorder works without Option")
wait("manual row reorder visible") { node(inner)?.children.map(\.url) == [nestedDrag, peer] }
check(app.customOrder[app.relativePath(inner)] == ["Source.md", "Peer.md", "Hidden.md"], "manual reorder preserves hidden board and untouched sibling order")

try "collision remains here".write(to: rootDrag, atomically: true, encoding: .utf8)
app.refreshAfterFileOperation()
wait("collision fixture indexed") { node(rootDrag) != nil }
let collision = dropInfo(nestedDrag, NSPoint(x: 100, y: outline.rect(ofRow: row(rootDrag)).minY))
let rootAnchor = app.tree.firstIndex { $0.url == rootDrag }!
check(validate(collision, nil, rootAnchor) == [] && !accept(collision, nil, rootAnchor), "colliding filename rejected before and during actual drop")
check((try? String(contentsOf: nestedDrag, encoding: .utf8)) == dragBody &&
  (try? String(contentsOf: rootDrag, encoding: .utf8)) == "collision remains here", "collision cannot overwrite either document")
let selfDrop = dropInfo(inner, NSPoint(x: 100, y: outline.rect(ofRow: row(inner)).midY))
check(validate(selfDrop, inner, NSOutlineViewDropOnItemIndex) == [] && !accept(selfDrop, inner, NSOutlineViewDropOnItemIndex), "folder cannot be dropped onto itself")
let cycleDrop = dropInfo(dragFolder, NSPoint(x: 100, y: outline.rect(ofRow: row(inner)).midY))
check(validate(cycleDrop, inner, NSOutlineViewDropOnItemIndex) == [] && !accept(cycleDrop, inner, NSOutlineViewDropOnItemIndex), "folder cannot move into its own descendant")
app.searchField.stringValue = "Source"
app.applySearch()
check(validate(collision, nil, 0) == [] && !accept(collision, nil, 0), "active query cannot accidentally relocate a filtered result")
app.searchField.stringValue = ""
app.applySearch()
nav.selectScope(.favorites)
check(validate(collision, nil, 0) == [], "favorites flat view keeps previous non-reorder policy")
nav.selectScope(.recent)
check(validate(collision, nil, 0) == [], "recent flat view keeps previous non-reorder policy")
nav.selectScope(.all)
check((try? String(contentsOf: nestedDrag, encoding: .utf8)) == dragBody, "all no-modifier moves preserve source bytes")
print("PASS LibraryTreeRevision: \(checks) checks")
