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
check(!app.mapNavigationControlsEnabled, "ordinary library navigation does not reveal map history controls before map use")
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
// Document deletion uses the real menu/alert and guarded app transaction.
// The sole filesystem side effect is redirected into a private fixture folder.
let privateTrash = parent.appendingPathComponent("SyntheticTrash", isDirectory: true)
try manager.createDirectory(at: privateTrash, withIntermediateDirectories: true)
var allowedTrashRoots = [root.resolvingSymlinksInPath().path]
var trashedURLs: [URL] = []
let fixtureMover: (URL) throws -> Void = { url in
  precondition(allowedTrashRoots.contains { url.resolvingSymlinksInPath().path.hasPrefix($0 + "/") },
    "Refusing to trash anything outside synthetic libraries")
  let destination = privateTrash.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
  try manager.moveItem(at: url, to: destination)
  trashedURLs.append(url.standardizedFileURL)
}
app.moveLibraryItemToTrash = fixtureMover
func answerTrashAlerts(_ expected: [String], while action: () -> Void) {
  var answered = 0
  var done = false
  let deadline = Date().addingTimeInterval(6)
  func respond() {
    guard !done else { return }
    if Date() > deadline {
      if NSApp.modalWindow != nil { NSApp.abortModal() }
      return
    }
    if answered < expected.count, let modal = NSApp.modalWindow, let content = modal.contentView {
      let buttons = descendants(content).compactMap { $0 as? NSButton }
      let wanted = expected[answered]
      let button = wanted == "<error>" ? buttons.first(where: { ["OK", "ОК", "Хорошо"].contains($0.title) })
        : buttons.first(where: { $0.title == wanted })
      if let button {
        answered += 1
        button.performClick(nil)
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now()+0.08, execute: respond)
  }
  DispatchQueue.main.asyncAfter(deadline: .now()+0.08, execute: respond)
  action()
  done = true
  check(answered == expected.count, "Actual trash alert sequence: " + expected.joined(separator: " → "))
}
func trashMenuAction(_ url: URL, answers: [String]) {
  let item = NSMenuItem(title: "Переместить в Корзину…", action: #selector(NotesApp.contextTrash(_:)), keyEquivalent: "")
  item.target = app
  item.representedObject = ["path": app.relativePath(url)]
  answerTrashAlerts(answers) {
    check(NSApp.sendAction(item.action!, to: app, from: item), "Real trash menu action dispatched")
  }
}
func makeText(_ folder: URL, _ title: String, _ body: String, id: UUID? = nil) throws -> URL {
  let url = folder.appendingPathComponent(title + ".md")
  let raw = try id.map { try NoteLinkIdentity.attach($0, to: body) } ?? body
  try raw.write(to: url, atomically: true, encoding: .utf8)
  return url
}
func makeBoard(_ folder: URL, _ title: String) throws -> URL {
  let url = folder.appendingPathComponent(title + ".md")
  try NoteLinkIdentity.attachBoard(UUID(), to: "").write(to: url, atomically: true, encoding: .utf8)
  let store = FreeCanvasStore(root: app.root)
  let id = try store.ensureID(for: url)
  try store.save(FreeCanvasDocument(objects: [FreeCanvasObject(kind: .text,
    frame: CGRect(x: 0, y: 0, width: 40, height: 30), text: "Synthetic board")]), id: id)
  return url
}
// Prior tests are finished; only this synthetic fixture's unsaved buffer is
// reset, without rewriting it, before creating deletion scenarios.
app.dirty = false
let previousDelete = try makeText(root, "ZZ-Delete-Previous", "previous note")
let currentDelete = try makeText(root, "ZZ-Delete-Current", "current note", id: UUID())
app.refreshAfterFileOperation()
wait("deletion fixtures indexed") { node(previousDelete) != nil && node(currentDelete) != nil }
app.openNote(previousDelete); app.openNote(currentDelete)
check(app.currentURL == currentDelete && app.mapBackHistory.last?.path == previousDelete, "ordinary navigation records exact previous document")
trashMenuAction(currentDelete, answers: ["В Корзину"])
check(app.currentURL == previousDelete && !manager.fileExists(atPath: currentDelete.path), "successful text trash returns through previous navigation history")
check(trashedURLs.contains(currentDelete) && app.loadedContent == "previous note", "mover and live editor now refer to correct surviving document")
check(!app.mapBackHistory.contains(where: { $0.path == currentDelete }) && !app.mapForwardHistory.contains(where: { $0.path == currentDelete }), "deleted paths cannot remain in history")
check(node(currentDelete) == nil, "deleted row removed immediately rather than awaiting background scan")

app.editor.setSelectedRange(NSRange(location: (app.editor.string as NSString).length, length: 0))
app.editor.insertText(" + draft to retain", replacementRange: app.editor.selectedRange())
let deletionDraft = app.editor.string
let delayed = Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { _ in }
app.quickSaveTimer = delayed
let initialMoves = trashedURLs.count
trashMenuAction(previousDelete, answers: ["Отмена"])
check(trashedURLs.count == initialMoves && app.currentURL == previousDelete && app.dirty &&
  app.editor.string == deletionDraft && app.quickSaveTimer === delayed && delayed.isValid,
  "cancel preserves current URL, dirty editor, timer and filesystem")
app.moveLibraryItemToTrash = { _ in throw NSError(domain: "SyntheticTrash", code: 7, userInfo: [NSLocalizedDescriptionKey: "injected move failure"]) }
trashMenuAction(previousDelete, answers: ["В Корзину", "Не сохранять", "<error>"])
check(app.currentURL == previousDelete && app.dirty && app.editor.string == deletionDraft &&
  app.quickSaveTimer === delayed && delayed.isValid && manager.fileExists(atPath: previousDelete.path),
  "failed move preserves unsaved draft, open reference, delayed timer and original file")
app.moveLibraryItemToTrash = fixtureMover
app.saveInProgress = true
check(!app.trashLibraryEntry(previousDelete, confirm: false) && trashedURLs.count == initialMoves &&
  app.currentURL == previousDelete, "in-flight asynchronous save blocks trash without side effects")
app.saveInProgress = false
trashMenuAction(previousDelete, answers: ["В Корзину", "Не сохранять"])
check(!manager.fileExists(atPath: previousDelete.path) && app.currentURL != previousDelete &&
  app.quickSaveTimer == nil && !delayed.isValid && defaults.string(forKey: "draftPath") != previousDelete.path,
  "successful dirty discard trash cancels delayed save and clears persisted deleted draft reference")

let deleteFiltered = root.appendingPathComponent("DeleteFiltered", isDirectory: true)
try manager.createDirectory(at: deleteFiltered, withIntermediateDirectories: true)
let matchA = try makeText(deleteFiltered, "Match-A", "DELETE-FILTER-TOKEN alpha")
let matchB = try makeText(deleteFiltered, "Match-B", "DELETE-FILTER-TOKEN beta")
let matchC = try makeText(deleteFiltered, "Match-C", "DELETE-FILTER-TOKEN gamma")
let solo = try makeText(deleteFiltered, "Only-Filtered-Note", "ONLY-DELETE-TOKEN")
app.refreshAfterFileOperation()
wait("filtered deletion fixtures indexed") { app.findNode(solo, in: app.allNotes) != nil }
app.setLibrarySortOrder(.title)
nav.selectScope(.folder("DeleteFiltered"))
app.searchField.stringValue = "DELETE-FILTER-TOKEN"; app.applySearch()
app.openNote(matchB)
check(paths(app.tree) == ["DeleteFiltered/Match-A.md", "DeleteFiltered/Match-B.md", "DeleteFiltered/Match-C.md"], "actual search filter selects three text neighbors")
trashMenuAction(matchB, answers: ["В Корзину"])
check(app.currentURL == matchA && app.searchQuery == "DELETE-FILTER-TOKEN" && nav.scope == .folder("DeleteFiltered"),
  "history outside active scope ignored; previous visible neighbor opens and filter stays intact")
check(manager.fileExists(atPath: matchC.path), "next neighbor remains untouched")
app.searchField.stringValue = "ONLY-DELETE-TOKEN"; app.applySearch()
app.openNote(solo)
let fileCountBeforeEmpty = leaves(app.allNotes).count
trashMenuAction(solo, answers: ["В Корзину"])
check(app.currentURL == nil && app.loadedContent == nil && app.editor.string.isEmpty && !app.dirty &&
  app.floatingWorkspace?.isEmptyNoteScopeVisible == true, "last filtered text document leaves explicit empty surface and no draft")
check(app.searchQuery == "ONLY-DELETE-TOKEN" && nav.scope == .folder("DeleteFiltered"), "empty filtered state preserves current query and scope")
check(!app.saveCurrent(), "save on empty text surface cannot create an automatic file")
app.saveNote()
wait("async refresh preserves empty text surface") {
  app.findNode(solo, in: app.allNotes) == nil && app.floatingWorkspace?.isEmptyNoteScopeVisible == true
}
check(leaves(app.allNotes).count == fileCountBeforeEmpty - 1, "deleting last filtered note creates no replacement file")
let emptyCreate = descendants(app.window.contentView!).compactMap { $0 as? NSButton }.first {
  $0.identifier?.rawValue == "emptyNoteCreate" && !$0.isHiddenOrHasHiddenAncestor
}
check(emptyCreate != nil && emptyCreate?.isEnabled == true, "actual empty note Create button available")
emptyCreate?.performClick(nil)
check(app.floatingWorkspace?.isEmptyNoteScopeVisible == false && app.currentURL == nil && !app.editor.isHiddenOrHasHiddenAncestor,
  "explicit Create removes placeholder before editing")
app.titleField.stringValue = "Explicit-Created"
app.editor.string = "This was explicitly created"
app.dirty = true
check(app.saveCurrent(), "explicit new note can be saved normally")
let createdAfterEmpty = app.currentURL!
check((try? String(contentsOf: createdAfterEmpty, encoding: .utf8))?.contains("This was explicitly created") == true,
  "explicit Create writes only deliberate user content")
nav.selectScope(.all)
app.openNote(matchC)
check(app.currentURL == matchC && app.floatingWorkspace?.isEmptyDocumentScopeVisible == false,
  "another ordinary scope/document opens after empty-state creation")

let deleteBundle = root.appendingPathComponent("DeleteBundle", isDirectory: true)
try manager.createDirectory(at: deleteBundle, withIntermediateDirectories: true)
let childDelete = try makeText(deleteBundle, "Inside", "inside folder", id: UUID())
app.refreshAfterFileOperation()
wait("folder trash fixture indexed") { node(childDelete) != nil }
app.openNote(matchC); app.openNote(childDelete)
trashMenuAction(deleteBundle, answers: ["В Корзину"])
check(!manager.fileExists(atPath: deleteBundle.path) && app.currentURL == matchC &&
  !app.mapBackHistory.contains(where: { $0.path.path.hasPrefix(deleteBundle.path + "/") }),
  "folder containing current note moves as one entry and previous available note opens")

// Separate synthetic library with exactly two boards; no user app-group access.
let boardFixture = parent.appendingPathComponent("DeleteBoardsLibrary", isDirectory: true)
try manager.createDirectory(at: boardFixture, withIntermediateDirectories: true)
allowedTrashRoots.append(boardFixture.resolvingSymlinksInPath().path)
precondition(!WidgetBoardBridge.available, "Refusing fixture library switch with live widget bridge")
check(app.switchLibrary(to: boardFixture), "actual guarded library switch to isolated board fixture")
let deleteBoardA = try makeBoard(boardFixture, "Board-A")
let deleteBoardB = try makeBoard(boardFixture, "Board-B")
let preservedBoardID = try FreeCanvasStore.id(for: deleteBoardA)!
let preservedBoard = try FreeCanvasStore(root: boardFixture).load(preservedBoardID)
app.refreshAfterFileOperation()
wait("two pure boards indexed") { app.findNode(deleteBoardB, in: app.allNotes)?.documentKind == .board }
app.showBoardsFromLibrary()
app.openNote(deleteBoardA); app.openNote(deleteBoardB)
check(app.currentURL == deleteBoardB && app.currentDocumentKind == .board && app.floatingWorkspace?.canvasBoard != nil,
  "actual board editor open before trash")
trashMenuAction(deleteBoardB, answers: ["В Корзину"])
check(app.currentURL == deleteBoardA && app.currentDocumentKind == .board &&
  app.floatingWorkspace?.canvasBoardID == preservedBoardID && !manager.fileExists(atPath: deleteBoardB.path),
  "board trash restores previous actual board through history")
check((try? FreeCanvasStore(root: boardFixture).load(preservedBoardID)) == preservedBoard,
  "surviving board canvas data unchanged")
trashMenuAction(deleteBoardA, answers: ["В Корзину"])
check(app.currentURL == nil && app.loadedContent == nil && app.floatingWorkspace?.isEmptyBoardScopeVisible == true &&
  app.floatingWorkspace?.canvasBoard == nil && nav.scope == .boards, "last board deletion leaves empty board surface, not new board")
check(!app.saveCurrent(), "Save cannot create a board from empty board scope")
app.saveNote()
wait("async scan retains genuinely empty board fixture") {
  leaves(app.allNotes).isEmpty && app.floatingWorkspace?.isEmptyBoardScopeVisible == true
}
check((try? orderedNoteEntries(in: boardFixture, root: boardFixture, order: [:]).count) == 0,
  "no automatic markdown or board document created")
// An empty Boards browser can also cover an existing unsaved note. Unlike
// the genuine post-deletion empty state it retains the editor and canLeaveNote
// must honor its explicit Save action before creating the first Board.
let retainedNote = try makeText(boardFixture, "Retained-Note", "original body")
app.refreshAfterFileOperation()
wait("retained note indexed in empty Boards fixture") { app.findNode(retainedNote, in: app.allNotes) != nil }
app.openNote(retainedNote)
app.editor.setSelectedRange(NSRange(location: (app.editor.string as NSString).length, length: 0))
app.editor.insertText(" + retained edit", replacementRange: app.editor.selectedRange())
check(app.dirty && app.currentURL == retainedNote, "existing note has actual unsaved text")
app.showBoardsFromLibrary()
check(app.floatingWorkspace?.isEmptyBoardScopeVisible == true && app.dirty && app.currentURL == retainedNote,
  "empty Boards browser preserves dirty existing note")
func createFromEmptyBoardsSaving() {
  let create = descendants(app.window.contentView!).compactMap { $0 as? NSButton }.first {
    $0.identifier?.rawValue == "emptyBoardCreate" && !$0.isHiddenOrHasHiddenAncestor
  }
  check(create != nil && create?.isEnabled == true, "actual empty Boards Create button available")
  answerTrashAlerts(["Сохранить"]) { create?.performClick(nil) }
  check(app.currentDocumentKind == .board && app.currentURL != nil && app.floatingWorkspace?.canvasBoard != nil,
    "explicit modal Save completes and creates requested board")
}
createFromEmptyBoardsSaving()
check((try? String(contentsOf: retainedNote, encoding: .utf8)) == "original body + retained edit",
  "modal Save while empty Boards covers existing note preserves edited bytes")
if let createdBoard = app.currentURL {
  wait("explicit board indexed") { app.findNode(createdBoard, in: app.allNotes)?.documentKind == .board }
  trashMenuAction(createdBoard, answers: ["В Корзину"])
}
app.openNote(retainedNote)
app.newNote()
app.titleField.stringValue = "Retained-Draft"
app.editor.insertText("explicit draft text", replacementRange: app.editor.selectedRange())
check(app.dirty && app.currentURL == nil, "unsaved text draft has no URL")
app.showBoardsFromLibrary()
check(app.floatingWorkspace?.isEmptyBoardScopeVisible == true && app.dirty && app.currentURL == nil,
  "empty Boards browser preserves unsaved draft")
check(app.showNotesFromLibrary(scope: .all) && app.floatingWorkspace?.isEmptyDocumentScopeVisible == false &&
  app.currentURL == nil && app.dirty && app.editor.string == "explicit draft text",
  "return from empty Boards browser restores retained draft without creating a file")
app.showBoardsFromLibrary()
createFromEmptyBoardsSaving()
let savedDraft = boardFixture.appendingPathComponent("Retained-Draft.md")
check((try? String(contentsOf: savedDraft, encoding: .utf8))?.contains("explicit draft text") == true,
  "modal Save persists deliberately authored retained draft before creating board")
print("PASS LibraryTreeRevision: \(checks) checks")
