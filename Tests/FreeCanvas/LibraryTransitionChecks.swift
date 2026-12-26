import Cocoa

func checkLibraryTransition(
  _ notes: NotesApp, workspace: FloatingWorkspace, canvasNote: URL, otherNote: URL
) throws {
  let finalNote = otherNote.deletingLastPathComponent().appendingPathComponent("Последняя тестовая.md")
  try "ONLY_FINAL_NOTE_127".write(to: finalNote, atomically: true, encoding: .utf8)
  notes.refreshTree()
  func spin(_ seconds: TimeInterval = 0.1) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
  func mouse(_ type: NSEvent.EventType, _ location: NSPoint) -> NSEvent {
    NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: notes.window.windowNumber,
      context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
  }
  notes.window.makeKeyAndOrderFront(nil)
  workspace.preset("calm")
  notes.mode.selectedSegment = 1
  notes.changeMode()
  spin()
  let start = workspace.sidebar.header.convert(NSPoint(x: 88, y: 20), to: nil)
  let end = workspace.main.header.convert(NSPoint(x: 110, y: 20), to: nil)
  workspace.activatePanel(containing: workspace.sidebar)
  workspace.sidebar.header.mouseDown(with: mouse(.leftMouseDown, start))
  workspace.sidebar.header.mouseDragged(with: mouse(.leftMouseDragged, end))
  spin(1.2)
  workspace.sidebar.header.mouseUp(with: mouse(.leftMouseUp, end))
  precondition(workspace.groupedPanels.contains("sidebar") && workspace.groupedPanels.contains("editor"))
  defer { workspace.detachPanel("sidebar", at: nil) }
  func selectLibraryNote(_ url: URL) {
    workspace.selectPanel("sidebar")
    // Notes and Boards are now disjoint scopes. Populate the matching actual
    // row list before selecting the document through its outline action.
    notes.nativeLibraryNavigation?.selectScope(url == canvasNote ? .boards : .all)
    notes.applySearch()
    let rowDeadline = Date().addingTimeInterval(4)
    while !(0..<notes.outline.numberOfRows).contains(where: { (notes.outline.item(atRow: $0) as? NoteNode)?.url == url }),
          Date() < rowDeadline { spin(0.02) }
    notes.window.contentView?.layoutSubtreeIfNeeded()
    let outline = notes.outline
    guard let row = (0..<outline.numberOfRows).first(where: {
      (outline.item(atRow: $0) as? NoteNode)?.url == url
    }) else { preconditionFailure("Missing fixture row: \(url.lastPathComponent)") }
    precondition(outline.action == #selector(NotesApp.openClickedNote))
    outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    precondition(outline.selectedRow == row, "AppKit selects the actual library item")
    precondition(outline.sendAction(#selector(NotesApp.openSelection), to: outline.target))
    precondition(notes.currentURL == url && workspace.activePanel == "editor",
      "Activating the selected library row switches to the correct editor panel")
  }
  selectLibraryNote(canvasNote)
  precondition(workspace.canvasBoard != nil && workspace.main.body.isHidden,
    "The selected canvas is installed synchronously when the library tab changes")
  selectLibraryNote(otherNote)
  precondition(workspace.canvasBoard == nil && !workspace.main.body.isHidden && !notes.previewStatus.isHidden,
    "First visible Markdown frame is covered and never contains the previous canvas")
  selectLibraryNote(finalNote)
  precondition(!notes.previewStatus.isHidden,
    "A rapid Markdown-to-Markdown click keeps the stale WebKit frame covered")
  let deadline = Date().addingTimeInterval(10)
  while !notes.previewStatus.isHidden && Date() < deadline { spin(0.01) }
  precondition(notes.previewStatus.isHidden, "Latest Markdown preview finishes")
  var rendered = false
  notes.preview?.evaluateJavaScript("document.getElementById('body').textContent") { value, _ in
    rendered = (value as? String)?.contains("ONLY_FINAL_NOTE_127") == true
  }
  while !rendered && Date() < deadline { spin(0.01) }
  precondition(rendered, "Only the final clicked note is visible after the paint fence")
  print("Grouped Library: native row selection, synchronous canvas switch and newest-painted Markdown passed")
}
