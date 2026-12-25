import Cocoa
setbuf(stdout, nil)
let application = NSApplication.shared
let domain = "io.github.kip0vv.SimpleNotes.workspace-tests"
precondition(Bundle.main.bundleIdentifier == domain)
let defaults = UserDefaults.standard
let manager = FileManager.default
let temporary = manager.temporaryDirectory.appendingPathComponent("Workspace-" + UUID().uuidString)
let fixture = temporary.appendingPathComponent("Мои заметки")
try manager.createDirectory(at: fixture, withIntermediateDirectories: true)
defaults.removePersistentDomain(forName: domain)
defer { defaults.removePersistentDomain(forName: domain); try? manager.removeItem(at: temporary) }
var checks = 0
func check(_ value: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
 guard value() else { print("FAIL \(line): \(message)"); exit(1) }; checks += 1
}
func spin(_ duration: TimeInterval = 0.15) { RunLoop.current.run(until: Date().addingTimeInterval(duration)) }
let note = fixture.appendingPathComponent("Идея небольшого календаря.md")
try "# Идея небольшого календаря\n\nВсе важные даты перед глазами.\n\n## Как это работает\n\nЗаписать мысль и выбрать дату.\n\n- [x] Выбрать дату\n- [ ] Связать с заметкой".write(to: note, atomically: true, encoding: .utf8)
let notes = NotesApp()
notes.defaults.set(fixture.path, forKey: "notesDirectory")
notes.defaults.set("dark", forKey: "appearance")
notes.pendingRegularWindow = true
notes.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
spin(0.3)
notes.window.setContentSize(NSSize(width: 1280, height: 850)); spin()
notes.openNote(note); spin()
guard let ws = notes.floatingWorkspace else { fatalError("No native workspace") }
check(ws.standardLayout, "A new library starts in the standard workspace")
// Preserve every legacy floating-panel assertion independently of standard mode.
ws.setStandardLayout(false); spin()
check(notes.editorScroll.superview === ws.main.body, "Original editor hosted intact")
check(notes.sidebarView === ws.sidebar.body, "Original sidebar hosted intact")
check(ws.main.superview === notes.window.contentView && ws.sidebar.superview === notes.window.contentView, "Both native panels in workspace")
check(notes.topics.superview?.isHidden == true, "Folder selector omitted from calm regular editor")
check(notes.editorScroll.frame.maxY >= notes.titleField.frame.minY - 24, "Title and body have a compact separator gap")
check(notes.mode.isHidden && notes.workspaceFormattingBar?.isHidden == true, "Compact mode hides redundant persistent tools")
check(NSApp.mainMenu?.items.contains(where: { $0.submenu === ws.viewMenu }) == true, "Native View menu installed")
check(ws.viewMenu.items.filter { $0.representedObject as? String != nil }.count >= ws.panelChoices.count, "Every panel has a menu action")
let settings = NotesSettingsController(app: notes); notes.settingsController = settings; settings.refresh()
let tabs = settings.workspaceTabs!.tabViewItems.compactMap { $0.identifier as? String }
check(!tabs.contains("Боковое меню"), "Legacy sidebar settings removed")
for tab in ["Общие", "Интеграции", "Экспорт PDF", "Горячие клавиши", "Панели"] { check(tabs.contains(tab), "Settings preserved: " + tab) }
check(settings.theme.numberOfItems == 3 && settings.pdfExport.target != nil && settings.calendarIntegration.superview == nil && settings.widgetEnabled.target != nil, "Calendar is not exposed and widget settings remain wired")
check(settings.actionLabels.count == notes.noteActions.count, "All configurable shortcuts preserved")
let before = ws.frames["sidebar"]!
ws.move("sidebar", dx: 36, dy: 0); ws.finishGesture()
check(ws.frames["sidebar"]!.x != before.x, "Native panel moves")
ws.resize("sidebar", dx: 25, dy: -45); ws.finishGesture()
check(ws.frames["sidebar"]!.width == before.width + 25, "Native panel resizes")
let persisted = try JSONDecoder().decode([String: WorkspacePanelFrame].self, from: notes.defaults.data(forKey: "floatingWorkspaceLayout")!)
check(persisted["sidebar"] == ws.frames["sidebar"], "Panel layout saved")
ws.setVisible("lock", true)
let lockedFrame = ws.frames["sidebar"]!
ws.move("sidebar", dx: 100, dy: 20); ws.finishGesture()
check(ws.frames["sidebar"] == lockedFrame, "Layout lock enforced")
ws.setVisible("lock", false)
let resizeSaved = ws.frames["sidebar"]!
ws.resize("sidebar", dx: -25, dy: 0, edges: .left); ws.finishGesture()
check(ws.frames["sidebar"]!.width == resizeSaved.width + 25 && ws.frames["sidebar"]!.x == resizeSaved.x - 25, "Left edge resizes while opposite edge stays fixed")
let restoreSize = ws.frames["sidebar"]!
ws.resize("sidebar", dx: -1000, dy: 0)
check(ws.sidebar.alphaValue < 1, "Strong shrink previews panel collapse")
ws.resize("sidebar", dx: 0, dy: 0); ws.finishGesture()
check(!ws.sidebar.isHidden && ws.sidebar.alphaValue == 1, "Returning drag cancels collapse")
ws.resize("sidebar", dx: -1000, dy: 0); ws.finishGesture()
check(ws.sidebar.isHidden && notes.defaults.bool(forKey: "sidebarHidden"), "Strong shrink hides and persists sidebar")
ws.setVisible("sidebar", true)
check(ws.frames["sidebar"] == restoreSize && !ws.sidebar.isHidden, "Hidden panel returns at its normal saved size")
let nativePanel = ws.sidebar
let edgePoint = nativePanel.convert(NSPoint(x: 2, y: nativePanel.bounds.height / 2), to: nil)
func mouse(_ kind: NSEvent.EventType, _ point: NSPoint) -> NSEvent {
  NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [], timestamp: 0,
    windowNumber: notes.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
}
let edgeWidth = ws.frames["sidebar"]!.width
check(nativePanel.hitTest(nativePanel.convert(NSPoint(x: 2, y: nativePanel.bounds.height / 2), to: nativePanel.superview)) === nativePanel, "Border captures native hit testing")
nativePanel.mouseDown(with: mouse(.leftMouseDown, edgePoint))
nativePanel.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: edgePoint.x - 16, y: edgePoint.y)))
nativePanel.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: edgePoint.x - 16, y: edgePoint.y)))
check(ws.frames["sidebar"]!.width == edgeWidth + 16, "Native down-drag-up resizes without blocking event loop")
for (x, y) in [(CGFloat(10), CGFloat(10)), (nativePanel.bounds.width - 10, CGFloat(10)),
  (CGFloat(10), nativePanel.bounds.height - 10), (nativePanel.bounds.width - 10, nativePanel.bounds.height - 10)] {
  let local = NSPoint(x: x, y: y)
  check(nativePanel.hitTest(nativePanel.convert(local, to: nativePanel.superview)) === nativePanel, "Rounded corner has a reachable diagonal target")
}
let diagonalStart = nativePanel.convert(NSPoint(x: nativePanel.bounds.width - 10, y: 10), to: nil)
let diagonalFrame = ws.frames["sidebar"]!
nativePanel.mouseDown(with: mouse(.leftMouseDown, diagonalStart))
nativePanel.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: diagonalStart.x + 30, y: diagonalStart.y + 40)))
nativePanel.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: diagonalStart.x + 30, y: diagonalStart.y + 40)))
check(ws.frames["sidebar"]!.width == diagonalFrame.width + 30 && ws.frames["sidebar"]!.height == diagonalFrame.height - 40, "Diagonal corner changes width and height in one gesture")
let sourceBeforeCollapse = notes.editor.string
ws.resize("editor", dx: 0, dy: -2000); ws.finishGesture()
check(ws.main.isHidden && notes.editor.string == sourceBeforeCollapse, "Collapsing editor preserves note source")
ws.setVisible("editor", true)
check(!ws.main.isHidden, "Collapsed editor returns through View")
notes.focusNoteFind(); spin()
check(notes.workspaceFindBar?.isHidden == false && notes.workspaceFindBar!.frame.minX == 24, "Expanded search aligns to panel padding")
notes.setNoteFindExpanded(false, animated: false); spin()
check(notes.workspaceFindBar?.isHidden == true && notes.readingFocusButton.isHidden, "No loose search or expand buttons in compact layout")

ws.setVisible("sidebar", false); check(ws.sidebar.isHidden, "Sidebar hidden through View")
ws.setVisible("sidebar", true); check(!ws.sidebar.isHidden, "Sidebar restored")
ws.setVisible("fullTools", true)
check(!notes.mode.isHidden && notes.workspaceFormattingBar?.isHidden == true, "Full editor hides redundant formatting bar")
ws.setVisible("fullTools", false)
let originalText = notes.editor.string
ws.toggleReading(); spin()
check(notes.mode.selectedSegment == 1 && !notes.previewContainer.isHidden, "Quiet Reading opens existing Markdown renderer")
ws.toggleReading(); spin()
check(notes.mode.selectedSegment == 0 && notes.editor.string == originalText, "Reading round trip preserves source")
notes.toggleReadingFocus(); spin()
check(notes.readingFocus.isActive, "Existing full-window render retained")
notes.leaveReadingFocus(); spin()
check(notes.previewContainer.superview === ws.main.body && !ws.main.isHidden, "Full-window exit restores floating editor")
ws.setVisible("info", true); spin()
check(ws.isVisible("info") && ws.toolsTabs.numberOfTabViewItems == 1, "Inspectors open inside workspace")
check(ws.toolsPanel.superview === notes.window.contentView && ws.toolsTabs.numberOfTabViewItems == 1, "One inspector contains both sections")
notes.window.makeKeyAndOrderFront(nil); notes.openNote(note); spin()
check(ws.isVisible("info") && ws.toolsTabs.numberOfTabViewItems == 1, "Selecting a note keeps internal tools open")
check(ws.info!.stack.arrangedSubviews.flatMap { $0.subviews }.contains { ($0 as? NSButton)?.title == "Как это работает" }, "Outline derived from actual note")
check(ws.info!.stack.superview?.isFlipped == true, "Short outline content starts at top of scroll area")
spin()
check(notes.window.contentView?.subviews.last === ws.toolsPanel, "Internal tools stay above either sidebar layout")
ws.activatePanel(containing: notes.editor)
check(notes.window.contentView?.subviews.last === ws.main, "Clicking editor raises it over library and tools")
ws.activatePanel(containing: notes.sidebarView)
check(notes.window.contentView?.subviews.last === ws.sidebar, "Clicking library raises it over editor")
ws.activatePanel(containing: ws.toolsTabs)
check(notes.window.contentView?.subviews.last === ws.toolsPanel, "Clicking tool content raises its panel")
check(ws.refreshWheel?.superview === ws.sidebar.body, "Refresh wheel lives in the library panel")
let emptyPoint = NSPoint(x: ws.toolsPanel.bounds.midX, y: 30)
check(ws.toolsPanel.hitTest(ws.toolsPanel.convert(emptyPoint, to: ws.toolsPanel.superview)) != nil, "Empty inspector surface blocks clicks to editor underneath")
let outside = NSPoint(x: -2, y: ws.toolsPanel.bounds.midY)
check(ws.toolsPanel.hitTest(ws.toolsPanel.convert(outside, to: ws.toolsPanel.superview)) == nil, "Inspector does not capture outside its frame")
check(ws.contextFormat.superview === ws.main.body && ws.toolsTabs.numberOfTabViewItems == 1, "Formatting lives in the contextual bar")
ws.setVisible("info", false); ws.setVisible("info", true)
check(ws.toolItems["info"]?.view is NSScrollView, "Reopened inspector retains content")
let titleBefore = notes.titleField.stringValue
notes.titleField.stringValue = String(repeating: "Очень длинное название заметки ", count: 8)
ws.refreshControls(); notes.window.contentView?.layoutSubtreeIfNeeded()
check(notes.titleHeight.constant > 70 && notes.titleField.cell?.isScrollable == false, "Long title wraps and pushes divider down")
notes.titleField.stringValue = titleBefore; ws.refreshControls()
check(ws.main.body.subviews.allSatisfy { !String(describing: type(of: $0)).contains("NoteTabs") },
      "Ordinary notes do not mount a note-tab strip")

let originalFormattingBody = notes.editor.string
let formattingText = "🙂 Слово на строке"
notes.editor.string = formattingText
let formattingSelection = (formattingText as NSString).range(of: "Слово")
notes.formatText(1, range: formattingSelection)
check(notes.editor.string == "🙂 **Слово** на строке", "Bold only changes the selected UTF-16 word")
notes.formatText(2, range: notes.editor.selectedRange())
check(notes.editor.string == "🙂 **_Слово_** на строке", "Italic composes with bold without overlapping delimiters")
notes.formatText(2, range: notes.editor.selectedRange())
notes.formatText(1, range: notes.editor.selectedRange())
check(notes.editor.string == formattingText, "Formatting toggles preserve the original word and line")
notes.editor.string = originalFormattingBody
let actionAnchor = ModernButton.menuTrigger("Действия с заметкой", target: nil, action: nil)
actionAnchor.frame = NSRect(x: 50, y: 30, width: 30, height: 28)
notes.window.contentView!.addSubview(actionAnchor)
notes.window.makeKeyAndOrderFront(nil)
func anchorPixels() -> Data? {
  guard let bitmap = actionAnchor.bitmapImageRepForCachingDisplay(in: actionAnchor.bounds) else { return nil }
  actionAnchor.cacheDisplay(in: actionAnchor.bounds, to: bitmap)
  return bitmap.representation(using: .png, properties: [:])
}
let idleDots = anchorPixels()
let actionsMenu = NSMenu()
actionsMenu.addItem(withTitle: "Действия", action: nil, keyEquivalent: "")
actionsMenu.addItem(withTitle: "Действие", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "")
func dropdownBody(_ view: NSView) -> NSView? {
  if String(describing: type(of: view)) == "DropdownBody", view.acceptsFirstResponder { return view }
  return view.subviews.lazy.compactMap(dropdownBody).first
}
func openDropdownBodies() -> [NSView] {
  NSApp.windows.filter(\.isVisible).compactMap(\.contentView).compactMap(dropdownBody)
}
ModernDropdown.present(menu: actionsMenu, anchor: actionAnchor, skipFirst: true)
spin()
check(openDropdownBodies().count == 1 && !actionAnchor.hasTransientHighlight,
  "Command icon is not painted as selected while its menu is open")
actionAnchor.state = .on
actionAnchor.highlight(true)
check(idleDots != nil && anchorPixels() == idleDots, "Three-dot drawing is identical even with stale native selected and highlighted state")
ModernDropdown.dismiss(anchoredAt: actionAnchor)
spin()
check(openDropdownBodies().isEmpty && !actionAnchor.isHighlighted && anchorPixels() == idleDots,
  "Dismissal restores identical idle pixels")
actionAnchor.removeFromSuperview()
final class DropdownProbeTarget: NSObject {
  var selected = ""
  var invokedItem: NSMenuItem?
  @objc func selectRow(_ button: NSPopUpButton) { selected = button.titleOfSelectedItem ?? "" }
  @objc func takeAction(_ item: NSMenuItem) { invokedItem = item }
}
do {
  let window = NSWindow(contentRect: NSRect(x: -3900, y: -2900, width: 340, height: 320),
    styleMask: [.titled, .closable], backing: .buffered, defer: false)
  window.orderFront(nil)
  let target = DropdownProbeTarget()
  let selection = ModernPopUpButton(frame: NSRect(x: 20,y: 200,width: 130,height: 30), pullsDown: false)
  window.contentView!.addSubview(selection)
  selection.addItems(withTitles: ["Первый", "Недоступно", "Третий"])
  selection.menu!.autoenablesItems = false
  selection.item(at: 1)!.isEnabled = false
  selection.target = target
  selection.action = #selector(DropdownProbeTarget.selectRow(_:))
  func press(_ code: UInt16, _ characters: String = "", modifiers: NSEvent.ModifierFlags = []) {
    let views = openDropdownBodies()
    check(views.count == 1, "Exactly one dropdown is open")
    let view = views[0]
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
      timestamp: 0, windowNumber: view.window!.windowNumber, context: nil,
      characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    view.keyDown(with: event)
  }
  selection.performClick(nil)
  press(125)
  press(36)
  precondition(selection.indexOfSelectedItem == 2 && target.selected == "Третий")
  selection.performClick(nil)
  press(126)
  press(53)
  precondition(selection.indexOfSelectedItem == 2, "Escape never applies")
  selection.performClick(nil)
  press(0, "П")
  press(36)
  precondition(selection.indexOfSelectedItem == 0, "Prefix finds a row")
  selection.appearance = NSAppearance(named: .aqua)
  selection.performClick(nil)
  check(openDropdownBodies().first?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua,
    "Dropdown inherits the anchor’s light appearance")
  press(53)
  let trigger = ModernPopUpButton(frame: NSRect(x: 20,y: 145,width: 120,height: 30), pullsDown: true)
  window.contentView!.addSubview(trigger)
  trigger.addItem(withTitle: "Триггер")
  let parent = NSMenuItem(title: "Подменю", action: nil, keyEquivalent: "")
  let submenu = NSMenu()
  submenu.autoenablesItems = false
  let child = NSMenuItem(title: "Экспорт", action: #selector(DropdownProbeTarget.takeAction(_:)), keyEquivalent: "")
  child.target = target
  child.state = .on
  submenu.addItem(child)
  parent.submenu = submenu
  trigger.menu!.autoenablesItems = false
  trigger.menu!.addItem(parent)
  trigger.performClick(nil)
  press(125)
  press(124)
  press(125)
  press(125)
  press(36)
  precondition(target.invokedItem === child && trigger.item(at: 0)?.title == "Триггер")
  let bare = NSMenu()
  bare.autoenablesItems = false
  bare.addItem(withTitle: "Пропустить заголовок", action: nil, keyEquivalent: "")
  let actual = NSMenuItem(title: "Выполнить", action: #selector(DropdownProbeTarget.takeAction(_:)), keyEquivalent: "e")
  actual.target = target
  bare.addItem(actual)
  ModernDropdown.present(menu: bare, anchor: trigger, skipFirst: true)
  press(14, "e", modifiers: .command)
  precondition(target.invokedItem === actual)
  window.orderOut(nil)
}

let geometry = notes.editorScroll.frame
notes.editor.string = "[слово]{text-blue}"
notes.editor.setSelectedRange(NSRange(location: 3, length: 0)); ws.updateContextFormatting()
check(!ws.contextFormat.isHidden && notes.editorScroll.frame == geometry, "Caret in formatted word reveals fixed controls without moving text")
notes.editor.string = "# Заголовок"; notes.editor.setSelectedRange(NSRange(location: 4, length: 0)); ws.updateContextFormatting()
check(ws.contextFormat.heading.indexOfSelectedItem == 1, "Heading level appears at caret")
notes.editor.string = originalText; notes.editor.setSelectedRange(NSRange(location: 0, length: 0))
notes.showPDFSettings()
check(notes.settingsController?.workspaceTabs?.selectedTabViewItem?.identifier as? String == "Экспорт PDF", "PDF action opens export tab directly")
check(notes.settingsController?.pdfSelection.selectedURL == notes.currentURL, "PDF export selects the current note")
notes.settingsController?.close()
check(notes.refreshButton.isHidden && ws.libraryActionsMenu?.items.contains(where: { $0.title == "Обновить список" }) == false, "No duplicate refresh button or menu command")
let wordRange = (notes.editor.string as NSString).range(of: "мысль")
notes.editor.setSelectedRange(wordRange)
let bold = ModernButton(); bold.tag = 1; notes.formatText(bold)
check(notes.editor.string.contains("**мысль**"), "Formatting changes real Markdown")
check(notes.saveCurrent(preservingExistingFile: true), "Existing safe writer saves")
let saved = try String(contentsOf: note, encoding: .utf8)
check(saved.contains("**мысль**") && saved.contains("- [x]"), "Markdown and tasks preserved on disk")
let originalPanels = ws.frames.mapValues { [$0.x, $0.y, $0.width, $0.height] }
let originalWindow = notes.window.frame
notes.openQuickNote(); spin()
check(!notes.quickTopics.isHidden, "Quick window retains folder selector")
check(notes.quickMode && ws.main.header.isHidden && ws.main.contentTop.constant == 0, "Existing quick mode fits compact window")
notes.editor.string = "Быстрая мысль из нативного окна"; notes.dirty = true
notes.flushQuickSave(); spin()
let quickURL = notes.currentURL
check(quickURL != nil && manager.fileExists(atPath: quickURL!.path), "Quick mode still writes a real note")
notes.expandQuickNote(); spin()
check(notes.window.frame == originalWindow && ws.frames.mapValues { [$0.x, $0.y, $0.width, $0.height] } == originalPanels, "Quick entry restores window and panel geometry")
check(!notes.quickMode && !ws.main.header.isHidden && notes.currentURL == quickURL, "Expand returns same saved quick note")
notes.openNote(note); ws.preset("calm"); spin()
func snapshot(_ view: NSView, _ name: String) throws {
 guard let directory = ProcessInfo.processInfo.environment["WORKSPACE_SNAPSHOTS"] else { return }
 view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
 guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("bitmap") }
 view.cacheDisplay(in: view.bounds, to: rep)
 try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
}
notes.window.setContentSize(NSSize(width: 1450, height: 900)); spin()
ws.preset("calm"); spin()
try snapshot(notes.window.contentView!, "Нативное приложение — рабочее пространство.png")
ws.toggleReading(); spin(0.8)
try snapshot(notes.window.contentView!, "Нативное приложение — чтение.png")
ws.toggleReading()
ws.setVisible("info", true); spin()
try snapshot(notes.window.contentView!, "Нативное приложение — вкладки инструментов.png")
ws.preset("calm")
notes.titleField.stringValue = "Очень длинное название заметки полностью видно: оно переносится на несколько строк и двигает разделитель вниз"
ws.refreshControls(); spin()
try snapshot(notes.window.contentView!, "Нативное приложение — длинное название.png")
notes.titleField.stringValue = "Цвет рядом с курсором"
notes.editor.string = "[Это слово уже оформлено]{text-purple}\n\nПоставь курсор внутрь оформленного слова. Панель появится внизу редактора и не сдвинет текст."
notes.editor.setSelectedRange(NSRange(location: 5, length: 0)); ws.refreshControls(); spin()
try snapshot(notes.window.contentView!, "Нативное приложение — цвет у курсора.png")
settings.showWindow(nil); settings.workspaceTabs?.selectTabViewItem(withIdentifier: "Панели"); spin()
try snapshot(settings.window!.contentView!, "Нативное приложение — настройки панелей.png")
ws.info?.close(); settings.close()

// Standard workspace: use the same editor, library, and note data as above.
let detachedFrames = ws.frames
notes.window.setContentSize(NSSize(width: 1440, height: 900))
ws.setStandardLayout(true); spin()
ws.restoreStandardWorkspace(); spin()
check(ws.standardLayout && ws.frames == detachedFrames, "Standard workspace does not overwrite detached layout frames")
let nav = notes.nativeLibraryNavigation!
check(nav.isEnabledInWorkspace && !nav.isHidden, "Standard mode exposes navigation separately from the note list")
notes.dirty = false
notes.loadNote(try String(contentsOf: note, encoding: .utf8), url: note)
notes.synchronizeLibrarySelection()
spin()
let sourceEditor = notes.editor
let standardText = sourceEditor.string
let standardSelection = NSRange(location: min(3, (standardText as NSString).length), length: 0)
sourceEditor.setSelectedRange(standardSelection)
func selectedNoteURL() -> URL? {
  guard notes.outline.selectedRow >= 0 else { return nil }
  return (notes.outline.item(atRow: notes.outline.selectedRow) as? NoteNode)?.url
}
check(selectedNoteURL() == note, "Opening a note synchronizes active URL and list selection")
func control(_ id: String, in view: NSView) -> NSView? {
  if view.identifier?.rawValue == id { return view }
  return view.subviews.lazy.compactMap { control(id, in: $0) }.first
}
check(control("standardLibraryNavigation", in: ws.host) === nav, "Stable navigation is present in the real window")
for theme in ["dark", "light"] {
  // Re-theme a fully visible, already-instantiated row in place: rebuilding a
  // view by resizing after a theme change would hide stale attributed colors.
  notes.window.setContentSize(NSSize(width: 1440, height: 900)); spin()
  defaults.set(theme, forKey: "appearance")
  notes.applyTheme(); spin()
  let visibleRows = (0..<notes.outline.numberOfRows).compactMap { row in
    notes.outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView
  }
  let headings = visibleRows.compactMap(\.textField)
  func luminance(_ color: NSColor?) -> CGFloat? {
    guard let c = color?.usingColorSpace(.sRGB) else { return nil }
    let linear = [c.redComponent, c.greenComponent, c.blueComponent].map {
      $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
  }
  let contrast = headings.map { field -> CGFloat in
    var result: CGFloat = 0
    field.effectiveAppearance.performAsCurrentDrawingAppearance {
      guard field.attributedStringValue.length > 0 else { return }
      let foreground = field.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
      let background = ModernPalette.sidebar
      guard let a = luminance(foreground ?? field.textColor), let b = luminance(background) else { return }
      result = (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
    return result
  }
  try snapshot(ws.host, "redesign-\(theme)-immediate-theme-change.png")
  print("Library row contrast \(theme): \(contrast)")
  check(!contrast.isEmpty && contrast.allSatisfy { $0 >= 4.5 },
    "Visible library titles update contrast immediately when changing theme")
  check(selectedNoteURL() == note, "Theme switch preserves library selection")
  for size in [NSSize(width: 1440, height: 900), NSSize(width: 1100, height: 750)] {
    notes.window.setContentSize(size); spin()
    let frames = [nav.frame, ws.sidebar.frame, ws.main.frame]
    check(!nav.isHidden && !ws.sidebar.isHidden && !ws.main.isHidden, "Three columns visible at \(Int(size.width)) points")
    check(frames[0].maxX <= frames[1].minX + 1 && frames[1].maxX <= frames[2].minX + 1 &&
          frames.allSatisfy { ws.host.bounds.insetBy(dx: -1, dy: -1).contains($0) }, "Visible standard columns are non-overlapping and within bounds")
    check(ws.main.frame.width > 500, "Editor remains readable")
    try snapshot(ws.host, "redesign-\(theme)-\(Int(size.width)).png")
  }
  var minimum = notes.window.frame
  minimum.size = notes.window.minSize
  notes.window.setFrame(minimum, display: false); spin()
  check(nav.isHidden && ws.sidebar.isHidden && !ws.main.isHidden && ws.main.frame.width >= 560,
        "Minimum window reserves full width for the editor")
  try snapshot(ws.host, "redesign-\(theme)-minimum.png")
  ws.setSidebarVisible(true); spin()
  check(!ws.sidebar.isHidden, "An explicit library command restores the list at minimum size")
  ws.setSidebarVisible(false); spin()
  check(ws.sidebar.isHidden && notes.editor === sourceEditor && sourceEditor.string == standardText,
        "Closing the list at minimum width does not rebuild or clear text")
  notes.window.setContentSize(NSSize(width: 1440, height: 900)); spin()
  ws.restoreStandardWorkspace(); spin()
  check(!nav.isHidden && !ws.sidebar.isHidden, "Restore standard layout makes both columns accessible")
}
notes.window.makeFirstResponder(sourceEditor)
check(notes.window.firstResponder === sourceEditor, "Editor can regain keyboard focus")
let standardOther = fixture.appendingPathComponent("Отдельная тема/Альфа с очень длинным русским названием.md")
let standardNested = fixture.appendingPathComponent("Отдельная тема/Внутри/Бета.md")
try manager.createDirectory(at: standardNested.deletingLastPathComponent(), withIntermediateDirectories: true)
try "Стандартный тест. Уникальный фрагмент для поиска.".write(to: standardOther, atomically: true, encoding: .utf8)
try "Вложенная запись".write(to: standardNested, atomically: true, encoding: .utf8)
var standardScanner = NoteIndexScanner(root: fixture, order: [:], cache: [:])
notes.allNotes = try standardScanner.scan()
nav.selectScope(.all)
notes.setLibrarySortOrder(.title); spin()
check(notes.tree.first?.url == standardOther && notes.tree.allSatisfy { !$0.isFolder }, "All Notes globally sorts flat entries by title")
nav.selectScope(.folder("Отдельная тема")); spin()
check(notes.tree.map(\.url) == [standardOther], "Folder scope shows direct child notes and not unrelated descendants")
notes.searchField.stringValue = "уникальный фрагмент"; notes.applySearch(); spin()
check(notes.tree.map(\.url) == [standardOther] && notes.tree.first?.snippet.contains("фрагмент") == true, "Scoped search returns a cached context fragment")
notes.searchField.stringValue = "вложенная запись"; notes.applySearch()
check(notes.tree.isEmpty, "Scoped search does not show notes from another folder")
notes.window.makeKeyAndOrderFront(nil)
let searchCommand = NSMenuItem(); searchCommand.representedObject = "search"
notes.performNoteAction(searchCommand); spin()
check(nav.scope == .all && notes.tree.map(\.url) == [standardNested], "Global search uses all indexed notes")
if let fieldEditor = notes.searchField.currentEditor() as? NSTextView {
  let originalURL = notes.currentURL
  check(notes.control(notes.searchField, textView: fieldEditor, doCommandBy: #selector(NSResponder.moveDown(_:))) &&
        notes.currentURL == originalURL, "Keyboard candidate navigation does not open a different draft")
  check(notes.control(notes.searchField, textView: fieldEditor, doCommandBy: #selector(NSResponder.insertNewline(_:))),
        "Return invokes the search result action")
  check(notes.currentURL == standardNested && notes.window.firstResponder === notes.editor,
        "Keyboard result opens the exact note and returns focus to the editor")
} else { check(false, "Global search receives a native text field editor") }
notes.performNoteAction(searchCommand); spin()
if let fieldEditor = notes.searchField.currentEditor() as? NSTextView {
  check(notes.control(notes.searchField, textView: fieldEditor, doCommandBy: #selector(NSResponder.cancelOperation(_:))) &&
        notes.searchField.stringValue.isEmpty && selectedNoteURL() == standardNested,
        "Escape clears the query and returns to selected note context")
} else { check(false, "Global search can regain keyboard focus") }
nav.selectScope(.all); spin()
notes.openCalendarNoteURL(NoteCalendarText.link(root: fixture, path: notes.relativePath(standardOther))); spin()
check(notes.currentURL == standardOther && selectedNoteURL() == standardOther, "Deep link opens the exact indexed note and selects it")
let star = NSMenuItem(); star.representedObject = ["path": notes.relativePath(standardOther)]
notes.contextFavorite(star)
nav.selectScope(.favorites); spin()
check(notes.tree.map(\.url).contains(standardOther), "Favorites use the same note identity as library stars")
nav.selectScope(.recent); spin()
check(notes.tree.first?.url == standardOther && notes.tree.count <= 10, "Recent notes preserve most-recent interaction order")
nav.selectScope(.all); spin()
notes.openNote(note); spin()
check(selectedNoteURL() == note, "Returning to a note restores matching selection after scope transitions")
let prePlanningSource = notes.editor.string
let prePlanningSelection = notes.editor.selectedRange()
let demoDay = DateBoardCard.day(Date())
let nextDay = DateBoardCard.day(Calendar.current.date(byAdding: .day, value: 1, to: Date())!)
let sampleTasks = [DayPlanTask(day: demoDay, text: "Проверить черновик", time: "09:30", completed: true),
  DayPlanTask(day: demoDay, text: "Сравнить варианты оформления", time: "12:00"),
  DayPlanTask(day: demoDay, text: "Записать новые идеи")]
_ = try DateDayPlanStore(defaults: defaults).save(sampleTasks, library: fixture)
try DateBoardStore(defaults: defaults).save([
  DateBoardCard(day: demoDay, text: "Подготовить черновик", notePath: notes.relativePath(note), x: 80, y: 70, priority: 1),
  DateBoardCard(day: nextDay, text: "Обсудить идеи", x: 340, y: 220, priority: 2),
], library: fixture)
nav.selectSection(.today); spin()
check(ws.standardPlanning?.isActive == true && ws.standardPlanning?.section == .today && ws.main.isHidden,
      "Today opens the native shared day plan and hides the editor without destroying it")
try snapshot(ws.host, "redesign-today.png")
nav.selectSection(.planning); spin()
check(ws.standardPlanning?.section == .board && notes.dateBoardController != nil, "Planning routes to the existing date board")
try snapshot(ws.host, "redesign-planning.png")
nav.selectScope(.all); spin()
check(!ws.main.isHidden && notes.editor === sourceEditor && notes.editor.string == prePlanningSource &&
      notes.editor.selectedRange() == prePlanningSelection, "Returning from Today/Planning preserves text, selection, and editor identity")
func settingsGeometry(_ label: String) {
  let w = settings.window!, content = w.contentView!, tabs = settings.workspaceTabs!
  let scroll = tabs.selectedTabViewItem?.view as? NSScrollView
  print("Settings \(label): window=\(w.frame) content=\(content.bounds) tabs=\(tabs.frame) scroll=\(String(describing: scroll?.frame)) document=\(String(describing: scroll?.documentView?.frame)) fitting=\(String(describing: scroll?.documentView?.fittingSize))")
}
settingsGeometry("before show")
notes.showSettings(); settings.workspaceTabs?.selectTabViewItem(withIdentifier: "Интеграции"); spin()
settingsGeometry("after show")
settings.window!.contentView!.layoutSubtreeIfNeeded()
settingsGeometry("after layout")
check(settings.workspaceTabs?.selectedTabViewItem?.label == "Виджеты" && !settings.widgetEnabled.isEnabled,
      "Reorganized Widgets settings expose the actual unavailable state in the isolated test bundle")
print("Settings geometry: window=\(settings.window!.frame), content=\(settings.window!.contentView!.bounds)")
check(settings.window!.contentView!.bounds.height >= 480, "Settings content has a usable native window height")
try snapshot(settings.window!.contentView!, "redesign-settings-widgets.png")
let settingsFrame = settings.window!.frame
for item in settings.workspaceTabs!.tabViewItems {
  settings.workspaceTabs!.selectTabViewItem(item); spin(0.06)
  check(settings.window!.frame == settingsFrame && (item.view?.bounds.height ?? 0) >= 480,
        "Settings pages preserve the usable window geometry: " + item.label)
}
settings.workspaceTabs!.selectTabViewItem(withIdentifier: "Интеграции")
let settingsMin = settings.window!.contentMinSize
settings.window!.setContentSize(settingsMin); spin()
check(settings.window!.contentView!.bounds.height >= 480, "Settings content minimum prevents collapsed height")
settings.window!.setFrame(settingsFrame, display: true); spin()
check(settings.workspaceTabs!.selectedTabViewItem?.identifier as? String == "Интеграции", "Settings resize keeps selected page")
settings.close()
print("PASS standard workspace: sizes/themes, scopes/search, selection, planning continuity, truthful widget settings")
notes.window.orderOut(nil)
print("PASS: \(checks) native workspace integration checks, standard and detached modes, settings, renderer, quick entry and Markdown safe writes")
