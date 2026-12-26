import Cocoa
import WebKit

// Standalone native acceptance harness. Never access the installed app, real
// library, shared container, or system widget/notification permissions.
setbuf(stdout,nil)
let application = NSApplication.shared
let domain = "io.github.kip0vv.SimpleNotes.bottom-map-acceptance"
precondition(Bundle.main.bundleIdentifier == domain)
let defaults = UserDefaults.standard, fm = FileManager.default
let restartSeed=CommandLine.arguments.contains("--restart-seed")
let restartCheck=CommandLine.arguments.contains("--restart-check")
precondition(!(restartSeed && restartCheck))
if !restartCheck { defaults.removePersistentDomain(forName:domain) }
let fixture: URL
if restartSeed || restartCheck {
  guard let path=ProcessInfo.processInfo.environment["BOTTOM_MAP_RESTART_FIXTURE"] else {fatalError("Missing restart fixture")}
  let supplied=URL(fileURLWithPath:path,isDirectory:true).standardizedFileURL
  let real=supplied.resolvingSymlinksInPath()
  let tmp=URL(fileURLWithPath:"/tmp",isDirectory:true).resolvingSymlinksInPath()
  let values=try supplied.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
  precondition(real.lastPathComponent.hasPrefix("knota-bottom-map-restart.") &&
    real.deletingLastPathComponent().path==tmp.path && values.isDirectory==true && values.isSymbolicLink != true,
    "Refusing non-synthetic restart fixture")
  fixture=real
}else{fixture=fm.temporaryDirectory.appendingPathComponent("BottomMapAcceptance-"+UUID().uuidString).resolvingSymlinksInPath()}
let root=fixture.appendingPathComponent("Учебная библиотека",isDirectory:true)
if !restartCheck {try fm.createDirectory(at:root,withIntermediateDirectories:true)}
if restartCheck {let v=try root.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey]);precondition(v.isDirectory==true && v.isSymbolicLink != true && root.resolvingSymlinksInPath().deletingLastPathComponent().path==fixture.path)}
defer {
  if !restartSeed { defaults.removePersistentDomain(forName:domain);try? fm.removeItem(at:fixture) }
}
var passed=0, failed=0, captured=0, webCaptures=0
func check(_ value:@autoclosure () throws->Bool,_ label:String,line:UInt=#line) {
  do { if try value(){passed+=1;print("PASS \(passed): \(label)")} else {failed+=1;print("FAIL \(line): \(label)")} }
  catch{failed+=1;print("FAIL \(line): \(label) — \(error)")}
}
func require(_ value:@autoclosure ()->Bool,_ label:String,line:UInt=#line) {
  if !value(){print("BLOCKED \(line): \(label)");exit(1)}
}
func spin(_ t:Double=0.18){RunLoop.current.run(until:Date().addingTimeInterval(t))}
@discardableResult func wait(_ label:String,timeout:Double=6,_ predicate:()->Bool)->Bool {
  let end=Date().addingTimeInterval(timeout)
  while !predicate() && Date()<end {spin(0.03)}
  let ok=predicate();check(ok,label);return ok
}
func descendants(_ v:NSView)->[NSView]{[v]+v.subviews.flatMap(descendants)}
func surfaces(_ w:NSWindow)->[NSView]{
  (w.contentView.map(descendants) ?? []) + (w.styleMask.contains(.titled) ? w.titlebarAccessoryViewControllers.flatMap{descendants($0.view)} : [])
}
func find(_ id:String,_ w:NSWindow,visible:Bool=true)->NSView?{
  surfaces(w).first{($0.identifier?.rawValue==id || $0.accessibilityIdentifier()==id) && $0.window===w && (!visible || !$0.isHiddenOrHasHiddenAncestor)}
}
func button(_ id:String,_ w:NSWindow)->NSButton?{find(id,w) as? NSButton}
@discardableResult func click(_ id:String,_ w:NSWindow)->Bool {
  guard let b=button(id,w),b.isEnabled else{
    check(false,"Visible enabled button: "+id)
    print("Visible: "+surfaces(w).compactMap{$0 as? NSButton}.filter{!$0.isHiddenOrHasHiddenAncestor}.map{($0.identifier?.rawValue ?? $0.accessibilityIdentifier())+"="+$0.title}.joined(separator:", "))
    return false
  }
  b.performClick(nil);spin();return true
}
func liveWindow(_ id:String)->NSWindow?{NSApp.windows.first{$0.isVisible && find(id,$0) != nil}}
func near(_ a:CGFloat,_ b:CGFloat,_ t:CGFloat=2)->Bool{abs(a-b)<=t}
func horizontal(_ a:CGRect,_ b:CGRect)->Bool{near(a.minX,b.minX) && near(a.width,b.width)}
func same(_ a:CGRect,_ b:CGRect)->Bool{horizontal(a,b) && near(a.minY,b.minY) && near(a.height,b.height)}
func rect(_ v:NSView,_ w:NSWindow)->CGRect{v.convert(v.bounds,to:w.contentView)}
func mouse(_ type:NSEvent.EventType,_ w:NSWindow,_ p:CGPoint,count:Int=1)->NSEvent{
  NSEvent.mouseEvent(with:type,location:p,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,
    context:nil,eventNumber:1,clickCount:count,pressure:1)!
}
func mouseClick(_ v:NSView,_ p:CGPoint,count:Int=1){
  let w=v.window!,q=v.convert(p,to:nil)
  v.mouseDown(with:mouse(.leftMouseDown,w,q,count:count));v.mouseUp(with:mouse(.leftMouseUp,w,q,count:count));spin()
}
func drag(_ v:NSView,_ w:NSWindow,from:CGPoint,to:CGPoint){
  // Window coordinates remain stable while the divider's own frame moves.
  v.mouseDown(with:mouse(.leftMouseDown,w,from))
  for step in 1...8{let a=CGFloat(step)/8;v.mouseDragged(with:mouse(.leftMouseDragged,w,CGPoint(x:from.x+(to.x-from.x)*a,y:from.y+(to.y-from.y)*a)))}
  v.mouseUp(with:mouse(.leftMouseUp,w,to));spin()
}
func key(_ code:UInt16,_ chars:String,_ v:NSView){
  let w=v.window!;w.makeFirstResponder(v)
  if let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:w.windowNumber,
    context:nil,characters:chars,charactersIgnoringModifiers:chars,isARepeat:false,keyCode:code){v.keyDown(with:e);spin()}
}
func eval(_ script:String,_ preview:WKWebView)->Any?{
  var done=false,value:Any?,error:Error?
  preview.evaluateJavaScript(script){v,e in value=v;error=e;done=true}
  let end=Date().addingTimeInterval(4)
  while !done && Date()<end {spin(0.02)}
  if !done || error != nil {print("JS unavailable: \(String(describing:error))")}
  return done && error==nil ? value:nil
}
func geom(_ view:WKWebView,heading:Int=18)->[Double]? {
  eval("(()=>{const e=document.querySelectorAll('#body h2')[\(heading)];return e?[innerWidth,innerHeight,document.body.getBoundingClientRect().width,scrollY,e.getBoundingClientRect().top]:null})()",view) as? [Double]
}
func scroll(_ v:WKWebView,_ heading:Int,_ offset:Int){
  _=eval("document.querySelectorAll('#body h2')[\(heading)].scrollIntoView({block:'start'});window.scrollBy(0,\(offset));true",v);spin(0.5)
}
func capture(_ w:NSWindow,_ name:String,preview:WKWebView?=nil) {
  guard let output=ProcessInfo.processInfo.environment["BOTTOM_MAP_SNAPSHOTS"],let host=w.contentView, !host.bounds.isEmpty else{return}
  host.layoutSubtreeIfNeeded();host.displayIfNeeded()
  guard let rep=host.bitmapImageRepForCachingDisplay(in:host.bounds) else{return}
  host.cacheDisplay(in:host.bounds,to:rep)
  guard let image=rep.cgImage,let ctx=CGContext(data:nil,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:0,
    space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else{return}
  let bounds=CGRect(x:0,y:0,width:image.width,height:image.height)
  w.effectiveAppearance.performAsCurrentDrawingAppearance {ctx.setFillColor((w.backgroundColor ?? .windowBackgroundColor).cgColor)}
  ctx.fill(bounds);ctx.draw(image,in:bounds)
  // Actual WebKit renderer pixels, rather than a replacement drawn from text.
  if let preview,preview.window===w,!preview.isHiddenOrHasHiddenAncestor,!preview.bounds.isEmpty{
    var done=false;var webImage:NSImage?
    let config=WKSnapshotConfiguration();config.rect=preview.bounds
    preview.takeSnapshot(with:config){image,error in webImage=image;done=true;if let error{print("WebKit capture: \(error)")}}
    let end=Date().addingTimeInterval(4);while !done && Date()<end{spin(0.03)}
    var proposed=NSRect(origin:.zero,size:webImage?.size ?? .zero)
    if let snapshot=webImage?.cgImage(forProposedRect:&proposed,context:nil,hints:nil){
      let r=preview.convert(preview.bounds,to:host),sx=CGFloat(image.width)/host.bounds.width,sy=CGFloat(image.height)/host.bounds.height
      let y=host.isFlipped ? host.bounds.height-r.maxY:r.minY
      ctx.saveGState();ctx.clip(to:bounds);ctx.draw(snapshot,in:CGRect(x:r.minX*sx,y:y*sy,width:r.width*sx,height:r.height*sy));ctx.restoreGState()
      webCaptures+=1
    } else {print("WebKit capture unavailable in \(name)")}
  }
  guard let result=ctx.makeImage(),let data=NSBitmapImageRep(cgImage:result).representation(using:.png,properties:[:]) else{return}
  let file=URL(fileURLWithPath:output).appendingPathComponent(name+".png")
  do{try fm.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true);try data.write(to:file);captured+=1;print("CAPTURE \(file.path)")}
  catch{print("CAPTURE failed: \(error)")}
}
// Separate process modes use a script-created /tmp fixture and the same
// dedicated bundle domain; no real user preferences or app-group extension.
struct RestartExpected: Codable {
  let processID: Int32
  let map: UUID
  let camera: ConnectionsMapViewport
  let height: CGFloat
  let composition: Data
  let note: Data
}
func restartCase() throws {
  let note=root.appendingPathComponent("Restart Roadmap.md")
  let target=root.appendingPathComponent("Restart Python.md")
  let expectation=fixture.appendingPathComponent("expected.json")
  let restartStore=ConnectionsMapStore(root:root)
  if restartSeed {
    let sourceID=UUID(), targetID=UUID()
    let content=try NoteLinkIdentity.attach(sourceID,to:(0..<60).map{"## Section \($0)\n\nSynthetic restart document text."}.joined(separator:"\n"))
    try content.write(to:note,atomically:true,encoding:.utf8)
    try NoteLinkIdentity.attach(targetID,to:"Synthetic target").write(to:target,atomically:true,encoding:.utf8)
    let first=try restartStore.create(name:"First")
    let second=try restartStore.create(name:"Selected after restart")
    for record in [first,second] {
      let session=try ConnectionsMapSession(root:root,mapID:record.id)
      _=try session.add(noteID:sourceID,at:CGPoint(x:20,y:20))
      _=try session.add(noteID:targetID,at:CGPoint(x:260,y:20))
    }
    let initialBytes=try Data(contentsOf:restartStore.file)
    defaults.set(root.path,forKey:"notesDirectory");defaults.set(false,forKey:"startupShowHome")
    defaults.set(false,forKey:"notificationsEnabled");defaults.set(false,forKey:"widgetEnabled")
    defaults.set(false,forKey:"calendarIntegrationEnabled");defaults.set("dark",forKey:"appearance")
    let notes=NotesApp();notes.pendingRegularWindow=true;notes.applicationDidFinishLaunching(Notification(name:NSApplication.didFinishLaunchingNotification))
    require(wait("Restart seed fixture indexed",timeout:10){notes.findNode(note,in:notes.allNotes) != nil},"Seed index")
    let window=notes.window!,workspace=notes.floatingWorkspace!
    window.setContentSize(NSSize(width:1200,height:800));spin();notes.openNote(note);workspace.setSidebarVisible(true);spin()
    require(click("noteBottomMapToggle",window),"Seed map opened")
    require(pick("bottomConnectionsMapPicker",window,query:"Selected after restart"),"Seed explicit map choice")
    let canvas=find("bottomConnectionsMapCanvas",window) as! ConnectionsMapCanvas
    let startingHeight=workspace.bottomMapFrame.height
    let handle=find("noteBottomMapDivider",window)!
    let position=handle.convert(NSPoint(x:handle.bounds.midX,y:handle.bounds.midY),to:nil)
    drag(handle,window,from:position,to:CGPoint(x:position.x,y:position.y+55))
    check(workspace.bottomMapFrame.height>startingHeight+20,"Seed actual user resize")
    let startingCamera=canvas.viewport
    require(click("bottomConnectionsMapZoomIn",window),"Seed actual zoom")
    spin(0.7)
    check(canvas.viewport != startingCamera,"Seed actual local camera changed")
    check(workspace.bottomMapView?.currentMapID==second.id,"Seed selected non-default matching map")
    check(try Data(contentsOf:restartStore.file)==initialBytes,"Seed view interactions keep composition exact")
    let pending=RestartExpected(processID:ProcessInfo.processInfo.processIdentifier,map:second.id,camera:canvas.viewport,height:workspace.bottomMapFrame.height,
      composition:try Data(contentsOf:restartStore.file),note:try Data(contentsOf:note))
    try JSONEncoder().encode(pending).write(to:expectation,options:.atomic)
    capture(window,"restart-seed-map")
    // Normal open/selection/drag actions already stored per-library state.
    // Synchronize this isolated preference domain before process exit.
    defaults.synchronize()
    window.orderOut(nil)
    print("BOTTOM MAP RESTART SEED: \(passed) passed, \(failed) failed")
  } else {
    let expected=try JSONDecoder().decode(RestartExpected.self,from:Data(contentsOf:expectation))
    require(defaults.string(forKey:"notesDirectory")==root.path,"Refuse restart outside seeded fixture")
    check(ProcessInfo.processInfo.processIdentifier != expected.processID,"Cold app is genuinely a different process")
    require(!defaults.bool(forKey:"widgetEnabled"),"Restart fixture widgets disabled")
    let notes=NotesApp();notes.pendingRegularWindow=true;notes.applicationDidFinishLaunching(Notification(name:NSApplication.didFinishLaunchingNotification))
    require(wait("Second actual process indexes same synthetic library",timeout:10){notes.findNode(note,in:notes.allNotes) != nil},"Restart index")
    let window=notes.window!,workspace=notes.floatingWorkspace!
    window.setContentSize(NSSize(width:1200,height:800));spin()
    check(!workspace.isBottomMapVisible && !workspace.bottomMapRequested,"Cold app launch has map closed by default")
    if notes.currentURL != note{notes.openNote(note)}
    workspace.setSidebarVisible(true);spin()
    check(!workspace.isBottomMapVisible,"Reopening the document does not force any map")
    capture(window,"restart-closed")
    require(click("noteBottomMapToggle",window),"Cold reopen through actual note header")
    require(wait("Cold map visible"){workspace.isBottomMapVisible && find("bottomConnectionsMapCanvas",window) != nil},"Cold map open")
    let canvas=find("bottomConnectionsMapCanvas",window) as! ConnectionsMapCanvas
    check(workspace.bottomMapView?.currentMapID==expected.map,"Cold reopen restores chosen matching map")
    check(near(workspace.bottomMapFrame.height,expected.height,2),"Cold reopen restores user height")
    check(canvas.viewport==expected.camera,"Cold reopen restores independent camera exactly")
    check(try Data(contentsOf:restartStore.file)==expected.composition,"Cross-process view state never changes durable composition")
    check(try Data(contentsOf:note)==expected.note,"Cross-process reopen preserves note bytes")
    capture(window,"restart-reopened-map")
    window.orderOut(nil);defaults.removePersistentDomain(forName:domain);defaults.synchronize()
    print("BOTTOM MAP RESTART CHECK: \(passed) passed, \(failed) failed")
  }
}
if restartSeed || restartCheck {
  try restartCase()
  exit(failed>0 ? 1:0)
}

let roadID=UUID(),pythonID=UUID(),thirdID=UUID(),missingID=UUID(),ambiguousID=UUID()
func write(_ file:String,_ marker:String,id:UUID?=nil)throws->URL{
  let path=root.appendingPathComponent(file)
  let body=(0..<42).map{i in "## \(marker) — этап \(i)\n\n"+(0..<4).map{j in
    "- Пункт \(i).\(j): Проверка учебного материала с длинным русским текстом, переносом строк, практическими шагами и самостоятельным решением задач. \(marker)."
  }.joined(separator:"\n")+"\n\n"}.joined(separator:"\n")
  let content = try id.map{try NoteLinkIdentity.attach($0,to:body)} ?? body
  try content.write(to:path,atomically:true,encoding:.utf8);return path
}
let road=try write("Роадмап.md","РОАДМАП",id:roadID),python=try write("Основы Python.md","PYTHON",id:pythonID)
let third=try write("Контрольная точка.md","ТРЕТЬЯ",id:thirdID),outside=try write("Отдельная заметка без ID.md","ВНЕ КАРТ")
let ambiguous1=try write("Совпадающий ID 1.md","НЕОДНОЗНАЧНО A",id:ambiguousID),ambiguous2=try write("Совпадающий ID 2.md","НЕОДНОЗНАЧНО B",id:ambiguousID)
let originals=try [road,python,third,outside,ambiguous1,ambiguous2].map{($0,try Data(contentsOf:$0))}
let store=ConnectionsMapStore(root:root)
let primary=try store.create(name:"Учебная карта A")
let alternate=try store.create(name:"Дополнительная карта B — длинное название для проверки компактного выбора")
let empty=try store.create(name:"Пустая карта C")
let large=try store.create(name:"Большой граф D")
let p=try ConnectionsMapSession(root:root,mapID:primary.id)
let rCard=try p.add(noteID:roadID,at:CGPoint(x:20,y:20)),pCard=try p.add(noteID:pythonID,at:CGPoint(x:260,y:20))
_ = try p.add(noteID:thirdID,at:CGPoint(x:500,y:20))
let missingCard=try p.add(noteID:missingID,at:CGPoint(x:20,y:140))
let ambiguousCard=try p.add(noteID:ambiguousID,at:CGPoint(x:260,y:140))
_ = try p.connect(from:rCard,to:pCard)
let b=try ConnectionsMapSession(root:root,mapID:alternate.id)
_ = try b.add(noteID:roadID,at:CGPoint(x:70,y:20))
_ = try b.add(noteID:pythonID,at:CGPoint(x:330,y:20))
let initial=try store.load();var catalog=initial.catalog
let duplicate=ConnectionsMapCard(noteID:roadID,position:CGPoint(x:500,y:140))
catalog.maps[catalog.maps.firstIndex(where:{$0.id==primary.id})!].document.cards.append(duplicate)
let largeRow=catalog.maps.firstIndex(where:{$0.id==large.id})!
let largeCurrent=ConnectionsMapCard(noteID:roadID,position:CGPoint(x:100,y:100))
catalog.maps[largeRow].document.cards = [largeCurrent] + (0..<120).map{i in
  ConnectionsMapCard(noteID:UUID(),position:CGPoint(x:CGFloat(i%12)*500+600,y:CGFloat(i/12)*500+400))
}
_ = try store.save(catalog,expected:initial.baseline)
let mapBytes=try Data(contentsOf:store.file),initialComposition=try store.load().catalog

defaults.set(root.path,forKey:"notesDirectory");defaults.set(true,forKey:"startupShowHome")
defaults.set(false,forKey:"notificationsEnabled");defaults.set(false,forKey:"widgetEnabled")
defaults.set(false,forKey:"calendarIntegrationEnabled");defaults.set("dark",forKey:"appearance");defaults.set(true,forKey:"noteReadableWidth")
let app=NotesApp();app.pendingRegularWindow=true;app.applicationDidFinishLaunching(Notification(name:NSApplication.didFinishLaunchingNotification))
require(wait("Isolated application index ready",timeout:10){app.noteLinkGraph != nil && app.findNode(road,in:app.allNotes) != nil},"Index ready")
let w=app.window!,ws=app.floatingWorkspace!
w.setContentSize(NSSize(width:1200,height:800));spin();app.openNote(road);ws.setSidebarVisible(true);spin()
require(app.currentURL==road,"Initial note loaded")
check(!ws.isBottomMapVisible,"Map closed by default")
require(click("noteReadingToggle",w),"Reading toggle")
require(wait("Actual WebKit road map content rendered",timeout:10){
  guard app.mode.selectedSegment==1,let v=app.preview,app.previewReady else{return false}
  return (eval("document.querySelector('#body h2')?.textContent??''",v) as? String)?.contains("РОАДМАП")==true
},"Road map rendered")
let preview=app.preview!
if let reading=button("noteReadingToggle",w){check(reading.title=="Редактировать" && reading.bounds.width+1>=reading.intrinsicContentSize.width,"Wide reader button shows full Russian label without clipping")}
scroll(preview,18,34);require(geom(preview) != nil,"Actual reading document geometry")
let original=geom(preview)!,outer=w.frame,editor0=rect(ws.main,w),library0=rect(ws.sidebar,w)
check(original[3]>1000 && abs(original[4])<100,"Reading starts at deep actual paragraph")
capture(w,"01-before-reading",preview:preview)
require(click("noteBottomMapToggle",w),"Open bottom map")
require(wait("Bottom map visible below live editor"){ws.isBottomMapVisible && find("bottomConnectionsMapCanvas",w) != nil},"Bottom map mounted")
let lower=find("bottomConnectionsMapCanvas",w) as! ConnectionsMapCanvas,shell=find("noteBottomMapShell",w)!
let g=geom(preview)!,panel=rect(shell,w),editor1=rect(ws.main,w)
check(same(rect(ws.sidebar,w),library0) && w.frame==outer,"Opening map does not resize/move library or outer window")
check(horizontal(editor1,editor0) && horizontal(panel,editor1),"Map and editor share original horizontal extent")
check(!panel.intersects(editor1) && (w.contentView!.isFlipped ? panel.minY-editor1.maxY >= 1 : editor1.minY-panel.maxY >= 1),"Separate panels with visible vertical gap")
check((0.25...0.39).contains(panel.height/editor0.height),"Initial map occupies roughly a third of note")
check(near(g[0],original[0]) && near(g[2],original[2]) && near(g[4],original[4],3),"Actual Markdown reading width and anchor retained")
check(lower.currentDocumentID==roadID && lower.document.cards.contains{$0.noteID==roadID},"Initial chosen map contains current document")
check(try Data(contentsOf:store.file)==mapBytes,"Opening makes no data writes")
capture(w,"02-open-bottom-map",preview:preview)
func pick(_ trigger:String,_ owner:NSWindow,query:String,choose:Bool=true)->Bool{
  guard click(trigger,owner),wait("Search popup displayed",{liveWindow("connectionsChoiceSearch") != nil}),
    let pop=liveWindow("connectionsChoiceSearch"),let field=find("connectionsChoiceSearch",pop) as? NSSearchField,
    let table=find("connectionsChoiceResults",pop) as? NSTableView else{return false}
  pop.makeFirstResponder(field);spin(0.08);field.stringValue=query;field.currentEditor()?.string=query
  if let action=field.action {_=NSApp.sendAction(action,to:field.target,from:field)};spin()
  check(table.numberOfRows==1,"Unique search choice: "+query);guard table.numberOfRows==1 else{return false}
  if query.contains("Дополнительная карта B") {capture(pop,"12a-map-picker")}
  table.selectRowIndexes(IndexSet(integer:0),byExtendingSelection:false)
  // Actual field editor's keyboard dispatcher, not direct model mutation.
  if let editor=field.currentEditor() as? NSTextView,let delegate=field.delegate {
    let action:Selector=choose ? #selector(NSResponder.insertNewline(_:)):#selector(NSResponder.cancelOperation(_:))
    check(delegate.control?(field,textView:editor,doCommandBy:action)==true,"Return/Escape handled in actual search control")
  } else{check(false,"Search retains a field editor");return false}
  spin();return wait("Picker closes after keyboard command"){liveWindow("connectionsChoiceSearch")==nil}
}
if ws.bottomMapView?.currentMapID != primary.id {require(pick("bottomConnectionsMapPicker",w,query:"Учебная карта A"),"Select first named map")}
func select(_ card:UUID,_ canvas:ConnectionsMapCanvas,count:Int=1)->Bool{
  guard let r=canvas.cardRect(id:card) else{return false}
  let part=canvas.bounds.intersection(r.insetBy(dx:12,dy:8))
  guard !part.isEmpty else{print("Card outside viewport: \(r), \(canvas.bounds)");return false}
  mouseClick(canvas,NSPoint(x:part.midX,y:part.midY),count:count)
  check(canvas.selectedCard==card,"Actual click selects exact card ID");return true
}
func fitBottom(){
  let b=surfaces(w).compactMap{$0 as? NSButton}.first{!$0.isHiddenOrHasHiddenAncestor && $0.isEnabled && $0.isDescendant(of:shell) &&
    ($0.accessibilityLabel() ?? "").localizedCaseInsensitiveContains("Вместить")}
  b?.performClick(nil);spin()
}
let initialCamera=lower.viewport
if click("bottomConnectionsMapZoomIn",w){
  check(lower.viewport != initialCamera,"Bottom zoom changes actual viewport")
  check(try Data(contentsOf:store.file)==mapBytes,"Bottom zoom changes local camera only")
}
let panStart = [CGPoint(x:18,y:18),CGPoint(x:lower.bounds.width-20,y:lower.bounds.height-20),CGPoint(x:lower.bounds.midX,y:lower.bounds.height-24)]
  .first { point in lower.bounds.contains(point) && !lower.document.cards.contains(where:{lower.cardRect(id:$0.id)?.insetBy(dx:-10,dy:-10).contains(point)==true}) }
if let panStart{
  let start=lower.convert(panStart,to:nil),before=lower.viewport
  drag(lower,w,from:start,to:CGPoint(x:start.x+24,y:start.y+12));spin(0.35)
  check(lower.viewport != before,"Empty-canvas drag pans actual lower viewport")
  check(try Data(contentsOf:store.file)==mapBytes,"Pan does not persist composition or shared camera")
}else{print("UNVERIFIED: no empty exposed point for bottom pan in fixture")}
fitBottom()
let compactHeader=find("bottomConnectionsMapHeader",w)!
let compactHeaderButtons=descendants(compactHeader).compactMap{$0 as? NSButton}.filter{!$0.isHiddenOrHasHiddenAncestor}
check(Set(compactHeaderButtons.compactMap{$0.identifier?.rawValue})==Set(["bottomConnectionsMapPicker","bottomConnectionsMapSearch","bottomConnectionsMapExpand","bottomConnectionsMapClose"]) && compactHeaderButtons.count==4,
  "Compact bottom header contains only map/search and expand/close")
check(compactHeaderButtons.allSatisfy{rect($0,w).height>=27 && rect($0,w).width>=27},"All four header controls have native compact hit targets")
func bottomContextMenu(cardID:UUID?=nil)->NSMenu? {
  let point:CGPoint?
  if let cardID,let card=lower.cardRect(id:cardID) {
    let visible=card.intersection(lower.bounds);point=visible.isEmpty ? nil : CGPoint(x:visible.midX,y:visible.midY)
  } else {
    // Express the same 7×7 sampling grid with explicit CGFloat temporaries.
    // The Intel CI Swift type checker timed out solving nested map/flatMap.
    var candidates: [CGPoint] = []
    for y in 0..<7 {
      let py: CGFloat = lower.bounds.height * (CGFloat(y) + 0.5) / 7
      for x in 0..<7 {
        let px: CGFloat = lower.bounds.width * (CGFloat(x) + 0.5) / 7
        candidates.append(CGPoint(x: px, y: py))
      }
    }
    point=candidates.first{candidate in !lower.document.cards.contains{lower.cardRect(id:$0.id)?.contains(candidate)==true}}
  }
  guard let point else{return nil}
  return lower.menu(for:mouse(.rightMouseDown,w,lower.convert(point,to:nil)))
}
func invokeBottomContext(_ id:String,_ menu:NSMenu)->Bool {
  guard let item=menu.items.first(where:{$0.identifier?.rawValue==id}),item.isEnabled,let action=item.action else{return false}
  let result=NSApp.sendAction(action,to:item.target,from:item);spin();return result
}
let selectionBeforeContext=lower.selectedCard
if let mapContext=bottomContextMenu() {
  check(mapContext.items.compactMap{$0.identifier?.rawValue}==["bottomConnectionsMapCurrent","bottomConnectionsMapCollapse"] && lower.selectedCard==selectionBeforeContext,
    "Blank canvas opens actual map context actions without selecting or changing document")
  require(invokeBottomContext("bottomConnectionsMapCurrent",mapContext),"Contextual show-current command is reachable")
  check(lower.selectedCard.flatMap{lower.documentID(for:$0)}==roadID && app.currentURL==road,"Context action selects current card without opening or editing document")
  check(try Data(contentsOf:store.file)==mapBytes,"Contextual current reveal only changes local camera")
}else{check(false,"Blank canvas context menu available")}
fitBottom()
if !select(pCard,lower){fitBottom();require(select(pCard,lower),"Target card visible")}
if let cardContext=bottomContextMenu(cardID:pCard) {
  check(cardContext.items.map(\.title).contains("Перейти") && cardContext.items.map(\.title).contains("Открыть карту полностью") && cardContext.items.contains{$0.identifier?.rawValue=="bottomConnectionsMapCurrent"},
    "Card context retains normal navigation plus map-level commands")
  check(lower.selectedCard==pCard && app.currentURL==road,"Context opens exact card action without navigation")
}else{check(false,"Real selected-card context menu available")}
func checkActionClearance(_ window:NSWindow,_ zoomID:String) {
  guard let dock=find(zoomID,window) else{check(false,"Visible zoom dock for overlap measurement");return}
  let dr=rect(dock,window)
  for id in ["connectionsMapOpen","connectionsMapSelectedActions"] {
    if let action=find(id,window){check(!rect(action,window).intersects(dr),"Selected card action does not overlap zoom dock: "+id)}
  }
}
let arrowTarget=lower.document.cards.first(where:{$0.noteID==thirdID})?.id
key(124,String(UnicodeScalar(NSRightArrowFunctionKey)!),lower)
check(lower.selectedCard==arrowTarget && app.currentURL==road,"Right arrow selects next actual card without opening")
key(123,String(UnicodeScalar(NSLeftArrowFunctionKey)!),lower)
check(lower.selectedCard==pCard && app.currentURL==road,"Left arrow restores target before Go")
let camera=lower.viewport
checkActionClearance(w,"bottomConnectionsMapZoomDock")
check(app.currentURL==road && lower.currentDocumentID==roadID && lower.selectedCard==pCard,"Click selects future target without opening")
capture(w,"03-selected-card",preview:preview)
require(click("connectionsMapOpen",w),"Actual Перейти button")
func rendered(_ url:URL,_ marker:String)->Bool {app.currentURL==url && app.mode.selectedSegment==1 && (eval("document.querySelector('#body h2')?.textContent??''",preview) as? String)?.contains(marker)==true}
require(wait("Перейти opens Python in same reader",timeout:8){rendered(python,"PYTHON")},"Python reading navigation")
check(ws.isBottomMapVisible && lower.window===w && app.preview===preview && lower.currentDocumentID==pythonID,"Same window, reader and bottom map stay live")
check(lower.viewport==camera && same(rect(ws.sidebar,w),library0),"Navigation preserves map orientation and library")
check(try Data(contentsOf:store.file)==mapBytes,"Navigation modifies neither composition nor persisted camera")
scroll(preview,11,21);let pythonReading=geom(preview,heading:11)!
capture(w,"04-python-reading",preview:preview)
require(click("noteMapBack",w),"Back button")
require(wait("Back resolves original note",timeout:8){rendered(road,"РОАДМАП")},"Back navigation")
_ = wait("Back restores actual reading anchor",timeout:4){geom(preview).map{near($0[4],original[4],5)} ?? false}
check(lower.viewport==camera && lower.currentDocumentID==roadID,"Back preserves map orientation/current marker")
capture(w,"05-back-reading",preview:preview)
require(click("noteMapForward",w),"Forward button")
_ = wait("Forward restores Python reading anchor",timeout:6){rendered(python,"PYTHON") && (geom(preview,heading:11).map{near($0[4],pythonReading[4],5)} ?? false)}
require(click("noteMapBack",w),"Back again")
require(wait("Return road before resize"){rendered(road,"РОАДМАП")},"Continue scenario")
let height=rect(shell,w).height,divider=find("noteBottomMapDivider",w)!
let d=divider.convert(NSPoint(x:divider.bounds.midX,y:divider.bounds.midY),to:nil)
drag(divider,w,from:d,to:NSPoint(x:d.x,y:d.y+55))
let resized=rect(shell,w).height
check(resized>height+20 && same(rect(ws.sidebar,w),library0) && horizontal(rect(ws.main,w),editor0),"Divider drag changes only editor/map heights")
check(lower.viewport==camera,"Resize preserves camera")
capture(w,"06-resized-map",preview:preview)
if let mapContext=bottomContextMenu() {
  require(invokeBottomContext("bottomConnectionsMapCollapse",mapContext),"Context collapse command is reachable")
  check(ws.isBottomMapCollapsed,"Explicit context collapse retains compact map header")
  require(click("noteBottomMapRestore",w),"Restore collapsed panel")
  check(!ws.isBottomMapCollapsed && near(rect(shell,w).height,resized) && lower.viewport==camera && ws.bottomMapView?.currentMapID==primary.id,
    "Context collapse and restore retain user height, local camera and selected map")
}else{check(false,"Canvas context available after resize")}
require(click("bottomConnectionsMapExpand",w),"Expand full graph")
require(wait("Same main window hosts full graph"){ws.isFullGraphVisible && find("connectionsMapCanvas",w) != nil},"Full map")
let full=find("connectionsMapCanvas",w) as! ConnectionsMapCanvas
let controller=app.ensureConnectionsMapController()
check(controller.currentMapID==primary.id && full.document.cards==lower.document.cards && full.document.edges==lower.document.edges,"Full graph shares selected composition")
capture(w,"07-full-map")
if click("connectionsMapPicker",w),wait("Full graph uses the actual same searchable selector",{liveWindow("connectionsChoiceSearch") != nil}),
  let pop=liveWindow("connectionsChoiceSearch"),let field=find("connectionsChoiceSearch",pop) as? NSSearchField,
  let table=find("connectionsChoiceResults",pop) as? NSTableView {
  check(table.numberOfRows==4,"Full map selector presents all four same named maps")
  let cells=(0..<table.numberOfRows).compactMap{table.view(atColumn:0,row:$0,makeIfNecessary:true)}
  check(cells.flatMap(descendants).compactMap{$0 as? NSTextField}.contains{$0.stringValue.hasPrefix("✓  Учебная карта A")},
    "Full selector visibly marks currently selected map")
  check(cells.contains{($0.toolTip ?? "").contains("длинное название для проверки компактного выбора")},
    "Long map title remains available via actual row tooltip")

  capture(pop,"07a-full-map-picker")
  pop.makeFirstResponder(field);spin(0.05)
  if let editor=field.currentEditor() as? NSTextView,let delegate=field.delegate{
    check(delegate.control?(field,textView:editor,doCommandBy:#selector(NSResponder.cancelOperation(_:)))==true,
      "Escape dismisses full map selector")
    _ = wait("Full map selector closed"){liveWindow("connectionsChoiceSearch")==nil}
  }else{check(false,"Full map selector has a field editor")}
}
if select(rCard,full) {checkActionClearance(w,"connectionsMapZoomDock")}
let localCamera=lower.viewport
require(click("connectionsMapZoomIn",w),"Full zoom")
check(lower.viewport==localCamera,"Full camera does not overwrite bottom camera")
check(try Data(contentsOf:store.file)==mapBytes,"Full zoom never rewrites map file")
require(click("fullGraphReturnToNote",w),"Return to note")
require(wait("Original note and opened bottom map restored"){app.currentURL==road && ws.isBottomMapVisible && !ws.isFullGraphVisible},"Return from full")
check(near(rect(shell,w).height,resized) && same(rect(ws.sidebar,w),library0),"Return restores map height and library geometry")
check(lower.viewport==localCamera && app.mode.selectedSegment==1 && app.preview===preview,"Return restores reading and independent camera")
_ = wait("Reading anchor restored after full graph",timeout:4){geom(preview).map{near($0[4],original[4],5)} ?? false}
capture(w,"08-return-map",preview:preview)
w.makeFirstResponder(lower)
require(click("bottomConnectionsMapClose",w),"Panel close")
require(wait("Map closes, original reading restored"){!ws.isBottomMapVisible && app.currentURL==road},"Close graph")
check((w.firstResponder as? NSView).map{$0===preview || $0.isDescendant(of:preview)}==true,"Closing map returns keyboard focus to live reader")
check(same(rect(ws.main,w),editor0) && same(rect(ws.sidebar,w),library0) && w.frame==outer,"Close restores exact original native panel geometry")
check(geom(preview).map{near($0[4],original[4],5)} ?? false,"Closing restores actual WebKit scroll position")
capture(w,"09-after-close-reading",preview:preview)
require(click("noteBottomMapToggle",w),"Reopen bottom panel")
check(ws.isBottomMapVisible && ws.bottomMapView?.currentMapID==primary.id && near(rect(shell,w).height,resized),"Reopen remembers named map and user height")
check(lower.viewport==localCamera,"Reopen retains local bottom camera")
require(click("noteReadingToggle",w),"Editor mode")
require(app.mode.selectedSegment==0,"Editing mode active")
let selected=NSRange(location:3500,length:18)
app.editor.setSelectedRange(selected);app.editor.scrollRangeToVisible(selected);spin()
let oldEditorScroll=app.editorScroll.contentView.bounds.origin
require(select(pCard,lower),"Editing target card")
require(click("connectionsMapOpen",w),"Edit-mode transition")
check(app.currentURL==python && app.mode.selectedSegment==0 && ws.isBottomMapVisible,"Editing stays editing in same live panel")
require(click("noteMapBack",w),"Return previous editor")
check(app.currentURL==road && app.mode.selectedSegment==0 && app.editor.selectedRange()==selected,"Back restores actual NSTextView selection")
check(near(app.editorScroll.contentView.bounds.origin.y,oldEditorScroll.y,20),"Back restores editor scroll vicinity")
capture(w,"10-edit-selection")
if select(pCard,lower,count:2){
  check(app.currentURL==python && app.mode.selectedSegment==0 && ws.isBottomMapVisible,"Double-click opens actual card in editor")
  _ = click("noteMapBack",w)
  check(app.currentURL==road,"Back after double-click")
}
if pick("bottomConnectionsMapPicker",w,query:"Дополнительная карта B",choose:false){
  check(ws.bottomMapView?.currentMapID==primary.id,"Escape on map search keeps selected map")
}
check(originals.allSatisfy{(try? Data(contentsOf:$0.0))==$0.1},"Navigation never alters original Markdown")
check(try Data(contentsOf:store.file)==mapBytes,"Entire navigation scenario leaves persisted composition exact")

// Explicit map choice must not auto-switch. Missing/ambiguous targets never open.
require(pick("bottomConnectionsMapPicker",w,query:"Дополнительная карта B"),"Select alternative map")
check(ws.bottomMapView?.currentMapID==alternate.id && lower.currentDocumentID==roadID,"Explicit alternate map selection")
capture(w,"11-alternate-map")
require(pick("bottomConnectionsMapPicker",w,query:"Пустая карта C"),"Select empty map")
check(ws.bottomMapView?.currentMapID==empty.id && lower.document.cards.isEmpty && button("bottomConnectionsMapAddCurrent",w)?.isEnabled==true,"Explicit empty map stays selected, offers add current")
capture(w,"12-empty-map")
app.openNote(outside);spin()
check(app.currentURL==outside && lower.currentDocumentID==nil && ws.bottomMapView?.currentMapID==empty.id,"Note with no ID has no current card, selected map retained")
if let mapContext=bottomContextMenu() {
  check(mapContext.items.first(where:{$0.identifier?.rawValue=="bottomConnectionsMapCurrent"})?.isEnabled==false,
    "Context current reveal is disabled when the note has no card")
}else{check(false,"Empty map still exposes map context menu")}
check(try Data(contentsOf:outside)==originals[3].1 && Data(contentsOf:store.file)==mapBytes,"Outside-note opens without ID allocation or card")
check(surfaces(w).compactMap{$0 as? NSTextField}.contains{!$0.isHiddenOrHasHiddenAncestor && $0.stringValue=="Заметка пока не добавлена на карту"},"Visible honest no-membership status")
capture(w,"13-note-outside-maps")
try store.remove(store.load().catalog.maps.first(where:{$0.id==empty.id})!)
app.refreshTree();spin(1)
check(ws.bottomMapView?.currentMapID != empty.id || lower.document.cards.isEmpty,"Deleted map leaves no phantom composition")
check(try Data(contentsOf:outside)==originals[3].1,"Deleted map cannot mutate note")
require(pick("bottomConnectionsMapPicker",w,query:"Учебная карта A"),"Return named map")
fitBottom()
if select(duplicate.id,lower){
  check(lower.selectedCard==duplicate.id && lower.currentDocumentID==nil,"Repeated document cards have distinct selected instance IDs")
  require(click("connectionsMapOpen",w),"Open duplicate card instance")
  check(app.currentURL==road && lower.selectedCard==duplicate.id,"Opening duplicate preserves selected instance")
}else{check(false,"Duplicate card accessible in view")}
for c in [missingCard,ambiguousCard]{
  if select(c,lower){
    check(button("connectionsMapOpen",w)?.isEnabled != true,"Unavailable/ambiguous card disables Go")
    checkActionClearance(w,"bottomConnectionsMapZoomDock")
    let previous=app.currentURL;key(36,"\r",lower)
    check(app.currentURL==previous,"Return on unavailable/ambiguous card never resolves by similar name")
  }else{check(false,"Unavailable fixture card visible")}
}
let cameraBeforeNarrow=lower.viewport
w.setContentSize(NSSize(width:640,height:430));spin()
check(w.contentView!.bounds.width<700 && ws.isBottomMapVisible,"Narrow window keeps bottom map accessible without expanding itself")
check(ws.isBottomMapCollapsed && rect(shell,w).height<=50 && app.editorScroll.bounds.height>=139,
  "At 640×430 map automatically collapses to header and keeps useful editor viewport")
check(!rect(ws.main,w).intersects(rect(shell,w)),"Narrow layout retains non-overlapping panels")
check(find("noteBottomMapDivider",w)==nil && button("noteBottomMapRestore",w)?.isEnabled != true,"Automatic collapse hides impossible resize/restore controls")
if let reading=button("noteReadingToggle",w){check(reading.bounds.width+1>=reading.intrinsicContentSize.width && reading.accessibilityLabel()=="Чтение","Narrow editor mode preserves full accessible label")}
capture(w,"14-narrow-map")
w.setContentSize(NSSize(width:1200,height:800));spin()
check(!ws.isBottomMapCollapsed && near(rect(shell,w).height,resized,5) && lower.viewport==cameraBeforeNarrow,
  "Wide return restores user height and exact camera after collapse")
w.setContentSize(NSSize(width:640,height:680));spin()
if !ws.isBottomMapCollapsed{
  fitBottom()
  if select(duplicate.id,lower){checkActionClearance(w,"bottomConnectionsMapZoomDock")}
  capture(w,"14a-narrow-expanded")
}
w.setContentSize(NSSize(width:1200,height:800));spin()
if pick("bottomConnectionsMapPicker",w,query:"Большой граф D"){
  check(lower.document.cards.count==121 && lower.viewport.zoom>=0.65,
    "Large map opens with readable zoom, not miniature fit-all")
  if let card=lower.cardRect(id:largeCurrent.id){check(lower.bounds.intersects(card),"Large map initially displays actual current card")}
  capture(w,"14b-large-map")
  require(pick("bottomConnectionsMapPicker",w,query:"Учебная карта A"),"Return primary after large composition")
}
for theme in ["light","dark","system"]{
  defaults.set(theme,forKey:"appearance");app.applyTheme();spin(0.4)
  check(ws.isBottomMapVisible && find("bottomConnectionsMapPicker",w) != nil,"Map controls reachable in "+theme+" appearance")
  capture(w,"15-"+theme+"-map")
}
check(originals.allSatisfy{(try? Data(contentsOf:$0.0))==$0.1},"All original fixture documents unchanged")
let remaining=try store.load().catalog.maps
check(remaining.first(where:{$0.id==primary.id})?.document==initialComposition.maps.first(where:{$0.id==primary.id})?.document,"Shared map cards, edges and persisted viewport unchanged")

func chooseDropdown(_ title:String)->Bool {
  let matches=NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(descendants).compactMap{$0 as? NSButton}
    .filter{String(describing:type(of:$0))=="DropdownRow" && $0.accessibilityLabel()==title}
  check(matches.count==1 && matches[0].isEnabled,"Actual reachable dropdown command: "+title)
  guard matches.count==1,matches[0].isEnabled else{return false}
  matches[0].performClick(nil);spin();return true
}
func confirm(_ title:String,_ operation:()->Void)->Bool{
  var clicked=false
  DispatchQueue.main.asyncAfter(deadline:.now()+0.12){
    guard let modal=NSApp.modalWindow,let target=surfaces(modal).compactMap({$0 as? NSButton}).first(where:{$0.title==title}) else{return}
    clicked=true;target.performClick(nil)
  }
  DispatchQueue.main.asyncAfter(deadline:.now()+2){if !clicked && NSApp.modalWindow != nil {NSApp.abortModal()}}
  operation();spin();check(clicked,"Actual confirmation clicked: "+title);return clicked
}
func openFromLibrary(_ url:URL)->Bool{
  guard let n=app.findNode(url,in:app.tree) else{return false}
  let row=app.outline.row(forItem:n)
  guard row>=0 else{return false}
  app.outline.selectRowIndexes(IndexSet(integer:row),byExtendingSelection:false)
  app.openSelection();spin()
  return app.currentURL==url
}

// Dirty-note safety, including an atomic external replacement. Do not assign
// app.dirty directly: edit via NSTextView exactly as the normal editor does.
require(openFromLibrary(road),"Road map through actual library selection")
if app.mode.selectedSegment==1 {require(click("noteReadingToggle",w),"Editor mode for conflict")}
fitBottom()
if !select(pCard,lower){check(false,"Dirty-check destination visible")}
else{
  let historyBefore=(app.mapBackHistory.count,app.mapForwardHistory.count)
  let originalText=app.editor.string
  app.editor.setSelectedRange(NSRange(location:0,length:0))
  app.editor.insertText("НЕСОХРАНЁННАЯ ЛОКАЛЬНАЯ ПРАВКА\n",replacementRange:NSRange(location:0,length:0))
  spin(0.1)
  check(app.dirty && app.editor.string != originalText,"Actual editor insertion registers dirty draft")
  let external=try NoteLinkIdentity.attach(roadID,to:originalText+"\nВНЕШНЯЯ ВЕРСИЯ")
  try external.write(to:road,atomically:true,encoding:.utf8)
  spin(0.55)
  check(app.dirty && app.editor.string.contains("НЕСОХРАНЁННАЯ ЛОКАЛЬНАЯ ПРАВКА"),"External replacement does not erase unsaved local text")
  _ = confirm("Отмена"){_ = click("connectionsMapOpen",w)}
  check(app.currentURL==road && app.dirty && app.editor.string.contains("НЕСОХРАНЁННАЯ ЛОКАЛЬНАЯ ПРАВКА"),
    "Cancelling graph transition preserves unsaved note and editor")
  check(app.mapBackHistory.count==historyBefore.0 && app.mapForwardHistory.count==historyBefore.1,"Cancelled transition does not mutate history")
  check(try String(contentsOf:road,encoding:.utf8)==external,"Cancelled transition preserves external file version")
  // The explicitly confirmed discard is confined to this synthetic fixture.
  _ = confirm("Не сохранять"){_ = click("connectionsMapOpen",w)}
  require(wait("Explicit discard permits graph transition"){app.currentURL==python && !app.dirty},"Dirty case must complete before further operations")
  check(try String(contentsOf:road,encoding:.utf8)==external,"Discard leaves external file intact")
  try originals[0].1.write(to:road,options:.atomic);app.refreshTree();spin(0.6)
}


// Save & return from a note without a portable ID. Save can replace inode
// AND rename; navigation must record the known saved path, not old inode.
require(openFromLibrary(outside),"Open un-ID source through ordinary library")
let savedPrefix="СОХРАНЁННАЯ ПРОБНАЯ ПРАВКА\n"
let savedURL=root.appendingPathComponent("Переименованный черновик.md")
app.titleField.stringValue="Переименованный черновик"
app.editor.setSelectedRange(NSRange(location:0,length:0))
app.editor.insertText(savedPrefix,replacementRange:NSRange(location:0,length:0))
let savedSelection=NSRange(location:500,length:9)
app.editor.setSelectedRange(savedSelection);app.editor.scrollRangeToVisible(savedSelection);spin(0.1)
check(app.dirty && app.currentMapDocumentID()==nil,"Un-ID source has real dirty draft without allocating identity")
fitBottom()
if select(pCard,lower){
  _ = confirm("Сохранить"){_ = click("connectionsMapOpen",w)}
  require(wait("Save then navigate to another document"){app.currentURL==python && !app.dirty},"Save target transition")
  check(try String(contentsOf:savedURL,encoding:.utf8).contains(savedPrefix),"Explicit Save retains local text in renamed file")
  if click("noteMapBack",w){
    require(wait("Back resolves atomically saved and renamed un-ID source"){app.currentURL==savedURL},"Known save identity back")
    check(app.editor.string.contains(savedPrefix) && app.editor.selectedRange()==savedSelection,
      "Back restores saved text and editor selection for un-ID source")
  }
  if select(pCard,lower){_ = click("connectionsMapOpen",w)}
  check(app.currentURL==python,"Leave saved synthetic source before external replacement")
  if app.currentURL==python {
    let historyCount=app.mapBackHistory.count
    try "ВНЕШНЯЯ ЗАМЕНА БЕЗ ИДЕНТИФИКАТОРА".write(to:savedURL,atomically:true,encoding:.utf8)
    app.refreshTree();spin(0.5)
    _ = click("noteMapBack",w)
    check(app.currentURL==python && app.mapBackHistory.count==historyCount,
      "Back refuses unrelated external replacement of an un-ID history file")
    check(try String(contentsOf:savedURL,encoding:.utf8)=="ВНЕШНЯЯ ЗАМЕНА БЕЗ ИДЕНТИФИКАТОРА",
      "Refused history target leaves external replacement intact")
    // Explicitly clean only generated synthetic files before final byte checks.
    try originals[3].1.write(to:outside,options:.atomic)
    if fm.fileExists(atPath:savedURL.path){try fm.removeItem(at:savedURL)}
    app.refreshTree();spin(0.4)
  }
}else{check(false,"Un-ID Save transition destination visible")}

// Shared composition across independently visible graph windows. Edit via
// actual card drag events, and verify both renderer state and durable catalog.
require(click("bottomConnectionsMapExpand",w),"Full graph for two-window test")
require(wait("Full graph visible"){ws.isFullGraphVisible && find("connectionsMapCanvas",w) != nil},"Full map for two windows")
let shared=find("connectionsMapCanvas",w) as! ConnectionsMapCanvas
require(click("connectionsMapActions",w),"Open full graph action menu")
if chooseDropdown("Новое окно той же карты"){
  let secondReady=wait("Second native graph window opens",timeout:5){
    NSApp.windows.contains{$0 !== w && $0.isVisible && $0.identifier?.rawValue=="connectionsMapWindow" && find("connectionsMapCanvas",$0) != nil}
  }
  if secondReady,let otherWindow=NSApp.windows.first(where:{$0 !== w && $0.isVisible && $0.identifier?.rawValue=="connectionsMapWindow" && find("connectionsMapCanvas",$0) != nil}),
    let otherCanvas=find("connectionsMapCanvas",otherWindow) as? ConnectionsMapCanvas{
    check(shared.document.cards==otherCanvas.document.cards && shared.document.edges==otherCanvas.document.edges,"Two windows initially agree on shared composition")
    let originalCamera=shared.viewport;_ = click("connectionsMapZoomIn",otherWindow)
    check(shared.viewport==originalCamera,"Second-window camera independent of first")
    _ = click("connectionsMapFit",w);_ = click("connectionsMapFit",otherWindow)
    func moveCard(_ v:ConnectionsMapCanvas,_ win:NSWindow,_ id:UUID,_ dx:CGFloat)->Bool{
      guard let r=v.cardRect(id:id),v.bounds.contains(CGPoint(x:r.midX,y:r.midY)) else{return false}
      let point=v.convert(CGPoint(x:r.midX,y:r.midY),to:nil)
      drag(v,win,from:point,to:CGPoint(x:point.x+dx,y:point.y+12));return true
    }
    let position0=shared.document.cards.first(where:{$0.id==rCard})!.position
    if moveCard(shared,w,rCard,32){
      _ = wait("First window drag persists actual new card coordinate"){
        shared.document.cards.first(where:{$0.id==rCard})?.position != position0
      }
      let position1=shared.document.cards.first(where:{$0.id==rCard})!.position
      _ = wait("Second window observes first drag",timeout:5){otherCanvas.document.cards.first(where:{$0.id==rCard})?.position==position1}
      if moveCard(otherCanvas,otherWindow,rCard,-25){
        _ = wait("Second window edit persists",timeout:5){otherCanvas.document.cards.first(where:{$0.id==rCard})?.position != position1}
        let position2=otherCanvas.document.cards.first(where:{$0.id==rCard})!.position
        _ = wait("First window observes second drag",timeout:5){shared.document.cards.first(where:{$0.id==rCard})?.position==position2}
        check(try store.load().catalog.maps.first(where:{$0.id==primary.id})?.document.cards.first(where:{$0.id==rCard})?.position==position2,
          "Both window edits reach durable composition, no stale overwrite")
        check(click("connectionsMapUndo",otherWindow),"Second window undo command stays available")
        _ = wait("Undo in one window reaches the other",timeout:5){shared.document.cards.first(where:{$0.id==rCard})?.position==position1}
        check(click("connectionsMapRedo",otherWindow),"Second window redo command stays available")
        _ = wait("Redo in one window reaches the other",timeout:5){shared.document.cards.first(where:{$0.id==rCard})?.position==position2}
      } else{check(false,"Second window card visible for actual drag")}
    } else{check(false,"First window card visible for actual drag")}
    capture(otherWindow,"16-second-window")
    otherWindow.close();spin()
  }
}
require(click("fullGraphReturnToNote",w),"Return after two-window test")
check(ws.isBottomMapVisible,"Bottom panel still open after two-window composition")
let groupedCamera=lower.viewport,groupedView=ws.bottomMapView
ws.addDockTab("folders");spin()
if click("auxiliaryPanelMenu",w) && chooseDropdown("Добавить вкладку…") && chooseDropdown("Карта заметки"){
  check(ws.isBottomMapGrouped && !ws.isBottomMapVisible && ws.bottomMapView===groupedView,
    "Explicit group command reuses same live map view in auxiliary tab")
  capture(w,"16a-grouped-map")
  if click("folders",w){check(ws.bottomMapView?.isHidden==true,"Selecting other real tab hides grouped map")}
  if click("noteMap",w){check(ws.bottomMapView?.isHidden==false && ws.bottomMapView===groupedView,"Selecting map tab reveals same instance")}
  if click("auxiliaryPanelMenu",w) && chooseDropdown("Вернуть карту под заметку"){
    check(!ws.isBottomMapGrouped && ws.isBottomMapVisible && ws.bottomMapView===groupedView && lower.viewport==groupedCamera,
      "Returning map under note preserves view and independent camera")
    _ = click("auxiliaryPanelClose",w);spin()
  }
}


// A file picker may be a remote system service on modern macOS. Try its normal
// modal confirmation in the isolated process, never change global permissions.
// If its controls are not inspectable, cancel promptly and mark the coverage.
let emptyRoot=fixture.appendingPathComponent("Вторая библиотека",isDirectory:true)
try fm.createDirectory(at:emptyRoot,withIntermediateDirectories:true)
let isolatedNote=emptyRoot.appendingPathComponent("Чистая библиотека.md")
try "Новая библиотека без карт".write(to:isolatedNote,atomically:true,encoding:.utf8)
precondition(!WidgetBoardBridge.available,"Refusing library switch with an available shared widget bridge")
func chooseLibrary(_ url:URL)->Bool{
  var confirmed=false
  DispatchQueue.main.asyncAfter(deadline:.now()+0.18){
    guard let panel=NSApp.modalWindow as? NSOpenPanel else{return}
    panel.directoryURL=url
    if let target=surfaces(panel).compactMap({$0 as? NSButton}).first(where:{$0.title==panel.prompt && $0.isEnabled}){
      confirmed=true;target.performClick(nil)
    }
  }
  DispatchQueue.main.asyncAfter(deadline:.now()+2.5){if !confirmed && NSApp.modalWindow != nil{NSApp.abortModal()}}
  app.chooseStorage();spin()
  return app.root.standardizedFileURL.path==url.standardizedFileURL.path
}
let switchOldCamera=lower.viewport
let switchOldHeight=ws.bottomMapFrame.height
let switchOldMap=ws.bottomMapView?.currentMapID
let systemChooserSucceeded=chooseLibrary(emptyRoot)
if !systemChooserSucceeded {
  print("UNVERIFIED: system library chooser remotely rendered; safely cancelled without permissions. Exercising the same guarded production selection method.")
  check(app.root.standardizedFileURL.path==root.standardizedFileURL.path && ws.isBottomMapVisible,
    "Cancelling system chooser keeps original library/map")
  require(app.switchLibrary(to:emptyRoot),"Production library selection")
}
_ = wait("Switched library is indexed"){app.findNode(isolatedNote,in:app.allNotes) != nil}
check(!ws.isBottomMapVisible && ws.bottomMapView==nil && app.mapBackHistory.isEmpty && app.mapForwardHistory.isEmpty,
  "Switch resets previous map and navigation history")
check(!app.switchLibrary(to:isolatedNote) && app.root.standardizedFileURL.path==emptyRoot.standardizedFileURL.path,
  "Production switch rejects non-directory without altering library")
if openFromLibrary(isolatedNote){
  require(click("noteBottomMapToggle",w),"Open no-map library via note header")
  check(ws.bottomMapView?.currentMapID==nil && ws.bottomMapView?.canvas.document.cards.isEmpty==true &&
    !fm.fileExists(atPath:ConnectionsMapStore(root:emptyRoot).file.path),"No-map state creates no map file or inherited composition")
  check(surfaces(w).compactMap{$0 as? NSTextField}.contains{!$0.isHiddenOrHasHiddenAncestor && $0.stringValue=="Заметка пока не добавлена на карту"},
    "No-map library communicates honest empty state")
  capture(w,"17-no-map-library")
}else{check(false,"Open isolated note from library")}
require(app.switchLibrary(to:root),"Return through same production library switch")
_ = wait("Original library indexed again"){app.findNode(road,in:app.allNotes) != nil}
check(!ws.isBottomMapVisible && ws.bottomMapView==nil && app.mapBackHistory.isEmpty,
  "Returning library resets other map and history")
if openFromLibrary(road){
  require(click("noteBottomMapToggle",w),"Reopen selected original map")
  check(ws.bottomMapView?.currentMapID==switchOldMap && ws.bottomMapView?.canvas.viewport==switchOldCamera &&
    near(ws.bottomMapFrame.height,switchOldHeight,5),"Returning library restores prior selected map, height and local camera")
  check(ws.bottomMapView?.canvas.document.cards.count==6,"Original library composition remains available")
  capture(w,"18-return-library")
}else{check(false,"Open original note after returning library")}
// Exercise remaining old full-graph commands against disposable synthetic map.
func nameAlert(_ value:String,_ operation:()->Void)->Bool {
  var confirmed=false
  DispatchQueue.main.asyncAfter(deadline:.now()+0.12){
    guard let modal=NSApp.modalWindow,
      let field=surfaces(modal).compactMap({$0 as? NSTextField}).first(where:{$0.isEditable}),
      let save=surfaces(modal).compactMap({$0 as? NSButton}).first(where:{$0.title=="Сохранить"}) else{return}
    field.stringValue=value;field.currentEditor()?.string=value;confirmed=true;save.performClick(nil)
  }
  DispatchQueue.main.asyncAfter(deadline:.now()+2){if !confirmed && NSApp.modalWindow != nil {NSApp.abortModal()}}
  operation();spin();check(confirmed,"Actual name alert filled and confirmed: "+value);return confirmed
}
let disposableMapName="Карта для проверки команд"
let renamedDisposableMap="Переименованная проверочная карта"
let disposableNoteName="Создано на карте при проверке"
let disposableNoteURL=root.appendingPathComponent(disposableNoteName+".md")
require(click("bottomConnectionsMapExpand",w),"Full graph for remaining command QA")
let commandCanvas=find("connectionsMapCanvas",w) as! ConnectionsMapCanvas
let beforeCommandMaps=try store.load().catalog.maps.count
let beforeMarkdown=try Set(fm.contentsOfDirectory(atPath:root.path).filter{$0.hasSuffix(".md")})
if click("connectionsMapPicker",w),let popup=liveWindow("connectionsChoiceSearch") {
  require(nameAlert(disposableMapName){_ = click("connectionsChoiceNew",popup)},"Create disposable map through actual map picker")
}else{require(false,"Open map creation picker")}
let createdMaps=try store.load().catalog.maps
check(createdMaps.count==beforeCommandMaps+1,"Map picker creates exactly one map")
let disposableID=createdMaps.first(where:{$0.name==disposableMapName})!.id
check(commandCanvas.document.cards.isEmpty,"New map is selected and initially empty")
if click("connectionsMapAdd",w),let popup=liveWindow("connectionsChoiceSearch") {
  check(button("connectionsChoiceNew",popup)?.accessibilityLabel()=="Создать заметку…","Actual new-note command reachable in document picker")
  require(nameAlert(disposableNoteName){_ = click("connectionsChoiceNew",popup)},"Create note through actual document picker")
}else{require(false,"Open document picker")}
require(wait("New document exists and actual card is rendered"){fm.fileExists(atPath:disposableNoteURL.path) && commandCanvas.document.cards.count==1},"New note/card appeared")
let disposableBytes=try Data(contentsOf:disposableNoteURL)
let newID=try NoteLinkIdentity.read(from:String(decoding:disposableBytes,as:UTF8.self))
let afterMarkdown=try Set(fm.contentsOfDirectory(atPath:root.path).filter{$0.hasSuffix(".md")})
check(afterMarkdown.subtracting(beforeMarkdown)==[disposableNoteURL.lastPathComponent] && beforeMarkdown.isSubset(of:afterMarkdown),"Create note adds exactly one Markdown, no replacement of existing files")
let newCard=commandCanvas.document.cards[0]
check(try newID != nil && newCard.noteID==newID && store.load().catalog.maps.first(where:{$0.id==disposableID})?.document.cards==[newCard],"Card points at new Markdown's portable ID and persists")
if click("connectionsMapActions",w){require(nameAlert(renamedDisposableMap){_ = chooseDropdown("Переименовать…")},"Rename via full graph action menu")}
check(try store.load().catalog.maps.first(where:{$0.id==disposableID})?.name==renamedDisposableMap,"Map rename preserves same map ID")
check(commandCanvas.document.cards==[newCard],"Renaming map preserves card")
_ = click("connectionsMapFit",w)
require(select(newCard.id,commandCanvas),"Select new card through real canvas")
require(click("connectionsMapSelectedActions",w) && chooseDropdown("Убрать карточку"),"Remove card via selected context command")
check(try commandCanvas.document.cards.isEmpty && store.load().catalog.maps.first(where:{$0.id==disposableID})?.document.cards.isEmpty==true,"Remove card updates visible and stored map")
check(try Data(contentsOf:disposableNoteURL)==disposableBytes,"Removing card does not delete or alter Markdown")
require(click("connectionsMapUndo",w),"Undo removal via visible control")
check(commandCanvas.document.cards==[newCard],"Undo restores exact card ID and coordinates")
require(click("connectionsMapRedo",w),"Redo removal via visible control")
check(commandCanvas.document.cards.isEmpty,"Redo removes card again")
check(try Data(contentsOf:disposableNoteURL)==disposableBytes,"Undo/redo does not mutate document")
require(click("connectionsMapActions",w) && chooseDropdown("Перечитать"),"Actual reload menu command")
check(try commandCanvas.document.cards.isEmpty && store.load().catalog.maps.first(where:{$0.id==disposableID})?.name==renamedDisposableMap,"Reload retains persisted deletion and map name")
require(click("connectionsMapActions",w),"Open delete-map menu")
require(confirm("Удалить карту"){_ = chooseDropdown("Удалить карту…")},"Delete disposable map via actual confirmation")
check(try store.load().catalog.maps.allSatisfy{$0.id != disposableID} && store.load().catalog.maps.count==beforeCommandMaps,"Deleting test map removes only its record")
check(try Data(contentsOf:disposableNoteURL)==disposableBytes,"Deleting map leaves created document unchanged")

check(originals.allSatisfy{(try? Data(contentsOf:$0.0))==$0.1},"Original fixture files intact after dirty/external and map edits")
w.orderOut(nil)
print("BOTTOM MAP QA: \(passed) passed, \(failed) failed, captures=\(captured), WebKit pixel composites=\(webCaptures)")
if failed>0{exit(1)}
