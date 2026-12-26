import Cocoa

/// Live day-plan panel, with the original hosting contract retained for
/// independent date-board/reminder routes. Placement and tabs are owned by
/// FloatingWorkspace; this view does not introduce another navigation layer.
final class NativePlanningWorkspace: NSView {
  enum Section: String {
    case today, board, reminders
  }

  unowned let app: NotesApp
  let contentHost = NSView()
  private let todayHost = NSView()
  private let retryButton = ModernButton(title: "Открыть план", target: nil, action: nil)
  private let retryMessage = NSTextField(labelWithString: "Заверши редактирование дела и открой план снова.")
  private var unavailable: NSStackView!
  private let externalMessage = NSTextField(labelWithString: "")
  private let externalButton = ModernButton(title: "Показать окно", target: nil, action: nil)
  private var externalNotice: NSStackView!
  private var externalPanelID: String?
  private weak var externalWindow: NSWindow?
  private var externalCloseObserver: NSObjectProtocol?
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

    contentHost.translatesAutoresizingMaskIntoConstraints = false
    addSubview(contentHost)
    for view in [todayHost, unavailable!, externalNotice!] {
      view.translatesAutoresizingMaskIntoConstraints = false
      contentHost.addSubview(view)
    }
    NSLayoutConstraint.activate([
      contentHost.leadingAnchor.constraint(equalTo: leadingAnchor),
      contentHost.trailingAnchor.constraint(equalTo: trailingAnchor),
      contentHost.topAnchor.constraint(equalTo: topAnchor),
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
    externalButton.needsDisplay = true
  }

  /// FloatingWorkspace retains ownership of borrowed and independent panels.
  /// This calm state never creates a second controller or steals a live view.
  func setExternalPanel(_ id: String?) {
    let matchingID = isActive && id == section.rawValue ? id : nil
    let window: NSWindow?
    switch matchingID {
    case "today": window = app.dateBoardController?.existingDayPlanWindow
    case "board": window = app.dateBoardController?.window
    case "reminders": window = app.remindersController?.window
    default: window = nil
    }
    externalNotice.isHidden = matchingID == nil || window == nil
    if matchingID == "today" {
      todayHost.isHidden = true
      externalMessage.stringValue = "План дня открыт в отдельном окне"
      externalButton.setAccessibilityLabel("Показать окно плана дня")
    } else if matchingID == "board" {
      externalMessage.stringValue = "Полотно дат открыто в отдельном окне"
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
    guard isActive, externalPanelID == section.rawValue, let window = externalWindow else { return }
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

  /// Called after a widget borrows the live Today view into its independent
  /// window and when that window closes. Never steal the visible widget pane.
  func refreshDayPlanHost() {
    guard isActive, section == .today else { return }
    let controller = controller()
    if !controller.isHostedInWorkspace, let window = controller.window,
       window.isVisible || window.isMiniaturized || window.attachedSheet != nil {
      setExternalPanel("today"); return
    }
    if !controller.isHostedInWorkspace { setExternalPanel(nil); mountToday(day: nil, reload: true) }
    else { setExternalPanel(nil); todayHost.isHidden = false }
  }

  private func mountToday(day: String?, reload: Bool) {
    let controller = controller()
    if let day, let date = DayPlanCalendar.date(for: day) { controller.model.date = date }
    guard controller.host(in: todayHost, fullWorkspace: true) else {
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
}
