import Cocoa
import WebKit

// Standalone native acceptance harness. Never access the installed app, real
// library, shared container, or system widget/notification permissions.
setbuf(stdout,nil)
let application = NSApplication.shared
let domain = "io.github.kip0vv.SimpleNotes.polish-acceptance"
precondition(Bundle.main.bundleIdentifier == domain)
let defaults = UserDefaults.standard, fm = FileManager.default
defaults.removePersistentDomain(forName:domain)
guard let fixturePath=ProcessInfo.processInfo.environment["POLISH_QA_FIXTURE"] else{fatalError("Missing dedicated test fixture")}
let suppliedFixture=URL(fileURLWithPath:fixturePath,isDirectory:true).standardizedFileURL
let fixture=suppliedFixture.resolvingSymlinksInPath()
let tmpRoot=URL(fileURLWithPath:"/tmp",isDirectory:true).resolvingSymlinksInPath()
let fixtureInfo=try suppliedFixture.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
precondition(fixture.lastPathComponent.hasPrefix("KnotaPolishAcceptance-") && fixture.deletingLastPathComponent().path==tmpRoot.path && fixtureInfo.isDirectory==true && fixtureInfo.isSymbolicLink != true && (try! fm.contentsOfDirectory(atPath:fixture.path)).isEmpty,"Refusing nonempty or non-test fixture")
let root=fixture.appendingPathComponent("Учебная библиотека",isDirectory:true)
try fm.createDirectory(at:root,withIntermediateDirectories:true)
defer { defaults.removePersistentDomain(forName:domain); try? fm.removeItem(at:fixture) }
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
  guard let output=ProcessInfo.processInfo.environment["POLISH_QA_SNAPSHOTS"],let host=w.contentView, !host.bounds.isEmpty else{return}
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

func openFromLibrary(_ url:URL)->Bool {guard let n=app.findNode(url,in:app.tree) else{return false};let row=app.outline.row(forItem:n);guard row>=0 else{return false};app.outline.selectRowIndexes(IndexSet(integer:row),byExtendingSelection:false);app.openSelection();spin();return app.currentURL==url}
func byLabel(_ label:String,_ w:NSWindow)->NSButton? {surfaces(w).compactMap{$0 as? NSButton}.first{!$0.isHiddenOrHasHiddenAncestor && $0.accessibilityLabel()==label}}
func dropdownRows()->[NSButton]{NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(descendants).compactMap{$0 as? NSButton}.filter{String(describing:type(of:$0))=="DropdownRow"}}
func dropdown(_ title:String)->NSButton? {dropdownRows().first{$0.accessibilityLabel()==title}}
func choose(_ title:String)->Bool {guard let item=dropdown(title),item.isEnabled else{check(false,"Reachable dropdown: "+title);print("Rows: "+dropdownRows().map{$0.accessibilityLabel() ?? "?"}.joined(separator:", "));return false};item.performClick(nil);spin();check(true,"Actual dropdown selection: "+title);return true}
func clickLabel(_ label:String,_ w:NSWindow)->Bool {guard let b=byLabel(label,w),b.isEnabled else{check(false,"Reachable button "+label);return false};b.performClick(nil);spin();return true}
func menu(_ w:NSWindow)->Bool {clickLabel("Действия с заметкой",w)}
func closeMenu(){if let row=dropdownRows().first,let window=row.window{key(53,"\u{1b}",row);spin();window.orderOut(nil)}}
func confirm(_ title:String,_ operation:()->Void)->Bool {
  var clicked=false
  DispatchQueue.main.asyncAfter(deadline:.now()+0.2){
    guard let modal=NSApp.modalWindow,let target=surfaces(modal).compactMap({$0 as? NSButton}).first(where:{$0.title==title}) else{return}
    capture(modal,"10-confirm-delete-"+String(captured));clicked=true;target.performClick(nil)
  }
  DispatchQueue.main.asyncAfter(deadline:.now()+3){if !clicked && NSApp.modalWindow != nil {NSApp.abortModal()}}
  operation();spin();check(clicked,"Actual NSAlert confirmation clicked: "+title);return clicked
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
w.setContentSize(NSSize(width:1060,height:796));spin();app.openNote(road);ws.setSidebarVisible(true);spin()
require(app.currentURL==road,"Initial note loaded")
check(!ws.isBottomMapVisible,"Map closed by default")
require(click("noteReadingToggle",w),"Reading toggle")
require(wait("Actual WebKit road map content rendered",timeout:10){
  guard app.mode.selectedSegment==1,let v=app.preview,app.previewReady else{return false}
  return (eval("document.querySelector('#body h2')?.textContent??''",v) as? String)?.contains("РОАДМАП")==true
},"Road map rendered")
let preview=app.preview!
scroll(preview,18,34);require(geom(preview) != nil,"Actual reading document geometry")
let original=geom(preview)!,outer=w.frame,editor0=rect(ws.main,w),library0=rect(ws.sidebar,w)
capture(w,"01-before-reading",preview:preview)
func measureHeader(_ label:String){
  if label.contains("narrow"){check(near(w.contentView!.bounds.width,640,1) && near(w.contentView!.bounds.height,430,1),"Actual narrow content 640×430") }
  guard let read=button("noteReadingToggle",w) as? ModernButton,let map=button("noteBottomMapToggle",w) as? ModernButton else{check(false,"Visible map/read controls in "+label);return}
  print("HEADER \(label): read=\(read.title) \(read.frame.size) intrinsic=\(read.intrinsicContentSize); map=\(map.title) \(map.frame.size) intrinsic=\(map.intrinsicContentSize)")
  check(read.image != nil && map.image != nil && read.compactTitlebar && map.compactTitlebar && read.font==map.font && (label.contains("narrow") || read.imagePosition==map.imagePosition),"Equal icon/font configuration in "+label)
  check(near(read.frame.height,map.frame.height,1),"Compact control heights agree within one logical point in "+label)
  check(read.frame.width+1>=read.intrinsicContentSize.width && map.frame.width+1>=map.intrinsicContentSize.width,"Rendered labels fit available controls in "+label)
  check(read.frame.width-read.intrinsicContentSize.width<=12 && map.frame.width-map.intrinsicContentSize.width<=12,"Content-sized controls, no oversized strip in "+label)
  check(read.role == .plain && map.role == .plain,"No persistent neutral button fill in "+label)
  check(!rect(read,w).intersects(rect(map,w)),"Map and reading hit areas do not overlap in "+label)
}
measureHeader("wide reading")
require(menu(w),"Open actual note actions menu")
if let pop=dropdownRows().first?.window{capture(pop,"01a-note-menu")}
check(dropdown("Создать доску…")==nil && dropdown("Создать доску")==nil,"Create board not duplicated in note actions")
// Actual common app menu retains explicit board creation.
let commonInsertion=NSApp.mainMenu?.items.first(where:{$0.title=="Вставка"})?.submenu
if let commonInsertion{app.menuNeedsUpdate(commonInsertion)}
let commonBoard=commonInsertion?.items.first{$0.title=="Создать отдельную доску…" && $0.action == #selector(NotesApp.showNoteBoardFromMenu)}
check(commonBoard != nil && commonBoard?.action != nil,"Common creation command remains reachable")
require(choose("Вид текста"),"Open text view width choices")
if let pop=dropdownRows().first?.window{capture(pop,"01b-text-width-menu")}
let widthRows=dropdownRows().filter{$0.isEnabled && $0.accessibilityLabel() != "Назад"}
print("WIDTH OPTIONS: "+widthRows.map{"\($0.accessibilityLabel() ?? "?")=\($0.accessibilityValue() ?? "none")"}.joined(separator:", "))
check(widthRows.count==2,"Two explicit radio-style text width choices")
let checked=widthRows.filter{($0.accessibilityValue() as? String)=="Выбрано"}
check(checked.count==1,"Exactly one checked text width")
if let unselected=widthRows.first(where:{($0.accessibilityValue() as? String) != "Выбрано"})?.accessibilityLabel(){
  let old=app.readableNoteWidth
  require(choose(unselected),"Select other text width")
  check(app.readableNoteWidth != old,"Text width choice changes actual editor preference")
  require(menu(w) && choose("Вид текста"),"Reopen width choices")
  check((dropdown(unselected)?.accessibilityValue() as? String)=="Выбрано","New selection shown checked on reopen")
  if let orig=checked.first?.accessibilityLabel(){require(choose(orig),"Restore original width via actual choice")}
}else{check(false,"Other text width option is reachable")}
require(menu(w),"Reopen actions for reading focus")
let focusRow=dropdownRows().first{$0.accessibilityLabel()?.localizedCaseInsensitiveContains("фокус")==true || $0.accessibilityLabel()?.localizedCaseInsensitiveContains("чтение на всё окно")==true}
require(focusRow != nil,"Focus overlay command retained")
check(focusRow?.accessibilityLabel()=="Режим фокуса","Actual menu name is «Режим фокуса»")
print("FOCUS ENTRY: \(focusRow?.accessibilityLabel() ?? "?")")
focusRow?.performClick(nil);spin()
check(app.readingFocus.isActive,"Actual note action opens focus reading overlay")
capture(w,"01c-focus-actual",preview:app.preview)
require(click("readingFocusToggle",w),"Exit actual focus through overlay button")
check(!app.readingFocus.isActive && app.mode.selectedSegment==0,"Overlay Re-edit exits focus directly to editor")
require(click("noteReadingToggle",w),"Return to normal reading mode")
_ = wait("Road map rendered after width/focus changes"){app.previewReady && (eval("document.querySelector('#body h2')?.textContent??''",preview) as? String)?.contains("РОАДМАП")==true}
scroll(preview,18,34)
require(click("noteBottomMapToggle",w),"Open bottom map")
require(wait("Bottom map visible below live editor"){ws.isBottomMapVisible && find("bottomConnectionsMapCanvas",w) != nil},"Bottom map mounted")
let lower=find("bottomConnectionsMapCanvas",w) as! ConnectionsMapCanvas,shell=find("noteBottomMapShell",w)!
measureHeader("wide map + reading")
check((button("noteBottomMapToggle",w) as? ModernButton)?.showsSelection==true && button("noteBottomMapToggle",w)?.state == .on,"Map button reflects active state")
check(same(rect(ws.sidebar,w),library0) && w.frame==outer,"Map opening does not move library or outer window")
check(horizontal(rect(ws.main,w),editor0),"Map opening preserves editor horizontal geometry")
capture(w,"02-open-bottom-map",preview:preview)
// Exact same narrow geometry and document as baseline, before choosing another map.
w.setContentSize(NSSize(width:640,height:430));spin(0.45)
capture(w,"07-narrow-map-comparison",preview:preview)
require(click("noteBottomMapToggle",w),"Close narrow map for exact comparison")
measureHeader("narrow reading baseline-comparable")
capture(w,"06-narrow-reading-comparison",preview:preview)
w.setContentSize(NSSize(width:1060,height:796));spin(0.45)
require(click("noteBottomMapToggle",w),"Return map after exact comparison")
require(find("bottomConnectionsMapCanvas",w)===lower,"Map reuses actual canvas after narrow close/reopen")
check(find("bottomConnectionsMapCurrent",w)==nil && find("bottomConnectionsMapCollapse",w)==nil,"No redundant reveal or collapse in permanent map header")
if let header=find("bottomConnectionsMapHeader",w){
  let actions=descendants(header).compactMap{$0 as? NSButton}.filter{!$0.isHiddenOrHasHiddenAncestor}
  print("MAP HEADER: "+actions.map{($0.identifier?.rawValue ?? "?")+"="+($0.accessibilityLabel() ?? "?")}.joined(separator:", "))
  check(actions.count==4,"Only selector, search, expand and close in map header")
  // Native NSMenu generated by the actual right-click hit test. Dispatch its
  // enabled menu items, not private graph methods. Native system menu popup
  // pixels are not part of the window snapshot and aren't imitated.
  let blank=[CGPoint(x:14,y:14),CGPoint(x:lower.bounds.width-12,y:14),CGPoint(x:lower.bounds.midX,y:lower.bounds.height-14)].first{point in lower.bounds.contains(point) && !lower.document.cards.contains{lower.cardRect(id:$0.id)?.contains(point)==true}}
  require(blank != nil,"Blank map hit target available")
  let at=lower.convert(blank!,to:nil)
  func context()->NSMenu?{lower.menu(for:mouse(.rightMouseDown,w,at))}
  let actual=context()
  let reveal=actual?.items.firstIndex{$0.title=="Показать текущую заметку"}
  let collapse=actual?.items.firstIndex{$0.title=="Свернуть карту"}
  check(reveal != nil && collapse != nil && actual?.items[reveal!].isEnabled==true && actual?.items[collapse!].isEnabled==true,"Actual right-click menu retains reveal-current and collapse commands")
  if let reveal{actual?.performActionForItem(at:reveal);spin()}
  check(lower.currentDocumentID==roadID && lower.selectedCard != nil,"Reveal selects current document card")
  if let next=context(),let index=next.items.firstIndex(where:{$0.title=="Свернуть карту"}){next.performActionForItem(at:index);spin()}
  check(ws.isBottomMapCollapsed,"Actual map context menu collapse works")
  require(click("noteBottomMapRestore",w),"Restore through real collapsed strip")
  check(ws.isBottomMapVisible && !ws.isBottomMapCollapsed,"Collapsed map reopens")
}else{check(false,"Actual map header present")}
// Change height and camera by native controls, then capture state.
let startHeight=ws.bottomMapFrame.height
let divider=find("noteBottomMapDivider",w)!
let pos=divider.convert(NSPoint(x:divider.bounds.midX,y:divider.bounds.midY),to:nil)
drag(divider,w,from:pos,to:CGPoint(x:pos.x,y:pos.y+53))
check(ws.bottomMapFrame.height>startHeight+20,"Actual divider increases map height")
func pickMap(_ name:String)->Bool{
  guard click("bottomConnectionsMapPicker",w),wait("Actual map picker shown",{liveWindow("connectionsChoiceSearch") != nil}),
    let popup=liveWindow("connectionsChoiceSearch"),let field=find("connectionsChoiceSearch",popup) as? NSSearchField,
    let table=find("connectionsChoiceResults",popup) as? NSTableView else{return false}
  popup.makeFirstResponder(field);spin(0.08);field.stringValue=name;field.currentEditor()?.string=name
  if let action=field.action {_=NSApp.sendAction(action,to:field.target,from:field)};spin()
  guard table.numberOfRows==1,let editor=field.currentEditor() as? NSTextView,let delegate=field.delegate else{return false}
  table.selectRowIndexes(IndexSet(integer:0),byExtendingSelection:false)
  guard delegate.control?(field,textView:editor,doCommandBy:#selector(NSResponder.insertNewline(_:)))==true else{return false}
  spin();return wait("Picker closes via actual Return"){liveWindow("connectionsChoiceSearch")==nil}
}
require(pickMap("Дополнительная карта B"),"Explicit alternative map choice")
check(ws.bottomMapView?.currentMapID==alternate.id,"Nondefault map selected")
require(click("bottomConnectionsMapZoomIn",w),"Change actual zoom")
spin(0.4)
let chosenHeight=ws.bottomMapFrame.height,chosenMap=ws.bottomMapView?.currentMapID
let chosenCamera=lower.viewport
let pyCard=lower.document.cards.first{$0.noteID==pythonID}!.id
// Fit if needed and then select the actual graph card, not a model callback.
if let r=lower.cardRect(id:pyCard),!lower.bounds.intersects(r){_ = click("bottomConnectionsMapFit",w)}
let finalCamera=lower.viewport
require(lower.cardRect(id:pyCard) != nil,"Target card visible")
let cardBounds=lower.bounds.intersection(lower.cardRect(id:pyCard)!).insetBy(dx:4,dy:4)
require(!cardBounds.isEmpty,"Target clickable")
mouseClick(lower,NSPoint(x:cardBounds.midX,y:cardBounds.midY))
check(lower.selectedCard==pyCard,"Actual card click selects Python")
let roadAnchorBeforeGo=geom(preview)!
capture(w,"03-selected-card",preview:preview)
require(click("connectionsMapOpen",w),"Actual Go opens target")
require(wait("Python note rendered in same reader"){app.currentURL==python && app.mode.selectedSegment==1 && app.preview===preview && app.previewReady && (eval("document.querySelector('#body h2')?.textContent??''",preview) as? String)?.contains("PYTHON")==true},"Go target rendered")
check(ws.bottomMapView?.currentMapID==chosenMap && near(ws.bottomMapFrame.height,chosenHeight) && lower.viewport==finalCamera,"Transition keeps map choice, height and camera")
capture(w,"04-python-reading",preview:preview)
require(click("bottomConnectionsMapClose",w),"Close actual bottom map")
check(!ws.isBottomMapVisible && app.currentURL==python,"Map closes without changing document")
check(same(rect(ws.main,w),editor0) && same(rect(ws.sidebar,w),library0),"Closing restores original editor and library geometry")
capture(w,"05-closed-python",preview:preview)
require(click("noteBottomMapToggle",w),"Reopen bottom map")
let reopened=find("bottomConnectionsMapCanvas",w) as! ConnectionsMapCanvas
check(ws.bottomMapView?.currentMapID==chosenMap && near(ws.bottomMapFrame.height,chosenHeight) && reopened.viewport==finalCamera,"Reopen restores explicit map, height and camera")
check(reopened.currentDocumentID==pythonID,"Current marker follows target document")
require(click("bottomConnectionsMapClose",w),"Close before narrow and delete scenario")
w.setContentSize(NSSize(width:640,height:430));spin(0.45)
measureHeader("narrow reading")
capture(w,"06-narrow-reading",preview:preview)
require(click("noteBottomMapToggle",w),"Open map in narrow window")
check(ws.isBottomMapVisible || ws.isBottomMapCollapsed,"Narrow map accessible")
capture(w,"07-narrow-map",preview:preview)
w.setContentSize(NSSize(width:1060,height:796));spin(0.45)
check(near(ws.bottomMapFrame.height,chosenHeight,5) && ws.bottomMapView?.canvas.viewport==finalCamera,"Wide return retains explicit height/camera after narrow")
require(click("bottomConnectionsMapClose",w),"Close map before deleting open note")
capture(w,"08-before-delete",preview:preview)

// Actual native note menu invokes the same production command as the context
// menu. Only the low-level Trash destination is replaced for this unique
// synthetic fixture: no user files or physical system Trash are touched.
let trash=fixture.appendingPathComponent("PrivateTestTrash",isDirectory:true)
try fm.createDirectory(at:trash,withIntermediateDirectories:true)
let moved=trash.appendingPathComponent(python.lastPathComponent)
let sourceNames=try Set(fm.contentsOfDirectory(atPath:root.path).filter{$0.hasSuffix(".md")})
app.moveLibraryItemToTrash={url in
  guard url.standardizedFileURL==python.standardizedFileURL, url.deletingLastPathComponent().resolvingSymlinksInPath()==root.resolvingSymlinksInPath() else{throw CocoaError(.fileWriteNoPermission)}
  try fm.moveItem(at:url,to:moved)
}
require(app.currentURL==python && !ws.isBottomMapVisible,"Delete currently viewed Python with map closed")
let menuItems=NSApp.mainMenu?.items.first(where:{$0.title=="Заметка"})?.submenu
require(menuItems != nil,"Native note actions menu exists")
let actualTrashIndex=menuItems!.items.firstIndex(where:{$0.title=="Переместить в Корзину…"})
require(actualTrashIndex != nil,"Actual native Trash menu item exists")
require(confirm("В Корзину"){menuItems!.performActionForItem(at:actualTrashIndex!)},"Actual Trash command and confirmation")
require(wait("Deletion returns to previous note without blank draft",timeout:8){app.currentURL==road},"Previous note returns")
check(app.mode.selectedSegment==1 && app.preview===preview,"Previous note retains reader mode and live WKWebView")
require(wait("Previous Markdown rendered after deletion"){app.previewReady && (eval("document.querySelector('#body h2')?.textContent??''",preview) as? String)?.contains("РОАДМАП")==true},"Previous reader available")
check(!ws.isBottomMapVisible,"Deletion does not reopen explicitly closed map")
if let returned=geom(preview){check(near(returned[4],roadAnchorBeforeGo[4],4),"Previous reading heading offset restored after deletion")}else{check(false,"Previous reader scroll measurable")}
check(!app.dirty && app.currentURL != nil,"No blank unsaved note created")
check(!fm.fileExists(atPath:python.path) && fm.fileExists(atPath:moved.path),"Only selected synthetic document moved to private trash")
let newNames=try Set(fm.contentsOfDirectory(atPath:root.path).filter{$0.hasSuffix(".md")})
check(newNames==sourceNames.subtracting([python.lastPathComponent]),"No new Markdown file after deleting open note")
check(originals.filter{$0.0 != python}.allSatisfy{(try? Data(contentsOf:$0.0))==$0.1},"Every remaining original Markdown byte-identical")
check(try Data(contentsOf:moved)==originals.first{$0.0==python}!.1,"Removed document byte-identical in private trash")
check(try Data(contentsOf:store.file)==mapBytes,"Deletion leaves graph composition and visual connections intact")
check(same(rect(ws.main,w),editor0) && same(rect(ws.sidebar,w),library0),"Deletion preserves editor/library geometry")
capture(w,"11-after-delete",preview:preview)
require(click("noteBottomMapToggle",w),"Reopen map after note deletion")
let afterDelete=find("bottomConnectionsMapCanvas",w) as! ConnectionsMapCanvas
check(ws.bottomMapView?.currentMapID==chosenMap && near(ws.bottomMapFrame.height,chosenHeight) && afterDelete.viewport==finalCamera,"Deletion preserves chosen map, height and local camera")
check(afterDelete.document.cards.contains{$0.id==pyCard} && !afterDelete.canOpen(pyCard),"Deleted note card remains but cannot navigate")
capture(w,"12-unavailable-target",preview:preview)
require(click("bottomConnectionsMapClose",w),"Close map again")
check(app.currentURL==road && !ws.isBottomMapVisible,"Final state previous note open, map closed")
check(try Set(fm.contentsOfDirectory(atPath:root.path).filter{$0.hasSuffix(".md")})==newNames,"Final scenario creates no documents")
capture(w,"12a-final-previous-note",preview:preview)
// Independent board empty-state check: only explicit creation adds a board.
let boardInsert=NSApp.mainMenu?.items.first(where:{$0.title=="Вставка"})?.submenu
require(boardInsert != nil,"Common board creation menu still available")
app.menuNeedsUpdate(boardInsert!)
let maybeBoardIndex=boardInsert!.items.firstIndex(where:{$0.title=="Создать отдельную доску…" && $0.action == #selector(NotesApp.showNoteBoardFromMenu)})
require(maybeBoardIndex != nil,"Common creation exact native action remains available")
let createBoardIndex=maybeBoardIndex!
boardInsert!.performActionForItem(at:createBoardIndex);spin(0.5)
require(wait("Explicit creation opens one actual board"){app.currentURL != nil && app.currentDocumentKind == .board},"Disposable board created")
let board=app.currentURL!,boardData=try Data(contentsOf:board)
let boardTrash=trash.appendingPathComponent(board.lastPathComponent)
app.moveLibraryItemToTrash={url in
  guard url.standardizedFileURL==board.standardizedFileURL,url.deletingLastPathComponent().resolvingSymlinksInPath()==root.resolvingSymlinksInPath() else{throw CocoaError(.fileWriteNoPermission)}
  try fm.moveItem(at:url,to:boardTrash)
}
capture(w,"13-board-before-delete")
require(confirm("В Корзину"){menuItems!.performActionForItem(at:actualTrashIndex!)},"Actual board deletion menu confirmation")
require(wait("Deleting sole board opens explicit empty Boards scope"){app.currentURL==nil && ws.isEmptyBoardScopeVisible},"No replacement board")
check(try Set(fm.contentsOfDirectory(atPath:root.path).filter{$0.hasSuffix(".md")})==newNames,"Board deletion adds no Markdown file")
check(try Data(contentsOf:boardTrash)==boardData,"Removed board's Markdown unchanged in private trash")
capture(w,"14-board-after-delete")
w.orderOut(nil)
print("POLISH QA: \(passed) passed, \(failed) failed, captures=\(captured), WebKit=\(webCaptures)")
if failed>0{exit(1)}
