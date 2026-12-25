import Cocoa

setbuf(stdout, nil)
let application = NSApplication.shared
let domain = "io.github.kip0vv.SimpleNotes.date-board-tests"
precondition(Bundle.main.bundleIdentifier == domain)
let defaults = UserDefaults.standard
let manager = FileManager.default
let fixture = manager.temporaryDirectory.appendingPathComponent("SimpleNotes-DateBoard-" + UUID().uuidString).appendingPathComponent("Мои заметки")
try manager.createDirectory(at: fixture, withIntermediateDirectories: true)
defaults.removePersistentDomain(forName: domain)
defer { defaults.removePersistentDomain(forName: domain); try? manager.removeItem(at: fixture) }
var checks = 0
func check(_ value: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
  guard value() else { print("FAIL \(line): \(message)"); exit(1) }
  checks += 1
}
func spin(_ duration: TimeInterval = 0.1) { RunLoop.current.run(until: Date().addingTimeInterval(duration)) }
let store = DateBoardStore(defaults: defaults, allowLegacyVirtualRoots: true)
let other = fixture.appendingPathComponent("other")
let today = DateBoardCard.day(Date())
let first = DateBoardCard(day: today, text: "Обсудить новый макет\nВыбрать размер окна", notePath: "Макет.md", x: 18, y: 18)
try "# Макет\n\nБелое полотно для важных дат".write(to: fixture.appendingPathComponent("Макет.md"), atomically: true, encoding: .utf8)
try store.save([first], library: fixture)
check(try! store.load(fixture) == [first], "Store round trip")
let legacyCardData = try JSONEncoder().encode(first)
check(!String(decoding: legacyCardData, as: UTF8.self).contains("backgroundOpacity")
      && (try! JSONDecoder().decode(DateBoardCard.self, from: legacyCardData)).backgroundOpacity == nil,
      "Board records without opacity keep the original appearance")
var excessiveOpacity = first, negativeOpacity = first
negativeOpacity.id = UUID().uuidString
excessiveOpacity.backgroundOpacity = 3
negativeOpacity.backgroundOpacity = -0.25
try store.save([excessiveOpacity, negativeOpacity], library: other)
check(try! store.load(other).map(\.backgroundOpacity) == [1, 0], "Persistence clamps invalid opacity values")
try store.save([], library: other)

check(try! store.load(other).isEmpty, "Libraries isolated")
try store.remap(from: "Макет.md", to: "Идеи/Макет.md", library: fixture)
check(try! store.load(fixture).first?.notePath == "Идеи/Макет.md", "Rename link")
try store.save([first], library: fixture)
check(DateBoardStore.noteURL(path: "../private.md", library: fixture) == nil, "Traversal rejected")
check(DateBoardStore.noteURL(path: "/tmp/private.md", library: fixture) == nil, "Absolute link rejected")
check(DateBoardStore.noteURL(path: "file.app", library: fixture) == nil, "Non-note rejected")
let corruptKey = store.key(other)
var data = defaults.dictionary(forKey: "dateBoards") as! [String: Data]
data[corruptKey] = Data("not JSON".utf8); defaults.set(data, forKey: "dateBoards")
do { _ = try store.load(other); check(false, "Corruption must throw") } catch { checks += 1 }
check((defaults.dictionary(forKey: "dateBoards") as! [String: Data])[corruptKey] == Data("not JSON".utf8), "Corrupt data retained")

let notes = NotesApp()
notes.defaults.set(fixture.path, forKey: "notesDirectory")
notes.defaults.set(true, forKey: "sidebarHidden")
notes.defaults.set("light", forKey: "appearance")
notes.pendingRegularWindow = true
notes.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
// This suite verifies the existing detached board and legacy sidebar geometry.
notes.floatingWorkspace?.setStandardLayout(false)
spin(0.3)
let appWindowCount = application.windows.count
let actionCount = notes.notesActionsMenu!.numberOfItems
notes.menuWillOpen(notes.notesActionsMenu!)
notes.menuNeedsUpdate(notes.notesActionsMenu!)
check(notes.menuTracking && notes.notesActionsMenu!.numberOfItems == actionCount, "Opening Notes menu retains its actions")
check(notes.dateBoardController == nil && application.windows.count == appWindowCount, "Opening Notes menu creates no canvas or blank app window")
notes.menuDidClose(notes.notesActionsMenu!)
check(!notes.menuTracking, "Menu tracking ends")
notes.setMenuVisible(false)
check(notes.floatingWorkspace?.viewMenu.items.contains { $0.representedObject as? String == "board" } == true, "Canvas is always reachable from native View menu")
notes.setMenuVisible(true, animated: true)
check(!notes.sidebarView.isHidden && notes.mainTrailing.constant < 0, "Sidebar opens synchronously")
notes.setMenuVisible(false, animated: true)
check(notes.sidebarView.isHidden && notes.mainTrailing.constant == 0, "Sidebar closes synchronously")
notes.showDateBoard()
guard let board = notes.dateBoardController else { fatalError() }
spin()
check(board.scroll.window === notes.window && board.window?.isVisible == false, "Canvas opens in the workspace")
check(board.cards == [first], "Integrated board loads data")
check(board.todayLabel.stringValue == DayPlanCalendar.label(Date(), template: "EEEE d MMMM"),
      "Date bar shows the current local date in the integrated workspace")
check((board.countdownItems.arrangedSubviews.first as? NSButton)?.title.hasPrefix("Сегодня · ") == true,
      "Current event appears in the countdown bar")
var distantCard = first
distantCard.x = 900
distantCard.y = 700
try board.persist([distantCard])
spin()
if let directLink = board.countdownItems.arrangedSubviews.first as? NSButton,
   let distantView = board.canvas.subviews.first as? DateBoardCardView {
  check(!board.scroll.documentVisibleRect.intersects(distantView.frame), "Distant event begins offscreen")
  board.revealCountdownCard(directLink)
  spin()
  check(board.scroll.documentVisibleRect.intersects(distantView.frame), "Countdown jumps to the distant event card")
} else { check(false, "Missing countdown action or distant card") }
try board.persist([first])
board.scroll.contentView.scroll(to: .zero)
board.scroll.reflectScrolledClipView(board.scroll.contentView)

var countdownCalendar = Calendar(identifier: .gregorian)
countdownCalendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
let countdownNow = countdownCalendar.date(from: DateComponents(year: 2027, month: 3, day: 13, hour: 23))!
let countdownCards = [
  DateBoardCard(day: "2027-03-17", text: "Later", notePath: nil, x: 0, y: 0),
  DateBoardCard(day: "2027-03-12", text: "Past", notePath: nil, x: 0, y: 0),
  DateBoardCard(day: "2027-03-13", text: "Now", notePath: nil, x: 0, y: 0),
  DateBoardCard(day: "2027-03-14", text: "Tomorrow", notePath: nil, x: 0, y: 0),
  DateBoardCard(day: "2027-03-14", text: "Done", notePath: nil, x: 0, y: 0, completed: true),
  DateBoardCard(day: "2027-03-40", text: "Invalid", notePath: nil, x: 0, y: 0),
]
let countdown = DateBoardCountdown.upcoming(countdownCards, now: countdownNow, calendar: countdownCalendar)
check(countdown.map(\.days) == [0, 1, 4], "Countdown counts local dates across DST, filters done, past, and invalid dates")
check(countdown.map(\.label) == ["Сегодня", "Завтра", "Через 4 дня"], "Countdown labels use Russian relative dates")

check(notes.shortcutMenuItems["dateBoard"] != nil && notes.shortcutMenuItems["noteToDateBoard"] != nil, "Menu entries available")
board.addCard(); spin()
check(board.editor?.window?.sheetParent === notes.window, "New record sheet attaches to the actual workspace")
board.editor?.text.string = "   "
board.editor?.saveEditor()
check(board.editor != nil && !(board.editor?.errorLabel.stringValue.isEmpty ?? true), "Empty record prevented")
board.editor?.priority.selectItem(at: 2)
check(board.editor?.opacityValue.stringValue == "Авто", "Existing appearances use automatic opacity")
board.editor?.opacitySlider.doubleValue = 37
if let editor = board.editor { editor.changeOpacity(editor.opacitySlider) }
check(board.editor?.opacityValue.stringValue == "37%", "Slider shows selected opacity")

board.editor?.text.string = "Забрать заказ"
board.editor?.saveEditor(); spin()
check(board.cards.count == 2 && board.cards.last?.priority == 2, "Create record with priority")
let second = board.cards.last!
check(second.backgroundOpacity == 0.37, "Create persists opacity")
if let translucent = board.canvas.subviews.last as? DateBoardCardView {
  check(abs((translucent.layer?.backgroundColor?.alpha ?? 1) - 0.37) < 0.001
        && translucent.alphaValue == 1 && translucent.body.alphaValue == 1,
        "Opacity only affects the fill, not text or the entire card")
} else { check(false, "Missing rendered translucent card") }

board.edit(second); spin()
board.editor?.text.string = "Забрать заказ после 18:00"
board.editor?.saveEditor(); spin()
check(board.cards.last?.text == "Забрать заказ после 18:00", "Edit record")
check(board.cards.last?.backgroundOpacity == 0.37, "Editing only the title preserves the card opacity")
board.edit(board.cards.last!); spin()
board.editor?.resetOpacity()
check(board.editor?.opacityValue.stringValue == "Авто", "Reset returns to automatic appearance")
board.editor?.saveEditor(); spin()
check(board.cards.last?.backgroundOpacity == nil, "Reset persists automatic opacity")

board.delete(second.id)
check(board.cards.count == 1 && !board.undoDelete.isHidden, "Delete with recovery")
board.restoreDeleted()
check(board.cards.count == 2, "Restore deleted")
check(board.window?.level == .normal, "Board uses normal window level")
var moved = board.cards; moved[0].x = 63; moved[0].y = 81; moved[0].completed = true
try board.persist(moved); board.reloadLibrary()
check(board.cards[0].x == 63 && board.cards[0].completed, "Position and completion persisted")
if let cardView = board.canvas.subviews.first as? DateBoardCardView {
  cardView.handle.onMove?(NSPoint(x: 22, y: 17))
  cardView.handle.onFinish?()
  check(board.cards[0].x == 85 && board.cards[0].y == 98, "Drag handler persists updated position")
} else { check(false, "Missing card view") }
var prioritized = board.cards; prioritized[0].scale = 1.7
try board.persist(prioritized); board.reloadLibrary()
check(board.cards[0].displayScale == 1.7, "Priority size persists")
if let large = board.canvas.subviews.first as? DateBoardCardView {
  check(abs(large.frame.width - 214 * 1.7) < 0.1, "Priority scales the actual card")
  large.onResize?(0.75)
  check(board.cards[0].displayScale == 0.75, "Resize callback persists smaller priority")
}
if let free = board.canvas.subviews.first as? DateBoardCardView {
  free.onPriority?(3); board.reloadLibrary()
  check(board.cards[0].priority == 3, "Color priority survives reload")
  free.onGeometry?(NSRect(x: 85, y: 98, width: 170, height: 125))
  free.onFont?(24)
  board.reloadLibrary()
  check(board.cards[0].cardWidth == 170 && board.cards[0].cardHeight == 125, "Independent width and height persist")
  check(board.cards[0].textSize == 24, "Large font persists on small card")
  if let resized = board.canvas.subviews.first as? DateBoardCardView {
    check(resized.body.font?.pointSize == 24 && resized.bounds.size == resized.frame.size, "Card resize does not scale text")
    let edge = NSPoint(x: resized.bounds.width - 2, y: resized.bounds.midY)
    check(resized.hitTest(resized.convert(edge, to: resized.superview)) === resized, "Card side captures horizontal resize")
    check(resized.subviews.compactMap { $0 as? NSButton }.filter { $0.toolTip == "Действия карточки" }.count == 1, "Single actions button replaces footer controls")
  }
}
board.arrangeCards()
check(board.cards.map(\.x).max()! < 500, "Arrange fits current width")
board.openNote(first); spin()
check(notes.currentURL?.lastPathComponent == "Макет.md", "Card opens linked note")
notes.addCurrentNoteToDateBoard(); spin()
check(board.editor?.original.notePath == "Макет.md", "Editor can send current note to board")
board.editor?.saveEditor(); spin()
check(board.cards.count == 3 && board.cards.last?.notePath == "Макет.md", "Note link saved without duplicate Markdown")
check(try! String(contentsOf: fixture.appendingPathComponent("Макет.md"), encoding: .utf8) == "# Макет\n\nБелое полотно для важных дат", "Board leaves note contents intact")

func snapshot(_ view: NSView, name: String) throws {
  guard let output = ProcessInfo.processInfo.environment["DATE_BOARD_SNAPSHOTS"] else { return }
  view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
  guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("No bitmap") }
  view.cacheDisplay(in: view.bounds, to: rep)
  guard let png = rep.representation(using: .png, properties: [:]) else { fatalError() }
  try png.write(to: URL(fileURLWithPath: output).appendingPathComponent(name))
}
var preview = [first,
  DateBoardCard(day: DateBoardCard.day(Calendar.current.date(byAdding: .day, value: 1, to: Date())!), text: "Записаться к стоматологу\nУточнить время приёма", x: 250, y: 18),
  DateBoardCard(day: DateBoardCard.day(Calendar.current.date(byAdding: .day, value: 3, to: Date())!), text: "Ужин с друзьями\nВстречаемся в 19:00", x: 18, y: 224),
  DateBoardCard(day: DateBoardCard.day(Calendar.current.date(byAdding: .day, value: 7, to: Date())!), text: "Отправить готовый проект", notePath: "Макет.md", x: 250, y: 224)]
try board.persist(preview)
notes.floatingWorkspace?.openIndependentPanel("board")
board.window?.setContentSize(NSSize(width: 520, height: 480)); spin(0.2)
check(board.scroll.window === board.window && board.window?.isVisible == true, "Detached board hosts the original canvas")
board.scroll.contentView.scroll(to: .zero); board.scroll.reflectScrolledClipView(board.scroll.contentView); spin()
try snapshot(board.window!.contentView!, name: "Виджет — 520.png")
board.window?.setContentSize(NSSize(width: 350, height: 480)); spin(); board.arrangeCards(); spin()
check(abs(board.window!.contentView!.bounds.width - 350) < 1, "Narrow widget actually fits 350 points")
try snapshot(board.window!.contentView!, name: "Виджет — 350.png")
board.window?.setContentSize(NSSize(width: 760, height: 500)); spin(); board.arrangeCards(); spin()
try snapshot(board.window!.contentView!, name: "Виджет — 760.png")
notes.defaults.set("dark", forKey: "appearance"); notes.applyTheme(); spin()
let neutral = GraphitePalette.canvas.usingColorSpace(.deviceRGB)!
let accent = ModernPalette.accent.usingColorSpace(.deviceRGB)!
check(ModernPalette.dark && abs(neutral.redComponent - neutral.greenComponent) < 0.001, "Dark canvas has no green tint")
check(accent.blueComponent > accent.greenComponent && accent.blueComponent > accent.redComponent, "Accent is blue")
notes.setMenuVisible(true); notes.window.setContentSize(NSSize(width: 1060, height: 680)); spin()
try snapshot(notes.window.contentView!, name: "Тёмная тема — редактор.png")
notes.defaults.set("light", forKey: "appearance"); notes.applyTheme(); spin()
board.window?.makeKeyAndOrderFront(nil); board.addCard(); spin()
board.editor?.text.string = "Подготовить материалы к встрече"
board.editor?.text.needsDisplay = true; spin(0.3)
try snapshot(board.editor!.window!.contentView!, name: "Добавить дату.png")
board.editor?.cancelEditor(); spin()

let before = try store.load(fixture)
notes.root = other
board.reloadLibrary()
check(board.cards.isEmpty, "Switch clears visible cards even on corrupt library")
do { try board.persist([]); check(false, "Corrupt library cannot be overwritten by UI") } catch { checks += 1 }
check(try! store.load(fixture) == before, "Other library untouched")
notes.root = fixture; board.reloadLibrary()
check(board.cards == before, "Original library restored")
board.close(); notes.window?.orderOut(nil)
let cardsBeforeResizeRegression = board.cards
var remoteCard = first
remoteCard.x = 1700
remoteCard.y = 1100
try board.persist([remoteCard])
board.scroll.contentView.scroll(to: .zero)
board.scroll.reflectScrolledClipView(board.scroll.contentView)
if let card = board.canvas.subviews.first as? DateBoardCardView {
  check(!board.scroll.documentVisibleRect.intersects(card.frame), "Fixture starts with blank viewport")
  board.refreshHostedLayout()
  check(board.scroll.documentVisibleRect.intersects(card.frame), "Resize recovers the nearest card from a blank viewport")
  check(board.cards == [remoteCard], "Resize repair never moves or rewrites a card")
} else { check(false, "Resize repair keeps its card view") }
// Reopening at the same window size must also bring a card into view.
board.scroll.contentView.scroll(to: .zero)
board.scroll.reflectScrolledClipView(board.scroll.contentView)
notes.showDateBoardFromWidget(); spin()
guard let reopened = board.canvas.subviews.first as? DateBoardCardView else { fatalError("Missing card after reopen") }
check(board.scroll.documentVisibleRect.intersects(reopened.frame), "Opening independently shows the nearest offscreen card")
check(board.cards == [remoteCard] && (try! store.load(fixture)) == [remoteCard], "Reopening only moves the viewport")
let zoomButtons = board.zoomControls.arrangedSubviews.compactMap { $0 as? NSButton }
check(zoomButtons.count == 4 && board.scroll.allowsMagnification, "Four compact controls and native trackpad zoom")
zoomButtons[0].performClick(nil)
check(board.scroll.magnification <= 1 && board.scroll.documentVisibleRect.contains(reopened.frame), "One card fits without enlargement")
var otherRemote = first
otherRemote.id = UUID().uuidString
otherRemote.x = 22
otherRemote.y = 25
try board.persist([remoteCard, otherRemote])
board.window?.setContentSize(NSSize(width: 350, height: 330))
spin()
check(board.zoomControls.frame.width < 140, "Zoom controls stay compact at minimum window width")
zoomButtons[0].performClick(nil)
let zoom = board.scroll.magnification
let canvasVisible = board.scroll.documentVisibleRect.insetBy(dx: -1, dy: -1)
check(zoom < 1 && board.canvas.subviews.allSatisfy { canvasVisible.contains($0.frame) }, "Fit includes two distant cards in the narrow panel; \(canvasVisible)")
check(board.cards == [remoteCard, otherRemote] && (try! store.load(fixture)) == board.cards, "Fit never persists changes to the card geometry")
zoomButtons[3].performClick(nil)
check(board.scroll.magnification > zoom, "Plus zooms in")
zoomButtons[1].performClick(nil)
check(abs(board.scroll.magnification - zoom) < 0.01, "Minus zooms out")
zoomButtons[2].performClick(nil)
check(abs(board.scroll.magnification - 1) < 0.01 && zoomButtons[2].title == "100%" && zoomButtons[2].bounds.width >= 46, "Percentage restores the default scale")
zoomButtons[0].performClick(nil)
try snapshot(board.window!.contentView!, name: "Масштаб — 350.png")
try board.persist(cardsBeforeResizeRegression)
print("PASS: \(checks) DateBoard checks (storage, isolation, CRUD, links, arrangement, corruption, snapshots)")
