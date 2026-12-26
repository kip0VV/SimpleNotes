import Cocoa
setbuf(stdout,nil)
let application=NSApplication.shared
let domain="io.github.kip0vv.SimpleNotes.navigation-revision-tests"
precondition(Bundle.main.bundleIdentifier == domain)
let defaults=UserDefaults.standard, manager=FileManager.default
var checks=0
func check(_ value:@autoclosure () throws->Bool,_ message:String,line:UInt=#line) {
  do {guard try value() else{fatalError("FAIL NavigationRevision \(line): \(message)")};checks+=1;print("PASS: " + message)}
  catch {fatalError("FAIL NavigationRevision \(line): \(message) — \(error)")}
}
func spin(_ t:Double=0.25){RunLoop.current.run(until:Date().addingTimeInterval(t))}
func wait(_ message:String,timeout:Double=5,_ condition:()->Bool){
  let end=Date().addingTimeInterval(timeout)
  while !condition() && Date()<end {spin(0.05)}
  check(condition(),message)
}
func views(_ v:NSView)->[NSView]{[v]+v.subviews.flatMap(views)}
func find(_ id:String,_ w:NSWindow, visible:Bool=true)->NSView?{
  let list=(w.contentView.map(views) ?? []) + (w.styleMask.contains(.titled) ? w.titlebarAccessoryViewControllers.flatMap{views($0.view)} : [])
  return list.first{$0.identifier?.rawValue==id && (!visible || !$0.isHiddenOrHasHiddenAncestor) && $0.window===w}
}
func click(_ id:String,_ w:NSWindow){
  guard let b=find(id,w) as? NSButton else{fatalError("Missing actual control \(id)")}
  check(b.isEnabled,"Enabled actual control: "+id);b.performClick(nil);spin()
}
func menu(_ title:String){
  let matches=NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(views).compactMap{$0 as? NSButton}
    .filter{String(describing:type(of:$0))=="DropdownRow" && $0.accessibilityLabel()==title}
  check(matches.count==1 && matches[0].isEnabled,"Actual reachable dropdown command: "+title)
  matches[0].performClick(nil);spin()
}
func capture(_ w:NSWindow,_ filename:String)throws{
  guard let output=ProcessInfo.processInfo.environment["NAVIGATION_SNAPSHOTS"],let content=w.contentView,
    !content.bounds.isEmpty else{return}
  content.layoutSubtreeIfNeeded();content.displayIfNeeded()
  let rep=content.bitmapImageRepForCachingDisplay(in:content.bounds)!
  content.cacheDisplay(in:content.bounds,to:rep)
  let image=rep.cgImage!,context=CGContext(data:nil,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:0,
    space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
  w.effectiveAppearance.performAsCurrentDrawingAppearance {context.setFillColor((w.backgroundColor ?? .windowBackgroundColor).cgColor)}
  let rect=CGRect(x:0,y:0,width:image.width,height:image.height)
  context.fill(rect);context.draw(image,in:rect)
  try NSBitmapImageRep(cgImage:context.makeImage()!).representation(using:.png,properties:[:])!
    .write(to:URL(fileURLWithPath:output).appendingPathComponent(filename))
}
func drawGesture(_ surface:NSView,_ w:NSWindow,from:CGPoint,to:CGPoint){
  func e(_ t:NSEvent.EventType,_ p:CGPoint)->NSEvent{
    NSEvent.mouseEvent(with:t,location:surface.convert(p,to:nil),modifierFlags:[],timestamp:0,
      windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
  }
  surface.mouseDown(with:e(.leftMouseDown,from))
  for step in 1...8 {
    let a=CGFloat(step)/8
    surface.mouseDragged(with:e(.leftMouseDragged,CGPoint(x:from.x+(to.x-from.x)*a,y:from.y+(to.y-from.y)*a)))
  }
  surface.mouseUp(with:e(.leftMouseUp,to));spin()
}
func selectPicker(owner:NSWindow,title:String){
  func popup()->NSWindow?{NSApp.windows.first{$0.isVisible && find("connectionsChoiceSearch",$0) != nil}}
  wait("Actual graph searchable popup opened"){popup() != nil}
  let window=popup()!,field=find("connectionsChoiceSearch",window) as! NSSearchField
  field.stringValue=title
  check(NSApp.sendAction(field.action!,to:field.target,from:field),"Actual picker search action")
  spin()
  let table=find("connectionsChoiceResults",window) as! NSTableView
  check(table.numberOfRows==1,"Actual unique document in picker: "+title)
  table.selectRowIndexes(IndexSet(integer:0),byExtendingSelection:false)
  check(field.delegate?.control?(field,textView:NSTextView(),doCommandBy:#selector(NSResponder.insertNewline(_:)))==true,"Picker Return chooses actual matching row")
  wait("Picker closes"){popup()==nil}
}
func maps()->[NSWindow]{ NSApp.windows.filter{$0.isVisible && $0.identifier?.rawValue=="connectionsMapWindow"} }
func makeMap(_ w:NSWindow){
  click("connectionsMapActions",w)
  var done=false
  DispatchQueue.main.asyncAfter(deadline:.now()+0.12){
    guard let modal=NSApp.modalWindow,let content=modal.contentView else{return}
    let list=views(content)
    guard let field=list.compactMap({$0 as? NSTextField}).first(where:{$0.isEditable}),
      let button=list.compactMap({$0 as? NSButton}).first(where:{$0.title=="Сохранить"}) else{return}
    field.stringValue="Карта двух типов";done=true;button.performClick(nil)
  }
  DispatchQueue.main.asyncAfter(deadline:.now()+2){if !done && NSApp.modalWindow != nil {NSApp.abortModal()}}
  menu("Новая карта…");check(done,"Actual named map command confirmed")
}

if CommandLine.arguments.contains("--cold-widget") {
  let env=ProcessInfo.processInfo.environment
  guard let path=env["NAVIGATION_COLD_ROOT"],path.components(separatedBy:"/").contains(where:{$0.hasPrefix("NavigationRevision-")}),
    let route=env["NAVIGATION_COLD_ROUTE"],let day=env["NAVIGATION_COLD_DAY"] else{fatalError("Refusing non-synthetic cold fixture")}
  defaults.set(path,forKey:"notesDirectory");defaults.set(true,forKey:"startupShowHome");defaults.set(false,forKey:"notificationsEnabled")
  let app=NotesApp()
  var mainKeyCount=0
  let observer=NotificationCenter.default.addObserver(forName:NSWindow.didBecomeKeyNotification,object:nil,queue:.main){ event in
    if let main=app.window, event.object as? NSWindow === main {mainKeyCount+=1}
  }
  app.pendingRegularWindow=true
  let link=URL(string:route=="date-board" ? "simplenotes://date-board" : "simplenotes://day-plan?day="+day)!
  app.application(application,open:[link])
  app.applicationDidFinishLaunching(Notification(name:NSApplication.didFinishLaunchingNotification))
  spin(0.8)
  check(!app.window.isVisible && !app.window.isKeyWindow && mainKeyCount==0,"Cold real URL entry never opens/keys main notes")
  if route=="date-board" {
    let controller=app.dateBoardController
    check(controller?.window?.isVisible==true,"Cold date widget opens independent DateBoard")
    controller?.window?.close()
  } else {
    let controller=app.dateBoardController?.sharedDayPlanController()
    check(controller?.window?.isVisible==true && controller?.model.day==day,"Cold DayPlan widget opens exact day in independent window")
    controller?.window?.close()
  }
  NotificationCenter.default.removeObserver(observer)
  print("PASS cold \(route): \(checks) checks")
  exit(0)
}

let parent=manager.temporaryDirectory.appendingPathComponent("NavigationRevision-"+UUID().uuidString)
let root=parent.appendingPathComponent("Notes",isDirectory:true)
try manager.createDirectory(at:root,withIntermediateDirectories:true)
defaults.removePersistentDomain(forName:domain)
defer{defaults.removePersistentDomain(forName:domain);try? manager.removeItem(at:parent)}
let note=root.appendingPathComponent("Обычная заметка.md")
let hybrid=root.appendingPathComponent("Старая заметка с наброском.md")
let noteText="Обычный текст.\n\n- [ ] Проверить проект",hybridText="Старый текст остаётся доступен."
try noteText.write(to:note,atomically:true,encoding:.utf8)
let store=FreeCanvasStore(root:root)
let legacyDrawing=FreeCanvasDocument(objects:[FreeCanvasObject(kind:.shape,points:[CGPoint(x:10,y:15),CGPoint(x:170,y:100)],width:4,shape:.rectangle)])
let day=DateBoardCard.day(Date()),tomorrow=DateBoardCard.day(Calendar.current.date(byAdding:.day,value:1,to:Date())!)
defaults.set(root.path,forKey:"notesDirectory");defaults.set(true,forKey:"startupShowHome")
defaults.set(false,forKey:"notificationsEnabled");defaults.set("dark",forKey:"appearance")
_ = try DateDayPlanStore(defaults:defaults).save([DayPlanTask(day:day,text:"Сегодняшнее дело"),DayPlanTask(day:tomorrow,text:"План на завтра")],library:root)
try DateBoardStore(defaults:defaults).save([DateBoardCard(day:day,text:"Событие",x:60,y:70)],library:root)
let app=NotesApp();app.pendingRegularWindow=true
app.applicationDidFinishLaunching(Notification(name:NSApplication.didFinishLaunchingNotification))
wait("Startup Home and graph ready"){app.isHomeVisible && app.noteLinkGraph?.nodes.count==1}
let main=app.window!,ws=app.floatingWorkspace!,ids=["nativeHomeNotes","nativeHomeBoards","nativeHomePlan","nativeHomeTaskBoard","nativeHomeConnections"]
func homeGeometry(wide:Bool)throws {
  let cards=ids.map{find($0,main)!}
  check(cards.allSatisfy{($0 as? NSButton)?.isEnabled==true && !$0.isHiddenOrHasHiddenAncestor},"Five actual enabled Home directions")
  let labels=cards.compactMap{$0.accessibilityLabel()}
  check(labels==["Заметки","Доска","План на день","Полотно дат","Граф связей"],"Five exact user-facing direction labels")
  let common=cards[0].superview!,r=cards.map{$0.convert($0.bounds,to:common)}
  print("Home layout wide=\(wide): frame=\(main.contentView!.bounds) cards=\(r)")
  let gap = ModernSpacing.panelGap
  let verticalPairs = wide ? [(0,2),(1,3),(2,4)] : [(0,1),(1,2),(2,3),(3,4)]
  check(verticalPairs.allSatisfy{ abs(r[$0.1].minY-r[$0.0].maxY-gap)<1 },"Home cards follow the shared vertical 12pt guide")
  if wide {
    check(abs(r[1].minX-r[0].maxX-gap)<1 && abs(r[3].minX-r[2].maxX-gap)<1,"Home two-column card gap follows the same grid")
    check(abs(r[0].minY-r[1].minY)<1 && abs(r[0].height-r[1].height)<1 && r[0].maxX<r[1].minX,"Wide top row has equal Notes and Board cards")
    check(abs(r[2].minY-r[3].minY)<1 && abs(r[2].height-r[3].height)<1 && r[2].minY>r[0].maxY,"Second row Plan and Dates")
    check(r[4].minY>r[2].maxY && abs(r[4].minX-r[0].minX)<1 && abs(r[4].maxX-r[1].maxX)<1,"Graph full-width third row")
  } else {
    check(zip(r,r.dropFirst()).allSatisfy{a,b in abs(a.minX-b.minX)<1 && abs(a.width-b.width)<1 && a.maxY<b.minY},"Narrow Home has five stacked routes in reading order")
  }
}
for theme in ["dark","light"]{
  defaults.set(theme,forKey:"appearance");app.applyTheme()
  main.setContentSize(NSSize(width:1200,height:800));spin();try capture(main,"home-five-\(theme)-1200.png");try homeGeometry(wide:true)
  main.setContentSize(NSSize(width:640,height:650));spin();try capture(main,"home-five-\(theme)-640.png");try homeGeometry(wide:false)
  let graph=find("nativeHomeConnections",main)!
  _=graph.scrollToVisible(graph.bounds);spin()
  check(graph.visibleRect.height >= graph.bounds.height-1,"Narrow scroll reaches the actual fifth home card")
  try capture(main,"home-five-\(theme)-640-bottom.png")
  if let scroll=graph.enclosingScrollView {scroll.contentView.scroll(to:.zero);scroll.reflectScrolledClipView(scroll.contentView)}
}
main.setContentSize(NSSize(width:1200,height:800));NSApp.activate(ignoringOtherApps:true);main.makeKeyAndOrderFront(nil);spin()
guard let captureField=find("nativeHomeCapture",main) as? NSTextField,
      let captureSurface=find("nativeHomeCaptureSurface",main) else{fatalError("Missing real Home capture field")}
app.homeView!.focusCapture();spin()
let focusedWidth=captureSurface.layer?.borderWidth ?? 0
print("Capture focused: key=\(main.isKeyWindow), responder=\(String(describing: main.firstResponder)), currentEditor=\(captureField.currentEditor() != nil), width=\(focusedWidth)")
try capture(main,"home-capture-focused.png")
check(captureField.currentEditor() != nil,"Home capture retains actual native field editor")
if main.isKeyWindow {
  check(focusedWidth>1 && focusedWidth<=2,"Key Home window uses thin semantic focused outline")
} else {
  check(abs(focusedWidth-1)<0.1,"Inactive Home window correctly avoids false keyboard focus outline")
  print("LIMITATION: synthetic main remained non-key; active 1.5–2pt focus visual not verified")
}
let searchField=find("nativeHomeSearch",main) as! NSSearchField
main.makeFirstResponder(searchField);spin()
let idleWidth=captureSurface.layer?.borderWidth ?? 0
print("Capture idle: key=\(main.isKeyWindow), responder=\(String(describing: main.firstResponder)), currentEditor=\(captureField.currentEditor() != nil), width=\(idleWidth)")
try capture(main,"home-capture-idle.png")
check(captureField.currentEditor()==nil && abs(idleWidth-1)<0.1,"Home capture idle returns neutral outline")
click("nativeHomeNotes",main);app.openNote(note);spin()
check(!app.isHomeVisible && app.currentURL==note && app.nativeLibraryNavigation?.scope == .all && app.currentDocumentKind == .note,"Notes direction opens actual text list")
let homeControl=find("workspaceHome",main) as! ModernButton, libraryControl=find("standardListToggle",main) as! ModernButton
check(homeControl.title=="Главная" && homeControl.image != nil && homeControl.compactTitlebar && homeControl.bounds.width==homeControl.intrinsicContentSize.width,"Home icon and label are one compact button")
check(libraryControl.title=="Библиотека" && libraryControl.image != nil && libraryControl.compactTitlebar && libraryControl.bounds.width==libraryControl.intrinsicContentSize.width,"Actual right titlebar button is explicitly labelled")
let rightFrame=libraryControl.convert(libraryControl.bounds,to:nil)
print("Titlebar Home=\(homeControl.convert(homeControl.bounds,to:nil)); library=\(rightFrame); window=\(main.frame.width)")
check(main.frame.width-rightFrame.maxX < 16,"Library toggle is near right edge")
click("standardListToggle",main);check(ws.sidebar.isHidden,"Actual titlebar library button hides library")
click("standardListToggle",main);check(!ws.sidebar.isHidden,"Actual titlebar library button restores library")
if let top=main.contentView?.superview, let output=ProcessInfo.processInfo.environment["NAVIGATION_SNAPSHOTS"] {
  for theme in ["light", "dark"] {
    defaults.set(theme,forKey:"appearance");app.applyTheme();spin()
    top.layoutSubtreeIfNeeded();top.displayIfNeeded()
    if let rep=top.bitmapImageRepForCachingDisplay(in:top.bounds) {
      top.cacheDisplay(in:top.bounds,to:rep)
      try rep.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:output).appendingPathComponent("titlebar-labelled-controls-\(theme).png"))
    }
  }
}
let editor=app.editor
editor.setSelectedRange(NSRange(location:(editor.string as NSString).length,length:0))
editor.insertText("\nНезавершённый черновик",replacementRange:editor.selectedRange())
let pending=editor.string,selection=editor.selectedRange()
check(app.dirty && editor.undoManager?.canUndo==true,"Actual dirty note and undo")
let originalNoteFiles=try manager.contentsOfDirectory(at:root,includingPropertiesForKeys:nil).filter{$0.pathExtension=="md"}.count
app.showHome();spin();click("nativeHomeBoards",main)
check(ws.isEmptyBoardScopeVisible && app.nativeLibraryNavigation?.scope == .boards && app.tree.isEmpty,"Empty Boards scope is real and creates nothing")
check(app.currentURL==note && app.dirty && editor.string==pending && editor.selectedRange()==selection && editor.undoManager?.canUndo==true,
  "Entering empty Boards retains unsaved note/selection/undo")
check(try manager.contentsOfDirectory(at:root,includingPropertiesForKeys:nil).filter{$0.pathExtension=="md"}.count==originalNoteFiles,"Empty board discovery writes no Markdown file")
try capture(main,"boards-empty.png")
app.showHome();spin();click("nativeHomeNotes",main)
check(!ws.isEmptyBoardScopeVisible && app.currentURL==note && editor.string==pending && app.dirty,"Notes returns same live dirty editor")
editor.undoManager?.undo();check(editor.string==noteText,"Dirty note actual undo still works")
app.dirty=false;app.persistDraft()
app.showHome();spin();click("nativeHomeBoards",main);click("emptyBoardCreate",main)
wait("Explicit Create Board writes new portable board and opens drawing"){app.currentDocumentKind == .board && app.currentURL != note && ws.canvasBoard != nil}
let boardURL=app.currentURL!,board=ws.canvasBoard!,boardID=try NoteLinkIdentity.read(from:String(contentsOf:boardURL,encoding:.utf8))!
let boardCanvasID=try FreeCanvasStore.id(for:boardURL)!
let blank=try store.load(boardCanvasID,requirePersisted:true)
check(blank.objects.isEmpty && board.documentSnapshot==blank,"Explicit pure board persists a genuine empty canvas JSON")
check(!board.allowsReturnToNote && ws.main.body.isHidden && find("canvasReturnToNote",main)==nil && find("nativeNoteBoardModes",main)==nil,
  "Pure board shows drawing only, no hidden text return")
check(app.nativeLibraryNavigation?.scope == .boards,"New board stays in board scope")
let boardRaw=try String(contentsOf:boardURL,encoding:.utf8)
check(NoteLinkIdentity.documentKind(from:boardRaw) == .board && !boardRaw.contains(pending),"Pure board is portable metadata, not a conversion of dirty note")
click("pen",main)
let surface=board.subviews.first!
drawGesture(surface,main,from:CGPoint(x:180,y:140),to:CGPoint(x:340,y:230))
check(!board.documentSnapshot.objects.isEmpty,"Actual native pen gesture adds board drawing")
check(ws.flushPendingCanvases(),"Board canvas explicit persisted flush")
let drawing=board.documentSnapshot
check(try store.load(boardCanvasID,requirePersisted:true)==drawing,"Stored pure board drawing matches native canvas")
try capture(main,"pure-board-drawing.png")
let renamed=root.appendingPathComponent("Переименованная доска.md")
try app.moveEntry(boardURL,to:renamed,newTitle:"Переименованная доска")
app.openNote(note);app.refreshTree()
wait("Board renamed and indexed by same UUID"){app.noteLinkGraph?.resolve(id:boardID)==renamed}
app.openNote(renamed);spin()
check(app.currentDocumentKind == .board && ws.canvasBoard?.documentSnapshot==drawing && ws.canvasBoard?.allowsReturnToNote==false,
  "Pure board reopen after rename restores actual drawing and never text")
check(try FreeCanvasStore.id(for:renamed)==boardCanvasID,"Rename preserves canvas association")
// Create a legacy source only after the truly empty Boards scenario.
try hybridText.write(to:hybrid,atomically:true,encoding:.utf8)
let hybridCanvasID=try store.ensureID(for:hybrid)
try store.save(legacyDrawing,id:hybridCanvasID)
app.refreshTree();wait("Legacy source indexed"){app.findNode(hybrid,in:app.allNotes)?.sketchID==hybridCanvasID}
app.openNote(hybrid);spin()
check(app.currentDocumentKind == .note && app.editor.string==hybridText && ws.canvasBoard==nil,"Legacy source now opens as text only")
check(find("nativeNoteBoardModes",main)==nil,"No text/sketch mode selector")
ws.showFreeCanvas();spin();check(ws.canvasBoard==nil,"Direct legacy mode cannot open a hybrid canvas")
app.showHome();spin();click("nativeHomeBoards",main)
wait("Explicit Boards entrance indexed a separate legacy drawing"){app.tree.contains{$0.documentKind == .board && $0.url != renamed}}
let migratedURL=app.tree.first{$0.documentKind == .board && $0.url != renamed}!.url
app.openNote(migratedURL);spin()
check(app.currentDocumentKind == .board && ws.canvasBoard?.documentSnapshot==legacyDrawing && ws.canvasBoard?.allowsReturnToNote==false,"Separated drawing opens as independent pure board")
check(try String(contentsOf:hybrid,encoding:.utf8)==hybridText && FreeCanvasStore.id(for:hybrid)==hybridCanvasID && store.load(hybridCanvasID,requirePersisted:true)==legacyDrawing,"Original legacy text, association and drawing remain byte-safe for recovery")
try capture(main,"legacy-separated-board.png")
app.openNote(hybrid);spin();check(app.currentURL==hybrid && app.editor.string==hybridText && ws.canvasBoard==nil,"Source remains ordinary text only")

// A portable imported board with no xattr or JSON is not silently synthesized.
let missing=root.appendingPathComponent("Импорт без холста.md")
let missingID=UUID(),missingRaw=try NoteLinkIdentity.attachBoard(missingID,to:"")
try missingRaw.write(to:missing,atomically:true,encoding:.utf8)
app.refreshTree();wait("Missing imported board indexed"){app.noteLinkGraph?.resolve(id:missingID)==missing}
app.openNote(missing);spin()
check(app.currentDocumentKind == .board && find("pureBoardUnavailable",main) != nil && ws.canvasBoard==nil && ws.main.body.isHidden,
  "Missing board shows honest unavailable state, no text fallback")
check(try FreeCanvasStore.id(for:missing)==nil && String(contentsOf:missing,encoding:.utf8)==missingRaw,"Missing board browse creates no hidden xattr or content")
try capture(main,"pure-board-missing.png")
app.openNote(note);spin()
app.showHome();spin();click("nativeHomeNotes",main)
check(app.tree.map(\.url).contains(note) && app.tree.map(\.url).contains(hybrid) && !app.tree.map(\.url).contains(renamed),"All Notes excludes standalone boards, preserves original text")
app.showHome();spin();click("nativeHomeBoards",main)
check(Set(app.tree.map(\.url))==Set([renamed,missing,migratedURL]) && app.currentDocumentKind == .board,"Boards scope lists only standalone board documents")
app.openNote(note);spin()

// Preserve note state through full-area planning, detach and return.
let priorURL=app.currentURL,priorText=editor.string,priorWidth=ws.dockedLibraryWidth
func planningGeometry(_ section:NativePlanningWorkspace.Section){
  let full=ws.fullPlanningFrame
  check(ws.isFullPlanningVisible && ws.fullPlanningSection==section && ws.main.isHidden && ws.sidebar.isHidden,"Full planning replaces workspace view, not note state")
  let title=find("fullPlanningTitle",main) as? NSTextField
  check(title?.stringValue == (section == .board ? "Полотно дат" : "План на день"),"Full planning header uses matching Home title")
  check(abs(full.width-(ws.host.bounds.width-24))<1 && abs(full.height-(ws.host.bounds.height-24))<1,"Planning surface fills workspace inset by 12pt")
  check(app.currentURL==priorURL && editor.string==priorText && abs(ws.dockedLibraryWidth-priorWidth)<1,"Planning preserves current note and library width")
}
app.showHome();spin();click("nativeHomePlan",main);planningGeometry(.today)
let dayController=app.dateBoardController!.sharedDayPlanController(),dayModel=dayController.model
check(dayModel.day==day,"Home plan opens actual selected day")
try capture(main,"full-day-plan.png")
click("fullPlanningMenu",main);menu("Вынести в отдельное окно")
wait("Day plan independent window") {dayController.window?.isVisible==true}
check(app.isHomeVisible && !ws.isFullPlanningVisible && dayController.model===dayModel,"Detach returns Home with same DayPlan model")
click("redockWorkspacePanel",dayController.window!)
planningGeometry(.today)
check(app.dateBoardController!.sharedDayPlanController()===dayController,"DayPlan redock preserves original native controller")
app.showHome();spin();click("nativeHomeTaskBoard",main);planningGeometry(.board)
let dateController=app.dateBoardController!,dateCanvas=dateController.canvas
try capture(main,"full-date-board.png")
click("fullPlanningMenu",main);menu("Вынести в отдельное окно")
wait("Date board independent window"){dateController.window?.isVisible==true}
check(app.isHomeVisible && !ws.isFullPlanningVisible && dateController.canvas===dateCanvas,"DateBoard detach returns Home and retains same canvas")
click("redockWorkspacePanel",dateController.window!)
planningGeometry(.board)
check(app.dateBoardController===dateController && dateController.canvas===dateCanvas,"DateBoard redock same actual content")

// Actual URL delegate paths: warm hidden Home and borrowed already-full page.
app.showHome();spin();main.orderOut(nil)
app.application(application,open:[URL(string:"simplenotes://date-board")!]);spin()
check(!main.isVisible && !main.isKeyWindow && dateController.window?.isVisible==true,"Warm dates widget opens only standalone window, main remains hidden")
dateController.window?.close();spin()
app.application(application,open:[URL(string:"simplenotes://day-plan?day="+tomorrow)!]);spin()
check(!main.isVisible && !main.isKeyWindow && dayController.window?.isVisible==true && dayModel.day==tomorrow,"Warm day widget opens exact date standalone, main remains hidden")
dayController.window?.close();spin()
main.makeKeyAndOrderFront(nil);app.showHome();spin();click("nativeHomePlan",main)
app.application(application,open:[URL(string:"simplenotes://day-plan?day="+tomorrow)!]);spin()
check(main.isVisible && !main.isKeyWindow && dayController.window?.isVisible==true && dayModel.day==tomorrow,
  "Widget borrows existing full DayPlan into independent window without activating main")
dayController.window?.close();spin()
check(ws.isFullPlanningVisible && ws.fullPlanningSection == .today && app.dateBoardController?.sharedDayPlanController()===dayController,"Closing borrowed plan returns live page")
app.showHome();spin()

// Graph replaces notes/board/planning with its full workspace; detaching
// moves its live session rather than creating a duplicate map or window.
click("nativeHomeConnections",main)
wait("Graph opens full workspace in the main window"){ws.isFullGraphVisible && find("connectionsMapCanvas",main) != nil}
guard let map=ws.fullGraphController else{fatalError("Missing live graph controller")}
check(!app.isHomeVisible && ws.fullPlanningSection==nil && ws.main.isHidden && ws.sidebar.isHidden && maps().isEmpty,
  "Graph hides notes/library and never opens a floating graph window by default")
check(ws.fullPlanningFrame.width >= main.contentView!.bounds.width-40 && map.canvas.window===main,
  "Graph canvas occupies the full main content area")
makeMap(main)
click("connectionsMapAdd",main);selectPicker(owner:main,title:"Обычная заметка")
click("connectionsMapAdd",main);selectPicker(owner:main,title:"Переименованная доска")
let cards=map.canvas.document.cards
check(cards.count==2 && cards.contains{$0.noteID==boardID},"Actual picker adds both Note and standalone Board to same map")
guard let boardCard=cards.first(where:{$0.noteID==boardID}),
      let textCard=cards.first(where:{$0.noteID != boardID}) else{fatalError("Missing board or note map card")}
let boardRect=map.canvas.cardRect(id:boardCard.id)!,textRect=map.canvas.cardRect(id:textCard.id)!
check(!boardRect.intersects(textRect) && map.canvas.bounds.contains(boardRect) && map.canvas.bounds.contains(textRect),
  "Default graph insertion keeps both cards unobstructed and visible")
drawGesture(map.canvas,main,from:map.canvas.outHandle(id:textCard.id)!,to:map.canvas.inHandle(id:boardCard.id)!)
check(map.canvas.document.edges.first?.source==textCard.id && map.canvas.document.edges.first?.target==boardCard.id,
  "Actual mouse connection between two separately placed documents")
map.canvas.selectCard(boardCard.id)
check((map.canvas.accessibilityValue() as? String)?.contains("Доска")==true,"Actual map presentation distinguishes board document kind")
click("connectionsMapZoomIn",main)
let graphDocument=map.canvas.document, graphViewport=map.canvas.viewport, graphSession=map.session
check(graphSession?.canUndo==true,"Live graph session has undo history")
try capture(main,"graph-note-and-board.png")
main.setContentSize(NSSize(width:640,height:650));spin()
let graphTools=find("connectionsMapToolsBar",main)!
let toolButtons=views(graphTools).compactMap{$0 as? NSButton}
check(toolButtons.count>=5 && toolButtons.allSatisfy{graphTools.bounds.contains($0.convert($0.bounds,to:graphTools))},
  "Narrow main graph keeps five real controls within the floating toolbar")
try capture(main,"graph-narrow.png")
main.setContentSize(NSSize(width:1200,height:800));spin()
click("connectionsMapActions",main);menu("Вынести в отдельное окно")
wait("Graph detaches to an independent window and restores Home"){app.isHomeVisible && maps().count==1}
let graphWindow=maps()[0]
check(graphWindow.windowController===map && map.canvas.window===graphWindow && !map.isHostedInWorkspace,
  "Detach moves exact same graph controller and canvas to separate window")
check(map.session===graphSession && map.canvas.document==graphDocument && map.canvas.viewport==graphViewport,
  "Map composition, zoom and live undo session survive detach")
try capture(graphWindow,"graph-detached.png")
click("redockWorkspacePanel",graphWindow)
wait("Titlebar return remounts live graph in main"){ws.isFullGraphVisible && maps().isEmpty}
check(ws.fullGraphController===map && map.canvas.window===main && map.session===graphSession,
  "Reattach preserves live graph session and hides the detached window")
click("connectionsMapUndo",main)
check(map.canvas.document != graphDocument,"Actual undo remains available after detach/reattach")
click("connectionsMapRedo",main)
check(map.canvas.document==graphDocument,"Actual redo restores original graph")
map.canvas.selectCard(boardCard.id)
click("connectionsMapOpen",main)
wait("Actual map card opens pure board") {app.currentURL==renamed && ws.canvasBoard?.allowsReturnToNote==false && !ws.isFullGraphVisible && maps().isEmpty}
check(ws.canvasBoard?.documentSnapshot==drawing,"Graph open retains pure drawing, not text editor")
app.showHome();spin();click("nativeHomeConnections",main)
check(ws.fullGraphController===map && map.canvas.document==graphDocument && map.canvas.viewport==graphViewport,
  "Reopening graph from Home restores exact same composition and viewport")
app.openNote(note);spin()
check(!ws.isFullGraphVisible && maps().isEmpty,"Direct note navigation cleanly leaves full graph")

// Inspect the actual settings pages in both themes, including the four
// widget options. No production preferences are loaded by this bundle.
app.showSettings(); spin()
let settings = app.settingsController!
let settingsWindow = settings.window!, settingsTabs = settings.workspaceTabs!
for theme in ["dark", "light"] {
  defaults.set(theme, forKey: "appearance"); app.applyTheme(); spin()
  settingsTabs.selectTabViewItem(withIdentifier: "Интеграции"); spin()
  settingsWindow.contentView!.layoutSubtreeIfNeeded()
  let settingsBackground = NSColor(cgColor: settingsWindow.contentView!.layer!.backgroundColor!)!.usingColorSpace(.sRGB)!
  let expectedBackground = ModernPalette.surface.usingColorSpace(.sRGB)!
  check(abs(settingsBackground.redComponent - expectedBackground.redComponent) < 0.01 &&
        abs(settingsBackground.greenComponent - expectedBackground.greenComponent) < 0.01 &&
        abs(settingsBackground.blueComponent - expectedBackground.blueComponent) < 0.01,
        "Live settings background follows the active theme: " + theme)
  check(settingsTabs.selectedTabViewItem?.label == "Виджеты" && settingsWindow.contentView!.bounds.height >= 480, "Settings widget page retains usable geometry in " + theme)
  try capture(settingsWindow, "settings-widgets-\(theme).png")
  let originalSize = settingsWindow.contentView!.bounds.size
  for tab in settingsTabs.tabViewItems {
    settingsTabs.selectTabViewItem(tab); spin(0.06)
    check(settingsWindow.contentView!.bounds.size == originalSize && (tab.view?.bounds.height ?? 0) >= 480, "Settings page remains aligned: " + tab.label)
  }
}
settings.close()
for theme in ["dark", "light"] {
  defaults.set(theme, forKey: "appearance"); app.applyTheme(); spin()
  app.showNoteAttachments(); spin()
  let material = NSApp.windows.first { $0.isVisible && $0.windowController is NativeAttachmentsController }!
  material.contentView!.layoutSubtreeIfNeeded()
  let controls = ["attachments.add", "attachments.open", "attachments.remove", "attachments.close"]
  check(controls.allSatisfy{ id in
    guard let v = find(id,material), let content = material.contentView else { return false }
    return content.bounds.contains(v.convert(v.bounds, to: content)) && v.bounds.width >= ModernSpacing.compactControl
  }, "Materials controls fit on the shared panel grid in " + theme)
  try capture(material, "materials-\(theme).png")
  click("attachments.add", material)
  wait("Material picker opens"){ material.attachedSheet != nil }
  let sheet = material.attachedSheet!
  try capture(sheet, "material-picker-\(theme).png")
  click("noteLinkPicker.cancel", sheet)
  wait("Material picker closes without mutation"){ material.attachedSheet == nil }
  click("attachments.close",material)
}

for route in ["date-board","day-plan"] {
  defaults.synchronize()
  let child=Process();child.executableURL=URL(fileURLWithPath:CommandLine.arguments[0]);child.arguments=["--cold-widget"]
  var env=ProcessInfo.processInfo.environment
  env["NAVIGATION_COLD_ROOT"]=root.path;env["NAVIGATION_COLD_ROUTE"]=route;env["NAVIGATION_COLD_DAY"]=tomorrow
  child.environment=env
  try child.run();child.waitUntilExit()
  check(child.terminationStatus==0,"Actual fresh process cold widget route: "+route)
}
check(try NoteLinkIdentity.displayContent(String(contentsOf:note,encoding:.utf8))==noteText &&
  String(contentsOf:hybrid,encoding:.utf8)==hybridText,"Original normal and legacy Markdown not overwritten")
main.orderOut(nil)
print("PASS NavigationRevision: \(checks) checks; five routes, pure board, full planning, warm/cold utility, mixed graph")
