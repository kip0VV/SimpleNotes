import Cocoa

extension NotesApp {
  func configureReadingFocusButton() {
    readingFocusButton.target = self
    readingFocusButton.action = #selector(toggleReadingFocus)
    readingFocusButton.imagePosition = .imageOnly
    readingFocusButton.isBordered = false
    readingFocusButton.controlSize = .small
    readingFocusButton.focusRingType = .default
    readingFocusButton.setAccessibilityIdentifier("readingFocusToggle")
    readingFocusButton.wantsLayer = true
    readingFocusButton.layer?.cornerRadius = 7
    NSLayoutConstraint.activate([
      readingFocusButton.heightAnchor.constraint(equalToConstant: 28),
    ])
    updateReadingFocusButton()
  }

  func updateReadingFocusButton() {
    let active = readingFocus.isActive
    let title = active ? "Редактировать" : "Чтение на всё окно"
    readingFocusButton.title = active ? title : ""
    readingFocusButton.imagePosition = active ? .imageLeading : .imageOnly
    readingFocusButton.action = active ? #selector(toggleNoteReading) : #selector(toggleReadingFocus)
    readingFocusButton.image = NSImage(systemSymbolName:
      active ? "square.and.pencil" : "arrow.up.left.and.arrow.down.right",
      accessibilityDescription: title)
    readingFocusButton.contentTintColor = .secondaryLabelColor
    readingFocusButton.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.9).cgColor
    readingFocusButton.setAccessibilityLabel(title)
    let action = noteActions.first { $0.id == (active ? "editor" : "readingFocus") }
    let binding = action.map { actionBinding($0).0.isEmpty ? "" : " · " + bindingLabel($0) } ?? ""
    readingFocusButton.toolTip = title + binding
    readingFocusButton.invalidateIntrinsicContentSize()
  }

  @objc func toggleReadingFocus() {
    guard !isBoardWorkspaceActive, floatingWorkspace?.isFullPlanningVisible != true else { return }
    if readingFocus.isActive { leaveReadingFocus(); return }
    if isHomeVisible { showWorkArea() }
    if quickMode { expandQuickNote() }
    if floatingWorkspace?.isStandardPlanningVisible == true { floatingWorkspace?.recordActiveNote() }
    if floatingWorkspace?.canvasBoard != nil { floatingWorkspace?.showRegularNote() }
    guard let host = window.contentView else { return }
    readingFocusPreviousMode = mode.selectedSegment
    mode.selectedSegment = 1
    changeMode()
    hoverTimer?.invalidate()
    hoverTimer = nil
    pendingVisibility = nil
    animationGeneration += 1
    readingFocus.enter(preview: previewContainer, button: readingFocusButton, in: host)
    updateReadingFocusButton()
    updateReadingFocusStyle()
    refreshCalendarControls()
    window.makeFirstResponder((preview as NSView?) ?? readingFocusButton)
  }

  func leaveReadingFocus() {
    guard readingFocus.isActive else { return }
    readingFocus.exit()
    mode.selectedSegment = readingFocusPreviousMode
    updateReadingFocusButton()
    updateReadingFocusStyle()
    refreshCalendarControls()
    changeMode()
    windowDidResize(Notification(name: NSWindow.didResizeNotification, object: window))
    window.makeFirstResponder(mode.selectedSegment == 0 ? editor : ((preview as NSView?) ?? readingFocusButton))
  }

  func updateReadingFocusStyle() {
    preview?.evaluateJavaScript("document.body.classList.toggle('reading-focus', \(readingFocus.isActive ? "true" : "false"))", completionHandler: nil)
  }
}
