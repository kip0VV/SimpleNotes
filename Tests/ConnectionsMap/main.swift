import Cocoa

setbuf(stdout, nil)
let fm = FileManager.default
let base = fm.temporaryDirectory.appendingPathComponent("SimpleNotes-map-test-" + UUID().uuidString).resolvingSymlinksInPath()
let root = base.appendingPathComponent("Library")
try fm.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: base) }
var checks = 0
func check(_ value: Bool, _ label: String, line: UInt = #line) {
  guard value else { print("FAIL \(line): \(label)"); exit(1) }
  checks += 1
}
func rejects(_ label: String, _ operation: () throws -> Void) {
  do { try operation(); print("FAIL: \(label)"); exit(1) } catch { checks += 1 }
}
func makeNote(_ path: String, id: UUID, body: String) throws -> URL {
  let url = root.appendingPathComponent(path)
  try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  try Data(NoteLinkIdentity.attach(id, to: body).utf8).write(to: url)
  return url
}
let firstID = UUID(), secondID = UUID(), thirdID = UUID(), missingID = UUID()
let first = try makeNote("Projects/First.md", id:firstID,body:"Первая заметка")
let second = try makeNote("Second.md",id:secondID,body:"Вторая заметка")
let third = try makeNote("Projects/Attached.md",id:thirdID,body:"Прикреплённая заметка")
let originals = try [first,second,third].map { try Data(contentsOf:$0) }
let resolve: (UUID)->URL? = { id in id == firstID ? first : id == secondID ? second : id == thirdID ? third : nil }
let store = ConnectionsMapStore(root:root)
check(try store.load().catalog.maps.isEmpty && !fm.fileExists(atPath:store.folder.path),"Read-only opening creates no storage")
let a = try store.create(name:"Проект")
let b = try store.create(name:"Другая карта")
let one = try ConnectionsMapSession(root:root,mapID:a.id)
let two = try ConnectionsMapSession(root:root,mapID:b.id)
let stale = try ConnectionsMapSession(root:root,mapID:a.id)
let card1 = try one.add(noteID:firstID,at:CGPoint(x:100,y:100))
let card2 = try one.add(noteID:secondID,at:CGPoint(x:350,y:180))
let duplicate = try two.add(noteID:firstID,at:CGPoint(x:60,y:70))
check(duplicate != card1 && two.document.cards.first?.noteID == firstID,"One note can belong to distinct maps")
rejects("Stale same-map session cannot overwrite") {_=try stale.add(noteID:secondID,at:.zero)}
check(try store.load().catalog.maps.count == 2 && one.document.cards.count == 2,"Independent map writes preserved")
try stale.reload()
check(stale.document.cards.count==2,"Explicit reload observes newer changes")
let edge = try one.connect(from:card1,to:card2)!
check(one.document.edges.first?.id == edge,"Real directed composition edge")
check(try one.connect(from:card1,to:card2)==edge && one.document.edges.count==1,"Duplicate edge idempotent")
check(try one.connect(from:card1,to:card1)==nil,"No self-loop")
try one.move(card1,to:CGPoint(x:180,y:140))
try one.undo()
check(one.document.cards.first?.position==CGPoint(x:100,y:100),"Undo move restores location")
try one.redo()
check(one.document.cards.first?.position==CGPoint(x:180,y:140),"Redo move")
try one.remove(card:card2)
check(one.document.edges.isEmpty && fm.fileExists(atPath:second.path),"Removing card removes incident edges, not note")
try one.undo()
check(one.document.edges.count==1 && one.document.cards.count==2,"Undo deletion restores card and edge")
try one.setViewport(ConnectionsMapViewport(offset:CGPoint(x:42,y:71),zoom:1.6))
let restored = try ConnectionsMapSession(root:root,mapID:a.id)
check(restored.document==one.document && restored.document.viewport.zoom==1.6,"Reopen restores exact positions, edges, viewport")
try one.rename("Новая карта проекта")
check(try store.load().catalog.maps.first(where:{$0.id==a.id})?.name=="Новая карта проекта","Rename persists without note changes")
rejects("Old window revision cannot modify renamed map"){try restored.move(card1,to:.zero)}
let before = try Data(contentsOf:store.file)
var invalid = try store.load().catalog
invalid.maps[0].document.edges.append(ConnectionsMapEdge(source:UUID(),target:card1))
rejects("Invalid endpoints rejected"){try store.save(invalid,expected:before)}
check(try Data(contentsOf:store.file)==before,"Invalid save leaves file exact")
let emptyRoot = base.appendingPathComponent("Bad")
try fm.createDirectory(at:emptyRoot,withIntermediateDirectories:true)
let badStore = ConnectionsMapStore(root:emptyRoot)
try fm.createDirectory(at:badStore.folder,withIntermediateDirectories:true)
let corrupt = Data("invalid JSON".utf8)
try corrupt.write(to:badStore.file)
rejects("Corrupt catalog refused"){_=try badStore.load()}
rejects("New map cannot overwrite corrupt catalog"){_=try badStore.create(name:"x")}
check(try Data(contentsOf:badStore.file)==corrupt,"Corrupt source remains untouched")

// The actual package entry point copies notes plus linked canvas data and keeps
// unresolved composition cards instead of substituting names.
let canvasID = UUID()
try FreeCanvasStore.setID(canvasID,on:first)
let canvasStore = FreeCanvasStore(root:root)
var ink = FreeCanvasObject(kind:.stroke); ink.points=[CGPoint(x:1,y:2),CGPoint(x:20,y:25)]
let drawing=FreeCanvasDocument(objects:[ink])
try canvasStore.save(drawing,id:canvasID)
_ = try one.add(noteID:missingID,at:CGPoint(x:40,y:100))
let attachments = AttachmentStore(root:root)
try attachments.add(source:AttachmentSource(kind:.note,id:firstID),target:thirdID,sourceTitle:"Первая",targetTitle:"Материал")
try attachments.add(source:AttachmentSource(kind:.note,id:thirdID),target:firstID) // cycle
try attachments.add(source:AttachmentSource(kind:.note,id:thirdID),target:missingID)
try attachments.add(source:AttachmentSource(kind:.dayTask,id:UUID()),target:secondID)
let exportURL=base.appendingPathComponent("Export")
let exported=try ConnectionsMapExport.write(record:one.record,root:root,destination:exportURL,resolve:resolve)
check(exported.copiedNotes==3 && exported.missingNotes==[missingID],"Package recursively exports attached note and reports unavailable identity")
check(try AttachmentStore(root:exportURL).all().count==3 && (try AttachmentStore(root:exportURL).all()).allSatisfy{$0.source.kind == .note},"Only reachable note attachment relations exported, including cycle and unavailable target")
check(try Data(contentsOf:exportURL.appendingPathComponent("Projects/Attached.md"))==originals[2],"Attached real note exported exactly once")
check(try Data(contentsOf:exportURL.appendingPathComponent("Projects/First.md"))==originals[0],"Exact original Markdown incl UUID")
check(try FreeCanvasStore.id(for:exportURL.appendingPathComponent("Projects/First.md"))==canvasID,"Canvas identity exported")
check(try FreeCanvasStore(root:exportURL).load(canvasID)==drawing,"Actual canvas data exported")
check(try ConnectionsMapStore(root:exportURL).load().catalog.maps.first?.document==one.document,"Exported library reopens composition")
rejects("Package cannot overwrite existing folder"){_=try ConnectionsMapExport.write(record:one.record,root:root,destination:exportURL,resolve:resolve)}
check(try [first,second,third].map {try Data(contentsOf:$0)}==originals,"Original Markdown never modified")

// Once the legacy drawing has become an independent Board, the old text's
// recovery xattr is local-only. Exporting both documents preserves the Board
// itself without recreating a hybrid note on the receiving computer.
let splitBoard = try LegacyCanvasSeparation.migrate(source:first,root:root)!
let splitBoardID = try NoteLinkIdentity.read(from:String(contentsOf:splitBoard,encoding:.utf8))!
let splitCanvasID = try FreeCanvasStore.id(for:splitBoard)!
check(try LegacyCanvasSeparation.isCompleted(source:first,root:root),"Legacy source separation verified before mixed graph export")
let mixed = try ConnectionsMapSession(root:root,mapID:store.create(name:"Разделённые материалы").id)
_ = try mixed.add(noteID:firstID,at:CGPoint(x:100,y:100))
_ = try mixed.add(noteID:splitBoardID,at:CGPoint(x:320,y:100))
let splitExport=base.appendingPathComponent("SeparatedExport")
let splitResult=try ConnectionsMapExport.write(record:mixed.record,root:root,destination:splitExport,resolve:{ id in id == splitBoardID ? splitBoard : resolve(id) })
let exportedSource=splitExport.appendingPathComponent("Projects/First.md")
let boardRelative=String(splitBoard.path.dropFirst(root.path.count+1))
let exportedBoard=splitExport.appendingPathComponent(boardRelative)
check(try splitResult.copiedNotes==3 && Data(contentsOf:exportedSource)==originals[0],"Completed split text exports intact, with its attached material and separate Board")
check(try FreeCanvasStore.id(for:exportedSource)==nil,"Exported pure text does not retain local recovery canvas xattr")
check(try FreeCanvasStore.id(for:exportedBoard)==splitCanvasID && FreeCanvasStore(root:splitExport).load(splitCanvasID,requirePersisted:true)==drawing,"Exported separate Board contains actual drawing")
check(try FreeCanvasStore.id(for:first)==canvasID && canvasStore.load(canvasID,requirePersisted:true)==drawing && Data(contentsOf:first)==originals[0],"Export never touches original text or source recovery drawing")

// Native entry point, synthetic local events only. No installed app or user library.
let app=NSApplication.shared
app.setActivationPolicy(.accessory)
let controller=ConnectionsMapController(root:root,candidates:{[first,second]},ensureID:{ url in
  try NoteLinkIdentity.ensure(for:url,root:root)
},resolve:resolve,openNote:{_ in true})
controller.present(owner:nil,mapID:b.id)
func spin(){RunLoop.current.run(until:Date().addingTimeInterval(0.06))}
spin()
check(controller.window?.isVisible==true && controller.currentMapID==b.id,"Actual native map window opens chosen map")
func findControl(_ view:NSView, id:String)->NSView? {
  if view.identifier?.rawValue==id {return view}
  return view.subviews.lazy.compactMap{findControl($0,id:id)}.first
}
let host=controller.window!.contentView!
func checkBars(_ width:CGFloat,_ height:CGFloat) {
  controller.window!.setContentSize(NSSize(width:width,height:height))
  host.layoutSubtreeIfNeeded(); spin()
  let ids=["connectionsMapPicker","connectionsMapActions","connectionsMapSearch","connectionsMapAdd",
    "connectionsMapConnect","connectionsMapPan","connectionsMapUndo","connectionsMapRedo","connectionsMapZoomOut","connectionsMapZoomIn","connectionsMapFit"]
  var frames:[NSRect]=[]
  for id in ids {
    guard let view=findControl(host,id:id) else {check(false,"Control exists: "+id);continue}
    let frame=view.convert(view.bounds,to:host)
    check(!view.isHidden && frame.width>=20 && frame.height>=20 && host.bounds.contains(frame),"Visible usable map control: "+id)
    check(!frames.contains(where:{$0.intersects(frame)}),"Controls do not collide: "+id)
    frames.append(frame)
  }
  check(controller.canvas.bounds.height>height-76,"Floating controls do not reserve two tall command rows")
}
checkBars(1020,660); checkBars(720,430); checkBars(1020,660)
check(controller.addNote(second,at:CGPoint(x:350,y:180)),"Actual add-note handler inserts existing note")
let canvas=controller.canvas
let ids=controller.session!.document.cards.map(\.id)
func event(_ type:NSEvent.EventType,_ p:CGPoint,clickCount:Int=1)->NSEvent {
  NSEvent.mouseEvent(with:type,location:canvas.convert(p,to:nil),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
    windowNumber:controller.window!.windowNumber,context:nil,eventNumber:1,clickCount:clickCount,pressure:1)!
}
let start=canvas.cardRect(id:ids[0])!.origin
let down=CGPoint(x:start.x+30,y:start.y+20), up=CGPoint(x:down.x+55,y:down.y+40)
canvas.mouseDown(with:event(.leftMouseDown,down));canvas.mouseDragged(with:event(.leftMouseDragged,up));canvas.mouseUp(with:event(.leftMouseUp,up))
check(controller.session!.document.cards.first!.position==CGPoint(x:115,y:110),"Actual drag gesture persists movement")
let source=canvas.outHandle(id:ids[0])!, target=canvas.inHandle(id:ids[1])!
canvas.mouseDown(with:event(.leftMouseDown,source));canvas.mouseDragged(with:event(.leftMouseDragged,target));canvas.mouseUp(with:event(.leftMouseUp,target))
check(controller.session!.document.edges.count==1,"Actual handle drag connects real cards")
controller.undoMap(); check(controller.session!.document.edges.isEmpty,"Native undo")
controller.redoMap(); check(controller.session!.document.edges.count==1,"Native redo")
let persistedViewport=controller.session!.document.viewport
canvas.zoom(by:1.2); check(canvas.viewport.zoom==1.2 && controller.session!.document.viewport==persistedViewport,"Native camera does not change shared composition")
let primaryCamera=canvas.viewport
func find(_ view:NSView, id:String)->NSView? {
  if view.identifier?.rawValue==id {return view}
  return view.subviews.lazy.compactMap{find($0,id:id)}.first
}
func chooseMenu(_ title:String) {
  let rows=NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap{view -> [NSView] in
    func descendants(_ view:NSView)->[NSView]{[view]+view.subviews.flatMap(descendants)};return descendants(view)
  }.compactMap{$0 as? NSButton}.filter{String(describing:type(of:$0))=="DropdownRow" && $0.accessibilityLabel()==title}
  check(rows.count==1 && rows[0].isEnabled,"Actual reachable menu: "+title);rows[0].performClick(nil);spin()
}
let actions=find(controller.window!.contentView!,id:"connectionsMapActions") as! NSButton
actions.performClick(nil);spin();chooseMenu("Новое окно той же карты")
let otherWindow=NSApp.windows.first { $0 !== controller.window && $0.identifier?.rawValue=="connectionsMapWindow" && $0.isVisible }
check(otherWindow != nil,"A real second window opened, same map")
let otherCanvas=find(otherWindow!.contentView!,id:"connectionsMapCanvas") as! ConnectionsMapCanvas
otherCanvas.zoom(by:0.8)
let secondaryCamera=otherCanvas.viewport
check(canvas.viewport==primaryCamera && secondaryCamera != primaryCamera,"Second window camera is independent")
let card=ids[0]
let firstRect=canvas.cardRect(id:card)!
let firstDown=CGPoint(x:firstRect.midX,y:firstRect.midY), firstUp=CGPoint(x:firstDown.x+24,y:firstDown.y+24)
canvas.mouseDown(with:event(.leftMouseDown,firstDown));canvas.mouseDragged(with:event(.leftMouseDragged,firstUp));canvas.mouseUp(with:event(.leftMouseUp,firstUp))
let savedPosition=try ConnectionsMapStore(root:root).load().catalog.maps.first{$0.id==b.id}!.document.cards.first{$0.id==card}!.position
func otherEvent(_ type:NSEvent.EventType,_ p:CGPoint)->NSEvent {
  NSEvent.mouseEvent(with:type,location:otherCanvas.convert(p,to:nil),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
    windowNumber:otherWindow!.windowNumber,context:nil,eventNumber:2,clickCount:1,pressure:1)!
}
let staleRect=otherCanvas.cardRect(id:card)!
let oldDown=CGPoint(x:staleRect.midX,y:staleRect.midY), oldUp=CGPoint(x:oldDown.x-80,y:oldDown.y-40)
otherCanvas.mouseDown(with:otherEvent(.leftMouseDown,oldDown));otherCanvas.mouseDragged(with:otherEvent(.leftMouseDragged,oldUp));otherCanvas.mouseUp(with:otherEvent(.leftMouseUp,oldUp))
check(try ConnectionsMapStore(root:root).load().catalog.maps.first{$0.id==b.id}!.document.cards.first{$0.id==card}!.position==savedPosition,"Stale drag in actual second window cannot overwrite first window")
// Allow ordinary external-change polling; the second editable view converges
// without overwriting its camera or silently accepting a stale mutation.
RunLoop.current.run(until:Date().addingTimeInterval(0.9))
check(otherCanvas.document.cards.first(where:{$0.id==card})?.position==savedPosition && otherCanvas.viewport==secondaryCamera,"Second window sees committed composition with its own camera")
let beforeBottom=try store.load().catalog
var activeID=firstID,opened:UUID?
let bottomWindow=NSWindow(contentRect:NSRect(x:0,y:0,width:650,height:260),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
let bottom=BottomConnectionsMapView(root:root,preferredMapID:b.id,resolve:resolve,openDocument:{id in opened=id;activeID=id;return true},currentDocument:{activeID},ensureCurrentID:{activeID},expand:{_ in},close:{})
bottomWindow.contentView=bottom;bottomWindow.makeKeyAndOrderFront(nil)
bottom.sync(currentID:firstID,chooseInitial:true);spin()
check(bottom.currentMapID==b.id && bottom.canvas.currentDocumentID==firstID,"Bottom selects last suitable actual map and marks current document")
let bottomStart=bottom.canvas.viewport
bottom.canvas.zoom(by:0.85);let bottomCamera=bottom.canvas.viewport
check(try bottomCamera != bottomStart && canvas.viewport==primaryCamera && store.load().catalog==beforeBottom,"Bottom zoom never mutates shared document or full camera")
let bottomCard=bottom.canvas.document.cards.first{$0.noteID==secondID}!
bottom.canvas.focusCard(bottomCard.id);bottom.canvas.selectCard(bottomCard.id)
check(bottom.canvas.selectedCard==bottomCard.id && bottom.canvas.currentDocumentID==firstID,"Future navigational selection differs from current document")
let rect=bottom.canvas.cardRect(id:bottomCard.id)!, bp=CGPoint(x:rect.midX,y:rect.midY)
func bottomEvent(_ type:NSEvent.EventType,_ p:CGPoint,_ clicks:Int=1)->NSEvent {
  NSEvent.mouseEvent(with:type,location:bottom.canvas.convert(p,to:nil),modifierFlags:[],timestamp:0,windowNumber:bottomWindow.windowNumber,context:nil,eventNumber:1,clickCount:clicks,pressure:1)!
}
bottom.canvas.mouseDown(with:bottomEvent(.leftMouseDown,bp));bottom.canvas.mouseDragged(with:bottomEvent(.leftMouseDragged,CGPoint(x:bp.x+40,y:bp.y+20)));bottom.canvas.mouseUp(with:bottomEvent(.leftMouseUp,bp))
check((try store.load().catalog)==beforeBottom,"Dragging card in navigation-only bottom view cannot mutate composition")
bottom.canvas.mouseDown(with:bottomEvent(.leftMouseDown,bp,2));spin()
check(opened==secondID && bottom.canvas.currentDocumentID==secondID,"Actual double click opens selected existing document and updates current marker")
check((try store.load().catalog)==beforeBottom,"Navigation does not create links, copies or cards")
let bottomRetained=bottom.canvas.viewport
bottom.reloadIfNeeded();check(bottom.canvas.viewport==bottomRetained,"Bottom refresh retains local camera")
bottomWindow.close()
controller.closeAll()
check(otherWindow?.isVisible==false,"Closing parent context closes descendant windows")
let reopenedController=ConnectionsMapController(root:root,candidates:{[first,second]},ensureID:{try NoteLinkIdentity.ensure(for:$0,root:root)},resolve:resolve,openNote:{_ in true})
reopenedController.present(owner:nil,mapID:b.id);spin()
check(reopenedController.canvas.viewport==primaryCamera,"Reopening primary full graph restores per-mode camera, not second-window or bottom camera")
reopenedController.closeAll()
print("ConnectionsMap checks passed: \(checks)")
