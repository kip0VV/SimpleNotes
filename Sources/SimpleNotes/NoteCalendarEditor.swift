import Cocoa

final class NoteCalendarEditor: NSWindowController {
  let titleInput = NSTextField()
  let startInput = NSDatePicker()
  let endInput = NSDatePicker()
  let allDay = NSButton(checkboxWithTitle: "Весь день", target: nil, action: nil)
  let calendarInput = ModernPopUpButton(frame: .zero, pullsDown: false)
  let errorLabel = NSTextField(wrappingLabelWithString: "")
  let saveButton = ModernButton(title: "Добавить событие", target: nil, action: nil)
  let removeButton = ModernButton(title: "Удалить событие…", target: nil, action: nil)
  let textPreview = NSTextView()
  var value: NoteCalendarEvent
  var onSave: ((NoteCalendarEvent) throws -> Void)?
  var onRemove: (() throws -> Void)?
  var onClose: (() -> Void)?
  private var previousStart: Date

  init(value: NoteCalendarEvent, calendars: [NoteCalendarChoice], linked: Bool) {
    self.value = value
    previousStart = value.start
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 580),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.backgroundColor = ModernPalette.surface
    window.title = linked ? "Событие из заметки" : "Заметка в календаре"
    window.isReleasedWhenClosed = false
    super.init(window: window)
    let content = NSView()
    window.contentView = content
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 14
    stack.translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
      stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
      stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24),
    ])
    let heading = NSTextField(labelWithString: linked ? "Событие из заметки" : "Добавить заметку в календарь")
    heading.font = .systemFont(ofSize: 20, weight: .semibold)
    stack.addArrangedSubview(heading)
    func row(_ label: String, _ input: NSView) {
      let caption = NSTextField(labelWithString: label)
      caption.widthAnchor.constraint(equalToConstant: 80).isActive = true
      let row = NSStackView(views: [caption, input])
      row.spacing = 12
      stack.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
      input.setContentHuggingPriority(.defaultLow, for: .horizontal)
    }
    titleInput.stringValue = value.title
    titleInput.placeholderString = "Название события"
    titleInput.setAccessibilityLabel("Название события")
    row("Название", titleInput)
    for input in [startInput, endInput] {
      input.datePickerStyle = .textFieldAndStepper
      input.locale = Locale(identifier: "ru_RU")
      input.datePickerElements = [.yearMonthDay, .hourMinute]
      input.target = self
      input.action = #selector(changeDates(_:))
    }
    startInput.dateValue = value.start
    endInput.dateValue = value.allDay ? Calendar.current.date(byAdding: .day, value: -1, to: value.end)! : value.end
    startInput.setAccessibilityLabel("Начало события")
    endInput.setAccessibilityLabel("Конец события")
    row("Начало", startInput)
    row("Конец", endInput)
    allDay.target = self
    allDay.action = #selector(changeAllDay)
    allDay.state = value.allDay ? .on : .off
    stack.addArrangedSubview(allDay)
    for calendar in calendars {
      calendarInput.addItem(withTitle: calendar.title)
      calendarInput.lastItem?.representedObject = calendar.id
    }
    if let index = calendars.firstIndex(where: { $0.id == value.calendarID }) { calendarInput.selectItem(at: index) }
    calendarInput.setAccessibilityLabel("Календарь для события")
    row("Календарь", calendarInput)
    let caption = NSTextField(labelWithString: "Описание события")
    caption.font = .systemFont(ofSize: 12, weight: .medium)
    stack.addArrangedSubview(caption)
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.borderType = .bezelBorder
    textPreview.isEditable = false
    textPreview.isRichText = false
    textPreview.font = .systemFont(ofSize: 13)
    textPreview.textContainerInset = NSSize(width: 10, height: 10)
    textPreview.string = value.body
    textPreview.autoresizingMask = [.width]
    textPreview.isVerticallyResizable = true
    textPreview.textContainer?.widthTracksTextView = true
    scroll.documentView = textPreview
    stack.addArrangedSubview(scroll)
    scroll.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
    errorLabel.textColor = .systemRed
    errorLabel.font = .systemFont(ofSize: 12)
    stack.addArrangedSubview(errorLabel)
    errorLabel.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    saveButton.role = .primary
    removeButton.role = .danger
    saveButton.title = linked ? "Сохранить событие" : "Добавить событие"
    saveButton.target = self
    saveButton.action = #selector(save)
    saveButton.keyEquivalent = "\r"
    removeButton.target = self
    removeButton.action = #selector(remove)
    removeButton.isHidden = !linked
    let cancel = ModernButton(title: "Отмена", target: self, action: #selector(cancel))
    cancel.keyEquivalent = "\u{1b}"
    let buttons = NSStackView(views: [removeButton, NSView(), cancel, saveButton])
    buttons.spacing = 10
    stack.addArrangedSubview(buttons)
    buttons.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    updateDateStyle()
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  func present(on parent: NSWindow) { parent.beginSheet(window!) }
  func dismiss() {
    if let parent = window?.sheetParent { parent.endSheet(window!) }
    window?.orderOut(nil)
    onClose?()
  }
  @objc func cancel() { dismiss() }
  @objc func changeDates(_ sender: NSDatePicker) {
    if sender === startInput {
      let duration = max(60, endInput.dateValue.timeIntervalSince(previousStart))
      endInput.dateValue = startInput.dateValue.addingTimeInterval(duration)
      previousStart = startInput.dateValue
    }
  }
  @objc func changeAllDay() { updateDateStyle() }
  private func updateDateStyle() {
    for input in [startInput, endInput] {
      input.datePickerElements = allDay.state == .on ? .yearMonthDay : [.yearMonthDay, .hourMinute]
    }
  }
  func selectedEvent(calendar: Calendar = .current) throws -> NoteCalendarEvent {
    var result = value
    result.title = titleInput.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !result.title.isEmpty else { throw NoteCalendarError.message("Введи название события.") }
    guard let id = calendarInput.selectedItem?.representedObject as? String else {
      throw NoteCalendarError.message("Выбери календарь для записи.")
    }
    result.calendarID = id
    result.allDay = allDay.state == .on
    result.start = result.allDay ? calendar.startOfDay(for: startInput.dateValue) : startInput.dateValue
    if result.allDay {
      let lastDay = calendar.startOfDay(for: endInput.dateValue)
      // Calendar event end is exclusive; the editor displays the last included day.
      result.end = calendar.date(byAdding: .day, value: 1, to: max(result.start, lastDay))!
    } else { result.end = endInput.dateValue }
    guard result.end > result.start else { throw NoteCalendarError.message("Конец события должен быть позже начала.") }
    return result
  }
  @objc func save() {
    do { try onSave?(selectedEvent()); dismiss() }
    catch { errorLabel.stringValue = error.localizedDescription }
  }
  @objc func remove() {
    let alert = NSAlert()
    alert.messageText = "Удалить событие из календаря?"
    alert.informativeText = "Заметка останется в SimpleNotes."
    alert.addButton(withTitle: "Удалить событие")
    alert.addButton(withTitle: "Отмена")
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    do { try onRemove?(); dismiss() }
    catch { errorLabel.stringValue = error.localizedDescription }
  }
}
