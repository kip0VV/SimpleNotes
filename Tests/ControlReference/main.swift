import Cocoa
setbuf(stdout, nil)
let application = NSApplication.shared
let domain = "io.github.kip0vv.SimpleNotes.control-reference-tests"
precondition(Bundle.main.bundleIdentifier == domain)
let defaults = UserDefaults.standard, manager = FileManager.default
let fixture = manager.temporaryDirectory.appendingPathComponent("PostV4ControlReference-" + UUID().uuidString)
try manager.createDirectory(at: fixture, withIntermediateDirectories: true)
defaults.removePersistentDomain(forName: domain)
defer { defaults.removePersistentDomain(forName: domain); try? manager.removeItem(at: fixture) }
let names = [("Идеи", "Сделать заметки проще и удобнее.\n\n## Что попробовать\n\n- [ ] Оставить больше места для текста\n- [ ] Сохранить расположение панелей"),
  ("Python", "Заметки по изучению, ссылки и идеи."), ("Обзор редизайна", "Что улучшилось, что ещё доработать."), ("План на выходные", "Поездка, дела, покупки.")]
for (name, body) in names { try body.write(to: fixture.appendingPathComponent(name + ".md"), atomically: true, encoding: .utf8) }
let first = fixture.appendingPathComponent("Идеи.md")
let overview = fixture.appendingPathComponent("Обзор редизайна.md")
let overviewID = try NoteLinkIdentity.ensure(for: overview, root: fixture)
try (names[1].1 + "\n[Обзор редизайна](" + NoteLinkIdentity.url(for: overviewID).absoluteString + ")").write(to: fixture.appendingPathComponent("Python.md"), atomically: true, encoding: .utf8)
let canvasNote = fixture.appendingPathComponent("План на выходные.md")
let store = FreeCanvasStore(root: fixture), canvasID = try store.ensureID(for: canvasNote)
let sketch = FreeCanvasDocument(objects: [FreeCanvasObject(kind: .shape, points: [CGPoint(x: 12, y: 20), CGPoint(x: 165, y: 89)], width: 5, shape: .rectangle), FreeCanvasObject(kind: .text, frame: CGRect(x: 34,y:38,width:120,height:38), text: "Парк", width: 20), FreeCanvasObject(kind: .shape, points: [CGPoint(x:165,y:52),CGPoint(x:280,y:60)], width:5, shape:.arrow), FreeCanvasObject(kind:.shape,points:[CGPoint(x:284,y:30),CGPoint(x:455,y:105)],rgba:[0.34,0.69,0.83,1],width:5,shape:.rectangle), FreeCanvasObject(kind:.text,frame:CGRect(x:305,y:49,width:150,height:40),text:"Кофейня",width:20)])
try store.save(sketch, id: canvasID)
let day = DateBoardCard.day(Date())
_ = try DateDayPlanStore(defaults: defaults).save([DayPlanTask(day: day,text:"Проверить список", time:"09:00"),DayPlanTask(day:day,text:"Позвонить в сервис",time:"14:00")],library: fixture)
defaults.set(fixture.path, forKey:"notesDirectory"); defaults.set(false,forKey:"startupShowHome"); defaults.set(false,forKey:"notificationsEnabled")
let app = NotesApp(); app.pendingRegularWindow = true
app.applicationDidFinishLaunching(Notification(name:NSApplication.didFinishLaunchingNotification))
func spin(_ duration: Double = 0.25) { RunLoop.current.run(until:Date().addingTimeInterval(duration)) }
spin(0.5)
app.window.setContentSize(NSSize(width:1200,height:800)); app.openNote(first); spin()
let ws = app.floatingWorkspace!
func descend(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descend) }
func find(_ id: String) -> NSView? { descend(ws.host).first { $0.identifier?.rawValue == id && !$0.isHiddenOrHasHiddenAncestor } }
func capture(_ view: NSView, _ name: String) throws {
  guard let output = ProcessInfo.processInfo.environment["CONTROL_SNAPSHOTS"] else { fatalError("No output path") }
  view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
  guard let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { fatalError("No native bitmap") }
  view.cacheDisplay(in:view.bounds,to:bitmap)
  try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:output).appendingPathComponent(name))
}
let prefix=ProcessInfo.processInfo.environment["CONTROL_PREFIX"] ?? "after"
func pixels(_ v:NSView)->Data {
  v.displayIfNeeded()
  let rep=v.bitmapImageRepForCachingDisplay(in:v.bounds)!
  v.cacheDisplay(in:v.bounds,to:rep)
  return rep.representation(using:.png,properties:[:])!
}
func dropdownRows(_ body:NSView)->[NSButton] {
  descend(body).compactMap{$0 as? NSButton}.filter{String(describing:type(of:$0))=="DropdownRow" && $0.isEnabled}
}
func sendKey(_ keyCode:UInt16,body:NSView) {
  let chars:[UInt16:String]=[125:"\u{F701}",126:"\u{F700}",36:"\r",53:"\u{1B}"]
  let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
    windowNumber:body.window!.windowNumber,context:nil,characters:chars[keyCode] ?? "",
    charactersIgnoringModifiers:chars[keyCode] ?? "",isARepeat:false,keyCode:keyCode)!
  body.keyDown(with:event);spin()
}
func pointer(_ type:NSEvent.EventType,row:NSButton) {
  let local=CGPoint(x:row.bounds.midX,y:row.bounds.midY)
  let e=NSEvent.enterExitEvent(with:type,location:row.convert(local,to:nil),modifierFlags:[],
    timestamp:0,windowNumber:row.window!.windowNumber,context:nil,eventNumber:1,trackingNumber:1,userData:nil)!
  if type == .mouseEntered {row.mouseEntered(with:e)} else {row.mouseExited(with:e)}
  spin()
}
func checkScopeInput(_ scope:NSButton,theme:String) throws {
  let previous=app.window.firstResponder
  scope.performClick(nil);spin()
  guard let body=menuBody(),let hover=dropdownRows(body).first(where:{$0.accessibilityLabel()=="Избранное"}) else{fatalError("Scope hover choice missing")}
  let checked=dropdownRows(body).first(where:{$0.accessibilityLabel()=="Все заметки"})!
  precondition(dropdownRows(body).contains{$0.accessibilityLabel()=="Доски"} && !dropdownRows(body).contains{ ($0.accessibilityLabel() ?? "").localizedCaseInsensitiveContains("наброск") }, "Library dropdown has separate Notes and Boards but no legacy sketch filter")
  precondition((checked.accessibilityValue() as? String)=="Выбрано","Current scope has actual selected accessibility state")
  let before=pixels(hover);pointer(.mouseEntered,row:hover);let over=pixels(hover)
  precondition(before != over,"Actual pointer entering row changes hover rendering")
  try capture(body,prefix+"-"+theme+"-scope-hover.png")
  pointer(.mouseExited,row:hover)
  precondition(pixels(hover)==before,"Actual pointer exit clears hover without leaving keyboard focus on row")
  sendKey(53,body:body)
  precondition(menuBody()==nil && app.nativeLibraryNavigation?.scope == .all && app.window.firstResponder===previous,"Esc closes dropdown preserving scope and originating focus")
  scope.performClick(nil);spin()
  guard let keyboardBody=menuBody() else{fatalError("Scope keyboard popup missing")}
  let selected=dropdownRows(keyboardBody).first(where:{$0.accessibilityLabel()=="Все заметки"})!
  let next=dropdownRows(keyboardBody).first(where:{$0.accessibilityLabel()=="Недавние"})!
  let noFocus=pixels(next)
  sendKey(125,body:keyboardBody)
  precondition(pixels(next) != noFocus && (selected.accessibilityValue() as? String)=="Выбрано", "Keyboard focus moves to another row while current check stays unchanged")
  try capture(keyboardBody,prefix+"-"+theme+"-scope-keyboard-focus.png")
  sendKey(36,body:keyboardBody)
  precondition(menuBody()==nil && app.nativeLibraryNavigation?.scope == .recent,"Down/Return selects actual next scope")
  scope.performClick(nil);spin()
  guard let restoreBody=menuBody(),let all=dropdownRows(restoreBody).first(where:{$0.accessibilityLabel()=="Все заметки"}) else{fatalError("Scope restore missing")}
  all.performClick(nil);spin()
  precondition(app.nativeLibraryNavigation?.scope == .all && menuBody()==nil,"Click restores exact scope")
}
func menuBody() -> NSView? {
  NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(descend).first { String(describing:type(of:$0)) == "DropdownBody" && $0.acceptsFirstResponder }
}
func captureMenu(_ button:NSButton,_ name:String) throws {
  let idle=pixels(button)
  button.performClick(nil); spin(0.3)
  guard let body=menuBody(), let menuWindow = body.window else { fatalError("No real native dropdown: \(name)") }
  let anchorScreen=app.window.convertToScreen(button.convert(button.bounds,to:nil))
  precondition(menuWindow.identifier?.rawValue=="modernDropdownPanel" &&
    menuWindow.styleMask.contains(.borderless) && menuWindow.frame.size==body.bounds.size,
    "Actual dropdown window equals its rounded body; no system bubble or arrow")
  precondition(menuWindow.parent===app.window,"Native child panel anchored to originating app window")
  let gap = max(anchorScreen.minY-menuWindow.frame.maxY, menuWindow.frame.minY-anchorScreen.maxY)
  precondition(abs(gap-6)<1,"Actual dropdown has 6pt anchor gap on selected side")
  print("\(name): anchor=\(anchorScreen), popup=\(menuWindow.frame), body=\(body.bounds), gap=\(gap)")
  try capture(body,name+".png")
  ModernDropdown.dismiss(anchoredAt:button); spin(0.25)
  precondition(menuBody()==nil && pixels(button)==idle,"Popup dismissed synchronously; idle anchor pixels unchanged")
}
for theme in ["dark","light"] {
  defaults.set(theme,forKey:"appearance"); app.applyTheme(); spin()
  app.showWorkArea(); app.window.setContentSize(NSSize(width:1200,height:800)); spin()
  precondition(app.currentURL==first && app.window.contentView!.bounds.width==1200)
  try capture(ws.host,"\(prefix)-\(theme)-workspace-1200.png")
  try capture(ws.sidebar,"\(prefix)-\(theme)-library-controls.png")
  try capture(ws.main.header,"\(prefix)-\(theme)-note-header.png")
  let scope=find("libraryScopePicker") as! NSButton
  try captureMenu(scope,"\(prefix)-\(theme)-scope-dropdown")
  try checkScopeInput(scope,theme:theme)
  let actions=find("libraryListActions") as! NSButton
  try captureMenu(actions,"\(prefix)-\(theme)-library-actions")
  let more=ws.main.controls.arrangedSubviews.compactMap{$0 as? NSButton}.first{$0.accessibilityLabel()=="Действия с заметкой"}!
  try captureMenu(more,"\(prefix)-\(theme)-note-actions")
  // The actual note editor's ellipsis opens immediately and can close through
  // the input monitor. Inject native events; never move the user's pointer.
  ModernDropdown.setAnimationAccessibilityOverride(reduceMotion:false,reduceTransparency:false)
  more.performClick(nil)
  guard let animated=menuBody(),let animation=animated.layer?.animation(forKey:"dropdown.reveal") else{fatalError("Normal motion reveal not installed immediately")}
  precondition(abs(animation.duration-0.14)<0.001,"Actual presentation animation is 140ms")
  sendKey(53,body:animated)
  precondition(menuBody()==nil && animated.layer?.animation(forKey:"dropdown.reveal")==nil,"Immediate keyboard dismissal cancels presentation animation")
  ModernDropdown.setAnimationAccessibilityOverride(reduceMotion:true,reduceTransparency:false)
  more.performClick(nil)
  guard let reduced=menuBody(),let reducedWindow=reduced.window else{fatalError("Reduced-motion dropdown not immediately visible")}
  precondition(reduced.layer?.animation(forKey:"dropdown.reveal")==nil,"Reduce Motion skips presentation animation")
  let point=more.convert(CGPoint(x:more.bounds.midX,y:more.bounds.midY),to:nil)
  let toggle=NSEvent.mouseEvent(with:.leftMouseDown,location:point,modifierFlags:[],timestamp:0,
    windowNumber:app.window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
  NSApp.sendEvent(toggle);spin()
  precondition(menuBody()==nil && !reducedWindow.isVisible,"Clicking the actual ellipsis again dismisses synchronously without reopening")
  ModernDropdown.setAnimationAccessibilityOverride(reduceMotion:false,reduceTransparency:true)
  more.performClick(nil)
  guard let lowTransparency=menuBody() else{fatalError("Reduce Transparency dropdown not immediately visible")}
  precondition(lowTransparency.layer?.animation(forKey:"dropdown.reveal")==nil,"Reduce Transparency also avoids temporary translucency")
  // The synthetic second window represents a genuine outside target and
  // does not change note content or invoke a real user app.
  let outside=NSWindow(contentRect:NSRect(x:40,y:40,width:220,height:160),styleMask:[.titled],backing:.buffered,defer:false)
  outside.isReleasedWhenClosed=false
  outside.orderFront(nil)
  let event=NSEvent.mouseEvent(with:.leftMouseDown,location:CGPoint(x:20,y:20),modifierFlags:[],timestamp:0,
    windowNumber:outside.windowNumber,context:nil,eventNumber:2,clickCount:1,pressure:1)!
  NSApp.sendEvent(event);spin()
  precondition(menuBody()==nil,"Native click outside actual note dropdown dismisses")
  outside.orderOut(nil)
  app.window.makeKeyAndOrderFront(nil)
  ModernDropdown.setAnimationAccessibilityOverride(reduceMotion:nil,reduceTransparency:nil)
  let read=find("noteReadingToggle") as! NSButton
  read.performClick(nil); spin(0.4); precondition(app.mode.selectedSegment==1)
  try capture(ws.main.header,"\(prefix)-\(theme)-reading-header.png")
  read.performClick(nil); spin(); precondition(app.mode.selectedSegment==0)
  app.showHome(); spin(0.7); try capture(app.window.contentView!,"\(prefix)-\(theme)-home-1200.png")
  app.showWorkArea(); spin()
}
// The old hybrid source is an ordinary note. Its context menu cannot
// expose a text/sketch toggle or a global document-creation command.
func noteDocuments() -> Set<String> {
  let iterator = FileManager.default.enumerator(at: fixture, includingPropertiesForKeys: [.isRegularFileKey],
    options: [.skipsHiddenFiles])!
  return Set(iterator.compactMap { ($0 as? URL) }.filter { ["md", "markdown", "txt"].contains($0.pathExtension.lowercased()) }.map(\.path))
}
app.openNote(canvasNote);spin()
let existing = noteDocuments()
let hybridMore=ws.main.controls.arrangedSubviews.compactMap{$0 as? NSButton}.first{$0.accessibilityLabel()=="Действия с заметкой"}!
hybridMore.performClick(nil);spin()
guard let legacyMenu=menuBody() else{fatalError("Missing actual note menu")}
precondition(dropdownRows(legacyMenu).contains(where:{$0.accessibilityLabel()=="Вид текста"}) &&
  !dropdownRows(legacyMenu).contains(where:{($0.accessibilityLabel() ?? "").localizedCaseInsensitiveContains("доску") || $0.accessibilityLabel()=="Открыть набросок"}) && ws.canvasBoard==nil,
  "Legacy source is text-only; no dual-mode or global creation action")
sendKey(53,body:legacyMenu)
precondition(noteDocuments()==existing,"Opening and closing the context menu never creates a board")
app.openNote(first);spin()
let original=try String(contentsOf:first,encoding:.utf8)
let beforeCreation = noteDocuments()
let newMore=ws.main.controls.arrangedSubviews.compactMap{$0 as? NSButton}.first{$0.accessibilityLabel()=="Действия с заметкой"}!
newMore.performClick(nil);spin()
guard let newMenu=menuBody() else{fatalError("Missing actual note menu")}
precondition(!dropdownRows(newMenu).contains(where:{($0.accessibilityLabel() ?? "").localizedCaseInsensitiveContains("доску")}),
  "New board creation does not belong to a note's context menu")
try capture(newMenu,"\(prefix)-note-actions-no-board-creation.png")
sendKey(53,body:newMenu)
precondition(noteDocuments()==beforeCreation,"Showing the note menu creates no documents")
guard let insertion=NSApp.mainMenu?.item(withTitle:"Вставка")?.submenu,
  let create=insertion.items.first(where:{$0.action == #selector(NotesApp.showNoteBoardFromMenu)})
else { fatalError("Missing real global separate-board action") }
insertion.delegate?.menuNeedsUpdate?(insertion) // Same callback as system menu presentation.
insertion.update()
precondition(create.title=="Создать отдельную доску…" && create.isEnabled &&
  NSApp.sendAction(create.action!,to:create.target,from:create),"Explicit global action creates a separate board")
spin()
precondition(app.currentDocumentKind == .board && app.currentURL != first && ws.canvasBoard?.allowsReturnToNote==false,
  "Actual global command creates an independent pure board, not a hybrid")
let preserved=try String(contentsOf:first,encoding:.utf8)
precondition(preserved==original,"Global board creation leaves the source note bytes unchanged")
precondition(noteDocuments().subtracting(beforeCreation).count==1 &&
  beforeCreation.isSubset(of: noteDocuments()),"Exactly one independent document is added, none removed")
let afterCreation=noteDocuments()
insertion.delegate?.menuNeedsUpdate?(insertion)
insertion.update()
print("Global board action after creation: \(create.title), kind=\(app.currentDocumentKind)")
precondition(create.title=="Открыть доску" &&
  NSApp.sendAction(create.action!,to:create.target,from:create),"Existing board remains available through the global command")
spin()
precondition(noteDocuments()==afterCreation,"Opening an existing board does not create duplicates")
try capture(ws.host,"\(prefix)-board-created-from-global-action.png")
app.window.orderOut(nil)
print("PASS matched native control reference: actual dashboard/header/dropdowns, pointer hover/exit, keyboard nav/return/esc, same synthetic 4-note fixture 1200×800 dark/light")
