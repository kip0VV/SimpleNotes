import Cocoa

extension NotesApp {
  /// One action for the visible signed Reading control, mini window and menu.
  /// The existing editor and WKWebView own their content; no duplicate note.
  @objc func toggleNoteReading() {
    let reading = mode.selectedSegment == 1 && floatingWorkspace?.canvasBoard == nil
    setNoteReading(!reading)
  }

  func setNoteReading(_ reading: Bool) {
    guard currentDocumentKind != .board, floatingWorkspace?.isEmptyBoardScopeVisible != true else {
      floatingWorkspace?.canvasBoard?.focusCanvas()
      return
    }
    if isHomeVisible { showWorkArea() }
    if readingFocus.isActive {
      if reading { return }
      leaveReadingFocus()
    }
    if floatingWorkspace?.isStandardPlanningVisible == true { floatingWorkspace?.recordActiveNote() }
    if floatingWorkspace?.canvasBoard != nil { floatingWorkspace?.showRegularNote() }
    let targetMode = reading ? 1 : 0
    if mode.selectedSegment != targetMode { mode.selectedSegment = targetMode }
    changeMode()
    window.makeFirstResponder(reading ? ((preview as NSView?) ?? previewContainer) : editor)
  }

  func configureNoteReadingControl(_ button: ModernButton, identifier: String) {
    button.target = self
    button.action = #selector(toggleNoteReading)
    button.imagePosition = .imageLeading
    button.role = .plain
    button.controlSize = .small
    button.focusRingType = .default
    button.setAccessibilityIdentifier(identifier)
    button.setContentCompressionResistancePriority(.required, for: .horizontal)
    updateNoteReadingControl(button)
  }

  func updateNoteReadingControl(_ button: ModernButton) {
    let reading = mode.selectedSegment == 1 && floatingWorkspace?.canvasBoard == nil
    let title = reading ? "Редактировать" : "Чтение"
    button.title = title
    button.image = NSImage(systemSymbolName: reading ? "square.and.pencil" : "book", accessibilityDescription: nil)
    button.setAccessibilityLabel(title)
    let binding = noteActions.first { $0.id == (reading ? "editor" : "preview") }
      .map { actionBinding($0).0.isEmpty ? "" : " · " + bindingLabel($0) } ?? ""
    button.toolTip = title + binding
    button.invalidateIntrinsicContentSize()
    button.needsDisplay = true
  }

  func updateQuickReadingButton() { updateNoteReadingControl(quickReadingButton) }
}
