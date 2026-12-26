import Cocoa

enum QuickSaveFeedback: Equatable {
  case draft, modified, saving, saved, failed
}

extension NotesApp {
  /// One status field; only an actual write can claim saving, and only its
  /// successful completion can claim saved. No timer changes an error to success.
  func updateQuickSaveFeedback(_ state: QuickSaveFeedback, detail: String? = nil) {
    switch state {
    case .draft: quickStatus.stringValue = "Черновик"
    case .modified: quickStatus.stringValue = "Изменено · не сохранено"
    case .saving: quickStatus.stringValue = "Сохранение…"
    case .saved: quickStatus.stringValue = "Сохранено"
    case .failed: quickStatus.stringValue = "Не сохранено · ошибка записи"
    }
    quickStatus.textColor = state == .failed ? .systemRed : .secondaryLabelColor
    quickStatus.toolTip = state == .failed ? (detail ?? quickStatus.toolTip ?? "Не удалось сохранить заметку") : nil
  }

  func configureQuickChrome(in view: NSView) {
    expandButton.target = self
    expandButton.action = #selector(expandQuickNoteImmediately)
    expandButton.title = "Развернуть"
    expandButton.image = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: nil)
    // Secondary window expansion yields its label to the signed Reading
    // control so that the minimum-size quick window stays compact.
    expandButton.imagePosition = .imageOnly
    expandButton.setAccessibilityLabel("Развернуть заметку")
    expandButton.identifier = NSUserInterfaceItemIdentifier("quickNoteExpand")
    expandButton.role = .plain
    expandButton.focusRingType = .default
    expandButton.bezelStyle = .inline
    expandButton.controlSize = .small
    expandButton.setContentCompressionResistancePriority(.required, for: .horizontal)
    expandButton.setContentHuggingPriority(.required, for: .horizontal)
    configureNoteReadingControl(quickReadingButton, identifier: "quickNoteReadingToggle")
    quickTopics.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    (quickTopics.cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingTail
    quickTopics.target = self
    quickTopics.action = #selector(selectQuickTopic)
    quickTopics.setAccessibilityLabel("Папка быстрой записи")
    quickTopics.bezelStyle = .inline
    quickTopics.focusRingType = .default
    quickMore.addItem(withTitle: "⋯")
    quickMore.addItem(withTitle: "Новая быстрая запись")
    quickMore.lastItem?.target = self
    quickMore.lastItem?.action = #selector(startNextQuickNote)
    quickMore.addItem(withTitle: "История заметки…")
    quickMore.lastItem?.target = self
    quickMore.lastItem?.action = #selector(showNoteHistory)
    quickMore.addItem(withTitle: "Настройки…")
    quickMore.lastItem?.target = self
    quickMore.lastItem?.action = #selector(showSettings)
    quickMore.addItem(withTitle: "Полотно дат")
    quickMore.lastItem?.target = self
    quickMore.lastItem?.action = #selector(showDateBoard)
    quickMore.bezelStyle = .inline
    quickMore.focusRingType = .default
    quickMore.setAccessibilityLabel("Действия быстрой записи")
    let formatting = NSMenu(title: "Форматирование")
    for (title, tag) in [("Жирный", 1), ("Курсив", 2), ("Список", 3),
                          ("Задачи", 5), ("Цитата", 6), ("Ссылка…", 8)] {
      let item = NSMenuItem(title: title, action: #selector(quickFormatAction(_:)), keyEquivalent: "")
      item.tag = tag
      item.target = self
      formatting.addItem(item)
    }
    let formattingItem = NSMenuItem(title: "Форматирование", action: nil, keyEquivalent: "")
    formattingItem.submenu = formatting
    quickMore.menu?.addItem(formattingItem)
    configureCalendarButton(quickCalendarButton)
    quickCalendarButton.controlSize = .small
    quickStatus.font = .systemFont(ofSize: 11)
    quickStatus.setAccessibilityLabel("Состояние записи")
    quickStatus.identifier = NSUserInterfaceItemIdentifier("quickNoteSaveStatus")
    quickStatus.textColor = .secondaryLabelColor
    quickStatus.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    quickStatus.lineBreakMode = .byTruncatingTail
    quickChrome = [quickTopics, quickReadingButton, expandButton, quickMore, quickStatus, quickCalendarButton]
    for control in quickChrome {
      control.translatesAutoresizingMaskIntoConstraints = false
      control.isHidden = true
      view.addSubview(control)
    }
  }

  @objc func quickFormatAction(_ sender: NSMenuItem) {
    let control = ModernButton()
    control.tag = sender.tag
    formatText(control)
  }

  @objc func startNextQuickNote() { openQuickNote() }

  func syncQuickTopics() {
    quickTopics.menu = topics.menu?.copy() as? NSMenu
    quickTopics.selectItem(at: topics.indexOfSelectedItem)
  }

  @objc func selectQuickTopic() {
    guard let path = quickTopics.selectedItem?.representedObject as? String,
      let item = topics.itemArray.first(where: { $0.representedObject as? String == path }) else {
      syncQuickTopics()
      return
    }
    topics.select(item)
    topicChanged()
    quickTopicChanged = true
    persistDraft()
    scheduleQuickSave()
    if quickMode { window.makeFirstResponder(editor) }
  }

  func scheduleQuickSave() {
    guard quickMode else { return }
    quickSaveTimer?.invalidate()
    quickSaveTimer = nil
    if saveInProgress {
      // The completed write will check whether another save is needed.
      updateQuickSaveFeedback(.saving)
      return
    }
    guard dirty, !editor.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || currentURL != nil else {
      updateQuickSaveFeedback(currentURL == nil ? .draft : .saved)
      return
    }
    // A debounce is not a write. Retain the previous failure until a
    // real retry has started; ordinary edits are merely unsaved.
    if quickStatus.stringValue != "Не сохранено · ошибка записи" { updateQuickSaveFeedback(.modified) }
    quickSaveTimer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: false) { [weak self] _ in
      self?.flushQuickSave(asynchronously: true)
    }
  }

  func flushQuickSave(asynchronously: Bool = false) {
    quickSaveTimer?.invalidate()
    quickSaveTimer = nil
    guard quickMode else { return }
    if saveInProgress {
      // The completion of the existing save schedules another pass if needed.
      // Never attempt a second write while the first is in flight.
      updateQuickSaveFeedback(.saving)
      return
    }
    guard dirty else {
      updateQuickSaveFeedback(currentURL == nil ? .draft : .saved)
      return
    }
    guard !editor.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || currentURL != nil else {
      updateQuickSaveFeedback(.draft)
      return
    }
    let selection = editor.selectedRange()
    updateQuickSaveFeedback(.saving)
    if saveCurrent(preservingExistingFile: !quickTopicChanged, asynchronously: asynchronously) {
      if !asynchronously {
        quickTopicChanged = false
        updateQuickSaveFeedback(.saved)
      }
    } else {
      updateQuickSaveFeedback(.failed)
    }
    editor.setSelectedRange(selection)
    editor.needsDisplay = true
  }

  func openQuickNote() {
    leaveReadingFocus()
    guard startupComplete, window != nil else {
      pendingQuickNote = true
      return
    }
    if isHomeVisible { showWorkArea() }
    if quickMode { flushQuickSave() }
    guard canLeaveNote() else { return }
    resetNoteForWriting()
    quickAutomaticTitle = true
    quickTopicChanged = false
    syncQuickTopics()
    updateQuickSaveFeedback(.draft)
    editor.quickPlaceholder = true
    guard !quickMode, let main = editorScroll.superview else {
      showWindow()
      window.makeFirstResponder(editor)
      return
    }
    regularFrame = window.frame
    floatingWorkspace?.beginQuickWorkspace()
    window.setFrameAutosaveName("")
    hoverTimer?.invalidate()
    animationGeneration += 1
    quickMode = true
    refreshHomeTitlebar()
    NSLayoutConstraint.deactivate(regularConstraints)
    titleHeight.isActive = false
    regularHiddenViews.forEach { $0.isHidden = true }
    sidebarView.isHidden = true
    sideHandle.isHidden = true
    mainTrailing.constant = 0
    quickChrome.forEach { $0.isHidden = false }
    refreshCalendarControls()
    editorScroll.isHidden = false
    previewContainer.isHidden = true
    updateQuickReadingButton()
    editorScroll.borderType = .noBorder
    editor.textContainerInset = NSSize(width: 16, height: 14)
    NSLayoutConstraint.activate(quickConstraints)
    window.minSize = NSSize(width: 380, height: 260)
    window.title = "Быстрая запись"
    window.setContentSize(NSSize(width: 470, height: 340))
    main.layoutSubtreeIfNeeded()
    floatingWorkspace?.layout()
    // Focus the visible live editor, never a placeholder waiting for a transition.
    showWindow()
    window.makeFirstResponder(editor)
  }

  /// Explicit window expansion need not wait for disk I/O. Programmatic
  /// callers (e.g. open a board) keep the existing synchronous contract.
  @objc func expandQuickNoteImmediately() { expandQuickNote(flushAsynchronously: true) }

  @objc func expandQuickNote() { expandQuickNote(flushAsynchronously: false) }

  private func expandQuickNote(flushAsynchronously: Bool) {
    guard quickMode else { return }
    let selection = editor.selectedRange()
    let scrollOrigin = editorScroll.contentView.bounds.origin
    // An in-flight save owns the same document. Its completion may safely
    // finish after expansion; the editor and loaded URL aren't replaced.
    flushQuickSave(asynchronously: flushAsynchronously)
    quickAutomaticTitle = false
    quickMode = false
    refreshHomeTitlebar()
    editor.quickPlaceholder = false
    NSLayoutConstraint.deactivate(quickConstraints)
    quickChrome.forEach { $0.isHidden = true }
    regularHiddenViews.forEach { $0.isHidden = false }
    NSLayoutConstraint.activate(regularConstraints)
    titleHeight.isActive = true
    editorScroll.borderType = .noBorder
    editor.textContainerInset = NSSize(width: 12, height: 12)
    window.minSize = Self.regularWindowMinimum
    window.title = "SimpleNotes"
    window.setFrame(regularFrame, display: true)
    floatingWorkspace?.endQuickWorkspace()
    window.setFrameAutosaveName("NotesWindowLayout")
    if floatingWorkspace?.standardLayout == true { floatingWorkspace?.recordActiveNote() }
    else { setMenuVisible(!defaults.bool(forKey: "sidebarHidden")) }
    changeMode()
    refreshCalendarControls()
    window.makeFirstResponder(mode.selectedSegment == 1 ? ((preview as NSView?) ?? previewContainer) : editor)
    editor.setSelectedRange(selection)
    editorScroll.contentView.scroll(to: scrollOrigin)
    editorScroll.reflectScrolledClipView(editorScroll.contentView)
  }
}
