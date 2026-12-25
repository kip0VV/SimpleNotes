import Cocoa

/// Text and its board are two presentations of the same note. Merely making
/// this control or changing the selected note must never allocate a canvas ID.
/// The workspace remains the only owner of both live surfaces and their saves.
final class NativeNoteEditorChrome: NSStackView {
  private weak var workspace: FloatingWorkspace?
  private let addBoard = ModernButton(title: "Добавить доску", target: nil, action: nil)
  private let modes = NSSegmentedControl(labels: ["Текст", "Доска"], trackingMode: .selectOne,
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

    addBoard.role = .plain
    addBoard.font = .systemFont(ofSize: 12, weight: .medium)
    addBoard.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
    addBoard.imagePosition = .imageLeading
    addBoard.target = self
    addBoard.action = #selector(openBoard)
    addBoard.identifier = NSUserInterfaceItemIdentifier("nativeAddNoteBoard")
    addBoard.setAccessibilityLabel("Добавить доску")
    addBoard.focusRingType = .default
    addBoard.heightAnchor.constraint(equalToConstant: 28).isActive = true
    addArrangedSubview(addBoard)

    modes.target = self
    modes.action = #selector(selectMode(_:))
    modes.segmentStyle = .rounded
    modes.setWidth(48, forSegment: 0)
    modes.setWidth(53, forSegment: 1)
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
    addBoard.isHidden = hasBoard
    modes.isHidden = !hasBoard
    // A corrupt/inaccessible ID is not equivalent to a new board. Let the
    // existing workspace error path tell the user why it cannot be opened.
    let title = availability == .unreadable ? "Открыть доску" : "Добавить доску"
    if addBoard.title != title {
      addBoard.title = title
      addBoard.setAccessibilityLabel(title)
      addBoard.image = NSImage(systemSymbolName: availability == .unreadable ? "pencil.and.outline" : "plus",
                               accessibilityDescription: nil)
      addBoard.invalidateIntrinsicContentSize()
    }
    modes.selectedSegment = workspace.canvasBoard == nil ? 0 : 1
    modes.selectedSegmentBezelColor = ModernPalette.selection
  }

  @objc private func openBoard() {
    workspace?.showFreeCanvas()
    refresh(forceRead: true)
  }

  @objc private func selectMode(_ sender: NSSegmentedControl) {
    guard let workspace else { return }
    if sender.selectedSegment == 1 { workspace.showFreeCanvas() }
    else if workspace.canvasBoard != nil { workspace.showRegularNote() }
    // If Save/board opening was cancelled or failed, show the actual state.
    refresh(forceRead: true)
  }
}
