import Cocoa
setbuf(stdout, nil)
let application = NSApplication.shared
let domain = "io.github.kip0vv.SimpleNotes.post-v4-tests"
precondition(Bundle.main.bundleIdentifier == domain)
let defaults = UserDefaults.standard, manager = FileManager.default
var checks = 0
func check(_ value: @autoclosure () throws -> Bool, _ why: String, line: UInt = #line) {
  do { guard try value() else { fatalError("FAIL PostV4 \(line): \(why)") }; checks += 1 }
  catch { fatalError("FAIL PostV4 \(line): \(why): \(error)") }
}
func spin(_ duration: Double = 0.2) { RunLoop.current.run(until: Date().addingTimeInterval(duration)) }
func waitUntil(_ why: String, timeout: Double = 5, _ predicate: () -> Bool) {
  let end = Date().addingTimeInterval(timeout)
  while !predicate() && Date() < end { spin(0.05) }
  check(predicate(), why)
}
func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
func find(_ id: String, in window: NSWindow) -> NSView? {
  let content = window.contentView.map(views) ?? []
  let title = window.titlebarAccessoryViewControllers.flatMap { views($0.view) }
  return (content + title).first { $0.identifier?.rawValue == id && !$0.isHiddenOrHasHiddenAncestor && $0.window === window }
}
func click(_ id: String, in window: NSWindow) {
  guard let button = find(id, in: window) as? NSButton else { fatalError("Missing actual native button " + id) }
  check(button.isEnabled, "Enabled action: " + id)
  button.performClick(nil); spin()
}
func chooseMenu(_ title: String) {
  let rows = NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(views)
    .compactMap { $0 as? NSButton }.filter { String(describing: type(of: $0)) == "DropdownRow" && $0.accessibilityLabel() == title }
  check(rows.count == 1 && rows[0].isEnabled, "Unique actual dropdown choice: " + title)
  rows[0].performClick(nil); spin()
}
func capture(_ window: NSWindow, _ name: String) throws {
  guard let output=ProcessInfo.processInfo.environment["POSTV4_SNAPSHOTS"],let content=window.contentView else{return}
  content.layoutSubtreeIfNeeded();content.displayIfNeeded()
  let bitmap=content.bitmapImageRepForCachingDisplay(in:content.bounds)!
  content.cacheDisplay(in:content.bounds,to:bitmap)
  let image=bitmap.cgImage!,context=CGContext(data:nil,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:0,
    space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
  window.effectiveAppearance.performAsCurrentDrawingAppearance { context.setFillColor((window.backgroundColor ?? .windowBackgroundColor).cgColor) }
  let rect=CGRect(x:0,y:0,width:image.width,height:image.height);context.fill(rect);context.draw(image,in:rect)
  let rendered=NSBitmapImageRep(cgImage:context.makeImage()!)
  try rendered.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:output).appendingPathComponent(name))
}
var proofFrame = 0
func proof(_ window:NSWindow, hold:Int=1) {
  guard let output=ProcessInfo.processInfo.environment["POSTV4_SNAPSHOTS"],
        ProcessInfo.processInfo.environment["POSTV4_RECORD"] == "1" else {return}
  let name=String(format:"proof-%05d.png",proofFrame)
  do {
    try capture(window,name)
    let root=URL(fileURLWithPath:output)
    for i in 1..<max(hold,1) {
      try manager.copyItem(at:root.appendingPathComponent(name),
        to:root.appendingPathComponent(String(format:"proof-%05d.png",proofFrame+i)))
    }
    proofFrame += max(hold,1)
  } catch { fatalError("Actual proof frame capture failed: \(error)") }
}
func mapWindows() -> [NSWindow] { NSApp.windows.filter { $0.isVisible && $0.identifier?.rawValue == "connectionsMapWindow" } }
func attachmentWindow() -> NSWindow? { NSApp.windows.first { $0.isVisible && find("attachments.list", in:$0) != nil } }
func pickerSelect(owner:NSWindow, title:String, confirm:String, cancel:Bool = false) {
  waitUntil("Actual searchable picker sheet appears") { owner.attachedSheet != nil }
  let sheet=owner.attachedSheet!
  if cancel { click("noteLinkPicker.cancel",in:sheet); waitUntil("Picker cancels") { owner.attachedSheet == nil }; return }
  let field=find("noteLinkPicker.search",in:sheet) as! NSSearchField
  field.stringValue=title
  check(NSApp.sendAction(field.action!,to:field.target,from:field),"Actual picker search action")
  spin()
  let table=find("noteLinkPicker.results",in:sheet) as! NSTableView
  check(table.numberOfRows==1,"Picker identifies exactly one target: "+title)
  table.selectRowIndexes(IndexSet(integer:0),byExtendingSelection:false)
  let insert=find("noteLinkPicker.insert",in:sheet) as! NSButton
  check(insert.title==confirm && insert.isEnabled,"Actual picker confirmation: "+confirm)
  insert.performClick(nil);waitUntil("Picker completed") {owner.attachedSheet==nil}
}
func assertMapControlGeometry(_ window:NSWindow, canvas:ConnectionsMapCanvas) {
  guard let host=window.contentView else { fatalError("Missing map host") }
  host.layoutSubtreeIfNeeded()
  let canvasInHost=canvas.convert(canvas.bounds,to:host)
  for id in ["connectionsMapPicker","connectionsMapNew","connectionsMapRename","connectionsMapNewWindow",
             "connectionsMapReload","connectionsMapExport","connectionsMapRemoveMap","connectionsMapAdd",
             "connectionsMapConnect","connectionsMapOpen","connectionsMapDelete","connectionsMapUndo",
             "connectionsMapRedo","connectionsMapZoomOut","connectionsMapZoomIn","connectionsMapFit"] {
    guard let control=find(id,in:window) else {fatalError("Missing visible map control "+id)}
    let r=control.convert(control.bounds,to:host)
    check(r.width >= 18 && r.height >= 18 && host.bounds.insetBy(dx:-1,dy:-1).contains(r) &&
          canvasInHost.intersection(r).isEmpty,"Actual map control visible in host and outside canvas: "+id)
    let hit=host.hitTest(CGPoint(x:r.midX,y:r.midY))
    check(hit === control || hit?.isDescendant(of:control)==true,"Actual map control hittable, not obscured: "+id)
  }
}
func mapController(_ window:NSWindow)->ConnectionsMapController { window.windowController as! ConnectionsMapController }
func createNamedMap(_ name: String, in window: NSWindow) {
  // Respond only to our own test process's native modal; a timeout aborts it
  // rather than hanging or pressing a button in another application.
  var confirmed = false
  DispatchQueue.main.asyncAfter(deadline: .now()+0.12) {
    guard let modal=NSApp.modalWindow,let content=modal.contentView else{return}
    let descendants=views(content)
    guard let nameField=descendants.compactMap({$0 as? NSTextField}).first(where:{$0.isEditable}),
      let submit=descendants.compactMap({$0 as? NSButton}).first(where:{$0.title=="Сохранить"}) else{return}
    nameField.stringValue=name;confirmed=true;submit.performClick(nil)
  }
  DispatchQueue.main.asyncAfter(deadline:.now()+2) { if !confirmed && NSApp.modalWindow != nil { NSApp.abortModal() } }
  click("connectionsMapNew",in:window)
  check(confirmed && mapController(window).session?.record.name==name,"Actual New Map button creates named map")
}
func gesture(_ canvas:ConnectionsMapCanvas, from:CGPoint,to:CGPoint, clickCount:Int=1) {
  guard let window=canvas.window else {fatalError("No actual map window")}
  let first=canvas.convert(from,to:nil),last=canvas.convert(to,to:nil)
  func event(_ type:NSEvent.EventType,_ p:CGPoint)->NSEvent {
    NSEvent.mouseEvent(with:type,location:p,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:clickCount,pressure:1)!
  }
  canvas.mouseDown(with:event(.leftMouseDown,first))
  if from != to {
    if ProcessInfo.processInfo.environment["POSTV4_RECORD"] == "1" {
      for step in 1...8 {
        let t=CGFloat(step)/8
        let p=CGPoint(x:first.x+(last.x-first.x)*t,y:first.y+(last.y-first.y)*t)
        canvas.mouseDragged(with:event(.leftMouseDragged,p));spin(0.015);proof(window)
      }
    } else {canvas.mouseDragged(with:event(.leftMouseDragged,last))}
  }
  canvas.mouseUp(with:event(.leftMouseUp,last));spin()
  if window.isVisible { proof(window,hold:6) }

}
func body(_ url:URL) throws->String { try NoteLinkIdentity.strip(from:String(contentsOf:url,encoding:.utf8)) }
func identity(_ url:URL)throws->UUID? { try NoteLinkIdentity.read(from:String(contentsOf:url,encoding:.utf8)) }

if CommandLine.arguments.contains("--postv4-reopen") {
  let env=ProcessInfo.processInfo.environment
  guard let path=env["POSTV4_REOPEN_ROOT"],let mapID=env["POSTV4_MAP_ID"].flatMap(UUID.init(uuidString:)),
        let sourceID=env["POSTV4_SOURCE_ID"].flatMap(UUID.init(uuidString:)),let targetID=env["POSTV4_TARGET_ID"].flatMap(UUID.init(uuidString:)),
        path.components(separatedBy:"/").contains(where:{$0.hasPrefix("PostV4Native-")}) else {fatalError("Refuse unisolated restart")}
  let root=URL(fileURLWithPath:path,isDirectory:true)
  defaults.set(root.path,forKey:"notesDirectory");defaults.set(false,forKey:"startupShowHome");defaults.set(false,forKey:"notificationsEnabled")
  let app=NotesApp();app.pendingRegularWindow=true;app.applicationDidFinishLaunching(Notification(name:NSApplication.didFinishLaunchingNotification))
  waitUntil("Fresh library graph resolves portable attachment identities") {app.noteLinkGraph?.resolve(id:sourceID) != nil && app.noteLinkGraph?.resolve(id:targetID) != nil}
  app.showNoteMap();waitUntil("Fresh map window opens") {mapWindows().count==1}
  let map=mapController(mapWindows()[0]);check(map.selectMap(mapID),"Select same persisted map on cold launch")
  let record=try ConnectionsMapStore(root:root).load().catalog.maps.first{$0.id==mapID}!
  check(map.canvas.document==record.document && map.canvas.viewport==record.document.viewport && !record.document.cards.isEmpty,"Cold window reloads exact coordinates, edges and viewport")
  let relations=try AttachmentStore(root:root).list(for:AttachmentSource(kind:.note,id:sourceID))
  check(relations.contains{$0.target==targetID},"Cold reopened portable library resolves attachment")
  map.window?.close();app.window.orderOut(nil)
  print("PASS PostV4 real cold reopen: map composition/viewport and materials persisted in \(root.lastPathComponent)")
  exit(0)
}

let parent=manager.temporaryDirectory.appendingPathComponent("PostV4Native-"+UUID().uuidString)
let fixture=parent.appendingPathComponent("Notes",isDirectory:true)
try manager.createDirectory(at:fixture,withIntermediateDirectories:true)
defaults.removePersistentDomain(forName:domain)
defer{defaults.removePersistentDomain(forName:domain);try? manager.removeItem(at:parent)}
let a=fixture.appendingPathComponent("Идеи.md"),b=fixture.appendingPathComponent("Материал.md"),c=fixture.appendingPathComponent("Набросок.md"),d=fixture.appendingPathComponent("Другая заметка.md")
let original=[a:"Первая заметка.\n\nТекст и формула $a^2$.",b:"Материал проекта.\n\n- [ ] Проверить",c:"Заметка с наброском.",d:"Обычная запись."]
for (url,text) in original {try text.write(to:url,atomically:true,encoding:.utf8)}
let sketchStore=FreeCanvasStore(root:fixture),sketchID=try sketchStore.ensureID(for:c)
try sketchStore.save(FreeCanvasDocument(objects:[FreeCanvasObject(kind:.shape,points:[CGPoint(x:10,y:20),CGPoint(x:180,y:90)],width:5,shape:.rectangle)]),id:sketchID)
let day=DateBoardCard.day(Date()),task=DayPlanTask(day:day,text:"Проверить материалы"),dateCard=DateBoardCard(day:day,text:"Задача на полотне",x:40,y:40)
defaults.set(fixture.path,forKey:"notesDirectory");defaults.set(true,forKey:"startupShowHome");defaults.set(false,forKey:"notificationsEnabled");defaults.set("dark",forKey:"appearance")
_ = try DateDayPlanStore(defaults:defaults).save([task],library:fixture)
try DateBoardStore(defaults:defaults).save([dateCard],library:fixture)
let app=NotesApp();app.pendingRegularWindow=true;app.applicationDidFinishLaunching(Notification(name:NSApplication.didFinishLaunchingNotification))
waitUntil("Home and index loaded") {app.isHomeVisible && app.noteLinkGraph?.nodes.count==4}
let main=app.window!,workspace=app.floatingWorkspace!
main.setContentSize(NSSize(width:1200,height:800));spin()
for theme in ["dark","light"] {
  defaults.set(theme,forKey:"appearance");app.applyTheme();spin()
  check(find("nativeHomeNotes",in:main) != nil && find("nativeHomeTaskBoard",in:main) != nil && find("nativeHomePlan",in:main) != nil && find("nativeHomeSketches",in:main)==nil && find("nativeHomeConnections",in:main)==nil,"Exactly three actual Home primary directions in "+theme)
  try capture(main,"postv4-home-\(theme).png");proof(main,hold:8)
}
click("nativeHomeTaskBoard",in:main)
check(!app.isHomeVisible && app.dateBoardController != nil && (workspace.standardPlanning?.section == .board || app.dateBoardController?.window?.isVisible == true) && mapWindows().isEmpty,"Task Board is existing DateBoard, not note map")
workspace.restoreStandardWorkspace();app.showHome();spin();click("nativeHomePlan",in:main)
check(!app.isHomeVisible && (workspace.standardPlanning?.section == .today || app.dateBoardController?.sharedDayPlanController().window?.isVisible == true),"Plan is existing DayPlan")
workspace.restoreStandardWorkspace();app.showHome();spin();click("nativeHomeNotes",in:main)
app.openNote(a);spin();click("libraryScopePicker",in:main);chooseMenu("Наброски")
check(app.nativeLibraryNavigation?.scope == .sketches && app.tree.count==1 && app.tree.first?.url==c && app.currentURL==a,"Sketch filter indexes only existing same-note canvas; current note retained")
check(try FreeCanvasStore.id(for:a)==nil && FreeCanvasStore.id(for:c)==sketchID,"Filtering never creates sketches")
click("libraryScopePicker",in:main);chooseMenu("Все заметки")
// Materials: actual note menu, picker cancel, then explicit add. Browse produces no UUID or data.
click("libraryListActions",in:main);chooseMenu("Материалы заметки")
waitUntil("Actual materials panel") {attachmentWindow() != nil}
var materials=attachmentWindow()!
let attachmentStore=AttachmentStore(root:fixture)
check(try identity(a)==nil && identity(b)==nil && attachmentStore.all().isEmpty,"Opening materials never assigns identifiers or writes relations")
click("attachments.add",in:materials);pickerSelect(owner:materials,title:"Материал",confirm:"Прикрепить",cancel:true)
check(try identity(a)==nil && identity(b)==nil && attachmentStore.all().isEmpty,"Cancelling picker has zero writes")
click("attachments.add",in:materials);pickerSelect(owner:materials,title:"Материал",confirm:"Прикрепить")
let aID=try identity(a)!,bID=try identity(b)!,source=AttachmentSource(kind:.note,id:aID)
waitUntil("Attachment identities indexed") {app.noteLinkGraph?.resolve(id:aID) == a && app.noteLinkGraph?.resolve(id:bID) == b}
let noteRelation=try attachmentStore.list(for:source)
check(noteRelation.count==1 && noteRelation[0].target==bID,"Explicit attach creates one stable relationship")
check(try body(a)==original[a]! && body(b)==original[b]!,"Attachment writes no Markdown body content")
try capture(materials,"postv4-note-materials.png");proof(materials,hold:12)
click("attachments.add",in:materials);pickerSelect(owner:materials,title:"Материал",confirm:"Прикрепить")
check(try attachmentStore.list(for:source).count==1,"Duplicate attachment is idempotent")
click("attachments.open",in:materials);waitUntil("Actual attachment opens exact note") {app.currentURL==b}
click("libraryListActions",in:main);chooseMenu("Материалы заметки");materials=attachmentWindow()!
let mode=find("attachments.mode",in:materials) as! NSSegmentedControl
check(mode.label(forSegment:1)=="Где используется","Usage tab replaces directional relationship labels")
mode.selectedSegment=1;check(NSApp.sendAction(mode.action!,to:mode.target,from:mode),"Actual usage mode action");spin()
let usage=find("attachments.list",in:materials) as! NSTableView
check(usage.numberOfRows==1,"Target shows note attachment usage")
try capture(materials,"postv4-where-used-note.png")
click("attachments.open",in:materials);waitUntil("Usage opens source note") {app.currentURL==a}
// Day task route is the same public production callback used by SwiftUI row.
let taskSource=AttachmentSource(kind:.dayTask,id:task.id)
app.showAttachments(for:taskSource,title:task.text,owner:main,validateSource:{
  (try? DateDayPlanStore(defaults:defaults).previewTasks(fixture).contains{$0.id==task.id}) == true
})
waitUntil("Task material panel appears") {attachmentWindow() != nil};materials=attachmentWindow()!
click("attachments.add",in:materials);pickerSelect(owner:materials,title:"Материал",confirm:"Прикрепить")
check(try attachmentStore.list(for:taskSource).first?.target==bID,"Day task materials persist by task UUID")
try capture(materials,"postv4-task-materials.png")
click("attachments.open",in:materials);waitUntil("Task attachment opens target note") {app.currentURL==b}
app.showNoteAttachments();waitUntil("Actual target usage panel") {attachmentWindow() != nil};materials=attachmentWindow()!
let taskMode=find("attachments.mode",in:materials) as! NSSegmentedControl
taskMode.selectedSegment=1;check(NSApp.sendAction(taskMode.action!,to:taskMode.target,from:taskMode),"Actual combined usage mode");spin()
check((find("attachments.list",in:materials) as? NSTableView)?.numberOfRows==2,"Usage lists both note and task relationships")
try capture(materials,"postv4-where-used-note-task.png");proof(materials,hold:12)
click("attachments.close",in:materials)
// Actual map command opens separate empty window without creating a catalog.
click("libraryListActions",in:main);chooseMenu("Карта заметок")
waitUntil("Separate map actual window") {mapWindows().count==1}
let firstWindow=mapWindows()[0],firstController=mapController(firstWindow)
let mapStore=ConnectionsMapStore(root:fixture)
check(try mapStore.load().catalog.maps.isEmpty && !manager.fileExists(atPath:mapStore.file.path),"Opening map is read only")
createNamedMap("Учёба",in:firstWindow)
let mapA=firstController.currentMapID!
click("connectionsMapAdd",in:firstWindow);pickerSelect(owner:firstWindow,title:"Идеи",confirm:"Добавить")
click("connectionsMapAdd",in:firstWindow);pickerSelect(owner:firstWindow,title:"Набросок",confirm:"Добавить")
let canvas=firstController.canvas
assertMapControlGeometry(firstWindow,canvas:canvas)
let mapFullSize=firstWindow.contentView!.bounds.size
firstWindow.setContentSize(NSSize(width:720,height:430));spin()
assertMapControlGeometry(firstWindow,canvas:canvas)
try capture(firstWindow,"postv4-map-narrow.png")
firstWindow.setContentSize(mapFullSize);spin();assertMapControlGeometry(firstWindow,canvas:canvas)
check(canvas.document.cards.count==2,"Two actual picker-added note cards");proof(firstWindow,hold:12)
let cardA=canvas.document.cards.first{$0.noteID==aID}!,cardC=canvas.document.cards.first{$0.noteID != aID}!
let initialA=canvas.cardRect(id:cardA.id)!
// First card is behind second by 24pt; click its exposed top-left area.
gesture(canvas,from:CGPoint(x:initialA.minX+12,y:initialA.minY+12),to:CGPoint(x:90,y:100))
let movedA=canvas.document.cards.first{$0.id==cardA.id}!
check(movedA.position != cardA.position,"Actual native drag persists changed card coordinates")
let rectC=canvas.cardRect(id:cardC.id)!
gesture(canvas,from:CGPoint(x:rectC.midX,y:rectC.midY),to:CGPoint(x:canvas.bounds.width*0.68,y:180))
let handleA=canvas.outHandle(id:cardA.id)!,handleC=canvas.inHandle(id:cardC.id)!
gesture(canvas,from:handleA,to:handleC)
check(canvas.document.edges.count==1 && canvas.document.edges[0].source==cardA.id && canvas.document.edges[0].target==cardC.id,"Real mouse handle drag creates directed edge")
let connected=canvas.document
click("connectionsMapUndo",in:firstWindow);check(canvas.document.edges.isEmpty,"Undo removes composition edge only")
click("connectionsMapRedo",in:firstWindow);check(canvas.document.edges==connected.edges,"Redo restores actual directed edge")
let beforeZoom=canvas.viewport;click("connectionsMapZoomIn",in:firstWindow);check(canvas.viewport.zoom>beforeZoom.zoom,"Actual zoom button updates viewport")
let beforePan=canvas.viewport;gesture(canvas,from:CGPoint(x:canvas.bounds.midX,y:canvas.bounds.maxY-20),to:CGPoint(x:canvas.bounds.midX+60,y:canvas.bounds.maxY-55))
check(canvas.viewport.offset != beforePan.offset,"Actual empty-space pan changes viewport")
let persisted=try mapStore.load().catalog.maps.first{$0.id==mapA}!
check(persisted.document==canvas.document && persisted.document.viewport==canvas.viewport,"Composition and viewport committed to portable file")
check(canvas.document.cards.allSatisfy{card in canvas.cardRect(id:card.id).map{canvas.bounds.contains($0)}==true},"Both map cards completely visible after zoom and pan")
try capture(firstWindow,"postv4-map-two-linked-cards.png");proof(firstWindow,hold:12)
defaults.set("dark",forKey:"appearance");app.applyTheme();firstWindow.close();app.showNoteMap();spin()
check(mapWindows().contains{$0===firstWindow},"Opening existing map after theme change keeps same map window")
assertMapControlGeometry(firstWindow,canvas:canvas)
try capture(firstWindow,"postv4-map-two-linked-cards-dark.png");proof(firstWindow,hold:12)
defaults.set("light",forKey:"appearance");app.applyTheme();firstWindow.close();app.showNoteMap();spin()
assertMapControlGeometry(firstWindow,canvas:canvas)

// Same note can appear independently in another named map.
createNamedMap("Вторая карта",in:firstWindow);let mapB=firstController.currentMapID!
click("connectionsMapAdd",in:firstWindow);pickerSelect(owner:firstWindow,title:"Идеи",confirm:"Добавить")
let catalog=try mapStore.load().catalog
check(mapB != mapA && catalog.maps.count==2 && catalog.maps.first{$0.id==mapA}?.document==persisted.document && catalog.maps.first{$0.id==mapB}?.document.cards.first?.noteID==aID,"Two independent maps share actual note without modifying first map")
let picker=find("connectionsMapPicker",in:firstWindow) as! NSButton
picker.performClick(nil);spin();chooseMenu("Учёба")
check(firstController.currentMapID==mapA && canvas.document==persisted.document,"Actual map picker restores exact named composition")
// Two windows on one record: actual stale drag must never overwrite other window.
click("connectionsMapNewWindow",in:firstWindow);waitUntil("Two visible windows of same map") {mapWindows().count==2}
let secondWindow=mapWindows().first{$0 !== firstWindow}!,secondController=mapController(secondWindow),secondCanvas=secondController.canvas
check(secondController.currentMapID==mapA,"Second live window edits same map identity")
firstWindow.makeKeyAndOrderFront(nil);let oldRect=canvas.cardRect(id:cardA.id)!
gesture(canvas,from:CGPoint(x:oldRect.midX,y:oldRect.midY),to:CGPoint(x:oldRect.midX+35,y:oldRect.midY+20))
let winner=try mapStore.load().catalog.maps.first{$0.id==mapA}!
secondWindow.makeKeyAndOrderFront(nil);let staleRect=secondCanvas.cardRect(id:cardA.id)!
gesture(secondCanvas,from:CGPoint(x:staleRect.midX,y:staleRect.midY),to:CGPoint(x:staleRect.midX+100,y:staleRect.midY+60))
let conflict=try mapStore.load().catalog.maps.first{$0.id==mapA}!
check(conflict==winner && (find("connectionsMapStatus",in:secondWindow) as? NSTextField)?.stringValue.contains("измен") == true,"Actual stale window CAS rejects and preserves winner")
try capture(secondWindow,"postv4-map-cas-conflict.png");proof(secondWindow,hold:16)
click("connectionsMapReload",in:secondWindow);check(secondCanvas.document==winner.document,"Reload obtains winner composition")
secondWindow.close();firstWindow.makeKeyAndOrderFront(nil);spin()
// Double click a card opens exact source file; reopening map reuses document/viewport.
let openRect=canvas.cardRect(id:cardA.id)!
gesture(canvas,from:CGPoint(x:openRect.midX,y:openRect.midY),to:CGPoint(x:openRect.midX,y:openRect.midY),clickCount:2)
waitUntil("Actual double-click opens source note") {app.currentURL==a && mapWindows().isEmpty}
app.showNoteMap();waitUntil("Reopen map") {mapWindows().count==1}
let reopened=mapController(mapWindows()[0]);check(reopened.currentMapID==mapA && reopened.canvas.document==winner.document && reopened.canvas.viewport==winner.document.viewport,"Reopening preserves stored geometry and viewport")
// Export same implementation as native SavePanel action, no user file picker.
let exported=parent.appendingPathComponent("Exported",isDirectory:true)
let exportResult=try reopened.exportMap(to:exported)
let exportCatalog=try ConnectionsMapStore(root:exported).load().catalog
check(exportCatalog.maps.count==1 && exportCatalog.maps.first?.document==winner.document && exportResult.missingNotes.isEmpty,"Map export preserves exact composition and has no missing note")
let exportedRelations=try AttachmentStore(root:exported).list(for:source)
check(exportedRelations.contains{$0.target==bID},"Map export includes selected note's attached material")
let exportedScanner=NoteIndexScanner(root:exported,order:[:],cache:[:])
var scan=exportedScanner;let nodes=try scan.scan()
let markdown=try String(contentsOf:Bundle.main.url(forResource:"markdown-it.min",withExtension:"js")!,encoding:.utf8)
let exportedGraph=try NoteLinkGraph(root:exported,nodes:nodes,markdownScript:markdown)
check(exportedGraph.resolve(id:aID) != nil && exportedGraph.resolve(id:bID) != nil,"Reimported library resolves map and material UUIDs")
let exportedCanvasNote=exportedGraph.resolve(id:cardC.noteID)!
check(try FreeCanvasStore.id(for:exportedCanvasNote)==sketchID,"Export/reimport preserves existing sketch identity")
// Actual remove card never deletes note, then undo restores composition before restart.
let reopenedCanvas=reopened.canvas;let deleteRect=reopenedCanvas.cardRect(id:cardA.id)!
gesture(reopenedCanvas,from:CGPoint(x:deleteRect.midX,y:deleteRect.midY),to:CGPoint(x:deleteRect.midX,y:deleteRect.midY))
click("connectionsMapDelete",in:mapWindows()[0]);check(reopenedCanvas.document.cards.count==1 && manager.fileExists(atPath:a.path),"Removing map card leaves actual note file")
click("connectionsMapUndo",in:mapWindows()[0]);check(reopenedCanvas.document.cards.count==2,"Undo of card removal restores composition")
reopened.window?.close();spin()
// Rename material, verify usage remains same UUID and actual editor content unchanged.
let renamed=fixture.appendingPathComponent("Переименованный материал.md");try app.moveEntry(b,to:renamed)
waitUntil("Renamed material resolved by same ID") {app.noteLinkGraph?.resolve(id:bID)==renamed}
check(try attachmentStore.list(for:source).first?.target==bID && body(renamed)==original[b]!,"Rename doesn't rewrite attachment or Markdown body")
// Whole library relocation and actual cold app reopen on exported library.
let relocation=parent.appendingPathComponent("Relocated",isDirectory:true);try manager.copyItem(at:fixture,to:relocation)
check(try AttachmentStore(root:relocation).all()==attachmentStore.all(),"Moving whole library preserves attachment records")
check(try DateDayPlanStore(defaults:defaults).previewTasks(relocation).contains{$0.id==task.id},"Moving library retains attached task identity")
let relocatedMaps=try ConnectionsMapStore(root:relocation).load().catalog
check(relocatedMaps.maps.first{$0.id==mapA}?.document==reopenedCanvas.document,"Whole library move keeps map coordinates and edges")
for root in [exported,relocation] {
  defaults.synchronize();let child=Process();child.executableURL=URL(fileURLWithPath:CommandLine.arguments[0]);child.arguments=["--postv4-reopen"]
  var env=ProcessInfo.processInfo.environment;env["POSTV4_REOPEN_ROOT"]=root.path;env["POSTV4_MAP_ID"]=mapA.uuidString;env["POSTV4_SOURCE_ID"]=aID.uuidString;env["POSTV4_TARGET_ID"]=bID.uuidString;child.environment=env
  try child.run();child.waitUntilExit();check(child.terminationStatus==0,"Actual cold application reopen of "+root.lastPathComponent)
}
defaults.set(fixture.path,forKey:"notesDirectory")
// Missing and ambiguous target never opens or silently rebinds. Remove only relationship.
app.openNote(a);spin();let rawMaterial=try String(contentsOf:renamed,encoding:.utf8)
let duplicate=fixture.appendingPathComponent("Дубликат UUID.md");try rawMaterial.write(to:duplicate,atomically:true,encoding:.utf8)
check(try app.freshMaterialIdentities(library:fixture)[bID] == nil,"Fresh explicit identity scan rejects external duplicate before index refresh")
do { _=try app.ensureMaterialNoteID(renamed,library:fixture);check(false,"External duplicate must reject explicit identity ensure") }
catch {check(try identity(renamed)==bID && identity(duplicate)==bID,"Duplicate rejection preserves both raw identities")}
app.refreshTree()
waitUntil("Duplicate target ambiguity indexed") {app.noteLinkGraph?.ambiguousIDs.contains(bID)==true}
app.showNoteAttachments();waitUntil("Actual material panel") {attachmentWindow() != nil};materials=attachmentWindow()!
check((find("attachments.open",in:materials) as? NSButton)?.isEnabled==false,"Ambiguous material cannot be opened")
try capture(materials,"postv4-material-ambiguous.png");click("attachments.close",in:materials)
try manager.removeItem(at:duplicate);app.refreshTree();waitUntil("Target resolves after duplicate removed") {app.noteLinkGraph?.resolve(id:bID)==renamed}
try original[b]!.write(to:renamed,atomically:true,encoding:.utf8);app.refreshTree();waitUntil("Missing marker becomes unresolved") {app.noteLinkGraph?.resolve(id:bID)==nil}
app.showNoteAttachments();waitUntil("Actual missing materials panel") {attachmentWindow() != nil};materials=attachmentWindow()!
check((find("attachments.open",in:materials) as? NSButton)?.isEnabled==false,"Missing material cannot be opened by name")
try capture(materials,"postv4-material-missing.png")
click("attachments.remove",in:materials);check(try attachmentStore.list(for:source).isEmpty && manager.fileExists(atPath:renamed.path),"Remove attachment preserves actual file")
click("attachments.close",in:materials)
// Source replacement while modeless panel remains open: first confirmation cannot bind to replacement.
app.openNote(d);spin();check(try identity(d)==nil,"Safety fixture starts without identity")
app.showNoteAttachments();waitUntil("Modeless material panel for replacement test") {attachmentWindow() != nil};materials=attachmentWindow()!
let replaced="Внешняя атомарная замена исходного файла."
try replaced.write(to:d,atomically:true,encoding:.utf8)
click("attachments.add",in:materials);pickerSelect(owner:materials,title:"Идеи",confirm:"Прикрепить")
check(try identity(d)==nil && body(d)==replaced,"First attachment confirmation refuses atomically replaced source without assigning UUID")
check(try attachmentStore.all().allSatisfy{$0.source.kind != .note || $0.source.id==aID},"Stale source confirmation writes no relationship")
click("attachments.close",in:materials)
try original[d]!.write(to:d,atomically:true,encoding:.utf8);app.openNote(a);app.refreshTree();spin()
app.openNote(d);spin()
let dirtyEditor=app.editor,beforeDirtyOriginal=dirtyEditor.string
dirtyEditor.setSelectedRange(NSRange(location:(dirtyEditor.string as NSString).length,length:0))
dirtyEditor.insertText("\nНесохранённое изменение",replacementRange:dirtyEditor.selectedRange())
let dirtyText=dirtyEditor.string,dirtyRange=dirtyEditor.selectedRange(),dirtyUndo=dirtyEditor.undoManager?.canUndo
check(app.dirty && dirtyUndo==true,"Actual editor insertion registers dirty state and undo")
let dirtyID=try app.ensureMaterialNoteID(d,library:fixture)
check(app.editor === dirtyEditor && app.dirty,"Identity allocation preserves same dirty editor")
check(dirtyEditor.string == dirtyText && dirtyEditor.selectedRange() == dirtyRange,"Identity allocation preserves unsaved text and selection")
check(dirtyEditor.undoManager?.canUndo == dirtyUndo,"Identity allocation preserves native undo")
check(NoteLinkIdentity.displayContent(app.loadedContent ?? "") == original[d]!,"Identity allocation advances disk baseline only")
check(try body(d)==original[d]! && identity(d)==dirtyID,"Dirty editor text not written during explicit identity allocation")
dirtyEditor.undoManager?.undo()
check(dirtyEditor.string==beforeDirtyOriginal,"Actual undo remains functional after allocating identity")
app.dirty=false;app.persistDraft()
// Widget routes retained: date-list/canvas share date-board link, plan and favorites.
app.openCalendarNoteURL(URL(string:"simplenotes://date-board")!);waitUntil("Date widgets still open existing DateBoard") {app.dateBoardController?.window?.isVisible==true}
app.dateBoardController?.window?.close();spin()
app.openCalendarNoteURL(URL(string:"simplenotes://day-plan?day="+day)!);spin()
check(app.dateBoardController?.sharedDayPlanController().window?.isVisible==true || workspace.standardPlanning?.section == .today,"DayPlan widget route retained")
app.openCalendarNoteURL(URL(string:"simplenotes://favorites")!);spin()
check(app.nativeLibraryNavigation?.scope == .favorites,"Favorites widget route retained")
for (url,text) in original where url != b {check(try body(url)==text,"Original Markdown body unchanged: "+url.lastPathComponent)}
app.window.orderOut(nil)
print("PASS PostV4 native: \(checks) checks, actual navigation/map/materials, no personal data")
