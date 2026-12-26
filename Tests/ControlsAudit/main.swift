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
func find(_ id: String) -> NSView? { descend(ws.host).first { ($0.identifier?.rawValue == id || $0.accessibilityIdentifier() == id) && !$0.isHiddenOrHasHiddenAncestor } }
func capture(_ view: NSView, _ name: String) throws {
  guard let output = ProcessInfo.processInfo.environment["CONTROL_SNAPSHOTS"] else { fatalError("No output path") }
  view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
  guard let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { fatalError("No native bitmap") }
  view.cacheDisplay(in:view.bounds,to:bitmap)
  try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:output).appendingPathComponent(name))
}
let prefix=ProcessInfo.processInfo.environment["CONTROL_PREFIX"] ?? "after"
var auditChecks = 0
func verify(_ condition: @autoclosure () -> Bool, _ why: String) { precondition(condition(), why); auditChecks += 1 }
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
// Use the actual note menu button and its native dropdown, not constructed menu items.
func verifyNoteChrome(_ theme: String) throws {
  let read = find("noteReadingToggle") as! ModernButton
  let map = find("noteBottomMapToggle") as! ModernButton
  let actions = ws.main.controls.arrangedSubviews.compactMap{$0 as? ModernButton}.first {
    $0.accessibilityLabel() == "Действия с заметкой"
  }!
  func buttonWidth(_ button: ModernButton) -> CGFloat { button.frame.width }
  func position(_ button: ModernButton) -> NSRect { button.convert(button.bounds, to: ws.main.header) }
  func menuRows() -> [NSButton] { dropdownRows(menuBody()!) }
  func select(_ title: String) {
    guard let row = menuRows().first(where: { $0.accessibilityLabel() == title }) else {
      fatalError("Missing real menu item: " + title)
    }
    row.performClick(nil); spin()
  }
  app.window.setContentSize(NSSize(width:1200,height:800)); spin()
  verify(read.compactTitlebar && map.compactTitlebar && read.font == map.font && read.frame.height == map.frame.height,
         "Reading and Map use the same compact component geometry")
  verify(abs(buttonWidth(read) - read.intrinsicContentSize.width) <= 1 && buttonWidth(read) < 100,
         "Reading content width is measured, not a 132-point reserved tile")
  let mapFrame = position(map)
  read.performClick(nil); spin()
  verify(app.mode.selectedSegment == 1 && read.title == "Редактировать" &&
    abs(buttonWidth(read) - read.intrinsicContentSize.width) <= 1, "Full Edit title fits its natural button width")
  verify(abs(position(map).minX - mapFrame.minX) <= 1 && abs(buttonWidth(map) - mapFrame.width) <= 1,
         "Dynamic label cannot stretch or relocate the trailing Map control")
  try capture(ws.main.header, "\(prefix)-\(theme)-compact-edit-header.png")
  read.performClick(nil); spin()
  map.performClick(nil); spin()
  verify(ws.bottomMapRequested && map.state == .on && map.showsSelection,
         "Actual Map action has persistent selected appearance")
  map.performClick(nil); spin()
  verify(!ws.bottomMapRequested && map.state == .off, "Map deactivation clears selected state")
  app.window.setContentSize(NSSize(width:640,height:620)); spin()
  verify(!read.isHidden && read.imagePosition != .imageOnly && read.title == "Чтение" &&
         abs(buttonWidth(read) - read.intrinsicContentSize.width) <= 1,
         "Reading retains complete label at the real minimum window size")
  try capture(ws.main.header, "\(prefix)-\(theme)-compact-640-header.png")
  read.performClick(nil); spin()
  verify(!read.isHidden && read.accessibilityLabel() == "Редактировать" &&
         abs(buttonWidth(read) - read.intrinsicContentSize.width) <= 1,
         "Minimum-size Edit retains accessible name and does not clip")
  read.performClick(nil); spin()
  app.window.setContentSize(NSSize(width:1200,height:800)); spin()
  actions.performClick(nil); spin()
  let names = menuRows().compactMap{$0.accessibilityLabel()}
  verify(names == ["Вид текста", "Режим фокуса", "Оглавление", "На полотно дат…", "История изменений…", "Экспорт PDF…"],
         "Actual context menu has exact requested order without global board creation: \(names)")
  try capture(menuBody()!, "\(prefix)-\(theme)-note-actions.png")
  let initial = app.readableNoteWidth
  select("Вид текста")
  let choices = menuRows()
  let chosen = choices.first{$0.accessibilityLabel() == (initial ? "Комфортная ширина" : "По ширине панели")}!
  verify((chosen.accessibilityValue() as? String) == "Выбрано", "Width submenu reports true current choice")
  try capture(menuBody()!, "\(prefix)-\(theme)-text-width-menu.png")
  select(initial ? "По ширине панели" : "Комфортная ширина")
  verify(app.readableNoteWidth != initial && app.currentURL == first && menuBody() == nil,
         "Selecting alternate width changes only the view preference and closes dropdown")
  actions.performClick(nil); spin(); select("Вид текста"); select(initial ? "Комфортная ширина" : "По ширине панели")
  verify(app.readableNoteWidth == initial, "Explicit width choice restores preference")
  actions.performClick(nil); spin(); select("Режим фокуса")
  verify(app.readingFocus.isActive && app.mode.selectedSegment == 1 && app.currentURL == first,
         "Menu Focus enters actual full-window reading overlay")
  app.readingFocusButton.performClick(nil); spin()
  verify(!app.readingFocus.isActive && app.mode.selectedSegment == 0 && app.currentURL == first,
         "Actual focus Edit button returns to the original document")
  let insert = NSApp.mainMenu?.item(withTitle:"Вставка")?.submenu?.items.first {
    $0.action == #selector(NotesApp.showNoteBoardFromMenu)
  }
  verify(insert != nil, "Separate board creation remains accessible in global menu")
}
for theme in ["dark","light"] {
  defaults.set(theme,forKey:"appearance"); app.applyTheme(); spin()
  app.showWorkArea(); app.window.setContentSize(NSSize(width:1200,height:800)); spin()
  try verifyNoteChrome(theme)
  try capture(ws.host,"\(prefix)-\(theme)-workspace-1200.png")
  try capture(ws.sidebar,"\(prefix)-\(theme)-library-controls.png")
  try capture(ws.main.header,"\(prefix)-\(theme)-note-header.png")
  let scope=find("libraryScopePicker") as! NSButton
  try captureMenu(scope,"\(prefix)-\(theme)-scope-dropdown")
  let read = find("noteReadingToggle") as! NSButton
  read.performClick(nil);spin(0.5)
  try capture(ws.main.header,"\(prefix)-\(theme)-reading-header.png")
  read.performClick(nil);spin()
  app.showSettings(); spin()
  let settings = app.settingsController!, settingsWindow = settings.window!, settingsTabs = settings.workspaceTabs!
  settingsTabs.selectTabViewItem(withIdentifier:"Интеграции"); spin()
  try capture(settingsWindow.contentView!,"\(prefix)-\(theme)-settings-widgets.png")
  for tab in settingsTabs.tabViewItems {if tab.label.contains("Внеш") || tab.label.contains("Оформ") || tab.label.contains("Основ") || tab.label.contains("Настрой") { settingsTabs.selectTabViewItem(tab);spin();try capture(settingsWindow.contentView!,"\(prefix)-\(theme)-settings-\(tab.label).png")}}
  settingsTabs.selectTabViewItem(withIdentifier:"Общие"); spin()
  let popup = descend(settingsWindow.contentView!).compactMap { $0 as? ModernPopUpButton }.first {
    !$0.isHiddenOrHasHiddenAncestor && $0.itemArray.contains { $0.title.localizedCaseInsensitiveContains("Главн") }
  }!
  verify(popup.numberOfItems >= 2 && popup.intrinsicContentSize.height >= 28, "Settings select retains all choices and compact geometry")
  let oldSelection = popup.indexOfSelectedItem
  verify(!ModernDropdown.isPresenting(anchoredAt: popup),"Closed popup has no presented menu")
  popup.performClick(nil);spin()
  let body = menuBody()!
  verify(body.window?.parent === settingsWindow && dropdownRows(body).count == popup.numberOfItems,
         "Real settings popup is anchored to its own window with all options")
  verify(ModernDropdown.isPresenting(anchoredAt: popup),"Open popup exposes correct anchor state")
  try capture(popup, "\(prefix)-\(theme)-settings-anchor-open.png")
  try capture(body, "\(prefix)-\(theme)-settings-popup.png")
  sendKey(53,body:body)
  verify(menuBody() == nil && popup.indexOfSelectedItem == oldSelection && !ModernDropdown.isPresenting(anchoredAt: popup),"Escape does not change settings and resets anchor state")
  try capture(popup, "\(prefix)-\(theme)-settings-anchor-closed.png")
  popup.performClick(nil);spin(); let choosing=menuBody()!;sendKey(125,body:choosing);sendKey(36,body:choosing)
  verify(popup.indexOfSelectedItem != oldSelection && menuBody() == nil,"Keyboard chooses actual startup option")
  popup.selectItem(at:oldSelection);if let action=popup.action {_ = NSApp.sendAction(action,to:popup.target,from:popup)}
  settings.close()
  app.showNoteAttachments(); spin()
  let material = NSApp.windows.first {$0.isVisible && $0.windowController is NativeAttachmentsController}!
  try capture(material.contentView!,"\(prefix)-\(theme)-materials.png")
  let tab = descend(material.contentView!).compactMap{$0 as? ModernSegmentedControl}.first!
  verify(tab.presentation == .tabs && tab.selectedSegment == 0,"Actual materials uses the content-tab family")
  let ax = tab.accessibilityChildren()!.compactMap { $0 as? NSAccessibilityElement }
  verify(ax.count == 2 && ax.map{$0.accessibilityLabel() ?? ""} == ["Материалы","Где используется"],"Both tabs have real AX labels")
  verify(ax.allSatisfy{$0.accessibilityRole() == .radioButton} && ax[0].isAccessibilitySelected() && !ax[1].isAccessibilitySelected(),"AX radio semantics and selected state")
  let frames=ax.map{$0.accessibilityFrame()}
  verify(!frames[0].intersects(frames[1]) && frames.allSatisfy{!$0.isEmpty},"AX frames are the two distinct actual tab hit regions")
  let content = material.contentView!
  let feedback = descend(content).compactMap{$0 as? NSTextField}.first{$0.identifier?.rawValue=="attachments.feedback"}!
  let add = descend(content).compactMap{$0 as? ModernButton}.first{$0.identifier?.rawValue=="attachments.add"}!
  let open = descend(content).compactMap{$0 as? ModernButton}.first{$0.identifier?.rawValue=="attachments.open"}!
  let remove = descend(content).compactMap{$0 as? ModernButton}.first{$0.identifier?.rawValue=="attachments.remove"}!
  verify(add.isEnabled && !open.isEnabled && !remove.isEnabled,"Empty materials keeps only attach enabled")
  ModernSegmentedControl.reduceMotionOverride=false;ModernSegmentedControl.reduceTransparencyOverride=false
  verify(ax[1].accessibilityPerformPress() && tab.selectedSegment==1 && feedback.stringValue.contains("нигде"),"Actual accessibility press shows usages with correct content immediately")
  verify(ax[1].isAccessibilitySelected() && !add.isEnabled,"AX state tracks actual disabled action")
  let indicator=tab.layer?.sublayers?.first{$0.animation(forKey:"modern.tabs.position") != nil}
  verify(indicator != nil,"One actual indicator animation starts on selected tab; content is not delayed")
  spin(0.25)
  try capture(material.contentView!,"\(prefix)-\(theme)-material-usages.png")
  func tabKey(_ keyCode:UInt16) { let chars=keyCode == 123 ? "\u{F702}" : keyCode == 124 ? "\u{F703}" : " "; tab.keyDown(with:NSEvent.keyEvent(with:.keyDown, location:.zero,modifierFlags:[],timestamp:0,windowNumber:material.windowNumber,context:nil,characters:chars,charactersIgnoringModifiers:chars,isARepeat:false,keyCode:keyCode)! ) }
  ModernSegmentedControl.reduceMotionOverride=true
  tabKey(123)
  verify(tab.selectedSegment == 0 && add.isEnabled && tab.layer?.sublayers?.allSatisfy{$0.animation(forKey:"modern.tabs.position")==nil} == true,"Left arrow switches content with Reduce Motion, no movement")
  tabKey(124);verify(tab.selectedSegment == 1 && !add.isEnabled,"Right arrow switches actual usages")
  tabKey(49);verify(tab.selectedSegment == 1,"Space retains current radio choice")
  // Synthetic native mouse events hit the center exposed by VoiceOver.
  let point = material.convertFromScreen(NSRect(x:frames[0].midX,y:frames[0].midY,width:0,height:0)).origin
  func clickEvent(_ type:NSEvent.EventType)->NSEvent { NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:0,windowNumber:material.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:type == .leftMouseDown ? 1:0)! }
  tab.mouseDown(with:clickEvent(.leftMouseDown));tab.mouseUp(with:clickEvent(.leftMouseUp))
  verify(tab.selectedSegment == 0 && add.isEnabled,"Actual mouse down/up hits the rendered/AX segment consistently")
  tab.setEnabled(false,forSegment:1)
  verify(!ax[1].accessibilityPerformPress(),"Disabled AX segment cannot be activated")
  tabKey(124);verify(tab.selectedSegment == 0,"Keyboard skips disabled segment")
  tab.setEnabled(true,forSegment:1)
  let normalWidth=tab.intrinsicContentSize.width, normalHeight=tab.intrinsicContentSize.height
  tab.font = .systemFont(ofSize: 18,weight:.medium);tab.invalidateIntrinsicContentSize();content.layoutSubtreeIfNeeded();spin()
  verify(tab.intrinsicContentSize.width > normalWidth && tab.intrinsicContentSize.height > normalHeight,"Larger type grows tab geometry")
  try capture(content,"\(prefix)-\(theme)-materials-large-type.png")
  tab.font = .systemFont(ofSize: 13,weight:.medium);tab.invalidateIntrinsicContentSize();content.layoutSubtreeIfNeeded()
  ModernSegmentedControl.reduceMotionOverride=nil;ModernSegmentedControl.reduceTransparencyOverride=nil
  material.orderOut(nil)
}
app.window.orderOut(nil)
print("PASS ControlsAudit: \(auditChecks) checks, real before/after geometry, AX radio buttons, keyboard, disabled, Reduce Motion, settings popup")
