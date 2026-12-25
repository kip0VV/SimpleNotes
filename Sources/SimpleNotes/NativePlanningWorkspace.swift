import Cocoa

/// Native standard-workspace planning chrome. The date board and reminders
/// controller are owned by FloatingWorkspace; it positions their existing live
/// panel in contentHost. Today borrows the same DayPlanWindowController host.
final class NativePlanningWorkspace: NSView {
  enum Section: String {
    case today, board, reminders
  }

  unowned let app: NotesApp
  let contentHost = NSView()
  private let todayHost = NSView()
  private let header = NSStackView()
  private let divider = NSView()
  private let boardButton = ModernButton(title: "Полотно дат", target: nil, action: nil)
  private let remindersButton = ModernButton(title: "Напоминания", target: nil, action: nil)
  private let retryButton = ModernButton(title: "Открыть план", target: nil, action: nil)
  private let retryMessage = NSTextField(labelWithString: "Заверши редактирование дела и открой план снова.")
  private var unavailable: NSStackView!
  private let externalMessage = NSTextField(labelWithString: "")
  private let externalButton = ModernButton(title: "Показать окно", target: nil, action: nil)
  private var externalNotice: NSStackView!
  private var externalPanelID: String?
  private weak var externalWindow: NSWindow?
  private var externalCloseObserver: NSObjectProtocol?
  private var headerHeight: NSLayoutConstraint!
  private var separatorHeight: NSLayoutConstraint!
  private weak var todayController: DayPlanWindowController?
  private var refreshTimer: Timer?
  private(set) var section: Section = .today
  private(set) var isActive = false
  var onLayoutChange: (() -> Void)?

  var showingEmbeddedPanelID: String? {
    guard isActive else { return nil }
    switch section {
    case .today: return nil
    case .board: return "board"
    case .reminders: return "reminders"
    }
  }

  init(app: NotesApp) {
    self.app = app
    super.init(frame: .zero)
    identifier = NSUserInterfaceItemIdentifier("nativePlanningWorkspace")
    wantsLayer = true

    for (button, id, action) in [
      (boardButton, "nativePlanningBoard", #selector(openBoard)),
      (remindersButton, "nativePlanningReminders", #selector(openReminders)),
    ] {
      button.target = self
      button.action = action
      button.controlSize = .small
      button.font = .systemFont(ofSize: 13, weight: .medium)
      button.role = .plain
      button.showsSelection = true
      button.focusRingType = .default
      button.identifier = NSUserInterfaceItemIdentifier(id)
      button.setAccessibilityLabel(button.title)
      button.setContentHuggingPriority(.required, for: .horizontal)
    }

    header.orientation = .horizontal
    header.alignment = .centerY
    header.spacing = 4
    header.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 12)
    header.addArrangedSubview(boardButton)
    header.addArrangedSubview(remindersButton)
    header.addArrangedSubview(NSView())

    retryMessage.font = .systemFont(ofSize: 13)
    retryMessage.alignment = .center
    retryMessage.textColor = .secondaryLabelColor
    retryMessage.lineBreakMode = .byWordWrapping
    retryMessage.maximumNumberOfLines = 0
    retryButton.target = self
    retryButton.action = #selector(retryToday)
    retryButton.role = .secondary
    retryButton.setAccessibilityLabel("Открыть план на день")
    unavailable = NSStackView(views: [retryMessage, retryButton])
    unavailable.orientation = .vertical
    unavailable.alignment = .centerX
    unavailable.spacing = 10

    externalMessage.font = .systemFont(ofSize: 13)
    externalMessage.alignment = .center
    externalMessage.textColor = .secondaryLabelColor
    externalMessage.lineBreakMode = .byWordWrapping
    externalMessage.maximumNumberOfLines = 0
    externalButton.target = self
    externalButton.action = #selector(focusExternalPanel)
    externalButton.role = .secondary
    externalButton.focusRingType = .default
    externalButton.identifier = NSUserInterfaceItemIdentifier("nativePlanningFocusExternalWindow")
    externalNotice = NSStackView(views: [externalMessage, externalButton])
    externalNotice.orientation = .vertical
    externalNotice.alignment = .centerX
    externalNotice.spacing = 12
    externalNotice.identifier = NSUserInterfaceItemIdentifier("nativePlanningExternalNotice")

    for view in [header, divider, contentHost] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    for view in [todayHost, unavailable!, externalNotice!] {
      view.translatesAutoresizingMaskIntoConstraints = false
      contentHost.addSubview(view)
    }
    divider.wantsLayer = true
    headerHeight = header.heightAnchor.constraint(equalToConstant: 0)
    separatorHeight = divider.heightAnchor.constraint(equalToConstant: 0)
    NSLayoutConstraint.activate([
      header.leadingAnchor.constraint(equalTo: leadingAnchor),
      header.trailingAnchor.constraint(equalTo: trailingAnchor),
      header.topAnchor.constraint(equalTo: topAnchor), headerHeight,
      divider.leadingAnchor.constraint(equalTo: leadingAnchor),
      divider.trailingAnchor.constraint(equalTo: trailingAnchor),
      divider.topAnchor.constraint(equalTo: header.bottomAnchor), separatorHeight,
      contentHost.leadingAnchor.constraint(equalTo: leadingAnchor),
      contentHost.trailingAnchor.constraint(equalTo: trailingAnchor),
      contentHost.topAnchor.constraint(equalTo: divider.bottomAnchor),
      contentHost.bottomAnchor.constraint(equalTo: bottomAnchor),
      todayHost.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
      todayHost.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
      todayHost.topAnchor.constraint(equalTo: contentHost.topAnchor),
      todayHost.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor),
      unavailable.centerXAnchor.constraint(equalTo: contentHost.centerXAnchor),
      unavailable.centerYAnchor.constraint(equalTo: contentHost.centerYAnchor),
      unavailable.leadingAnchor.constraint(greaterThanOrEqualTo: contentHost.leadingAnchor, constant: 16),
      unavailable.trailingAnchor.constraint(lessThanOrEqualTo: contentHost.trailingAnchor, constant: -16),
      externalNotice.centerXAnchor.constraint(equalTo: contentHost.centerXAnchor),
      externalNotice.centerYAnchor.constraint(equalTo: contentHost.centerYAnchor),
      externalNotice.leadingAnchor.constraint(greaterThanOrEqualTo: contentHost.leadingAnchor, constant: 16),
      externalNotice.trailingAnchor.constraint(lessThanOrEqualTo: contentHost.trailingAnchor, constant: -16),
    ])
    unavailable.isHidden = true
    externalNotice.isHidden = true
    header.isHidden = true
    isHidden = true
    applyStyle()
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  deinit {
    refreshTimer?.invalidate()
    if let externalCloseObserver { NotificationCenter.default.removeObserver(externalCloseObserver) }
  }

  func applyStyle() {
    layer?.backgroundColor = ModernPalette.canvas.cgColor
    divider.layer?.backgroundColor = ModernPalette.line.cgColor
    boardButton.needsDisplay = true
    remindersButton.needsDisplay = true
    externalButton.needsDisplay = true
  }

  /// FloatingWorkspace retains ownership of borrowed and independent panels.
  /// This calm state never creates a second controller or steals a live view.
  func setExternalPanel(_ id: String?) {
    let matchingID = id == showingEmbeddedPanelID ? id : nil
    let window: NSWindow?
    switch matchingID {
    case "board": window = app.dateBoardController?.window
    case "reminders": window = app.remindersController?.window
    default: window = nil
    }
    externalNotice.isHidden = matchingID == nil || window == nil
    if matchingID == "board" {
      externalMessage.stringValue = "Полотно открыто в отдельном окне"
      externalButton.setAccessibilityLabel("Показать окно полотна дат")
    } else if matchingID == "reminders" {
      externalMessage.stringValue = "Напоминания открыты в отдельном окне"
      externalButton.setAccessibilityLabel("Показать окно напоминаний")
    }
    guard externalPanelID != matchingID || externalWindow !== window else { return }
    if let externalCloseObserver {
      NotificationCenter.default.removeObserver(externalCloseObserver)
      self.externalCloseObserver = nil
    }
    externalPanelID = matchingID
    externalWindow = window
    if let window {
      externalCloseObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
        object: window, queue: .main) { [weak self] _ in
          // The controller's delegate may still be returning the hosted view.
          DispatchQueue.main.async { [weak self] in self?.onLayoutChange?() }
        }
    }
  }

  @objc private func focusExternalPanel() {
    guard isActive, externalPanelID == showingEmbeddedPanelID, let window = externalWindow else { return }
    if app.floatingWorkspace?.windowTabs.showMemberFromWidget(window) == true { return }
    if window.isMiniaturized { window.deminiaturize(nil) }
    guard window.isVisible || window.attachedSheet != nil else { onLayoutChange?(); return }
    window.makeKeyAndOrderFront(nil)
    window.attachedSheet?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func show(_ section: Section, day: String? = nil) {
    let changed = self.section != section
    let wasToday = self.section == .today
    self.section = section
    if changed { setExternalPanel(nil) }
    let today = section == .today
    header.isHidden = today
    divider.isHidden = today
    headerHeight.constant = today ? 0 : 44
    separatorHeight.constant = today ? 0 : 1
    boardButton.state = section == .board ? .on : .off
    remindersButton.state = section == .reminders ? .on : .off
    todayHost.isHidden = !today
    unavailable.isHidden = true
    if today {
      if isActive { mountToday(day: day, reload: !wasToday || day != nil) }
      else if let day, let date = DayPlanCalendar.date(for: day) {
        controller().model.date = date
      }
    } else {
      todayController?.setHostedActive(false)
      if changed && isActive {
        if section == .board { app.dateBoardController?.reloadLibrary() }
        else if section == .reminders { app.remindersController?.refresh(app.activeReminders()) }
      }
    }
    layoutSubtreeIfNeeded()
    onLayoutChange?()
  }

  func setActive(_ active: Bool) {
    let changed = isActive != active
    isActive = active
    isHidden = !active
    if active {
      if section == .today && changed { mountToday(day: nil, reload: true) }
      if refreshTimer?.isValid != true {
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
          self?.app.refreshReminderList()
        }
      }
    } else {
      todayController?.setHostedActive(false)
      setExternalPanel(nil)
      refreshTimer?.invalidate(); refreshTimer = nil
    }
  }

  func refreshReminders() {
    guard isActive, section == .today, let todayController else { return }
    let root = app.root
    let items = Array(app.activeReminders().prefix(5)).map { DayPlanUpcomingReminder(path: $0.path, date: $0.date) }
    todayController.updateReminders(items) { [weak self] path in
      guard let self, self.app.root == root,
        let url = DateBoardStore.noteURL(path: path, library: root),
        FileManager.default.fileExists(atPath: url.path) else {
        self?.refreshReminders(); return
      }
      self.app.showWindow()
      if self.app.quickMode { self.app.expandQuickNote() }
      self.app.openNote(url)
      if self.app.currentURL == url { self.app.floatingWorkspace?.recordActiveNote() }
    }
  }

  private func controller() -> DayPlanWindowController {
    if let todayController { return todayController }
    if app.dateBoardController == nil { app.dateBoardController = DateBoardController(app: app) }
    let controller = app.dateBoardController!.sharedDayPlanController()
    todayController = controller
    return controller
  }

  private func mountToday(day: String?, reload: Bool) {
    let controller = controller()
    if let day, let date = DayPlanCalendar.date(for: day) { controller.model.date = date }
    guard controller.host(in: todayHost) else {
      todayHost.isHidden = true
      unavailable.isHidden = false
      controller.window?.makeKeyAndOrderFront(nil)
      return
    }
    todayHost.isHidden = false
    unavailable.isHidden = true
    if reload { controller.model.reload() }
    controller.setHostedActive(true)
    refreshReminders()
  }

  @objc private func retryToday() { mountToday(day: nil, reload: true) }
  @objc private func openBoard() { show(.board) }
  @objc private func openReminders() { show(.reminders) }
}
