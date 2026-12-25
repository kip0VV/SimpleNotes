import Cocoa

/// Text and its board are two presentations of the same note. Merely making
/// this control or changing the selected note must never allocate a canvas ID.
/// The workspace remains the only owner of both live surfaces and their saves.
final class NativeNoteEditorChrome: NSStackView {
  private weak var workspace: FloatingWorkspace?
  private let modes = NSSegmentedControl(labels: ["Текст", "Набросок"], trackingMode: .selectOne,
                                         target: nil, action: nil)
  private enum BoardAvailability: Equatable { case absent, present, unreadable }
  private var availability: BoardAvailability = .absent
  private var observedNote: URL?
  private var observedRoot: URL?
  private var observedVisibleBoard: UUID?

  init(workspace: FloatingWorkspace) {
    self.workspace = workspace
    super.init(frame: .zero)
    orientation = .horizontal
    spacing = 0
    alignment = .centerY
    detachesHiddenViews = true
    identifier = NSUserInterfaceItemIdentifier("nativeNoteSurfaceSwitch")
    setContentHuggingPriority(.required, for: .horizontal)
    setContentCompressionResistancePriority(.required, for: .horizontal)

    modes.target = self
    modes.action = #selector(selectMode(_:))
    modes.segmentStyle = .rounded
    modes.setWidth(48, forSegment: 0)
    modes.setWidth(76, forSegment: 1)
    modes.setAccessibilityLabel("Режим заметки")
    modes.identifier = NSUserInterfaceItemIdentifier("nativeNoteBoardModes")
    modes.focusRingType = .default
    addArrangedSubview(modes)
    refresh(forceRead: true)
  }

  required init?(coder: NSCoder) { nil }

  /// Refresh on selection, explicit add/return, and manual library refresh.
  /// The inexpensive repeated refresh in existing workspace chrome does not
  /// repeatedly read xattrs, and neither branch calls ensureID.
  func refresh(forceRead: Bool = false) {
    guard let workspace else { return }
    let app = workspace.app
    if forceRead || observedNote != app.currentURL || observedRoot != app.root
       || observedVisibleBoard != workspace.canvasBoardID {
      observedVisibleBoard = workspace.canvasBoardID
      observedNote = app.currentURL
      observedRoot = app.root
      if let note = observedNote {
        do { availability = try FreeCanvasStore.id(for: note) == nil ? .absent : .present }
        catch { availability = .unreadable }
      } else {
        availability = .absent
      }
    }
    let hasBoard = availability == .present
    modes.isHidden = !hasBoard || app.currentDocumentKind == .board || workspace.isEmptyBoardScopeVisible
    // The menu owns the add/open action. Do not reserve header width until
    // the note actually has a board. The workspace owns wrapper visibility.
    modes.selectedSegment = workspace.canvasBoard == nil ? 0 : 1
    modes.selectedSegmentBezelColor = ModernPalette.selection
  }

  /// An unreadable identity must be surfaced as an open error rather than
  /// silently allocating a new canvas or implying the note has no sketch.
  var hasExistingSketch: Bool { availability != .absent }

  var boardCommandTitle: String {
    hasExistingSketch ? "Открыть набросок" : "Создать доску…"
  }

  @objc private func selectMode(_ sender: NSSegmentedControl) {
    guard let workspace, workspace.app.currentDocumentKind != .board else { return }
    if sender.selectedSegment == 1 { workspace.showFreeCanvas() }
    else if workspace.canvasBoard != nil { workspace.showRegularNote() }
    // If Save/board opening was cancelled or failed, show the actual state.
    refresh(forceRead: true)
  }
}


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
