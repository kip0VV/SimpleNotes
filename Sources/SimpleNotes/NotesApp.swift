import Carbon
import Cocoa
import JavaScriptCore
import QuartzCore
import UserNotifications
import WebKit

final class NotesApp: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextViewDelegate,
  NSTextFieldDelegate, NSSearchFieldDelegate, NSOutlineViewDataSource, NSOutlineViewDelegate,
  NSMenuDelegate, WKNavigationDelegate
{
  var startupComplete = false
  var pendingQuickNote = false
  var pendingRegularWindow = false
  private var regularWindowRevealWork: DispatchWorkItem?
  let quickTopics = ModernPopUpButton(frame: .zero, pullsDown: false)
  let quickMore = ModernPopUpButton(frame: .zero, pullsDown: true)
  let quickStatus = NSTextField(labelWithString: "Сохраняется автоматически")
  let quickReadingButton = ModernButton()
  var quickChrome: [NSView] = []
  var quickSaveTimer: Timer?
  var quickAutomaticTitle = false
  var quickTopicChanged = false
  var quickMode = false
  var regularFrame = NSRect.zero
  var regularConstraints: [NSLayoutConstraint] = []
  var quickConstraints: [NSLayoutConstraint] = []
  var regularHiddenViews: [NSView] = []
  let expandButton = ModernButton(title: "Основное окно", target: nil, action: nil)
  var root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("SimpleNotes", isDirectory: true)
  let defaults = UserDefaults.standard
  var quickHotKey: EventHotKeyRef?
  var quickHotKeyHandler: EventHandlerRef?
  var quickNoteLocalKeyMonitor: Any?
  var lastQuickNoteShortcutTime = -Double.infinity
  lazy var noteNotifications = UNUserNotificationCenter.current()
  var window: NSWindow!
  var sidebarView: NSView!
  var sidebarTrailing: NSLayoutConstraint!
  var hoverTimer: Timer?
  var pendingVisibility: Bool?
  var manualRevealUntil = Date.distantPast
  var menuTracking = false
  var animationGeneration = 0
  var scaledConstraints: [(NSLayoutConstraint, CGFloat)] = []
  var headerLabels: [NSControl] = []
  var headingLabel: NSTextField!
  var rowHeight: NSLayoutConstraint!
  var topicRowWidth: NSLayoutConstraint!
  var topicControls: [NSControl] = []
  let topicHandle = ResizeHandle()
  let recentButton = ModernPopUpButton(frame: .zero, pullsDown: true)
  var actionKeyMonitor: Any?
  var settingsController: NotesSettingsController?
  var historyController: NoteHistoryController?
  let dateBoardButton = ModernButton(title: "Полотно дат", target: nil, action: nil)
  var notesActionsMenu: NSMenu?
  var insertionActionsMenu: NSMenu?
  var floatingWorkspace: FloatingWorkspace?
  private(set) var homeView: NativeHomeView?
  private(set) var isHomeVisible = false
  private weak var homeReturnResponder: NSResponder?
  private var homeTitlebarAccessory: NSTitlebarAccessoryViewController?
  private var homeIndexLoading = true
  private var requestedLegacyBoardSeparationRoot: URL?
  private var homeIndexError: String?
  private var homePlan: [NativeHomePlanPreview] = []
  private var homePlanRoot: URL?
  private var homeDateBoard: [DateBoardCard]?
  private var homePlanError: String?
  private var homePlanLoading = true
  private var homePlanGeneration = 0
  private let homePlanQueue = DispatchQueue(label: "SimpleNotes.homePlan", qos: .utility)
  var shouldShowHomeOnStartup: Bool { defaults.bool(forKey: "startupShowHome") }
  private(set) var noteLinkGraph: NoteLinkGraph?
  private var noteLinkGraphError: String?
  private var pendingInternalNoteLink: (root: URL, url: URL)?
  private var noteLinkPicker: NativeNoteLinkPicker?
  private var connectionsMapController: ConnectionsMapController?
  private var materialAttachmentsController: NativeAttachmentsController?
  private var recentMaterialIDs: [UUID: URL] = [:]
  var previewLinkAvailabilityGeneration = 0

  var nativeLibraryNavigation: NativeLibraryNavigation?
  var stableLibraryLegacyControls: [NSView] = []
  var stableLibraryCollapse: [NSLayoutConstraint] = []
  var workspaceFormattingBar: NSView?
  var workspaceFormattingHeight: NSLayoutConstraint?
  var workspaceQuietViews: [NSView] = []
  var workspaceSidebarHeading: NSTextField?
  var sidebarResizeActive = false
  var calendarBackend: NoteCalendarBackend = SystemNoteCalendar()
  var calendarEditor: NoteCalendarEditor?
  let calendarButton = ModernButton()
  let quickCalendarButton = ModernButton()
  var pendingCalendarPaths = Set<String>()
  var pendingCalendarNoteURL: URL?
  let readingFocus = ReadingFocusController()
  let readingFocusButton = ModernButton()
  var readingFocusPreviousMode = 0
  var dateBoardController: DateBoardController?
  var remindersController: RemindersWindowController?
  var reminderListTimer: Timer?
  let newNoteButton = ModernButton(title: "+ Новая заметка", target: nil, action: nil)
  var suppressHoverUntil = Date.distantPast
  var groupingJob: SemanticGroupingJob?
  let groupingButton = ModernButton(title: "Группировать по смыслу", target: nil, action: nil)
  let groupingStatus = NSTextField(labelWithString: "")
  let refreshButton = ModernButton(title: "Обновить список", target: nil, action: nil)
  var manualRefreshStarted: Date?
  private var manualRefreshFeedbackToken = UUID()
  private var manualRefreshSearchFeedback: (message: String, previous: String)?
  var workspaceFindBar: NSView?
  let noteFindToggle = ModernButton()
  var noteFindClip: NSView?
  var noteFindContents: NSView?
  var noteFindClosedWidth: NSLayoutConstraint?
  var noteFindOpenTrailing: NSLayoutConstraint?
  var noteFindExpanded = false
  var noteFindAnimation = 0
  let noteFindField = NSSearchField()
  let noteFindCounter = NSTextField(labelWithString: "—")
  let noteFindPrevious = ModernButton()
  let noteFindNext = ModernButton()
  var noteFindIndex = 0
  var noteFindCount = 0
  lazy var colorTransformContext = Self.makeColorTransformContext()
  var terminationWaitingForSave = false
  var saveInProgress = false
  // The actual menu/drag transaction has one filesystem side-effect boundary.
  // Native QA substitutes a private fixture trash; production always uses Finder's Trash.
  var moveLibraryItemToTrash: (URL) throws -> Void = { url in
    try FileManager.default.trashItem(at: url, resultingItemURL: nil)
  }

  let saveQueue = DispatchQueue(label: "SimpleNotes.save", qos: .userInitiated)
  var draftWork: DispatchWorkItem?
  var noteFindWork: DispatchWorkItem?
  var indexIssues: [String] = []
  var findCachedSource = ""
  var findCachedQuery = ""
  var findCachedRanges: [NSRange] = []
  var noteFindGeneration = 0
  let settingsButton = ModernButton(title: "⋯", target: nil, action: nil)
  var sidebarWidth: NSLayoutConstraint!
  var mainTrailing: NSLayoutConstraint!
  var headerHeight: NSLayoutConstraint!
  var titleHeight: NSLayoutConstraint!
  let sideHandle = ResizeHandle()
  let headerHandle = ResizeHandle()
  let autoHide = NSButton(checkboxWithTitle: "Скрывать при уходе курсора", target: nil, action: nil)
  let menuToggle = ModernButton(title: "Меню ▸", target: nil, action: nil)
  var menuVisible = true
  var savedSidebarWidth: CGFloat = 280
  let outline = SnapOutline()
  let previewContainer = NSView()
  var preview: WKWebView?
  var previewReady = false
  var previewRenderWork: DispatchWorkItem?
  let previewStatus = PreviewStatusView()
  var previewStatusWork: DispatchWorkItem?
  var previewRenderGeneration = 0
  var previewRecoveryAttempts = 0
  var lastPreviewPayload: String?
  var pendingPreviewHeading: (line: Int, identity: String)?
  var previewReadingPositions: [String: MapReadingPosition] = [:]
  var pendingMapReadingPosition: (identity: String, position: MapReadingPosition)?
  var mapBackHistory: [MapNavigationEntry] = []
  var mapForwardHistory: [MapNavigationEntry] = []
  var isMapNavigation = false
  var mapNavigationControlsEnabled = false
  var lastMapHistoryKnownWrite: MapHistoryKnownWrite?
  var previewRevision = ""
  var updatingTask = false
  lazy var markdownScript: String? = Bundle.main.url(
    forResource: "markdown-it.min", withExtension: "js"
  )
  .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
  lazy var linkParserPlugins: [String] = ["markdown-math", "note-colors"].compactMap {
    Bundle.main.url(forResource: $0, withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
  }
  var indexGeneration = 0
  var indexedRoot: URL?
  var savedNoteToReveal: URL?
  let indexQueue: OperationQueue = {
    let queue = OperationQueue()
    queue.name = "SimpleNotes.noteIndex"
    queue.qualityOfService = .userInitiated
    queue.maxConcurrentOperationCount = 1
    return queue
  }()
  var noteBodyCache: [URL: CachedNoteBody] = [:]
  var keyboardContextURL: URL?
  var shortcutMenuItems: [String: NSMenuItem] = [:]
  var saveNoteButton: NSButton?
  let zoomLabel = ModernButton(title: "100%", target: nil, action: nil)
  let mode = ModernSegmentedControl(
    labels: ["Редактор", "Рендер"], trackingMode: .selectOne, target: nil, action: nil)
  var tree: [NoteNode] = []
  var allNotes: [NoteNode] = []
  let noteDragType = NSPasteboard.PasteboardType("local.personal.quicknotes.tree-item")
  let colorPalette: [(String, String, NSColor)] = [
    ("Красный", "red", .systemRed), ("Оранжевый", "orange", .systemOrange),
    ("Жёлтый", "yellow", .systemYellow), ("Зелёный", "green", .systemGreen),
    ("Голубой", "blue", .systemBlue), ("Фиолетовый", "purple", .systemPurple),
    ("Розовый", "pink", .systemPink),
  ]
  var itemColors: [String: String] {
    defaults.dictionary(forKey: "itemColors") as? [String: String] ?? [:]
  }
  var showDates: Bool { defaults.object(forKey: "showDates") as? Bool ?? true }
  var customOrder: [String: [String]] {
    defaults.dictionary(forKey: "treeOrder") as? [String: [String]] ?? [:]
  }

  let searchField = NSSearchField()
  let searchStatus = NSTextField(labelWithString: "")
  var searchWork: DispatchWorkItem?
  private var searchDebounceGeneration = 0
  var searchQuery: String {
    searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var installingNoteSelection = false
  var currentURL: URL? {
    didSet {
      configureExternalNoteWatchers(); refreshCalendarControls()
      guard currentURL != oldValue, !installingNoteSelection else { return }
      let selectedURL = currentURL
      DispatchQueue.main.async { [weak self] in
        guard let self, self.currentURL == selectedURL else { return }
        self.floatingWorkspace?.showSavedCanvasMode(for: selectedURL)
      }
    }
  }
  private var loadedDocumentKind: NoteDocumentKind = .note
  private var draftBoardOnly = false
  var currentDocumentKind: NoteDocumentKind { draftBoardOnly ? .board : loadedDocumentKind }
  var isBoardWorkspaceActive: Bool { currentDocumentKind == .board || floatingWorkspace?.isEmptyBoardScopeVisible == true }
  var loadedContent: String? {
    didSet { loadedDocumentKind = loadedContent.map(NoteLinkIdentity.documentKind(from:)) ?? .note }
  }
  var externalUpdatesEnabled = false
  var externalFileWatch: DispatchSourceFileSystemObject?
  var externalDirectoryWatch: DispatchSourceFileSystemObject?
  var externalWatchPath: String?
  var externalWatchWork: DispatchWorkItem?
  var externalReadPending = false
  var externalReadInFlight = false
  var externalObservedPath: String?
  var externalObservedStamp: ExternalNoteStamp?
  let externalReadQueue = DispatchQueue(label: "SimpleNotes.externalNote", qos: .utility)
  var noteDate = ""
  var dirty = false {
    didSet {
      window?.isDocumentEdited = dirty
      if dirty {
        saveFeedbackWork?.cancel()
        // A subsequent edit is not evidence that a failed write was fixed.
        if status.stringValue != "Не сохранено · ошибка записи" {
          status.stringValue = "Изменено · не сохранено"
        }
        floatingWorkspace?.canvasBoard?.showSaveStatus(status.stringValue)
      } else if ["Изменено · не сохранено", "Не сохранено · ошибка записи"].contains(status.stringValue) {
        status.stringValue = ""
        status.toolTip = nil
        status.textColor = ModernPalette.muted
        floatingWorkspace?.canvasBoard?.showSaveStatus("")
      }
    }
  }
  var saveFeedbackWork: DispatchWorkItem?

  var loadingTree = false
  var editorScroll: NSScrollView!

  let topics = ModernPopUpButton(frame: .zero, pullsDown: false)
  let titleField = NSTextField()
  let editor = NotesTextView()
  let status = NSTextField(labelWithString: "Готово")

  deinit {
    previewRenderWork?.cancel()
    previewStatusWork?.cancel()
    saveFeedbackWork?.cancel()
    externalWatchWork?.cancel()
    externalFileWatch?.cancel()
    externalDirectoryWatch?.cancel()
  }

  // Fits the editor or grouped panels plus their outer margins.
  static let regularWindowMinimum = NSSize(width: 640, height: 430)

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    let firstLibrarySetup = defaults.object(forKey: "notesDirectory") == nil
    guard configureStorage() else {
      NSApp.terminate(nil)
      return
    }
    if firstLibrarySetup && defaults.object(forKey: "startupShowHome") == nil {
      defaults.set(true, forKey: "startupShowHome")
    }
    buildMenu()
    prepareRemindersAndShortcut()
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1060, height: 680),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
    )
    window.title = "knota"
    window.minSize = Self.regularWindowMinimum
    window.delegate = self
    window.isReleasedWhenClosed = false
    let outer = HoverContent()
    window.contentView = outer
    window.acceptsMouseMovedEvents = true
    let view = NSView()
    let sidebar = NSView()
    sidebarView = sidebar
    savedSidebarWidth = CGFloat(defaults.double(forKey: "sidebarWidth"))
    if savedSidebarWidth < 210 { savedSidebarWidth = 280 }
    for part in [view, sidebar] {
      part.translatesAutoresizingMaskIntoConstraints = false
      outer.addSubview(part)
    }
    sidebarTrailing = sidebar.trailingAnchor.constraint(equalTo: outer.trailingAnchor)
    outer.wantsLayer = true
    outer.layer?.masksToBounds = true
    sidebarWidth = sidebar.widthAnchor.constraint(equalToConstant: savedSidebarWidth)
    mainTrailing = view.trailingAnchor.constraint(
      equalTo: outer.trailingAnchor, constant: -savedSidebarWidth)
    NSLayoutConstraint.activate([
      view.leadingAnchor.constraint(equalTo: outer.leadingAnchor),
      view.topAnchor.constraint(equalTo: outer.topAnchor),
      view.bottomAnchor.constraint(equalTo: outer.bottomAnchor), mainTrailing,
      sidebarTrailing, sidebar.topAnchor.constraint(equalTo: outer.topAnchor),
      sidebar.bottomAnchor.constraint(equalTo: outer.bottomAnchor), sidebarWidth,
    ])
    outer.moved = { [weak self] point in self?.handleHover(point, in: outer) }
    buildSidebar(sidebar)
    let heading = NSTextField(labelWithString: "")
    headingLabel = heading
    heading.font = .systemFont(ofSize: 12, weight: .medium)
    heading.isHidden = true
    heading.widthAnchor.constraint(equalToConstant: 0).isActive = true
    heading.heightAnchor.constraint(equalToConstant: 0).isActive = true
    heading.lineBreakMode = .byTruncatingTail
    heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    menuToggle.target = self
    menuToggle.action = #selector(toggleMenu)
    menuToggle.toolTip =
      "Показать или скрыть правое меню. В скрытом режиме наведи курсор на правый край."
    newNoteButton.target = self
    newNoteButton.action = #selector(newNote)
    newNoteButton.bezelStyle = .rounded
    newNoteButton.controlSize = .large
    newNoteButton.toolTip = "Новая заметка · ⌘N"
    topics.target = self
    topics.action = #selector(topicChanged)
    let add = ModernButton(title: "+ Тема", target: self, action: #selector(addTopic))
    add.setContentCompressionResistancePriority(.required, for: .horizontal)
    add.setContentHuggingPriority(.required, for: .horizontal)
    add.toolTip = "Добавить тему — новую папку для заметок"
    add.image = NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: "Добавить тему")
    add.imagePosition = .imageOnly
    add.setAccessibilityLabel("Добавить тему")
    topics.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    (topics.cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingTail
    topicControls = [topics, add]
    let row = NSStackView(views: [topics, add])
    row.orientation = .horizontal
    row.spacing = 10
    topics.setContentHuggingPriority(.defaultLow, for: .horizontal)
    titleField.placeholderString = "Название заметки"
    titleField.font = .systemFont(ofSize: 20, weight: .medium)
    titleField.delegate = self
    titleField.stringValue = defaults.string(forKey: "draftTitle") ?? ""
    let noteFindBar = makeNoteFindBar()
    workspaceFindBar = noteFindBar
    let formatting = makeFormattingBar()
    workspaceFormattingBar = formatting
    let scroll = OverlayThumbScrollView()
    editorScroll = scroll
    mode.selectedSegment = 0
    configureCalendarButton(calendarButton)
    mode.target = self
    mode.action = #selector(changeMode)
    previewContainer.isHidden = true
    scroll.borderType = .bezelBorder
    editor.isRichText = false
    editor.font = .systemFont(ofSize: 16)
    editor.textContainerInset = NSSize(width: 12, height: 12)
    editor.autoresizingMask = [.width]
    editor.isVerticallyResizable = true
    editor.isHorizontallyResizable = false
    editor.textContainer?.widthTracksTextView = true
    editor.string = defaults.string(forKey: "draftBody") ?? ""
    editor.delegate = self
    scroll.documentView = editor
    scroll.installOverlayThumb()
    status.font = .systemFont(ofSize: 12)
    status.textColor = .secondaryLabelColor
    status.lineBreakMode = .byTruncatingTail
    status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let save = ModernButton(title: "", target: self, action: #selector(saveNote))
    save.role = .plain
    save.isBordered = false
    save.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: nil)
    save.imagePosition = .imageOnly
    save.setAccessibilityLabel("Сохранить заметку")
    save.identifier = NSUserInterfaceItemIdentifier("editorSaveNote")
    saveNoteButton = save
    let history = ModernButton(title: "История", target: self, action: #selector(showNoteHistory))
    history.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: "История заметки")
    history.imagePosition = .imageOnly
    history.setAccessibilityLabel("История заметки")
    history.toolTip = "История заметки"
    configureReadingFocusButton()
    dateBoardButton.target = self
    dateBoardButton.action = #selector(showDateBoard)
    dateBoardButton.image = NSImage(systemSymbolName: "calendar", accessibilityDescription: nil)
    dateBoardButton.imagePosition = .imageLeading
    dateBoardButton.role = .secondary
    dateBoardButton.toolTip = "Открыть полотно дат · ⇧⌘D"
    let zoomControls = makeZoomControls()
    for item in [
      heading, menuToggle, row, titleField, mode, calendarButton, noteFindBar, newNoteButton, scroll, previewContainer, status,
      recentButton, save, history, dateBoardButton, headerHandle, topicHandle, formatting, zoomControls, readingFocusButton,
    ] {
      item.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(item)
    }

    let initialHeader: CGFloat = 148
    headerHeight = headerHandle.topAnchor.constraint(
      equalTo: view.topAnchor, constant: initialHeader)
    titleHeight = titleField.heightAnchor.constraint(equalToConstant: 44)
    rowHeight = row.heightAnchor.constraint(equalToConstant: 26)
    topicRowWidth = row.widthAnchor.constraint(equalToConstant: 300)
    let recentMenu = NSMenu()
    recentMenu.delegate = self
    recentButton.menu = recentMenu
    rebuildRecentMenu()
    workspaceFormattingHeight = formatting.heightAnchor.constraint(equalToConstant: 28)
    NSLayoutConstraint.activate([
      menuToggle.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
      menuToggle.centerYAnchor.constraint(equalTo: heading.centerYAnchor),
      topicRowWidth,
      topicHandle.leadingAnchor.constraint(equalTo: row.trailingAnchor, constant: 5),
      topicHandle.centerYAnchor.constraint(equalTo: row.centerYAnchor),
      topicHandle.widthAnchor.constraint(equalToConstant: 12),
      topicHandle.heightAnchor.constraint(equalTo: row.heightAnchor),
      rowHeight, headerHeight,
      headerHandle.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
      headerHandle.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
      headerHandle.heightAnchor.constraint(equalToConstant: 10),
      heading.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
      heading.topAnchor.constraint(equalTo: view.topAnchor, constant: 25),
      row.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
      row.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -44),
      row.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
      titleField.leadingAnchor.constraint(equalTo: row.leadingAnchor),
      titleField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
      titleField.topAnchor.constraint(equalTo: row.bottomAnchor, constant: 16), titleHeight,
      scroll.leadingAnchor.constraint(equalTo: row.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
      formatting.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
      formatting.trailingAnchor.constraint(lessThanOrEqualTo: scroll.trailingAnchor),
      formatting.topAnchor.constraint(equalTo: headerHandle.bottomAnchor, constant: 4),
      workspaceFormattingHeight!,
      scroll.topAnchor.constraint(equalTo: formatting.bottomAnchor, constant: 6),
      scroll.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -14),
      newNoteButton.trailingAnchor.constraint(equalTo: menuToggle.leadingAnchor, constant: -12),
      newNoteButton.centerYAnchor.constraint(equalTo: menuToggle.centerYAnchor),
      newNoteButton.heightAnchor.constraint(equalToConstant: 28),
      newNoteButton.leadingAnchor.constraint(
        greaterThanOrEqualTo: heading.trailingAnchor, constant: 16),
      noteFindBar.leadingAnchor.constraint(equalTo: mode.trailingAnchor, constant: 12),
      noteFindBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
      noteFindBar.topAnchor.constraint(equalTo: mode.topAnchor),
      noteFindBar.heightAnchor.constraint(equalToConstant: 24),
      calendarButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
      calendarButton.centerYAnchor.constraint(equalTo: status.centerYAnchor),
      mode.leadingAnchor.constraint(equalTo: row.leadingAnchor),
      mode.topAnchor.constraint(equalTo: titleField.bottomAnchor, constant: 12),
      previewContainer.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
      previewContainer.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
      previewContainer.topAnchor.constraint(equalTo: scroll.topAnchor),
      previewContainer.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
      recentButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
      recentButton.centerYAnchor.constraint(equalTo: status.centerYAnchor),
      recentButton.widthAnchor.constraint(equalToConstant: 135),
      status.leadingAnchor.constraint(equalTo: recentButton.trailingAnchor, constant: 10),
      status.bottomAnchor.constraint(equalTo: save.topAnchor, constant: -12),
      status.trailingAnchor.constraint(lessThanOrEqualTo: calendarButton.leadingAnchor, constant: -12),
      zoomControls.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
      zoomControls.centerYAnchor.constraint(equalTo: save.centerYAnchor),
      zoomControls.trailingAnchor.constraint(lessThanOrEqualTo: dateBoardButton.leadingAnchor, constant: -8),
      dateBoardButton.trailingAnchor.constraint(equalTo: history.leadingAnchor, constant: -8),
      dateBoardButton.centerYAnchor.constraint(equalTo: save.centerYAnchor),
      history.trailingAnchor.constraint(equalTo: save.leadingAnchor, constant: -12),
      history.centerYAnchor.constraint(equalTo: save.centerYAnchor),
      save.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
      save.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20),
      readingFocusButton.trailingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: -8),
      readingFocusButton.bottomAnchor.constraint(equalTo: scroll.bottomAnchor, constant: -8),
    ])
    workspaceQuietViews = [newNoteButton, menuToggle, history, zoomControls, recentButton, dateBoardButton, headerHandle, topicHandle]
    regularConstraints = view.constraints
    configureQuickChrome(in: view)
    quickConstraints = [
      quickTopics.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      quickTopics.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
      quickTopics.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, multiplier: 0.7),
      quickMore.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
      quickMore.centerYAnchor.constraint(equalTo: quickTopics.centerYAnchor),
      expandButton.trailingAnchor.constraint(equalTo: quickMore.leadingAnchor, constant: -8),
      expandButton.centerYAnchor.constraint(equalTo: quickTopics.centerYAnchor),
      quickReadingButton.trailingAnchor.constraint(equalTo: expandButton.leadingAnchor, constant: -8),
      quickReadingButton.centerYAnchor.constraint(equalTo: quickTopics.centerYAnchor),
      quickTopics.trailingAnchor.constraint(lessThanOrEqualTo: quickReadingButton.leadingAnchor, constant: -8),
      previewContainer.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
      previewContainer.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
      previewContainer.topAnchor.constraint(equalTo: scroll.topAnchor),
      previewContainer.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
      scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      scroll.topAnchor.constraint(equalTo: quickTopics.bottomAnchor, constant: 8),
      scroll.bottomAnchor.constraint(equalTo: quickStatus.topAnchor, constant: -12),
      quickStatus.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
      quickStatus.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
      quickStatus.leadingAnchor.constraint(greaterThanOrEqualTo: quickCalendarButton.trailingAnchor, constant: 8),
      quickCalendarButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      quickCalendarButton.centerYAnchor.constraint(equalTo: quickStatus.centerYAnchor),
    ]
    regularHiddenViews = [heading, menuToggle, row, titleField, mode, calendarButton, noteFindBar, newNoteButton, previewContainer,
      status, recentButton, save, history, dateBoardButton, headerHandle, topicHandle, formatting, zoomControls, readingFocusButton]
    headerLabels = [mode, menuToggle, newNoteButton]
    let headerViews: [NSView] = [heading, menuToggle, row, titleField, mode, noteFindBar, newNoteButton]
    scaledConstraints = view.constraints.filter { constraint in
      constraint !== headerHeight && constraint !== titleHeight && constraint !== rowHeight
        && headerViews.contains { $0 === (constraint.firstItem as? NSView) }
    }.map { ($0, $0.constant) }
    applyHeaderScale(CGFloat(defaults.object(forKey: "headerScale") as? Double ?? 1))
    applyNoteZoom()
    applyTheme()
    configureResizing(outer: outer, main: view)
    installActionKeyMonitor()
    topicHandle.toolTip = "Потяни вправо, чтобы увеличить выбор темы и кнопку"
    var startTopicScale: CGFloat = 1
    topicHandle.beginResize = { [weak self] in
      startTopicScale = CGFloat(self?.defaults.object(forKey: "topicScale") as? Double ?? 1)
    }
    topicHandle.resize = { [weak self] delta in
      guard let self = self else { return }
      self.applyTopicScale(startTopicScale + delta / 300)
      view.layoutSubtreeIfNeeded()
    }
    refreshTopics(select: defaults.string(forKey: "selectedTopic") ?? "Разное")
    restoreEditingState()
    refreshTree()
    seedRecentNotes()
    window.center()
    window.setFrameAutosaveName("NotesWindowLayout")
    _ = window.setFrameUsingName("NotesWindowLayout")
    autoHide.state = defaults.bool(forKey: "autoHideSidebar") ? .on : .off
    setMenuVisible(!defaults.bool(forKey: "sidebarHidden"))
    window.makeFirstResponder(titleField)
    updateActionShortcuts()
    prepareQuickNoteService()
    startExternalNoteUpdates()
    startupComplete = true
    publishDateWidgets()
    if let menu = NSApp.mainMenu, let initialView = menu.items.first(where: { $0.submenu?.title == "Вид" }) {
      menu.removeItem(initialView)
    }
    floatingWorkspace = FloatingWorkspace.install(app: self)
    installHome()
    if let workspace = floatingWorkspace { appendViewActionShortcuts(to: workspace.viewMenu) }
    floatingWorkspace?.showSavedCanvasMode(for: currentURL)
    floatingWorkspace?.layout()
    refreshCalendarControls()
    if pendingCalendarNoteURL == nil && !pendingQuickNote && pendingRegularWindow {
      floatingWorkspace?.restoreStandardDestination()
      if shouldShowHomeOnStartup { showHome() }
    }
    if let link = pendingCalendarNoteURL {
      pendingCalendarNoteURL = nil
      if Self.isUtilityWidgetLink(link) { pendingRegularWindow = false }
      openCalendarNoteURL(link)
    }
    if pendingQuickNote {
      pendingQuickNote = false
      pendingRegularWindow = false
      openQuickNote()
    } else if pendingRegularWindow {
      pendingRegularWindow = false
      scheduleRegularWindowReveal()
    }
  }

  var selectedTopicPath: String {
    topics.selectedItem?.representedObject as? String ?? ""
  }
  @objc func refreshDesktopWidgets() {
    guard defaults.bool(forKey: "widgetEnabled"), WidgetBoardBridge.available else { return }
    publishDateWidgets()
    publishFavoriteNotes()
    WidgetBoardBridge.requestRefresh()
  }
  private func publishDateWidgets() {
    guard defaults.bool(forKey: "widgetEnabled"), WidgetBoardBridge.available else { return }
    // Never leave a snapshot from the previous library visible if the new one cannot be read.
    WidgetBoardBridge.publish((try? DateBoardStore(defaults: defaults).load(root)) ?? [], library: root)
    do { try DateDayPlanStore(defaults: defaults).publish(root) }
    catch { WidgetBoardBridge.publishDayPlan([], library: root) }
  }
  func configureStorage() -> Bool {
    if let path = defaults.string(forKey: "notesDirectory") {
      let saved = URL(fileURLWithPath: path, isDirectory: true)
      var directory: ObjCBool = false
      if FileManager.default.fileExists(atPath: saved.path, isDirectory: &directory),
        directory.boolValue
      {
        root = saved
        return true
      }
    }
    guard let selected = selectStorageFolder() else { return false }
    root = selected.standardizedFileURL
    defaults.set(root.path, forKey: "notesDirectory")
    return true
  }
  /// The actual system chooser is shared by startup and the explicit library
  /// command. Selection itself never changes editor/library state.
  private func selectStorageFolder() -> URL? {
    NSApp.activate(ignoringOtherApps: true)
    let panel = NSOpenPanel()
    panel.title = window == nil ? "Добро пожаловать в knota" : "Папка заметок"
    panel.message =
      "Выбери или создай папку для заметок. Темы станут подпапками, записи будут обычными Markdown-файлами."
    panel.prompt = "Выбрать папку"
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.directoryURL =
      FileManager.default.fileExists(atPath: root.path)
      ? root : FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    guard panel.runModal() == .OK else { return nil }
    return panel.url
  }

  @objc func chooseStorage() {
    _ = switchLibrary(selecting: { self.selectStorageFolder() })
  }

  /// Same guarded production transition as choosing a folder in the system
  /// picker, also callable when an already selected directory is provided.
  @discardableResult func switchLibrary(to directory: URL) -> Bool {
    switchLibrary(selecting: { directory })
  }

  private func switchLibrary(selecting select: () -> URL?) -> Bool {
    guard canLeaveNote() else { return false }
    persistDraft()
    let oldRoot = root
    guard let selected = select(), selected.isFileURL else { return false }
    let nextRoot = selected.standardizedFileURL
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: nextRoot.path, isDirectory: &isDirectory),
      isDirectory.boolValue else { return false }
    guard nextRoot != oldRoot else { return true }
    root = nextRoot
    defaults.set(root.path, forKey: "notesDirectory")
    if floatingWorkspace?.isFullGraphVisible == true { floatingWorkspace?.leaveFullPlanning() }
    floatingWorkspace?.resetBottomMapForLibrary()
    mapBackHistory.removeAll(); mapForwardHistory.removeAll(); lastMapHistoryKnownWrite = nil; mapNavigationControlsEnabled = false
    previewReadingPositions.removeAll(); pendingMapReadingPosition = nil
    connectionsMapController?.closeAll(); connectionsMapController = nil
    materialAttachmentsController?.close(); materialAttachmentsController = nil
    recentMaterialIDs.removeAll()
    floatingWorkspace?.closeCanvas()
    // Invalidate snapshots before publishing the replacement library.
    WidgetBoardBridge.clearSnapshots()
    dateBoardController?.close()
    storeLibraryState(at: oldRoot)
    restoreLibraryState(at: root)
    publishDateWidgets()
    noteBodyCache.removeAll()
    homePlan = []; homeDateBoard = nil; homePlanRoot = nil; homePlanGeneration += 1
    noteLinkGraph = nil; noteLinkGraphError = nil; pendingInternalNoteLink = nil
    noteNotifications.removeAllPendingNotificationRequests()
    if notificationsEnabled { rescheduleReminders() }
    quickSaveTimer?.invalidate()
    quickSaveTimer = nil
    quickAutomaticTitle = quickMode
    quickTopicChanged = false
    updateQuickSaveFeedback(.draft)
    draftBoardOnly = false
    currentURL = nil
    loadedContent = nil
    noteDate = ""
    dirty = false
    titleField.stringValue = ""
    editor.string = ""
    editor.undoManager?.removeAllActions()
    searchField.stringValue = ""
    titleField.stringValue = defaults.string(forKey: "draftTitle") ?? ""
    editor.string = defaults.string(forKey: "draftBody") ?? ""
    refreshTopics(select: defaults.string(forKey: "selectedTopic") ?? "")
    restoreEditingState()
    refreshTree()
    seedRecentNotes()
    mode.selectedSegment = 0
    changeMode()
    persistDraft()
    floatingWorkspace?.showSavedCanvasMode(for: currentURL)
    floatingWorkspace?.recordActiveNote()
    status.stringValue = "Выбрана папка — " + root.lastPathComponent
    if isHomeVisible { refreshHomePlan() }
    return true
  }

  func configureResizing(outer: NSView, main: NSView) {
    sideHandle.translatesAutoresizingMaskIntoConstraints = false
    sideHandle.toolTip = "Потяни для изменения ширины"
    outer.addSubview(sideHandle)
    NSLayoutConstraint.activate([
      sideHandle.centerXAnchor.constraint(equalTo: sidebarView.leadingAnchor),
      sideHandle.widthAnchor.constraint(equalToConstant: 10),
      sideHandle.topAnchor.constraint(equalTo: outer.topAnchor),
      sideHandle.bottomAnchor.constraint(equalTo: outer.bottomAnchor),
    ])
    var initialWidth: CGFloat = 280
    sideHandle.beginResize = { [weak self] in
      initialWidth = self?.sidebarWidth.constant ?? 280
      self?.sidebarResizeActive = true
    }
    sideHandle.resize = { [weak self] delta in
      guard let self = self else { return }
      let maximumWidth = max(210, outer.bounds.width - 520)
      let width = min(max(210, initialWidth - delta), maximumWidth)
      self.savedSidebarWidth = width
      self.sidebarWidth.constant = width
      self.mainTrailing.constant = -width
      self.defaults.set(Double(width), forKey: "sidebarWidth")
      outer.layoutSubtreeIfNeeded()
    }
    sideHandle.endResize = { [weak self] _ in
      guard let self = self else { return }
      self.sidebarResizeActive = false
      self.manualRevealUntil = Date().addingTimeInterval(2)
    }
    headerHandle.vertical = false
    headerHandle.toolTip = "Потяни вверх или вниз, чтобы изменить верхнюю панель"
    var initialHeight: CGFloat = 148
    headerHandle.beginResize = { [weak self] in initialHeight = self?.headerHeight.constant ?? 148 }
    headerHandle.resize = { [weak self] delta in
      guard let self = self else { return }
      let maxScale = min(1.55, max(0.9, (main.bounds.height - 180) / 148))
      self.applyHeaderScale(min(maxScale, max(0.9, (initialHeight - delta) / 148)))
      main.layoutSubtreeIfNeeded()
    }
  }
  func applyWorkspaceTitleStyle(scale: CGFloat? = nil) {
    let configured = scale ?? CGFloat(defaults.object(forKey: "headerScale") as? Double ?? 1)
    let standard = floatingWorkspace?.standardLayout ?? (defaults.object(forKey: "standardWorkspaceLayout") as? Bool ?? true)
    titleField.font = .systemFont(ofSize: (standard ? 24 : 28) * configured, weight: .semibold)
  }
  func applyHeaderScale(_ requested: CGFloat) {
    let widthLimit = max(
      0.9, (window.contentView!.bounds.width - (menuVisible ? savedSidebarWidth : 0)) / 520)
    let scale = min(max(0.9, requested), min(1.55, widthLimit))
    headingLabel.font = .systemFont(ofSize: 24 * scale, weight: .bold)
    applyWorkspaceTitleStyle(scale: scale)
    headerLabels.forEach { $0.font = .systemFont(ofSize: 13 * scale) }
    scaledConstraints.forEach { $0.0.constant = $0.1 * scale }
    titleHeight.constant = 44 * scale
    rowHeight.constant = 26 * scale
    headerHeight.constant = 148 * scale
    defaults.set(Double(scale), forKey: "headerScale")
    applyTopicScale(CGFloat(defaults.object(forKey: "topicScale") as? Double ?? 1))
  }
  func applyTopicScale(_ requested: CGFloat) {
    let headerScale = CGFloat(defaults.object(forKey: "headerScale") as? Double ?? 1)
    let available = max(
      300, window.contentView!.bounds.width - (menuVisible ? sidebarWidth.constant : 0) - 150)
    let scale = min(max(0.85, requested), min(1.8, available / (300 * headerScale)))
    let combined = scale * headerScale
    topics.font = .systemFont(ofSize: 13 * combined)
    topicControls.forEach { $0.font = .systemFont(ofSize: 13 * combined) }
    topicRowWidth.constant = 300 * combined
    rowHeight.constant = 26 * combined
    headerHeight.constant = 148 * headerScale + max(0, 26 * headerScale * (scale - 1))
    defaults.set(Double(scale), forKey: "topicScale")
  }
  func cancelSidebarHover() {
    hoverTimer?.invalidate()
    hoverTimer = nil
    pendingVisibility = nil
  }
  func handleHover(_ point: NSPoint, in outer: NSView) {
    // The full canvas shares the window edge with the library hot zone.
    // While drawing, keep the library under explicit user control.
    guard floatingWorkspace?.canvasBoard == nil, floatingWorkspace?.standardLayout != true else { cancelSidebarHover(); return }
    guard !sidebarResizeActive, floatingWorkspace?.groupedPanels.contains("sidebar") != true else { return }
    guard !quickMode, !readingFocus.isActive, !menuTracking, Date() >= suppressHoverUntil else { return }
    if menuVisible && Date() < manualRevealUntil { return }
    let floatingFrame = floatingWorkspace?.sidebar.frame
    let inRevealZone = floatingFrame != nil ? point.x <= 24 : point.x >= outer.bounds.width - 24
    let outsideHoldZone = floatingFrame.map { !$0.insetBy(dx: -80, dy: -24).contains(point) }
      ?? (point.x < outer.bounds.width - sidebarWidth.constant - 80)
    let editingSearch =
      window.firstResponder === searchField.currentEditor() && searchField.currentEditor() != nil
    let desired: Bool? =
      !menuVisible && inRevealZone
      ? true
      : (menuVisible && autoHide.state == .on && outsideHoldZone && !editingSearch ? false : nil)
    guard let desired = desired else {
      cancelSidebarHover()
      return
    }
    if pendingVisibility == desired { return }
    hoverTimer?.invalidate()
    pendingVisibility = desired
    hoverTimer = Timer.scheduledTimer(withTimeInterval: desired ? 0.12 : 0.5, repeats: false) {
      [weak self] timer in
      guard let self, self.hoverTimer === timer else { return }
      self.cancelSidebarHover()
      guard !self.menuTracking, NSEvent.pressedMouseButtons == 0 else { return }
      self.setMenuVisible(desired, animated: true, automatic: true)
    }
  }
  func setMenuVisible(_ visible: Bool, animated: Bool = false, automatic: Bool = false) {
    cancelSidebarHover()
    // On the canvas, only commands that explicitly show or hide the library
    // may change its visibility. This also covers non-hover callbacks.
    guard !automatic || (floatingWorkspace?.canvasBoard == nil && floatingWorkspace?.standardLayout != true) else { return }
    if let workspace = floatingWorkspace, !quickMode, !readingFocus.isActive { workspace.setSidebarVisible(visible); return }
    guard !quickMode, !readingFocus.isActive else { return }
    animationGeneration += 1
    menuVisible = visible
    sidebarView.isHidden = false
    sideHandle.isHidden = !visible
    let width = min(savedSidebarWidth, max(210, window.contentView!.bounds.width - 520))
    sidebarWidth.constant = width
    menuToggle.title = ""
    menuToggle.imagePosition = .imageOnly
    menuToggle.setAccessibilityLabel(visible ? "Скрыть меню" : "Показать меню")
    defaults.set(!visible, forKey: "sidebarHidden")
    // Resize WebKit-backed content synchronously: implicit layout animation can
    // expose its unpainted surface while opening the notes sidebar.
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0
      context.allowsImplicitAnimation = false
      mainTrailing.constant = visible ? -width : 0
      sidebarTrailing.constant = visible ? 0 : width
      window.contentView?.layoutSubtreeIfNeeded()
    }
    sidebarView.isHidden = !visible
  }

  @objc func toggleMenu() {
    if !menuVisible { manualRevealUntil = Date().addingTimeInterval(2) }
    setMenuVisible(!menuVisible, animated: true)
  }
  @objc func toggleAutoHide() {
    autoHide.state = autoHide.state == .on ? .off : .on
    defaults.set(autoHide.state == .on, forKey: "autoHideSidebar")
    if autoHide.state == .off { setMenuVisible(true, animated: true, automatic: true) }
  }
  @objc func showSettings() {
    hoverTimer?.invalidate()
    if settingsController == nil { settingsController = NotesSettingsController(app: self) }
    settingsController?.refresh()
    settingsController?.showWindow(nil)
    settingsController?.window?.makeKeyAndOrderFront(nil)
  }
  @objc func toggleDate() {
    defaults.set(!showDates, forKey: "showDates")
    status.stringValue =
      showDates && !noteDate.isEmpty ? "\(noteDate)" : "Готово"
    if nativeLibraryRowsActive { outline.reloadData(); synchronizeLibrarySelection() }
    if mode.selectedSegment == 1 { renderMarkdown() }
  }
  @objc func changeTheme(_ sender: NSMenuItem) {
    defaults.set(sender.representedObject as? String, forKey: "appearance")
    applyTheme()
    refreshTree()
  }
  func applyTheme() {
    if ["graphite", "matteOrange"].contains(defaults.string(forKey: "appearance") ?? "") {
      defaults.set("dark", forKey: "appearance")
    }
    switch defaults.string(forKey: "appearance") {
    case "light": NSApp.appearance = NSAppearance(named: .aqua)
    case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
    default: NSApp.appearance = nil
    }
    applyGraphiteChrome()
    applyEditorStyle()
    updateReadingFocusButton()
    applyModernChrome()
    if status.stringValue == "Не сохранено · ошибка записи" { status.textColor = .systemRed }
    if quickStatus.stringValue == "Не сохранено · ошибка записи" { updateQuickSaveFeedback(.failed) }
    dateBoardController?.applyStyle()
    remindersController?.applyStyle()
    settingsController?.refreshStyle()
    floatingWorkspace?.applyStyle()
    connectionsMapController?.applyTheme(owner: window)
    homeView?.refreshAppearance()
    refreshHomeIfVisible(forceSketchRefresh: true)
    // Row attributed colors are resolved on creation; never leave old-theme
    // text visible while an indexed refresh is still running.
    if nativeLibraryRowsActive { applySearch() }
    if startupComplete { publishDateWidgets() }
  }
  func windowDidResize(_ notification: Notification) {
    floatingWorkspace?.layout()
    guard floatingWorkspace?.standardLayout != true else { return }
    guard !quickMode, !readingFocus.isActive, sidebarWidth != nil, headerHeight != nil else { return }
    setMenuVisible(menuVisible)
    applyHeaderScale(CGFloat(defaults.object(forKey: "headerScale") as? Double ?? 1))
    floatingWorkspace?.applyCompactChrome()
  }

  func buildMenu() {
    let menu = NSMenu()
    let appItem = NSMenuItem()
    menu.addItem(appItem)
    let appMenu = NSMenu()
    let settings = appMenu.addItem(
      withTitle: "Настройки…", action: #selector(showSettings), keyEquivalent: ",")
    settings.target = self
    appMenu.addItem(.separator())
    appMenu.addItem(
      withTitle: "Завершить", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    appItem.submenu = appMenu
    let editItem = NSMenuItem()
    menu.addItem(editItem)
    let editMenu = NSMenu(title: "Правка")
    for (name, selector, key) in [
      ("Отменить", "undo:", "z"), ("Вырезать", "cut:", "x"), ("Скопировать", "copy:", "c"),
      ("Вставить", "paste:", "v"), ("Выбрать всё", "selectAll:", "a"),
    ] {
      editMenu.addItem(withTitle: name, action: Selector(selector), keyEquivalent: key)
    }
    let redo = editMenu.insertItem(
      withTitle: "Повторить", action: NSSelectorFromString("redo:"), keyEquivalent: "z", at: 1)
    redo.keyEquivalentModifierMask = [.command, .shift]
    editItem.submenu = editMenu
    let windowItem = NSMenuItem()
    let windowMenu = NSMenu(title: "Окно")
    windowMenu.addItem(
      withTitle: "Закрыть окно", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    windowItem.submenu = windowMenu
    menu.addItem(windowItem)
    NSApp.windowsMenu = windowMenu
    installActionShortcuts(in: menu)
    NSApp.mainMenu = menu
    editor.allowsUndo = true
  }

  func refreshTopics(select name: String) {
    do {
      func folderPaths(_ entries: [NoteNode]) -> [String] {
        entries.filter { $0.isFolder }.flatMap { node in
          [String(node.url.path.dropFirst(root.path.count + 1))] + folderPaths(node.children)
        }
      }
      let folders = folderPaths(try folderNodes(in: root))
      topics.removeAllItems()
      topics.addItem(withTitle: "Без папки")
      topics.lastItem?.representedObject = ""
      for folder in folders {
        topics.addItem(withTitle: folder)
        topics.lastItem?.representedObject = folder
      }
      if let selected = topics.itemArray.first(where: { ($0.representedObject as? String) == name })
      {
        topics.select(selected)
      } else {
        topics.selectItem(at: 0)
      }
      syncQuickTopics()
    } catch { showError(error.localizedDescription) }
  }

  @objc func topicChanged() {
    defaults.set(selectedTopicPath, forKey: "selectedTopic")
    if currentURL != nil { dirty = true }
  }
  func scheduleDraftPersistence() {
    draftWork?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.persistDraft() }
    draftWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
  }
  func persistDraft() {
    draftWork?.cancel()
    draftWork = nil
    defaults.set(titleField.stringValue, forKey: "draftTitle")
    defaults.set(editor.string, forKey: "draftBody")
    defaults.set(selectedTopicPath, forKey: "selectedTopic")
    defaults.set(currentURL?.path, forKey: "draftPath")
    defaults.set(loadedContent, forKey: "draftBaseline")
    defaults.set(noteDate, forKey: "draftDate")
    defaults.set(dirty, forKey: "draftDirty")
    defaults.set(draftBoardOnly, forKey: "draftBoardOnly")
  }
  func textDidChange(_ notification: Notification) {
    dirty = true
    scheduleDraftPersistence()
    editor.needsDisplay = true
    scheduleQuickSave()
    scheduleMarkdownRender()
    if !noteFindField.stringValue.isEmpty { scheduleNoteFind() }
  }
  func controlTextDidChange(_ notification: Notification) {
    if notification.object as? NSSearchField === noteFindField {
      scheduleNoteFind(reset: true, scroll: true)
      return
    }
    if notification.object as? NSSearchField === searchField {
      searchWork?.cancel(); searchWork = nil
      searchDebounceGeneration += 1
      if searchQuery.isEmpty { applySearch(); return }
      let generation = searchDebounceGeneration
      let work = DispatchWorkItem { [weak self] in
        guard let self, self.searchDebounceGeneration == generation else { return }
        self.searchWork = nil
        self.applySearch()
      }
      searchWork = work
      nativeLibraryNavigation?.refreshLibraryChrome()
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
      return
    }
    dirty = true
    scheduleDraftPersistence()
    scheduleMarkdownRender()
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    floatingWorkspace?.canvasBoard?.finishEditing()
    guard floatingWorkspace?.flushPendingCanvases() != false else { return false }
    guard !saveInProgress else { return false }
    if quickMode { flushQuickSave() }
    persistDraft()
    return true
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    floatingWorkspace?.canvasBoard?.finishEditing()
    guard floatingWorkspace?.flushPendingCanvases() != false else { return .terminateCancel }
    guard saveInProgress else { return .terminateNow }
    persistDraft()
    terminationWaitingForSave = true
    return .terminateLater
  }
  func applicationWillTerminate(_ notification: Notification) {
    if quickMode { flushQuickSave() }
    persistDraft()
  }
  func showWindow() {
    regularWindowRevealWork?.cancel(); regularWindowRevealWork = nil
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  /// LaunchServices can deliver an ordinary reopen just before the utility
  /// URL. Give that URL an opportunity to cancel only the pending hidden
  /// main-window reveal; never hide an already visible user window.
  func cancelPendingRegularWindowForUtilityWidget() {
    pendingRegularWindow = false
    regularWindowRevealWork?.cancel(); regularWindowRevealWork = nil
  }
  private func scheduleRegularWindowReveal(prepareReopen: Bool = false) {
    func reveal(_ app: NotesApp) {
      if prepareReopen {
        app.expandQuickNote()
        app.refreshTopics(select: app.selectedTopicPath)
        app.refreshTree()
      }
      app.showWindow()
    }
    if window.isVisible { reveal(self); return }
    regularWindowRevealWork?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.regularWindowRevealWork != nil else { return }
      reveal(self)
    }
    regularWindowRevealWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
  }
  static func isServiceLaunch(_ event: NSAppleEventDescriptor?) -> Bool {
    event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
      == AEKeyword(keyAELaunchedAsServiceItem)
  }

  func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
    // Services request their own compact window after startup has completed.
    guard !Self.isServiceLaunch(NSAppleEventManager.shared().currentAppleEvent) else { return false }
    if startupComplete {
      scheduleRegularWindowReveal()
    } else {
      pendingRegularWindow = true
    }
    return false
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    guard !Self.isServiceLaunch(NSAppleEventManager.shared().currentAppleEvent) else { return false }
    guard startupComplete else {
      pendingRegularWindow = true
      return true
    }
    scheduleRegularWindowReveal(prepareReopen: true)
    return true
  }

  @objc func addTopic() {
    let alert = NSAlert()
    alert.messageText = "Новая папка"
    let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
    alert.accessoryView = input
    alert.addButton(withTitle: "Создать")
    alert.addButton(withTitle: "Отмена")
    alert.window.initialFirstResponder = input
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, !name.hasPrefix("."), !name.lowercased().hasSuffix(".app"),
      name.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\n\r\0")) == nil
    else {
      showError(
        "Введи название без слешей, двоеточий и переносов строк. Оно не должно начинаться с точки или заканчиваться на .app."
      )
      return
    }
    do {
      try FileManager.default.createDirectory(
        at: root.appendingPathComponent(name), withIntermediateDirectories: true)
      refreshTopics(select: name)
      topicChanged()
      refreshTree()
    } catch { showError(error.localizedDescription) }
  }

  @objc func openAllNotes() { NSWorkspace.shared.open(root) }
  @objc func openFolder() {
    let topic = selectedTopicPath
    NSWorkspace.shared.open(root.appendingPathComponent(topic))
  }

  @objc func saveNote() {
    guard floatingWorkspace?.isEmptyDocumentScopeVisible != true, floatingWorkspace?.isFullPlanningVisible != true else { return }
    if let workspace = floatingWorkspace, !quickMode {
      workspace.canvasBoard?.finishEditing()
      guard workspace.flushPendingCanvases() else {
        status.stringValue = "Доска не сохранена"
        workspace.canvasBoard?.showSaveStatus("Изменено · не сохранено")
        return
      }
    }
    if !dirty, let note = currentURL, !saveInProgress {
      showSaveFeedback(for: note)
      return
    }
    _ = saveCurrent(asynchronously: true)
  }

  func showSaveFeedback(for note: URL) {
    saveFeedbackWork?.cancel()
    if dirty {
      status.stringValue = "Изменено · не сохранено"
      floatingWorkspace?.canvasBoard?.showSaveStatus(status.stringValue)
      return
    }
    status.toolTip = nil
    status.textColor = ModernPalette.muted
    let message = "Сохранено: " + note.deletingPathExtension().lastPathComponent
    status.stringValue = message
    floatingWorkspace?.canvasBoard?.showSaveStatus(message)
    let work = DispatchWorkItem { [weak self] in
      guard let self else { return }
      if self.status.stringValue == message { self.status.stringValue = "" }
      if self.floatingWorkspace?.canvasBoard?.saveStatusText == message {
        self.floatingWorkspace?.canvasBoard?.showSaveStatus("")
      }
    }
    saveFeedbackWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: work)
  }
  @discardableResult func saveCurrent(preservingExistingFile: Bool = false, asynchronously: Bool = false) -> Bool {
    // The empty Boards browser may temporarily cover a real note or draft.
    // An explicit Save in canLeaveNote must still save that retained content.
    if floatingWorkspace?.isEmptyDocumentScopeVisible == true, currentURL == nil, !dirty { return false }
    guard !saveInProgress else { status.stringValue = "Дождись завершения сохранения…"; return false }
    floatingWorkspace?.canvasBoard?.finishEditing()
    let body = editor.string
    let boardOnly = currentDocumentKind == .board
    let previousTitle = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    var title = previousTitle
    let firstLine = String(body.split(whereSeparator: \.isNewline).first ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if quickMode && quickAutomaticTitle && !firstLine.isEmpty {
      title = firstLine
    }
    if title.isEmpty {
      title = String(body.split(whereSeparator: \.isNewline).first ?? "").trimmingCharacters(
        in: .whitespacesAndNewlines)
    }
    guard !title.isEmpty else {
      showError("Напиши название или текст заметки.")
      return false
    }
    let topic = selectedTopicPath
    var safeTitle = String(title.prefix(80)).components(
      separatedBy: CharacterSet(charactersIn: "/:\n\r\0")
    ).joined(separator: "-")
    if safeTitle.hasPrefix(".") { safeTitle = "Заметка " + safeTitle }
    let formatter = DateFormatter()
    formatter.dateFormat = "dd.MM.yyyy HH:mm"
    let automaticRetitle = quickMode && quickAutomaticTitle && title != previousTitle
    let existingURL = preservingExistingFile && !automaticRetitle ? currentURL : nil
    let originalLines = loadedContent?.components(separatedBy: "\n") ?? []
    let hasMetadata = NoteMetadata.hasHeader(originalLines)
    let preservePlainText = currentURL != nil && !hasMetadata
    let date =
      preservePlainText ? "" : (noteDate.isEmpty ? formatter.string(from: Date()) : noteDate)
    let bodyWithHeader =
      preservePlainText
      ? body : "\(title)\n\(date)\nТема — \(topic.isEmpty ? "Без папки" : topic)\n\n\(body)"
    let content: String
    do {
      // If the original is malformed it remains editable verbatim, but
      // does not acquire a randomly chosen identity. A valid original UUID
      // is never dropped on save or automatic title change.
      if boardOnly {
        let identity = try NoteLinkIdentity.read(from: loadedContent ?? "") ?? UUID()
        content = try NoteLinkIdentity.attachBoard(identity, to: bodyWithHeader)
      } else if let identity = try? NoteLinkIdentity.read(from: loadedContent ?? "") {
        content = try NoteLinkIdentity.attach(identity, to: bodyWithHeader)
      } else { content = bodyWithHeader }
    } catch { showError(error.localizedDescription); return false }
    let oldURL = currentURL, baseline = loadedContent, directory = root
    let oldFileIdentity = oldURL.flatMap {
      (try? $0.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject
    }
    let newBoardCanvasID: UUID? = boardOnly && oldURL == nil ? UUID() : nil
    let originalTitle = titleField.stringValue
    var versionWarning: String?
    let write = { () throws -> URL in
      if let oldURL = oldURL {
        guard try String(contentsOf: oldURL, encoding: .utf8) == baseline else {
          throw SafeNoteWrite.conflict(oldURL)
        }
      }
      let canvasID = try oldURL.flatMap { try FreeCanvasStore.id(for: $0) } ?? newBoardCanvasID
      let originalPermissions = try oldURL.flatMap { try FileManager.default.attributesOfItem(atPath: $0.path)[.posixPermissions] as? NSNumber }
      let folder = existingURL?.deletingLastPathComponent() ?? directory.appendingPathComponent(topic)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let fileExtension = oldURL?.pathExtension ?? "md"
      var suffix = 1
      var destination: URL
      if let existingURL = existingURL {
        try SafeNoteWrite.replace(existingURL, expected: baseline, content: content, root: directory)
        destination = existingURL
      } else {
        while true {
          let filename = suffix == 1
            ? "\(safeTitle).\(fileExtension)" : "\(safeTitle) (\(suffix)).\(fileExtension)"
          destination = folder.appendingPathComponent(filename)
          if let current = oldURL,
            destination.standardizedFileURL.resolvingSymlinksInPath()
              == current.standardizedFileURL.resolvingSymlinksInPath() {
            destination = current
            try SafeNoteWrite.replace(destination, expected: baseline, content: content, root: directory)
            break
          }
          do {
            try SafeNoteWrite.publish(content, to: destination, canvasID: canvasID, permissions: originalPermissions)
            break
          } catch let error as NSError
            where (error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError) || (error.domain == NSPOSIXErrorDomain && error.code == Int(EEXIST))
          { suffix += 1 }
        }
      }
      if let old = oldURL, old != destination {
        // Keep the original until the complete replacement has been written.
        try SafeNoteWrite.archive(old, expected: baseline, root: directory)
      }
      do {
        let history = NoteVersionHistory(root: directory)
        if let old = oldURL {
          if let baseline = baseline { try history.record(NoteVersion.read(baseline, url: old), for: old) }
          try history.remap(from: old, to: destination)
        }
        try history.record(NoteVersion(title: title, body: body), for: destination)
      } catch { versionWarning = error.localizedDescription }
      return destination
    }
    func finish(_ result: Result<URL, Error>) -> Bool {
      defer {
        if terminationWaitingForSave {
          terminationWaitingForSave = false
          persistDraft()
          NSApp.reply(toApplicationShouldTerminate: true)
        }
      }
      self.saveInProgress = false
      guard self.root == directory, self.currentURL == oldURL else { return false }
      switch result {
      case .failure(let error):
        status.stringValue = "Не сохранено · ошибка записи"
        status.toolTip = error.localizedDescription
        status.textColor = .systemRed
        if quickMode { updateQuickSaveFeedback(.failed, detail: error.localizedDescription) }
        floatingWorkspace?.canvasBoard?.showSaveStatus(status.stringValue)
        self.showError(error.localizedDescription)
        return false
      case .success(let destination):
        if let old = oldURL {
          remapMapHistoryAfterKnownWrite(from: old, to: destination,
            previousIdentity: oldFileIdentity, id: try? NoteLinkIdentity.read(from: content))
          remapColors(from: old, to: destination)
        }
        loadedContent = content
        draftBoardOnly = false
        currentURL = destination
        recordRecent(destination)
        noteDate = date
        let unchanged = editor.string == body && titleField.stringValue == originalTitle && selectedTopicPath == topic
        if titleField.stringValue == originalTitle { titleField.stringValue = title }
        dirty = !unchanged
        if quickMode {
          updateQuickSaveFeedback(dirty ? .modified : .saved)
          if dirty { scheduleQuickSave() } else { quickTopicChanged = false }
        }
        persistDraft()
        noteBodyCache.removeValue(forKey: destination)
        savedNoteToReveal = destination
        refreshTree()
        showSaveFeedback(for: destination)
        if let warning = versionWarning {
          status.stringValue = "Заметка сохранена, но история недоступна: " + warning
        }
        if mode.selectedSegment == 1 { renderMarkdown() }
        refreshCalendarControls()
        return true
      }
    }
    if asynchronously {
      saveInProgress = true
      status.stringValue = "Сохранение…"
      status.toolTip = nil
      status.textColor = ModernPalette.muted
      if quickMode { updateQuickSaveFeedback(.saving) }
      saveQueue.async {
        let result = Result { try write() }
        DispatchQueue.main.async { _ = finish(result) }
      }
      return true
    }
    return finish(Result { try write() })
  }

  func buildSidebar(_ sidebar: NSView) {
    let label = NSTextField(labelWithString: "Заметки")
    workspaceSidebarHeading = label
    label.font = .systemFont(ofSize: 16, weight: .semibold)
    let boardShortcut = ModernButton(title: "Полотно дат", target: self, action: #selector(showDateBoard))
    boardShortcut.role = .secondary
    stableLibraryLegacyControls = [boardShortcut]
    stableLibraryCollapse = [boardShortcut.heightAnchor.constraint(equalToConstant: 0)]
    boardShortcut.image = NSImage(systemSymbolName: "calendar", accessibilityDescription: nil)
    boardShortcut.imagePosition = .imageLeading
    let newButton = ModernButton(title: "Новая заметка", target: self, action: #selector(newNote))
    newButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
    newButton.imagePosition = .imageLeading
    newButton.role = .secondary
    groupingButton.role = .secondary
    let refresh = refreshButton
    refresh.target = self
    refresh.action = #selector(refreshLibrary)
    refresh.toolTip = "Перечитать папки и заметки с диска"
    mode.toolTip = "Рендер — отображение Markdown и формул LaTeX"
    groupingButton.target = self
    groupingButton.action = #selector(groupNotesByMeaning)
    groupingButton.toolTip = "Разложить заметки без папки по смыслу. Заметки с флагом «Не группировать» остаются на месте."
    groupingStatus.font = .systemFont(ofSize: 11)
    groupingStatus.textColor = .secondaryLabelColor
    groupingStatus.lineBreakMode = .byTruncatingTail
    settingsButton.target = self
    settingsButton.action = #selector(showSettings)
    settingsButton.title = ""
    settingsButton.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
    settingsButton.imagePosition = .imageOnly
    settingsButton.setAccessibilityLabel("Настройки")
    settingsButton.toolTip = "Настройки меню и темы приложения"
    searchField.placeholderString = "Поиск по всем заметкам"
    searchField.delegate = self
    searchField.sendsSearchStringImmediately = true
    searchField.sendsWholeSearchString = false
    searchStatus.font = .systemFont(ofSize: 11)
    searchStatus.textColor = .secondaryLabelColor
    let scroll = SidebarNotesScrollView()
    scroll.drawsBackground = false
    scroll.contentView.drawsBackground = false
    scroll.hasHorizontalScroller = false
    scroll.hasVerticalScroller = false
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("notes"))
    column.width = 250
    column.minWidth = 80
    column.resizingMask = .autoresizingMask
    outline.autoresizingMask.insert(.width)
    outline.columnAutoresizingStyle = .noColumnAutoresizing
    outline.addTableColumn(column)
    outline.outlineTableColumn = column
    outline.headerView = nil
    outline.rowHeight = 32
    outline.indentationPerLevel = 16
    outline.delegate = self
    outline.dataSource = self
    outline.target = self
    outline.action = #selector(openClickedNote)
    outline.doubleAction = nil
    outline.registerForDraggedTypes([noteDragType])
    outline.setDraggingSourceOperationMask(.move, forLocal: true)
    outline.draggingDestinationFeedbackStyle = .regular
    let contextMenu = NSMenu()
    contextMenu.delegate = self
    outline.menu = contextMenu
    outline.toolTip =
      "Перетащи на папку, чтобы перенести внутрь; между строками — на их уровень. Слева или под списком — в корень."
    scroll.documentView = outline
    scroll.installOverlayThumb()
    for item in [label, boardShortcut, newButton, groupingButton, groupingStatus, searchField, searchStatus, scroll, refresh, settingsButton] {
      item.translatesAutoresizingMaskIntoConstraints = false
      sidebar.addSubview(item)
    }
    NSLayoutConstraint.activate([
      label.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 26),
      label.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 14),
      label.trailingAnchor.constraint(lessThanOrEqualTo: sidebar.trailingAnchor, constant: -14),
      boardShortcut.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 12),
      boardShortcut.leadingAnchor.constraint(equalTo: label.leadingAnchor),
      boardShortcut.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -14),
      newButton.topAnchor.constraint(equalTo: boardShortcut.bottomAnchor, constant: 6),
      newButton.leadingAnchor.constraint(equalTo: label.leadingAnchor),
      newButton.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -14),
      groupingButton.topAnchor.constraint(equalTo: newButton.bottomAnchor, constant: 6),
      groupingButton.leadingAnchor.constraint(equalTo: label.leadingAnchor),
      groupingButton.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -14),
      groupingStatus.topAnchor.constraint(equalTo: groupingButton.bottomAnchor, constant: 3),
      groupingStatus.leadingAnchor.constraint(equalTo: label.leadingAnchor),
      groupingStatus.trailingAnchor.constraint(equalTo: groupingButton.trailingAnchor),
      searchField.topAnchor.constraint(equalTo: groupingStatus.bottomAnchor, constant: 6),
      searchField.leadingAnchor.constraint(equalTo: label.leadingAnchor),
      searchField.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -14),
      searchField.heightAnchor.constraint(equalToConstant: 28),
      searchStatus.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 5),
      searchStatus.leadingAnchor.constraint(equalTo: label.leadingAnchor),
      searchStatus.trailingAnchor.constraint(equalTo: searchField.trailingAnchor),
      scroll.topAnchor.constraint(equalTo: searchStatus.bottomAnchor, constant: 6),
      scroll.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: refresh.topAnchor, constant: -10),
      settingsButton.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -14),
      settingsButton.centerYAnchor.constraint(equalTo: refresh.centerYAnchor),
      settingsButton.widthAnchor.constraint(equalToConstant: 36),
      refresh.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -20),
      refresh.leadingAnchor.constraint(equalTo: label.leadingAnchor),
      refresh.trailingAnchor.constraint(
        lessThanOrEqualTo: settingsButton.leadingAnchor, constant: -6),
    ])
  }
  @objc func refreshLibrary() {
    clearManualRefreshFeedback()
    refreshOpenNoteFromDisk(force: true)
    manualRefreshStarted = Date()
    refreshButton.title = "Обновление…"
    refreshButton.toolTip = "Читаю папки и заметки с диска…"
    refreshButton.isEnabled = false
    floatingWorkspace?.refreshControls()
    refreshTopics(select: selectedTopicPath)
    refreshTree()
  }

  func finishManualRefresh(generation: Int, directory: URL, succeeded: Bool) {
    guard let started = manualRefreshStarted else { return }
    // Keep the progress state visible even when the library is tiny.
    let delay = max(0, 0.35 - Date().timeIntervalSince(started))
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
      guard let self = self, self.indexGeneration == generation, self.root == directory,
        self.manualRefreshStarted == started else { return }
      self.manualRefreshStarted = nil
      self.refreshButton.isEnabled = true
      if succeeded {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let time = formatter.string(from: Date())
        self.refreshButton.title = "✓ Обновлено"
        self.refreshButton.toolTip = "Папки и заметки перечитаны с диска в \(time)"
        if self.searchQuery.isEmpty {
          let message = "Обновлено в \(time)"
          self.manualRefreshSearchFeedback = (message, self.searchStatus.stringValue)
          self.searchStatus.stringValue = message
        }
      } else {
        self.refreshButton.title = "Повторить обновление"
        self.refreshButton.toolTip = "Не удалось обновить список. Нажми, чтобы повторить."
      }
      self.floatingWorkspace?.refreshControls()
      let token = self.manualRefreshFeedbackToken
      DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
        guard let self, self.manualRefreshFeedbackToken == token else { return }
        if succeeded { self.clearManualRefreshFeedback() }
        self.floatingWorkspace?.refreshControls()
      }
    }
  }

  private func clearManualRefreshFeedback() {
    manualRefreshFeedbackToken = UUID()
    if let feedback = manualRefreshSearchFeedback, searchStatus.stringValue == feedback.message {
      searchStatus.stringValue = feedback.previous
    }
    manualRefreshSearchFeedback = nil
    refreshButton.title = "Обновить список"
    refreshButton.toolTip = "Обновить список"
  }

  @objc func refreshTree() {
    refreshReminderList()
    nativeLibraryNavigation?.setIndexLoading(true)
    homeIndexLoading = true
    homeIndexError = nil
    if indexedRoot != root {
      indexedRoot = root
      allNotes = []
      noteBodyCache.removeAll()
      homePlan = []
      homePlanRoot = nil
      homePlanGeneration += 1
      noteLinkGraph = nil; noteLinkGraphError = nil
      applySearch()
    }
    refreshHomeIfVisible()
    indexGeneration += 1
    let generation = indexGeneration
    let directory = root
    let order = customOrder
    let cached = noteBodyCache
    let linkParserScript = markdownScript
    let parserPlugins = linkParserPlugins
    indexQueue.cancelAllOperations()
    let operation = BlockOperation()
    operation.addExecutionBlock { [weak self, weak operation] in
      var scanner = NoteIndexScanner(root: directory, order: order, cache: cached)
      scanner.isCancelled = { operation?.isCancelled ?? true }
      let result = Result { try scanner.scan() }
      let updatedCache = scanner.cache
      let issues = scanner.issues
      let graphResult: Result<NoteLinkGraph, Error>? = operation?.isCancelled == true ? nil :
        result.flatMap { notes in
          Result {
            guard let linkParserScript else { throw CocoaError(.fileReadNoSuchFile) }
            return try NoteLinkGraph(root: directory, nodes: notes, markdownScript: linkParserScript, pluginScripts: parserPlugins, isCancelled: { operation?.isCancelled ?? true })
          }
        }
      DispatchQueue.main.async { [weak self] in
        guard let self = self, self.indexGeneration == generation, self.root == directory else {
          return
        }
        switch result {
        case .success(let notes):
          self.nativeLibraryNavigation?.setIndexLoading(false)
          self.indexIssues = issues
          self.allNotes = notes
          self.noteBodyCache = updatedCache
          self.homeIndexLoading = false
          self.homeIndexError = issues.isEmpty ? nil : "Не удалось прочитать некоторые заметки"
          switch graphResult {
          case .success(let graph): self.noteLinkGraph = graph; self.noteLinkGraphError = nil
          case .failure(let error): self.noteLinkGraph = nil; self.noteLinkGraphError = error.localizedDescription
          case nil: self.noteLinkGraph = nil
          }
          self.recentMaterialIDs.removeAll()
          self.connectionsMapController?.refreshResolvedNotes()
          if self.materialAttachmentsController?.window?.isVisible == true { self.materialAttachmentsController?.reload() }
          self.refreshLinkAvailability()
          self.floatingWorkspace?.syncBottomMap()
          self.applySearch()
          self.refreshHomeIfVisible(forceSketchRefresh: true)
          if self.requestedLegacyBoardSeparationRoot == directory {
            self.requestedLegacyBoardSeparationRoot = nil
            // The user explicitly entered Boards while the index was loading.
            // Never run the migration on a routine watcher refresh or if they left.
            if !self.isHomeVisible, self.nativeLibraryNavigation?.scope == .boards {
              let created = self.separateLegacyBoards()
              if self.floatingWorkspace?.isEmptyBoardScopeVisible == true, !self.dirty,
                 let first = created.first { self.openNote(first) }
            }
          }
          if let pending = self.pendingInternalNoteLink, pending.root == self.root {
            self.pendingInternalNoteLink = nil
            self.openInternalNoteLink(pending.url)
          }
          if let saved = self.savedNoteToReveal {
            self.savedNoteToReveal = nil
            if self.currentURL == saved, let node = self.findNode(saved, in: self.tree) {
              // Ascend normalized absolute paths, not URL representations
              // that can retain an empty trailing component indefinitely.
              let rootPath = (self.root.standardizedFileURL.path as NSString).standardizingPath
              let prefix = rootPath == "/" ? "/" : rootPath + "/"
              var folderPath = ((saved.standardizedFileURL.path as NSString).deletingLastPathComponent as NSString).standardizingPath
              var parents: [NoteNode] = []
              while folderPath != rootPath, folderPath.hasPrefix(prefix) {
                let folder = URL(fileURLWithPath: folderPath, isDirectory: true)
                if let parent = self.findNode(folder, in: self.tree) { parents.append(parent) }
                let nextPath = (folderPath as NSString).deletingLastPathComponent
                guard !nextPath.isEmpty, nextPath.count < folderPath.count else { break }
                folderPath = nextPath
              }
              for parent in parents.reversed() { self.outline.expandItem(parent) }
              let row = self.outline.row(forItem: node)
              if row >= 0 {
                self.outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                self.outline.scrollRowToVisible(row)
              }
            }
          }
          try? DateDayPlanStore(defaults: self.defaults).publish(self.root)
          self.finishManualRefresh(generation: generation, directory: directory, succeeded: issues.isEmpty)
        case .failure(let error):
          self.nativeLibraryNavigation?.setIndexLoading(false, error: error.localizedDescription)
          self.homeIndexLoading = false
          self.homeIndexError = error.localizedDescription
          self.noteLinkGraph = nil; self.noteLinkGraphError = error.localizedDescription
          self.pendingInternalNoteLink = nil
          self.refreshLinkAvailability()
          self.refreshHomeIfVisible()
          self.loadingTree = false
          self.finishManualRefresh(generation: generation, directory: directory, succeeded: false)
          self.showError(error.localizedDescription)
        }
      }
    }
    indexQueue.addOperation(operation)
  }
  func applySearch() {
    // Any direct search/refresh wins over an older queued keyboard query.
    searchWork?.cancel(); searchWork = nil
    searchDebounceGeneration += 1
    let selectedURLs = outline.selectedRowIndexes.compactMap {
      (outline.item(atRow: $0) as? NoteNode)?.url
    }
    let favoritesOnly = searchQuery.lowercased() == "is:favorite"
    let favorites = favoritesOnly ? Set(favoritePaths) : []
    let query = favoritesOnly ? "" : searchQuery
    var count = 0
    func filter(_ nodes: [NoteNode]) -> [NoteNode] {
      nodes.compactMap { node in
        if node.isFolder {
          let children = filter(node.children)
          return (!favoritesOnly && query.isEmpty) || !children.isEmpty
            ? NoteNode(url: node.url, children: children, isFolder: true, count: node.noteCount)
            : nil
        }
        if favoritesOnly && !favorites.contains(relativePath(node.url)) { return nil }
        let bodyMatch =
          query.isEmpty
          ? nil
          : node.searchBody.range(of: query, options: [.caseInsensitive, .diacriticInsensitive])
        let titleMatch = node.url.deletingPathExtension().lastPathComponent.range(
          of: query, options: [.caseInsensitive, .diacriticInsensitive])
        guard query.isEmpty || bodyMatch != nil || titleMatch != nil else { return nil }
        node.snippet = ""
        if let range = bodyMatch {
          let start =
            node.searchBody.index(
              range.lowerBound, offsetBy: -35, limitedBy: node.searchBody.startIndex)
            ?? node.searchBody.startIndex
          let end =
            node.searchBody.index(
              range.upperBound, offsetBy: 100, limitedBy: node.searchBody.endIndex)
            ?? node.searchBody.endIndex
          node.snippet =
            (start > node.searchBody.startIndex ? "…" : "")
            + node.searchBody[start..<end].components(separatedBy: .whitespacesAndNewlines).filter {
              !$0.isEmpty
            }.joined(separator: " ") + (end < node.searchBody.endIndex ? "…" : "")
        } else if !query.isEmpty {
          node.snippet = "Совпадение в названии"
        }
        count += 1
        return node
      }
    }
    let priorities = libraryPriorityPaths
    let sort = librarySortOrder
    func arranged(_ nodes: [NoteNode]) -> [NoteNode] {
      let folders = nodes.filter(\.isFolder).map {
        NoteNode(url: $0.url, children: arranged($0.children), isFolder: true, count: $0.noteCount)
      }
      let notes = nodes.filter { !$0.isFolder }
      let rows = notes.enumerated().map { index, node in
        let dates = !nativeLibraryRowsActive && (sort == .modified || sort == .added)
          ? try? FileManager.default.attributesOfItem(atPath: node.url.path) : nil
        return (node: node, index: index, path: relativePath(node.url),
          modified: node.modifiedAt ?? dates?[.modificationDate] as? Date ?? .distantPast, added: node.createdAt ?? dates?[.creationDate] as? Date ?? .distantPast)
      }.sorted { lhs, rhs in
        sort.precedes(lhs.path, rhs.path, lhs.modified, rhs.modified,
          lhs.added, rhs.added, lhs.index, rhs.index, priorities)
      }
      let pinned = rows.filter { priorities[$0.path] != nil }.map(\.node)
      var regular = rows.lazy.filter { priorities[$0.path] == nil }.map(\.node).makeIterator()
      var folderIterator = folders.makeIterator()
      // Preserve existing folder slots; only notes participate in the note sort.
      let siblings = nodes.compactMap { node -> NoteNode? in
        if node.isFolder { return folderIterator.next() }
        return priorities[relativePath(node.url)] == nil ? regular.next() : nil
      }
      return pinned + siblings
    }
    tree = arranged(filter(allNotes))
    if nativeLibraryRowsActive, let nav = nativeLibraryNavigation {
      tree = nav.visibleNotes(from: tree)
      count = tree.reduce(0) { $0 + $1.noteCount }
    }
    nativeLibraryNavigation?.refresh()
    searchStatus.stringValue =
      favoritesOnly ? "Избранное — \(count)" :
      query.isEmpty ? "" : (count == 0 ? "Ничего не найдено" : "Найдено заметок — \(count)")
    if nativeLibraryRowsActive, query.isEmpty, count == 0, indexQueue.operationCount == 0 {
      switch nativeLibraryNavigation?.scope {
      case .favorites?: searchStatus.stringValue = "Нет избранных заметок"
      case .recent?: searchStatus.stringValue = "Нет недавних заметок"
      case .sketches?: searchStatus.stringValue = "Пока нет набросков"
      default: searchStatus.stringValue = "Пока нет заметок"
      }
    }
    searchField.placeholderString = nativeLibraryRowsActive && nativeLibraryNavigation?.scope != .all ? "Поиск в списке" : "Поиск заметок"
    if !indexIssues.isEmpty {
      searchStatus.stringValue += " · Не прочитано: \(indexIssues.count)"
      searchStatus.toolTip = indexIssues.joined(separator: "\n")
    } else { searchStatus.toolTip = nil }
    loadingTree = true
    outline.reloadData()
    outline.expandItem(nil, expandChildren: true)
    if query.isEmpty && !favoritesOnly {
      let collapsed = Set(defaults.stringArray(forKey: "collapsedFolders") ?? [])
      for path in collapsed.sorted(by: { $0.count > $1.count }) {
        if let node = findNode(root.appendingPathComponent(path), in: tree) {
          outline.collapseItem(node)
        }
      }
    }
    let selection = IndexSet(
      (nativeLibraryRowsActive ? currentURL.map { [$0] } ?? [] : selectedURLs).compactMap { url in
        guard let node = findNode(url, in: tree) else { return nil }
        let row = outline.row(forItem: node)
        return row >= 0 ? row : nil
      })
    outline.selectRowIndexes(selection, byExtendingSelection: false)
    loadingTree = false
    nativeLibraryNavigation?.refreshLibraryChrome()
    if currentURL == nil, floatingWorkspace?.isEmptyDocumentScopeVisible == true {
      let hasDocuments = (0..<outline.numberOfRows).contains {
        (outline.item(atRow: $0) as? NoteNode)?.isFolder == false
      }
      let scope = nativeLibraryNavigation?.scope
      floatingWorkspace?.updateEmptyDocumentScope(filtered: !searchQuery.isEmpty ||
        (scope != nil && scope != .all && scope != .boards), hasVisibleDocuments: hasDocuments)
    }
    publishFavoriteNotes()
  }
  func outlineViewItemDidExpand(_ notification: Notification) {
    saveFolderExpansion(notification, collapsed: false)
    // AppKit may discard the descendant expansion of a collapsed parent when
    // the index reloads. Restore only descendants that the person did not
    // explicitly collapse, never persist temporary search expansion.
    guard nativeLibraryRowsActive, nativeLibraryNavigation?.usesFolderHierarchy == true,
      !loadingTree, searchQuery.isEmpty,
      let folder = notification.userInfo?["NSObject"] as? NoteNode, folder.isFolder
    else { return }
    loadingTree = true
    let collapsed = Set(defaults.stringArray(forKey: "collapsedFolders") ?? [])
    func restore(_ children: [NoteNode]) {
      for child in children where child.isFolder && !collapsed.contains(relativePath(child.url)) {
        outline.expandItem(child)
        restore(child.children)
      }
    }
    restore(folder.children)
    loadingTree = false
  }
  // A parent disclosure collapses its descendants internally. Only persist
  // the user's original folder action, not the incidental descendant events.
  private var hierarchyCollapsingFolder: NoteNode?
  func outlineViewItemWillCollapse(_ notification: Notification) {
    guard !loadingTree, searchQuery.isEmpty,
      nativeLibraryRowsActive, nativeLibraryNavigation?.usesFolderHierarchy == true,
      hierarchyCollapsingFolder == nil
    else { return }
    hierarchyCollapsingFolder = notification.userInfo?["NSObject"] as? NoteNode
  }
  func outlineViewItemDidCollapse(_ notification: Notification) {
    if let folder = hierarchyCollapsingFolder,
      let node = notification.userInfo?["NSObject"] as? NoteNode {
      guard folder === node else { return }
      hierarchyCollapsingFolder = nil
    }
    saveFolderExpansion(notification, collapsed: true)
  }
  func saveFolderExpansion(_ notification: Notification, collapsed: Bool) {
    guard !loadingTree, searchQuery.isEmpty,
      let node = notification.userInfo?["NSObject"] as? NoteNode
    else { return }
    var paths = Set(defaults.stringArray(forKey: "collapsedFolders") ?? [])
    if collapsed {
      paths.insert(relativePath(node.url))
    } else {
      paths.remove(relativePath(node.url))
    }
    defaults.set(Array(paths), forKey: "collapsedFolders")
  }
  func relativePath(_ url: URL) -> String {
    url == root ? "" : String(url.path.dropFirst(root.path.count + 1))
  }
  func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any)
    -> NSPasteboardWriting?
  {
    guard searchQuery.isEmpty, let node = item as? NoteNode else { return nil }
    let writer = NSPasteboardItem()
    writer.setString(node.url.path, forType: noteDragType)
    return writer
  }
  func draggedURL(_ info: NSDraggingInfo) -> URL? {
    guard info.draggingSource as? NSOutlineView === outline,
      let path = info.draggingPasteboard.string(forType: noteDragType)
    else { return nil }
    let url = URL(fileURLWithPath: path).standardizedFileURL
    return url.path.hasPrefix(root.path + "/") ? url : nil
  }
  func findNode(_ url: URL, in nodes: [NoteNode]) -> NoteNode? {
    for node in nodes {
      if node.url.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path { return node }
      if let found = findNode(url, in: node.children) { return found }
    }
    return nil
  }
  private var displayedTreeRoot: URL {
    if nativeLibraryRowsActive, case .folder(let path)? = nativeLibraryNavigation?.scope {
      return root.appendingPathComponent(path, isDirectory: true)
    }
    return root
  }
  private struct LibraryTreeDrop {
    let folder: NoteNode?
    let index: Int
    var directlyOnFolder: Bool { index == NSOutlineViewDropOnItemIndex }
  }

  /// In a standard hierarchical library the outline's proposed parent and
  /// child index describe the actual insertion level, not the dragged entry's
  /// previous folder. A left margin and the space below the list explicitly
  /// target the displayed root, even if its final row is a deeply nested note.
  private func nativeTreeDrop(_ info: NSDraggingInfo, item: Any?, index: Int) -> LibraryTreeDrop? {
    guard searchQuery.isEmpty else { return nil }
    let pointer = outline.convert(info.draggingLocation, from: nil)
    let afterLast = outline.numberOfRows == 0
      || pointer.y >= outline.rect(ofRow: outline.numberOfRows - 1).maxY
    if afterLast {
      return LibraryTreeDrop(folder: nil, index: tree.count)
    }
    if pointer.x >= 0, pointer.x < outline.indentationPerLevel {
      // The gutter is an explicit root target. Each candidate is a real
      // top-level insertion boundary, never a separator inside a child list.
      let candidates = tree.enumerated().compactMap { position, node -> (Int, CGFloat)? in
        let row = outline.row(forItem: node)
        return row < 0 ? nil : (position, outline.rect(ofRow: row).minY)
      } + [(tree.count, outline.rect(ofRow: outline.numberOfRows - 1).maxY)]
      if let nearest = candidates.min(by: { abs($0.1 - pointer.y) < abs($1.1 - pointer.y) }) {
        return LibraryTreeDrop(folder: nil, index: nearest.0)
      }
    }
    let folder = item as? NoteNode
    guard item == nil || folder?.isFolder == true else { return nil }
    if let folder {
      guard findNode(folder.url, in: tree) === folder else { return nil }
    }
    if index == NSOutlineViewDropOnItemIndex {
      // AppKit sometimes proposes a drop onto the empty background. Treat it
      // as root append, not as a folder or document.
      return LibraryTreeDrop(folder: folder, index: folder == nil ? tree.count : index)
    }
    guard index >= 0, index <= (folder?.children ?? tree).count else { return nil }
    return LibraryTreeDrop(folder: folder, index: index)
  }

  private func validNativeTreeDrop(source: URL, drop: LibraryTreeDrop) -> Bool {
    let parent = drop.folder?.url ?? displayedTreeRoot
    let resolvedRoot = root.resolvingSymlinksInPath().path
    let sourcePath = source.resolvingSymlinksInPath().path
    let parentPath = parent.resolvingSymlinksInPath().path
    guard sourcePath.hasPrefix(resolvedRoot + "/"),
      parentPath == resolvedRoot || parentPath.hasPrefix(resolvedRoot + "/"),
      sourcePath != parentPath, !parentPath.hasPrefix(sourcePath + "/"),
      findNode(source, in: allNotes) != nil,
      let sourceValues = try? source.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]),
      sourceValues.isSymbolicLink != true, sourceValues.isDirectory == true || sourceValues.isRegularFile == true,
      let parentValues = try? parent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
      parentValues.isDirectory == true, parentValues.isSymbolicLink != true
    else { return false }
    if source.deletingLastPathComponent().resolvingSymlinksInPath().path == parentPath {
      // A folder-center drop into its existing parent changes nothing. A
      // nonmanual sort owns the order and must not silently change treeOrder.
      guard !drop.directlyOnFolder, librarySortOrder == .manual,
        libraryPriorityPaths[relativePath(source)] == nil else { return false }
      let visible = drop.folder?.children ?? tree
      if let old = visible.firstIndex(where: { $0.url == source }),
        drop.index == old || drop.index == old + 1 { return false }
      return true
    }
    return !FileManager.default.fileExists(atPath: parent.appendingPathComponent(source.lastPathComponent).path)
  }

  private func showNativeTreeDrop(_ drop: LibraryTreeDrop) {
    outline.guide.isHidden = true
    outline.setDropItem(drop.folder, dropChildIndex: drop.index)
    guard !drop.directlyOnFolder else { return }  // native folder-row highlight
    let siblings = drop.folder?.children ?? tree
    let level = drop.folder.map { outline.level(forItem: $0) + 1 } ?? 0
    var y: CGFloat?
    if drop.index < siblings.count {
      let row = outline.row(forItem: siblings[drop.index])
      if row >= 0 { y = outline.rect(ofRow: row).minY }
    } else if let last = siblings.last {
      var row = outline.row(forItem: last)
      if row >= 0 {
        while row + 1 < outline.numberOfRows && outline.level(forRow: row + 1) > level { row += 1 }
        y = outline.rect(ofRow: row).maxY
      }
    } else if let folder = drop.folder {
      let row = outline.row(forItem: folder)
      if row >= 0 { y = outline.rect(ofRow: row).maxY }
    }
    if let y { outline.showGuide(at: y, indent: CGFloat(level + 1) * outline.indentationPerLevel) }
  }

  private func acceptNativeTreeDrop(_ info: NSDraggingInfo, item: Any?, index: Int) -> Bool {
    defer { outline.guide.isHidden = true }
    guard var source = draggedURL(info), let drop = nativeTreeDrop(info, item: item, index: index),
      validNativeTreeDrop(source: source, drop: drop) else { return false }
    let parent = drop.folder?.url ?? displayedTreeRoot
    let movingCurrentNote = currentURL == source
    if movingCurrentNote || currentURL.map({ $0.path.hasPrefix(source.path + "/") }) == true {
      guard canLeaveNote() else { return false }
      if movingCurrentNote, let savedURL = currentURL { source = savedURL }
    }
    guard validNativeTreeDrop(source: source, drop: drop) else { return false }
    let target = parent.appendingPathComponent(source.lastPathComponent)
    do {
      // Translate the visible sibling boundary using names (hidden boards
      // still occupy their original filesystem/manual-order slots).
      var ordered: [String]?
      if librarySortOrder == .manual {
        let siblings = try orderedNoteEntries(in: parent, root: root, order: customOrder).map(\.lastPathComponent)
        let visible = drop.folder?.children ?? tree
        var insertion = siblings.count
        if !drop.directlyOnFolder {
          if drop.index < visible.count, let anchor = siblings.firstIndex(of: visible[drop.index].url.lastPathComponent) {
            insertion = anchor
          } else if drop.index > 0, drop.index <= visible.count,
            let anchor = siblings.firstIndex(of: visible[drop.index - 1].url.lastPathComponent) {
            insertion = anchor + 1
          }
        }
        if source.deletingLastPathComponent().path == parent.path,
          let old = siblings.firstIndex(of: source.lastPathComponent), old < insertion { insertion -= 1 }
        var names = siblings.filter { $0 != source.lastPathComponent }
        names.insert(target.lastPathComponent, at: min(max(0, insertion), names.count))
        guard source != target || names != siblings else { return false }
        ordered = names
      }
      // The ordinary move path already preserves note IDs, canvas xattrs,
      // history, favorites, graph/calendar references and rolls back failures.
      if source != target { try moveEntry(source, to: target) }
      if let ordered {
        var order = customOrder
        order[relativePath(parent)] = ordered
        defaults.set(order, forKey: "treeOrder")
      }
      _ = applyMovedSnapshot(from: source, to: target)
      refreshTree()
      if let moved = findNode(target, in: tree) {
        let row = outline.row(forItem: moved)
        if row >= 0 {
          let rect = outline.rect(ofRow: row)
          info.animatesToDestination = true
          info.enumerateDraggingItems(options: [], for: outline, classes: [NSPasteboardItem.self], searchOptions: [:]) {
            item, _, _ in item.draggingFrame = rect
          }
        }
      }
      status.stringValue = source == target
        ? "Порядок сохранён"
        : "Перемещено в «\(parent == root ? "Без папки" : parent.lastPathComponent)»"
      return true
    } catch { showError(error.localizedDescription); return false }
  }

  func outlineView(
    _ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?,
    proposedChildIndex index: Int
  ) -> NSDragOperation {
    if nativeLibraryRowsActive {
      if nativeLibraryNavigation?.usesFolderHierarchy != true {
        return item == nil ? validateNativeLibraryDrop(info, childIndex: index) : []
      }
      guard let source = draggedURL(info), let drop = nativeTreeDrop(info, item: item, index: index),
        validNativeTreeDrop(source: source, drop: drop) else {
        outline.guide.isHidden = true
        return []
      }
      showNativeTreeDrop(drop)
      return .move
    }
    guard searchQuery.isEmpty, let source = draggedURL(info) else { return [] }
    if !NSEvent.modifierFlags.contains(.option) {
      if nativeLibraryRowsActive && librarySortOrder != .manual { return [] }
      let parentURL = source.deletingLastPathComponent()
      let parentNode = parentURL.path == displayedTreeRoot.path ? nil : findNode(parentURL, in: tree)
      let siblings = parentNode?.children ?? tree
      let pointer = outline.convert(info.draggingLocation, from: nil)
      var candidates: [(Int, CGFloat)] = []
      for (position, node) in siblings.enumerated() {
        let row = outline.row(forItem: node)
        if row >= 0 { candidates.append((position, outline.rect(ofRow: row).minY)) }
      }
      if let last = siblings.last {
        var row = outline.row(forItem: last)
        if row >= 0 {
          let level = outline.level(forRow: row)
          while row + 1 < outline.numberOfRows && outline.level(forRow: row + 1) > level {
            row += 1
          }
          candidates.append((siblings.count, outline.rect(ofRow: row).maxY))
        }
      }
      guard let nearest = candidates.min(by: { abs($0.1 - pointer.y) < abs($1.1 - pointer.y) })
      else { return [] }
      outline.setDropItem(parentNode, dropChildIndex: nearest.0)
      let level = parentNode.map { outline.level(forItem: $0) + 1 } ?? 0
      outline.showGuide(at: nearest.1, indent: CGFloat(level + 1) * outline.indentationPerLevel)
      return .move
    }
    outline.guide.isHidden = true
    let destinationNode = item as? NoteNode
    guard item == nil || destinationNode?.isFolder == true else { return [] }
    let parent = destinationNode?.url ?? displayedTreeRoot
    guard parent != source, !parent.path.hasPrefix(source.path + "/") else { return [] }
    return .move
  }
  func outlineView(
    _ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
    endedAt screenPoint: NSPoint, operation: NSDragOperation
  ) {
    outline.guide.isHidden = true
  }
  func outlineView(
    _ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
    willBeginAt screenPoint: NSPoint, forItems draggedItems: [Any]
  ) {
    session.animatesToStartingPositionsOnCancelOrFail = true
  }
  func outlineView(
    _ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int
  ) -> Bool {
    if nativeLibraryRowsActive {
      if nativeLibraryNavigation?.usesFolderHierarchy == true {
        return acceptNativeTreeDrop(info, item: item, index: index)
      }
      return item == nil && acceptNativeLibraryDrop(info, childIndex: index)
    }
    guard searchQuery.isEmpty, var source = draggedURL(info) else { return false }
    let parentNode = item as? NoteNode
    guard item == nil || parentNode?.isFolder == true else { return false }
    let parent = parentNode?.url ?? displayedTreeRoot
    guard NSEvent.modifierFlags.contains(.option) || parent.path == source.deletingLastPathComponent().path
    else { return false }
    if nativeLibraryRowsActive, !NSEvent.modifierFlags.contains(.option), librarySortOrder != .manual { return false }
    outline.guide.isHidden = true
    guard parent != source, !parent.path.hasPrefix(source.path + "/") else { return false }
    let movingCurrentNote = currentURL == source
    let containsCurrentNote = currentURL.map { $0.path.hasPrefix(source.path + "/") } ?? false
    if movingCurrentNote || containsCurrentNote {
      guard canLeaveNote() else { return false }
      if movingCurrentNote, let savedURL = currentURL { source = savedURL }
    }
    do {
      let oldParent = source.deletingLastPathComponent()
      let siblings = try orderedNoteEntries(in: parent, root: root, order: customOrder).map {
        $0.lastPathComponent
      }
      var insertion = index < 0 ? siblings.count : min(index, siblings.count)
      if nativeLibraryRowsActive, nativeLibraryNavigation?.usesFolderHierarchy == true, index >= 0 {
        let visible = parentNode?.children ?? tree
        if index < visible.count, let anchor = siblings.firstIndex(of: visible[index].url.lastPathComponent) {
          insertion = anchor
        } else if index > 0, index <= visible.count,
          let anchor = siblings.firstIndex(of: visible[index - 1].url.lastPathComponent) {
          insertion = anchor + 1
        } else {
          insertion = siblings.count
        }
      }
      if oldParent.path == parent.path, let oldIndex = siblings.firstIndex(of: source.lastPathComponent),
        oldIndex < insertion
      {
        insertion -= 1
      }
      var ordered = siblings.filter { $0 != source.lastPathComponent || oldParent.path != parent.path }
      let target = parent.appendingPathComponent(source.lastPathComponent)
      guard target == source || !FileManager.default.fileExists(atPath: target.path) else {
        showError("В этой папке уже есть файл или тема с таким названием. Перенос отменён.")
        return false
      }
      if source != target {
        try FileManager.default.moveItem(at: source, to: target)
        do { try NoteVersionHistory(root: root).remap(from: source, to: target) }
        catch {
          try FileManager.default.moveItem(at: target, to: source)
          throw error
        }
      }
      ordered.insert(target.lastPathComponent, at: min(max(0, insertion), ordered.count))
      var order = customOrder
      if oldParent.path != parent.path {
        order[relativePath(oldParent)] = (order[relativePath(oldParent)] ?? []).filter {
          $0 != source.lastPathComponent
        }
        let oldKey = relativePath(source)
        let newKey = relativePath(target)
        for key in Array(order.keys) where key == oldKey || key.hasPrefix(oldKey + "/") {
          order[newKey + key.dropFirst(oldKey.count)] = order.removeValue(forKey: key)
        }
      }
      order[relativePath(parent)] = ordered
      defaults.set(order, forKey: "treeOrder")
      remapColors(from: source, to: target)
      if let opened = currentURL, movingCurrentNote || containsCurrentNote {
        let suffix = String(opened.path.dropFirst(source.path.count))
        let movedURL = URL(fileURLWithPath: target.path + suffix)
        currentURL = movedURL
        let topic = relativePath(movedURL.deletingLastPathComponent())
        refreshTopics(select: topic)
        persistDraft()
      } else {
        refreshTopics(select: selectedTopicPath)
      }
      applyMovedSnapshot(from: source, to: target)
      refreshTree()
      if let movedNode = findNode(target, in: tree) {
        let row = outline.row(forItem: movedNode)
        if row >= 0 {
          let destinationRect = outline.rect(ofRow: row)
          info.animatesToDestination = true
          info.enumerateDraggingItems(
            options: [], for: outline, classes: [NSPasteboardItem.self], searchOptions: [:]
          ) { item, _, _ in
            item.draggingFrame = destinationRect
          }
        }
      }
      status.stringValue =
        source == target
        ? "Порядок сохранён"
        : "Перемещено в «\(parent == root ? "knota" : parent.lastPathComponent)»"
      return true
    } catch {
      showError(error.localizedDescription)
      return false
    }
  }
  func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
    guard let node = item as? NoteNode else { return 32 }
    if nativeLibraryRowsActive {
      if node.isFolder || (nativeLibraryNavigation?.usesFolderHierarchy == true && searchQuery.isEmpty) { return 32 }
      return nativeLibraryNoteRowHeight(node)
    }
    return node.snippet.isEmpty ? 32 : 76
  }
  func highlighted(_ text: String, font: NSFont, color: NSColor) -> NSAttributedString {
    let result = NSMutableAttributedString(
      string: text, attributes: [.font: font, .foregroundColor: color])
    if !searchQuery.isEmpty {
      let range = (text as NSString).range(
        of: searchQuery, options: [.caseInsensitive, .diacriticInsensitive])
      if range.location != NSNotFound {
        result.addAttributes(
          [
            .backgroundColor: NSColor.systemYellow.withAlphaComponent(0.3),
            .foregroundColor: NSColor.labelColor,
          ], range: range)
      }
    }
    return result
  }
  func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
    (item as? NoteNode)?.children.count ?? tree.count
  }
  func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
    ((item as? NoteNode)?.children ?? tree)[index]
  }
  func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
    (item as? NoteNode)?.isFolder == true
  }
  func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any)
    -> NSView?
  {
    guard let node = item as? NoteNode else { return nil }
    if nativeLibraryRowsActive {
      if node.isFolder || (nativeLibraryNavigation?.usesFolderHierarchy == true && searchQuery.isEmpty) {
        return nativeLibraryTreeRow(node)
      }
      return nativeLibraryNoteRow(node)
    }
    let cell = NSTableCellView()
    let field = NSTextField(
      labelWithString: node.isFolder
        ? node.url.lastPathComponent : node.url.deletingPathExtension().lastPathComponent)
    let tint = colorPalette.first { $0.1 == itemColors[relativePath(node.url)] }?.2
    let isRootNote = !node.isFolder
      && node.url.deletingLastPathComponent().resolvingSymlinksInPath().path
        == root.resolvingSymlinksInPath().path
    let excluded = !node.isFolder && groupingExclusions.contains(relativePath(node.url))
    let icon = NSImageView()
    icon.image = NSImage(
      systemSymbolName: excluded ? "hand.raised" : (node.isFolder ? "folder.fill" : (isRootNote ? "note.text" : "doc.text")),
      accessibilityDescription: excluded ? "Не группировать" : (node.isFolder ? "Папка" : (isRootNote ? "Заметка без папки" : "Заметка")))
    icon.contentTintColor = tint ?? (isCustomTheme ? GraphitePalette.accent : .secondaryLabelColor)
    icon.translatesAutoresizingMaskIntoConstraints = false
    cell.addSubview(icon)
    NSLayoutConstraint.activate([
      icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
      icon.widthAnchor.constraint(equalToConstant: 16),
      icon.heightAnchor.constraint(equalToConstant: 18),
      icon.topAnchor.constraint(equalTo: cell.topAnchor, constant: 7),
    ])
    field.attributedStringValue = highlighted(
      field.stringValue,
      font: .systemFont(ofSize: 13, weight: node.isFolder ? .semibold : .regular),
      color: tint ?? (isCustomTheme ? GraphitePalette.text : .labelColor))
    field.maximumNumberOfLines = 1
    field.lineBreakMode = .byTruncatingTail
    field.translatesAutoresizingMaskIntoConstraints = false
    cell.addSubview(field)
    cell.textField = field
    cell.toolTip = isRootNote ? "Без папки · \(node.url.lastPathComponent)" : node.url.lastPathComponent
    field.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6).isActive = true
    // The full-width clip has no scrollbar gutter; leave a small real gap
    // between row accessories and the overlay handle.
    let trailingAccessoryInset: CGFloat = 24
    if node.isFolder {
      let count = NSTextField(labelWithString: String(node.noteCount))
      count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
      count.textColor = .secondaryLabelColor
      count.alignment = .right
      count.toolTip = "Заметок в папке и подпапках — \(node.noteCount)"
      count.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(count)
      NSLayoutConstraint.activate([
        count.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -trailingAccessoryInset),
        count.centerYAnchor.constraint(equalTo: field.centerYAnchor),
        count.widthAnchor.constraint(greaterThanOrEqualToConstant: 20),
        field.trailingAnchor.constraint(equalTo: count.leadingAnchor, constant: -8),
      ])
    } else {
      let star = favoriteButton(for: node.url)
      star.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(star)
      NSLayoutConstraint.activate([
        star.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -trailingAccessoryInset),
        star.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        star.widthAnchor.constraint(equalToConstant: 24),
        field.trailingAnchor.constraint(equalTo: star.leadingAnchor, constant: -4),
      ])
    }
    if node.snippet.isEmpty {
      field.centerYAnchor.constraint(equalTo: cell.centerYAnchor).isActive = true
    } else {
      field.topAnchor.constraint(equalTo: cell.topAnchor, constant: 5).isActive = true
      let snippet = NSTextField(wrappingLabelWithString: node.snippet)
      snippet.attributedStringValue = highlighted(
        node.snippet, font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
      snippet.maximumNumberOfLines = 2
      snippet.lineBreakMode = .byTruncatingTail
      snippet.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(snippet)
      NSLayoutConstraint.activate([
        snippet.leadingAnchor.constraint(equalTo: field.leadingAnchor),
        snippet.trailingAnchor.constraint(equalTo: field.trailingAnchor),
        snippet.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 4),
        snippet.heightAnchor.constraint(equalToConstant: 30),
        snippet.bottomAnchor.constraint(lessThanOrEqualTo: cell.bottomAnchor, constant: -5),
      ])
      cell.toolTip = node.snippet
    }
    if excluded { cell.toolTip = "Не группировать · " + (cell.toolTip ?? node.url.lastPathComponent) }
    return cell
  }
  func seedRecentNotes() {
    guard defaults.object(forKey: "recentNotes") == nil else { return }
    func files(_ nodes: [NoteNode]) -> [URL] {
      nodes.flatMap { $0.isFolder ? files($0.children) : [$0.url] }
    }
    let recent = files(allNotes).sorted {
      let first =
        (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        ?? .distantPast
      let second =
        (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        ?? .distantPast
      return first > second
    }
    defaults.set(Array(recent.prefix(10)).map { relativePath($0) }, forKey: "recentNotes")
    rebuildRecentMenu()
  }
  func recordRecent(_ url: URL) {
    let key = relativePath(url)
    var history = defaults.stringArray(forKey: "recentNotes") ?? []
    history.removeAll { $0 == key }
    history.insert(key, at: 0)
    defaults.set(Array(history.prefix(10)), forKey: "recentNotes")
    rebuildRecentMenu()
  }
  func rebuildRecentMenu() {
    guard let menu = recentButton.menu else { return }
    menu.removeAllItems()
    menu.addItem(NSMenuItem(title: "Недавние ▾", action: nil, keyEquivalent: ""))
    let history = defaults.stringArray(forKey: "recentNotes") ?? []
    let valid = history.filter {
      FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path)
    }
    for path in valid {
      let url = root.appendingPathComponent(path)
      let name = url.deletingPathExtension().lastPathComponent
      let item = NSMenuItem(
        title: name + " — " + url.deletingLastPathComponent().lastPathComponent,
        action: #selector(openRecent(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = path
      item.toolTip = path
      menu.addItem(item)
    }
    if valid.isEmpty {
      let empty = NSMenuItem(
        title: "Здесь появятся открытые и сохранённые заметки", action: nil, keyEquivalent: "")
      empty.isEnabled = false
      menu.addItem(empty)
    }
  }
  @objc func openRecent(_ sender: NSMenuItem) {
    guard let path = sender.representedObject as? String else { return }
    openNote(root.appendingPathComponent(path))
  }
  func remapColors(from source: URL, to target: URL) {
    remapCalendarLinks(from: source, to: target)
    remapReminders(from: source, to: target)
    remapGroupingExclusions(from: source, to: target)
    nativeLibraryNavigation?.remapPaths(from: source, to: target)
    remapMapHistoryPaths(from: source, to: target)
    guard source != target else { return }
    var colors = itemColors
    let oldKey = relativePath(source)
    let newKey = relativePath(target)
    remapFavoritePaths(from: oldKey, to: newKey)
    for key in Array(colors.keys) where key == oldKey || key.hasPrefix(oldKey + "/") {
      colors[newKey + key.dropFirst(oldKey.count)] = colors.removeValue(forKey: key)
    }
    defaults.set(colors, forKey: "itemColors")
    var order = customOrder
    let oldParent = relativePath(source.deletingLastPathComponent())
    let newParent = relativePath(target.deletingLastPathComponent())
    if oldParent == newParent {
      order[oldParent] = order[oldParent]?.map {
        $0 == source.lastPathComponent ? target.lastPathComponent : $0
      }
    } else {
      order[oldParent] = order[oldParent]?.filter { $0 != source.lastPathComponent }
      if var siblings = order[newParent], !siblings.contains(target.lastPathComponent) {
        siblings.append(target.lastPathComponent)
        order[newParent] = siblings
      }
    }
    for key in Array(order.keys) where key == oldKey || key.hasPrefix(oldKey + "/") {
      order[newKey + key.dropFirst(oldKey.count)] = order.removeValue(forKey: key)
    }
    defaults.set(order, forKey: "treeOrder")
    let recent = defaults.stringArray(forKey: "recentNotes") ?? []
    defaults.set(
      recent.map { key in
        key == oldKey || key.hasPrefix(oldKey + "/") ? newKey + key.dropFirst(oldKey.count) : key
      }, forKey: "recentNotes")
    let collapsed = defaults.stringArray(forKey: "collapsedFolders") ?? []
    defaults.set(
      collapsed.map { key in
        key == oldKey || key.hasPrefix(oldKey + "/") ? newKey + key.dropFirst(oldKey.count) : key
      }, forKey: "collapsedFolders")
    rebuildRecentMenu()
  }
  func menuWillOpen(_ menu: NSMenu) {
    menuTracking = true
    hoverTimer?.invalidate()
    hoverTimer = nil
    pendingVisibility = nil
  }
  func menuDidClose(_ menu: NSMenu) { menuTracking = false }
  func menuNeedsUpdate(_ menu: NSMenu) {
    if menu === notesActionsMenu { updateNoteActionMenu(menu); return }
    if menu === insertionActionsMenu {
      if let item = menu.items.first(where: { $0.action == #selector(showNoteBoardFromMenu) }) {
        item.title = currentDocumentKind == .board ? "Открыть доску" : "Создать отдельную доску…"
      }
      return
    }
    if menu === recentButton.menu {
      rebuildRecentMenu()
      return
    }
    menu.removeAllItems()
    let row = outline.clickedRow >= 0 ? outline.clickedRow : outline.selectedRow
    let selected = row >= 0 ? outline.item(atRow: row) as? NoteNode : nil
    let contextNode = keyboardContextURL.map { url in
      findNode(url, in: allNotes)
        ?? NoteNode(
          url: url,
          isFolder: (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true)
    }
    guard let node = contextNode ?? selected else {
      return
    }
    let context = ["path": relativePath(node.url)]
    func add(_ title: String, _ action: Selector, _ symbol: String? = nil) {
      let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
      item.target = self
      item.representedObject = context
      if let symbol = symbol {
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
      }
      menu.addItem(item)
    }
    let heading = NSMenuItem(
      title: node.isFolder
        ? node.url.lastPathComponent : node.url.deletingPathExtension().lastPathComponent,
      action: nil, keyEquivalent: "")
    heading.isEnabled = false
    menu.addItem(heading)
    add(
      node.isFolder
        ? (outline.isItemExpanded(node) ? "Свернуть папку" : "Раскрыть папку") : "Открыть заметку",
      #selector(contextOpen(_:)), node.isFolder ? "folder" : "doc.text")
    add("Показать в Finder", #selector(contextReveal(_:)), "arrow.up.forward.app")
    menu.addItem(.separator())
    if node.isFolder {
      add("Новая заметка в этой папке", #selector(contextNewNote(_:)), "square.and.pencil")
      add("Новая подпапка…", #selector(contextNewFolder(_:)), "folder.badge.plus")
      menu.addItem(.separator())
    }
    if !node.isFolder {
      add("Не группировать", #selector(contextToggleGroupingExclusion(_:)), "hand.raised")
      menu.items.last?.state = groupingExclusions.contains(relativePath(node.url)) ? .on : .off
      menu.items.last?.toolTip = "Оставлять заметку на месте при автоматической группировке по смыслу"
      add(isFavorite(node.url) ? "Убрать из избранного" : "В избранное", #selector(contextFavorite(_:)), "star")
      let pinned = pinnedNotePaths.contains(relativePath(node.url))
      add(pinned ? "Открепить заметку" : "Закрепить заметку", #selector(contextPinNote(_:)), pinned ? "pin.slash" : "pin")
      addContextGraphMenu(for: node.url, to: menu)
      add("Напомнить…", #selector(contextReminder(_:)), "bell")
      if reminderRecords[relativePath(node.url)] != nil {
        add("Отменить напоминание", #selector(contextCancelReminder(_:)), "bell.slash")
      }
      menu.addItem(.separator())
    }
    add("Переименовать…", #selector(contextRename(_:)), "pencil")
    add("Создать копию", #selector(contextDuplicate(_:)), "plus.square.on.square")
    let move = NSMenuItem(title: "Переместить в…", action: nil, keyEquivalent: "")
    move.image = NSImage(
      systemSymbolName: "folder.badge.arrow.forward", accessibilityDescription: nil)
    let destinations = NSMenu()
    func folders(_ nodes: [NoteNode]) -> [URL] {
      nodes.filter { $0.isFolder }.flatMap { [$0.url] + folders($0.children) }
    }
    let targets = [root] + folders(allNotes)
    for target in targets
    where target != node.url && !target.path.hasPrefix(node.url.path + "/")
      && target != node.url.deletingLastPathComponent()
    {
      let item = NSMenuItem(
        title: target == root ? "Без папки" : relativePath(target),
        action: #selector(contextMove(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = [
        "path": relativePath(node.url), "destination": relativePath(target),
      ]
      destinations.addItem(item)
    }
    move.submenu = destinations
    move.isEnabled = !destinations.items.isEmpty
    menu.addItem(move)
    let colorItem = NSMenuItem(title: "Цвет", action: nil, keyEquivalent: "")
    colorItem.image = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: nil)
    let colors = NSMenu()
    for (name, value, color) in colorPalette {
      let item = NSMenuItem(title: name, action: #selector(setItemColor(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = ["path": relativePath(node.url), "color": value]
      item.state = itemColors[relativePath(node.url)] == value ? .on : .off
      item.image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
        color.setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
        return true
      }
      colors.addItem(item)
    }
    colors.addItem(.separator())
    let reset = NSMenuItem(
      title: "Без цвета", action: #selector(setItemColor(_:)), keyEquivalent: "")
    reset.target = self
    reset.representedObject = ["path": relativePath(node.url), "color": ""]
    reset.state = itemColors[relativePath(node.url)] == nil ? .on : .off
    colors.addItem(reset)
    colorItem.submenu = colors
    menu.addItem(colorItem)
    menu.addItem(.separator())
    add("Переместить в Корзину…", #selector(contextTrash(_:)), "trash")
  }
  func contextURL(_ sender: NSMenuItem) -> URL? {
    guard let info = sender.representedObject as? [String: String], let path = info["path"] else {
      return nil
    }
    let url = root.appendingPathComponent(path).standardizedFileURL
    guard url.path.hasPrefix(root.path + "/"), FileManager.default.fileExists(atPath: url.path)
    else { return nil }
    return url
  }
  func preparedContextURL(_ sender: NSMenuItem) -> URL? {
    guard let source = contextURL(sender) else { return nil }
    let wasCurrent = source == currentURL
    let containsCurrent = currentURL.map { $0.path.hasPrefix(source.path + "/") } ?? false
    if wasCurrent || containsCurrent {
      guard canLeaveNote() else { return nil }
      return wasCurrent ? currentURL : source
    }
    return source
  }
  func validEntryName(_ name: String) -> Bool {
    !name.isEmpty && !name.hasPrefix(".") && !name.lowercased().hasSuffix(".app")
      && name.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\n\r\0")) == nil
      && name.utf8.count <= 200
  }
  func askName(title: String, initial: String) -> String? {
    let alert = NSAlert()
    alert.messageText = title
    let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 330, height: 26))
    input.stringValue = initial
    alert.accessoryView = input
    alert.addButton(withTitle: "Сохранить")
    alert.addButton(withTitle: "Отмена")
    alert.window.initialFirstResponder = input
    guard alert.runModal() == .alertFirstButtonReturn else { return nil }
    let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard validEntryName(name) else {
      showError(
        "Сократи название и убери слеши, двоеточия и переносы строк. Оно не должно начинаться с точки или заканчиваться на .app."
      )
      return nil
    }
    return name
  }
  @objc func contextOpen(_ sender: NSMenuItem) {
    guard let url = contextURL(sender) else { return }
    if let node = findNode(url, in: tree), node.isFolder {
      if outline.isItemExpanded(node) {
        outline.collapseItem(node)
      } else {
        outline.expandItem(node)
      }
    } else {
      openNote(url)
    }
  }
  @objc func contextReveal(_ sender: NSMenuItem) {
    guard let url = contextURL(sender) else { return }
    NSWorkspace.shared.activateFileViewerSelecting([url])
  }
  @objc func contextNewNote(_ sender: NSMenuItem) {
    guard let folder = contextURL(sender) else { return }
    newNote()
    guard !dirty, currentURL == nil else { return }
    refreshTopics(select: relativePath(folder))
    persistDraft()
    window.makeFirstResponder(titleField)
  }
  @objc func contextNewFolder(_ sender: NSMenuItem) {
    guard let parent = contextURL(sender), let name = askName(title: "Новая подпапка", initial: "")
    else { return }
    let target = parent.appendingPathComponent(name)
    guard !FileManager.default.fileExists(atPath: target.path) else {
      showError("Папка с таким названием уже существует.")
      return
    }
    do {
      try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
      refreshAfterFileOperation()
    } catch { showError(error.localizedDescription) }
  }
  @objc func contextRename(_ sender: NSMenuItem) {
    guard let source = preparedContextURL(sender) else { return }
    let isFolder = (try? source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    let initial =
      isFolder ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
    guard
      let name = askName(title: isFolder ? "Название папки" : "Название заметки", initial: initial)
    else { return }
    let filename = isFolder ? name : name + "." + source.pathExtension
    let target = source.deletingLastPathComponent().appendingPathComponent(filename)
    do { try moveEntry(source, to: target, newTitle: isFolder ? nil : name) } catch {
      showError(error.localizedDescription)
    }
  }
  @objc func contextMove(_ sender: NSMenuItem) {
    guard let source = preparedContextURL(sender),
      let info = sender.representedObject as? [String: String], let path = info["destination"]
    else { return }
    let parent = path.isEmpty ? root : root.appendingPathComponent(path)
    do { try moveEntry(source, to: parent.appendingPathComponent(source.lastPathComponent)) } catch
    { showError(error.localizedDescription) }
  }
  func contentWithTitle(_ title: String, content: String) -> String {
    var lines = content.components(separatedBy: "\n")
    if NoteMetadata.hasHeader(lines) { lines[0] = title }
    return lines.joined(separator: "\n")
  }
  func moveEntry(_ source: URL, to target: URL, newTitle: String? = nil) throws {
    guard source != target else { return }
    let oldFileIdentity = (try? source.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject
    guard target.path.hasPrefix(root.path + "/"), !target.path.hasPrefix(source.path + "/") else {
      throw CocoaError(.fileWriteInvalidFileName)
    }
    let targetExists = FileManager.default.fileExists(atPath: target.path)
    if targetExists {
      let sourceID =
        try source.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        as? NSObject
      let targetID =
        try target.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        as? NSObject
      guard let sourceID = sourceID, let targetID = targetID, sourceID.isEqual(targetID) else {
        throw CocoaError(.fileWriteFileExists)
      }
    }
    let originalContent = try newTitle.map { _ in try String(contentsOf: source, encoding: .utf8) }
    let renamedContent = originalContent.flatMap { content in newTitle.map { contentWithTitle($0, content: content) } }
    if targetExists {
      let temporary = source.deletingLastPathComponent().appendingPathComponent(
        ".rename-" + UUID().uuidString)
      try FileManager.default.moveItem(at: source, to: temporary)
      do { try FileManager.default.moveItem(at: temporary, to: target) } catch {
        try FileManager.default.moveItem(at: temporary, to: source)
        throw error
      }
    } else {
      try FileManager.default.moveItem(at: source, to: target)
    }
    var rewritten = false
    do {
      if let content = renamedContent, let baseline = originalContent, content != baseline {
        try SafeNoteWrite.replace(target, expected: baseline, content: content, root: root)
        rewritten = true
      }
      try NoteVersionHistory(root: root).remap(from: source, to: target)
    } catch {
      let operationError = error
      // Only remap preferences after both the file and its history succeeded.
      // Keep externally edited content safe rather than rewriting the wrong version.
      do {
        if rewritten, let content = renamedContent, let baseline = originalContent {
          try SafeNoteWrite.replace(target, expected: content, content: baseline, root: root)
        }
        if targetExists {
          let temporary = source.deletingLastPathComponent().appendingPathComponent(".rename-" + UUID().uuidString)
          try FileManager.default.moveItem(at: target, to: temporary)
          do { try FileManager.default.moveItem(at: temporary, to: source) }
          catch { try? FileManager.default.moveItem(at: temporary, to: target); throw error }
        } else {
          try FileManager.default.moveItem(at: target, to: source)
        }
      } catch {
        throw NSError(domain: "SimpleNotes.Move", code: 1, userInfo: [
          NSLocalizedDescriptionKey: "Не удалось завершить перенос или вернуть файл. Проверь «\(source.lastPathComponent)» и «\(target.lastPathComponent)» в Finder. \(operationError.localizedDescription); \(error.localizedDescription)"
        ])
      }
      throw operationError
    }
    if rewritten {
      remapMapHistoryAfterKnownWrite(from: source, to: target,
        previousIdentity: oldFileIdentity, id: renamedContent.flatMap { try? NoteLinkIdentity.read(from: $0) })
    }
    remapColors(from: source, to: target)
    if let opened = currentURL, opened == source || opened.path.hasPrefix(source.path + "/") {
      let suffix = String(opened.path.dropFirst(source.path.count))
      currentURL = URL(fileURLWithPath: target.path + suffix)
      let openedURL = currentURL!
      let content = try String(contentsOf: openedURL, encoding: .utf8)
      loadNote(content, url: openedURL)
      dirty = false
      persistDraft()
      if mode.selectedSegment == 1 { renderMarkdown() }
    } else {
      let selected = selectedTopicPath
      if selected == relativePath(source) || selected.hasPrefix(relativePath(source) + "/") {
        refreshTopics(select: relativePath(target) + selected.dropFirst(relativePath(source).count))
        persistDraft()
      }
    }
    refreshAfterFileOperation()
    status.stringValue = "Сохранено: " + target.lastPathComponent
  }
  @objc func contextDuplicate(_ sender: NSMenuItem) {
    guard let source = preparedContextURL(sender) else { return }
    do {
      let copy = try duplicateEntry(source)
      refreshAfterFileOperation()
      status.stringValue = "Создана копия — " + copy.deletingPathExtension().lastPathComponent
    } catch { showError(error.localizedDescription) }
  }
  func duplicateEntry(_ source: URL) throws -> URL {
    let isFolder = (try? source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    let stem =
      isFolder ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
    var number = 1
    var target: URL
    let stageName = ".simplenotes-copy-" + UUID().uuidString + (isFolder ? "" : "." + source.pathExtension)
    let stage = source.deletingLastPathComponent().appendingPathComponent(stageName, isDirectory: isFolder)
    defer { try? FileManager.default.removeItem(at: stage) }
    try FileManager.default.copyItem(at: source, to: stage)
    // The staged copy has no live identities before it is visible to the
    // index. Its authored links continue to refer to their original targets.
    try NoteLinkIdentity.clearCopiedNotes(at: stage, root: root)
    try FreeCanvasStore(root: root).cloneTree(from: source, to: stage)
    let copiedCanvasID = isFolder ? nil : try FreeCanvasStore.id(for: stage)
    while true {
      let name = stem + " — копия" + (number == 1 ? "" : " (\(number))")
      target = source.deletingLastPathComponent().appendingPathComponent(
        isFolder ? name : name + "." + source.pathExtension)
      if !isFolder {
        let content = try String(contentsOf: stage, encoding: .utf8)
        try Data(contentWithTitle(name, content: content).utf8).write(to: stage, options: .atomic)
        // Data.atomic can replace the inode: restore the distinct clone ID,
        // never the original, after modifying its title.
        if let copiedCanvasID { try FreeCanvasStore.setID(copiedCanvasID, on: stage) }
      }
      do {
        try SafeNoteWrite.moveExclusively(stage, to: target)
        break
      } catch let error as NSError
        where error.domain == NSPOSIXErrorDomain && error.code == Int(EEXIST) { number += 1 }
    }
    let sourceKey = relativePath(source)
    let targetKey = relativePath(target)
    var colors = itemColors
    for (key, value) in itemColors where key == sourceKey || key.hasPrefix(sourceKey + "/") {
      colors[targetKey + key.dropFirst(sourceKey.count)] = value
    }
    defaults.set(colors, forKey: "itemColors")
    var order = customOrder
    for (key, value) in customOrder where key == sourceKey || key.hasPrefix(sourceKey + "/") {
      order[targetKey + key.dropFirst(sourceKey.count)] = value
    }
    let parentKey = relativePath(source.deletingLastPathComponent())
    var siblings =
      (try orderedNoteEntries(
        in: source.deletingLastPathComponent(), root: root, order: customOrder)).map {
        $0.lastPathComponent
      }.filter { $0 != target.lastPathComponent }
    let index = siblings.firstIndex(of: source.lastPathComponent).map { $0 + 1 } ?? siblings.count
    siblings.insert(target.lastPathComponent, at: index)
    order[parentKey] = siblings
    defaults.set(order, forKey: "treeOrder")
    return target
  }
  @objc func contextTrash(_ sender: NSMenuItem) {
    guard let source = contextURL(sender) else { return }
    trashLibraryEntry(source, confirm: true)
  }

  /// All menu, shortcut and drag routes share this transaction. Never clear
  /// editor state, cancel writes, prune history or change preferences until
  /// the filesystem move succeeds.
  @discardableResult
  func trashLibraryEntry(_ source: URL, confirm: Bool) -> Bool {
    func busy() -> Bool {
      guard saveInProgress else { return false }
      status.stringValue = "Дождись завершения сохранения…"
      return true
    }
    func safeSource(_ url: URL) -> Bool {
      let path = url.standardizedFileURL.resolvingSymlinksInPath().path
      guard path.hasPrefix(root.standardizedFileURL.resolvingSymlinksInPath().path + "/"),
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]),
        values.isSymbolicLink != true
      else { return false }
      return values.isDirectory == true || (values.isRegularFile == true && NoteLinkIdentity.containedRegularNote(url, root: root))
    }
    guard !busy(), safeSource(source) else { return false }
    let originalRoot = root
    let originalTarget = source.standardizedFileURL
    guard let originalIdentity = (try? originalTarget.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject else {
      status.stringValue = "Не удалось проверить идентичность файла. Перемещение отменено."
      return false
    }
    func sameConfirmedFile(_ url: URL, permitKnownSave: Bool) -> Bool {
      guard root == originalRoot, safeSource(url) else { return false }
      guard let current = (try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject else { return false }
      if url.standardizedFileURL == originalTarget && originalIdentity.isEqual(current) { return true }
      guard permitKnownSave, let known = lastMapHistoryKnownWrite,
        known.source == originalTarget, known.destination == url.standardizedFileURL,
        known.previousIdentity.isEqual(originalIdentity), known.newIdentity.isEqual(current)
      else { return false }
      return true
    }
    var target = originalTarget
    func contains(_ url: URL, in entry: URL) -> Bool {
      let path = url.standardizedFileURL.path, base = entry.standardizedFileURL.path
      return path == base || path.hasPrefix(base + "/")
    }
    let previousURL = currentURL?.standardizedFileURL
    let previousIdentity = previousURL.flatMap {
      (try? $0.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject
    }
    func sameCurrentDocument(permitKnownSave: Bool) -> Bool {
      let current = currentURL?.standardizedFileURL
      if current == previousURL { return true }
      guard permitKnownSave, let previousURL, let current, let previousIdentity,
        let known = lastMapHistoryKnownWrite, known.source == previousURL, known.destination == current,
        known.previousIdentity.isEqual(previousIdentity),
        let identity = (try? current.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject,
        known.newIdentity.isEqual(identity)
      else { return false }
      return true
    }
    let previousKind = currentDocumentKind
    let previousReading = mode.selectedSegment == 1
    let wasCurrent = previousURL == target
    let affectedBefore = previousURL.map { contains($0, in: target) } ?? false
    let neighborRows: [URL] = (0..<outline.numberOfRows).compactMap { row in
      guard let node = outline.item(atRow: row) as? NoteNode, !node.isFolder else { return nil }
      return node.url.standardizedFileURL
    }
    let neighborCandidates: [URL]
    if let previousURL, let position = neighborRows.firstIndex(of: previousURL) {
      neighborCandidates = Array(neighborRows[..<position].reversed()) + Array(neighborRows[(position + 1)...])
    } else {
      neighborCandidates = neighborRows
    }
    let alert = NSAlert()
    alert.messageText = "Переместить «\(target.lastPathComponent)» в Корзину?"
    let isFolder = (try? target.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    let isBoard = !isFolder && ((try? String(contentsOf: target, encoding: .utf8)).map(NoteLinkIdentity.documentKind(from:)) == .board)
    alert.informativeText = isFolder
      ? "Папка будет перемещена вместе со всеми записями. Восстановить их можно из Корзины."
      : (isBoard ? "Доску можно будет восстановить из Корзины." : "Заметку можно будет восстановить из Корзины.")
    alert.addButton(withTitle: "В Корзину")
    alert.addButton(withTitle: "Отмена")
    guard !confirm || alert.runModal() == .alertFirstButtonReturn else { return false }
    // A modal runs the main loop, so an asynchronous mini-note write may have
    // started after the first check. Refuse rather than race a captured path.
    guard !busy(), sameCurrentDocument(permitKnownSave: false), sameConfirmedFile(target, permitKnownSave: false) else {
      if !saveInProgress { status.stringValue = "Файл изменился. Повтори перемещение в Корзину." }
      return false
    }
    if affectedBefore {
      guard canLeaveNote(), !busy() else { return false }
      // A deliberately saved current note may have been renamed by saveCurrent.
      if wasCurrent, let saved = currentURL { target = saved.standardizedFileURL }
      // Finish and flush actual canvas work while the document still exists.
      // A failed sidecar write blocks trash and keeps the editor/canvas intact.
      guard floatingWorkspace?.flushPendingCanvases() != false else { return false }
    }
    guard !busy(), sameCurrentDocument(permitKnownSave: affectedBefore), sameConfirmedFile(target, permitKnownSave: wasCurrent) else {
      if !saveInProgress { status.stringValue = "Файл изменился. Повтори перемещение в Корзину." }
      return false
    }
    let removedIDs = Set((try? allDocumentIdentities(in: target)) ?? [])
    do { try moveLibraryItemToTrash(target) }
    catch { showError(error.localizedDescription); return false }
    let affected = currentURL.map { contains($0, in: target) } ?? false

    // Invalidate all delayed editor writes immediately, before any preference
    // or index refresh can call back into the live editor.
    if affected { clearEditorAfterTrash() }
    removeEntryPreferences(target)
    mapBackHistory.removeAll { contains($0.path, in: target) || $0.id.map(removedIDs.contains) == true }
    mapForwardHistory.removeAll { contains($0.path, in: target) || $0.id.map(removedIDs.contains) == true }
    if let change = lastMapHistoryKnownWrite,
      contains(change.source, in: target) || contains(change.destination, in: target) { lastMapHistoryKnownWrite = nil }
    previewReadingPositions = previewReadingPositions.filter {
      !contains(URL(fileURLWithPath: $0.key), in: target)
    }
    recentMaterialIDs = recentMaterialIDs.filter { !contains($0.value, in: target) && !removedIDs.contains($0.key) }
    // Do not display a trashed row during the asynchronous index scan.
    pruneTrashedIndex(target)
    refreshTopics(select: selectedTopicPath)
    applySearch()
    refreshTree()

    if affected {
      // The captured displayed order is preferred to an arbitrary filesystem
      // scan; a previous history entry must still resolve freshly and belong
      // to the current scope/filter. Missing, ambiguous and deleted IDs skip.
      func inScope(_ url: URL) -> Bool { findNode(url, in: tree)?.isFolder == false }
      let fresh = try? freshMaterialIdentities(library: root)
      var openedReplacement = false
      isMapNavigation = true
      defer { isMapNavigation = false; floatingWorkspace?.syncBottomMap() }
      for index in mapBackHistory.indices.reversed() {
        let entry = mapBackHistory[index]
        guard let url = resolveMapHistoryEntry(entry, freshIdentities: fresh),
          !contains(url, in: target), inScope(url), (try? String(contentsOf: url, encoding: .utf8)) != nil
        else { continue }
        prepareMapHistoryPresentation(entry, target: url)
        openNote(url)
        if currentURL?.standardizedFileURL == url.standardizedFileURL {
          mapBackHistory.removeSubrange(index...)
          restoreMapHistoryPresentation(entry)
          openedReplacement = true
          break
        }
        pendingMapReadingPosition = nil
      }
      if !openedReplacement {
        for url in neighborCandidates where !contains(url, in: target) && inScope(url) {
          guard NoteLinkIdentity.containedRegularNote(url, root: root),
            (try? String(contentsOf: url, encoding: .utf8)) != nil else { continue }
          openNote(url)
          if currentURL?.standardizedFileURL == url.standardizedFileURL {
            if currentDocumentKind != .board { setNoteReading(previousReading) }
            openedReplacement = true; break
          }
        }
      }
      if !openedReplacement {
        if previousKind == .board || nativeLibraryNavigation?.scope == .boards {
          floatingWorkspace?.showEmptyBoardScope(filtered: !searchQuery.isEmpty)
        } else {
          floatingWorkspace?.showEmptyNoteScope(filtered: !searchQuery.isEmpty || nativeLibraryNavigation?.scope != .all)
        }
        synchronizeLibrarySelection()
      }
    }
    connectionsMapController?.refreshResolvedNotes()
    floatingWorkspace?.syncBottomMap()
    persistDraft()
    status.stringValue = "Перемещено в Корзину"
    return true
  }

  private func allDocumentIdentities(in entry: URL) throws -> [UUID] {
    let values = try entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard values.isSymbolicLink != true else { return [] }
    if values.isDirectory == true {
      return try orderedNoteEntries(in: entry, root: root, order: [:]).flatMap { (try? allDocumentIdentities(in: $0)) ?? [] }
    }
    guard NoteLinkIdentity.containedRegularNote(entry, root: root),
      let raw = try? String(contentsOf: entry, encoding: .utf8) else { return [] }
    do { return try NoteLinkIdentity.read(from: raw).map { [$0] } ?? [] }
    catch {
      // Invalid, conflicting terminal markers cannot be reused as a history
      // address. Ignore ordinary examples that the strict parser treats as text.
      return Array(NoteLinkIdentity.conflictingIDs(in: raw))
    }
  }

  private func pruneTrashedIndex(_ entry: URL) {
    let path = entry.standardizedFileURL.path
    func removed(_ url: URL) -> Bool {
      let value = url.standardizedFileURL.path
      return value == path || value.hasPrefix(path + "/")
    }
    func prune(_ nodes: [NoteNode]) -> [NoteNode] {
      nodes.compactMap { node in
        if removed(node.url) { return nil }
        guard node.isFolder else { return node }
        return NoteNode(url: node.url, children: prune(node.children), isFolder: true)
      }
    }
    allNotes = prune(allNotes)
    noteBodyCache = noteBodyCache.filter { !removed($0.key) }
  }

  private func clearEditorAfterTrash() {
    quickSaveTimer?.invalidate(); quickSaveTimer = nil
    saveFeedbackWork?.cancel(); saveFeedbackWork = nil
    pendingInternalNoteLink = nil; savedNoteToReveal = nil
    requestedLegacyBoardSeparationRoot = nil
    pendingMapReadingPosition = nil
    preparePreviewForNoteSwitch()
    // Suppress a delayed "show saved canvas" dispatch for the removed URL.
    installingNoteSelection = true
    currentURL = nil
    installingNoteSelection = false
    loadedContent = nil; draftBoardOnly = false; noteDate = ""
    dirty = false; quickAutomaticTitle = false; quickTopicChanged = false
    titleField.stringValue = ""; editor.string = ""
    editor.undoManager?.removeAllActions()
    leaveReadingFocus()
    floatingWorkspace?.closeCanvas()
    mode.selectedSegment = 0
    changeMode()
    finishPreviewLoading()
    persistDraft()
  }

  func removeEntryPreferences(_ source: URL) {
    nativeLibraryNavigation?.remapPaths(from: source, to: nil)
    removeCalendarLinks(in: source)
    cancelReminders(in: source)
    let excludedPath = relativePath(source)
    remapFavoritePaths(from: excludedPath, to: nil)
    defaults.set(groupingExclusions.filter { $0 != excludedPath && !$0.hasPrefix(excludedPath + "/") }.sorted(), forKey: "groupingExclusions")
    let path = relativePath(source)
    func belongs(_ key: String) -> Bool { key == path || key.hasPrefix(path + "/") }
    defaults.set(itemColors.filter { !belongs($0.key) }, forKey: "itemColors")
    defaults.set(
      (defaults.stringArray(forKey: "recentNotes") ?? []).filter { !belongs($0) },
      forKey: "recentNotes")
    defaults.set(
      (defaults.stringArray(forKey: "collapsedFolders") ?? []).filter { !belongs($0) },
      forKey: "collapsedFolders")
    var order = customOrder.filter { !belongs($0.key) }
    let parent = relativePath(source.deletingLastPathComponent())
    order[parent] = order[parent]?.filter { $0 != source.lastPathComponent }
    defaults.set(order, forKey: "treeOrder")
    rebuildRecentMenu()
  }
  func refreshAfterFileOperation() {
    refreshTopics(select: selectedTopicPath)
    refreshTree()
  }
  @objc func setItemColor(_ sender: NSMenuItem) {
    guard let info = sender.representedObject as? [String: String], let path = info["path"] else {
      return
    }
    var colors = itemColors
    colors[path] = info["color"] == "" ? nil : info["color"]
    defaults.set(colors, forKey: "itemColors")
    applySearch()
  }
  func canLeaveNote() -> Bool {
    floatingWorkspace?.canvasBoard?.finishEditing()
    guard !saveInProgress else { status.stringValue = "Дождись завершения сохранения…"; return false }
    guard dirty else { return true }
    let alert = NSAlert()
    alert.messageText = "Сохранить изменения?"
    alert.addButton(withTitle: "Сохранить")
    alert.addButton(withTitle: "Отмена")
    alert.addButton(withTitle: "Не сохранять")
    switch alert.runModal() {
    case .alertFirstButtonReturn: return saveCurrent()
    case .alertThirdButtonReturn: return true
    default: return false
    }
  }
  @objc func openClickedNote() {
    let event = NSApp.currentEvent
    // AppKit owns the disclosure control: a click on its triangle must not
    // toggle twice. Ordinary row actions are delivered after mouse tracking,
    // so dragging a folder keeps the existing native drag behavior.
    let point = event.flatMap { event -> NSPoint? in
      guard event.type == .leftMouseDown || event.type == .leftMouseUp else { return nil }
      return outline.convert(event.locationInWindow, from: nil)
    }
    activateLibraryRow(outline.clickedRow, disclosurePoint: point)
  }

  func activateLibraryRow(_ row: Int, disclosurePoint: NSPoint? = nil) {
    guard !loadingTree, row >= 0,
      let node = outline.item(atRow: row) as? NoteNode else { return }
    guard node.isFolder else { openNote(node.url); return }
    guard nativeLibraryRowsActive else { return }
    if let point = disclosurePoint, outline.frameOfOutlineCell(atRow: row).contains(point) { return }
    if outline.isItemExpanded(node) { outline.collapseItem(node) }
    else { outline.expandItem(node) }
    // Expansion is navigation, not selection of a different document. Keep
    // the open note highlighted if it is still visible; don't scroll the list.
    if let url = currentURL, let current = findNode(url, in: tree), outline.row(forItem: current) >= 0 {
      outline.selectRowIndexes(IndexSet(integer: outline.row(forItem: current)), byExtendingSelection: false)
    } else { outline.deselectAll(nil) }
  }

  @objc func openSelection() {
    guard !loadingTree, outline.selectedRow >= 0,
      let node = outline.item(atRow: outline.selectedRow) as? NoteNode
    else { return }
    if node.isFolder {
      if outline.isItemExpanded(node) {
        outline.collapseItem(node)
      } else {
        outline.expandItem(node)
      }
      return
    }
    openNote(node.url)
  }
  func openNote(_ url: URL) {
    let previousMapEntry = !isMapNavigation ? mapNavigationEntry() : nil
    defer {
      synchronizeLibrarySelection()
      if let previousMapEntry, currentURL?.standardizedFileURL == url.standardizedFileURL {
        recordMapTransition(from: previousMapEntry)
        floatingWorkspace?.syncBottomMap()
      }
    }
    if url == currentURL, loadedContent != nil {
      floatingWorkspace?.hideEmptyDocumentScope()
      alignDocumentScopeToCurrentNote()
      showWorkArea()
      leaveReadingFocus()
      floatingWorkspace?.recordActiveNote()
      refreshOpenNoteFromDisk(force: true)
      recordRecent(url)
      revealSearchMatch()
      return
    }
    guard canLeaveNote() else { return }
    do {
      let content = try String(contentsOf: url, encoding: .utf8)
      floatingWorkspace?.hideEmptyDocumentScope()
      showWorkArea()
      leaveReadingFocus()
      loadNote(content, url: url)
      alignDocumentScopeToCurrentNote()
      recordRecent(url)
      dirty = false
      persistDraft()
      revealSearchMatch()
    } catch { showError(error.localizedDescription) }
  }
  private func alignDocumentScopeToCurrentNote() {
    guard let navigation = nativeLibraryNavigation else { return }
    if currentDocumentKind == .board {
      switch navigation.scope {
      case .all, .folder, .sketches: navigation.selectScope(.boards)
      default: break
      }
    } else if navigation.scope == .boards {
      navigation.selectScope(.all)
    }
  }
  func synchronizeLibrarySelection() {
    guard nativeLibraryRowsActive, !loadingTree else { return }
    if nativeLibraryNavigation?.scope == .recent { applySearch(); return }
    loadingTree = true
    defer { loadingTree = false }
    if let url = currentURL, let node = findNode(url, in: tree), outline.row(forItem: node) >= 0 {
      let row = outline.row(forItem: node)
      outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
      outline.scrollRowToVisible(row)
    } else { outline.deselectAll(nil) }
  }
  func revealSearchMatch() {
    guard !isMapNavigation, !isBoardWorkspaceActive, !searchQuery.isEmpty else { return }
    let range = (editor.string as NSString).range(
      of: searchQuery, options: [.caseInsensitive, .diacriticInsensitive])
    guard range.location != NSNotFound else { return }
    if floatingWorkspace?.canvasBoard != nil { floatingWorkspace?.showRegularNote() }
    mode.selectedSegment = 0
    changeMode()
    editor.setSelectedRange(range)
    editor.scrollRangeToVisible(range)
    editor.showFindIndicator(for: range)
  }
  func loadNote(_ content: String, url: URL) {
    let switchingNote = url != currentURL
    if switchingNote { preparePreviewForNoteSwitch() }
    let visibleContent = NoteLinkIdentity.displayContent(content)
    let lines = visibleContent.components(separatedBy: "\n")
    quickAutomaticTitle = false
    let hasHeader = NoteMetadata.hasHeader(lines)
    titleField.stringValue = hasHeader ? lines[0] : url.deletingPathExtension().lastPathComponent
    editor.string =
      hasHeader ? lines.dropFirst(lines[3].isEmpty ? 4 : 3).joined(separator: "\n") : visibleContent
    updateNoteFind(reset: true)
    noteDate = hasHeader ? lines[1] : ""
    draftBoardOnly = false
    loadedContent = content
    if currentDocumentKind != .board {
      editorScroll.isHidden = mode.selectedSegment == 1
      previewContainer.isHidden = mode.selectedSegment != 1
    }
    installingNoteSelection = true
    currentURL = url
    installingNoteSelection = false
    refreshTopics(
      select: String(url.deletingLastPathComponent().path.dropFirst(root.path.count + 1)))
    editor.undoManager?.removeAllActions()
    status.stringValue =
      !showDates || noteDate.isEmpty
      ? "\(url.lastPathComponent)"
      : "\(noteDate)"
    // A Library tab may be covering the editor. Install the selected note's
    // surface before switching tabs so neither its predecessor's canvas nor
    // its previous WebKit frame can be the first visible frame.
    if switchingNote { floatingWorkspace?.showSavedCanvasMode(for: url) }
    if mode.selectedSegment == 1 && switchingNote { renderMarkdown(coverImmediately: true) }
    floatingWorkspace?.recordActiveNote()
    floatingWorkspace?.syncBottomMap()
  }
  func restoreEditingState() {
    guard let path = defaults.string(forKey: "draftPath") else {
      draftBoardOnly = defaults.bool(forKey: "draftBoardOnly")
      dirty = !titleField.stringValue.isEmpty || !editor.string.isEmpty
      return
    }
    draftBoardOnly = false
    loadedContent = defaults.string(forKey: "draftBaseline")
    currentURL = URL(fileURLWithPath: path)
    noteDate = defaults.string(forKey: "draftDate") ?? ""
    dirty = defaults.bool(forKey: "draftDirty")
    if let url = currentURL, FileManager.default.fileExists(atPath: url.path) { recordRecent(url) }
  }
  @objc func newNote() {
    if !quickMode && nativeLibraryNavigation?.scope == .boards {
      _ = createBoardNote(); return
    }
    guard canLeaveNote() else { return }
    showWorkArea()
    resetNoteForWriting()
    if let folder = nativeLibraryNavigation?.creationFolder {
      refreshTopics(select: folder)
      persistDraft()
    }
    synchronizeLibrarySelection()
  }

  /// Explicit creation writes the portable UUID, board kind and new canvas
  /// xattr together. Merely opening Boards or a missing imported board never
  /// allocates an invisible drawing or mutates a previously authored note.
  @objc @discardableResult func createBoardNote() -> Bool {
    if quickMode { expandQuickNote() }
    guard canLeaveNote() else { return false }
    showWorkArea()
    resetNoteForWriting()
    nativeLibraryNavigation?.selectScope(.boards)
    draftBoardOnly = true
    titleField.stringValue = "Новая доска"
    dirty = true
    persistDraft()
    guard saveCurrent() else { return false }
    floatingWorkspace?.createCanvasForBoard()
    synchronizeLibrarySelection()
    return floatingWorkspace?.canvasBoard != nil
  }

  func resetNoteForWriting() {
    floatingWorkspace?.hideEmptyDocumentScope()
    floatingWorkspace?.leaveFullPlanning()
    leaveReadingFocus()
    floatingWorkspace?.closeCanvas()
    quickAutomaticTitle = false
    draftBoardOnly = false
    currentURL = nil
    loadedContent = nil
    noteDate = ""
    dirty = false
    titleField.stringValue = ""
    editor.string = ""
    editor.undoManager?.removeAllActions()
    mode.selectedSegment = 0
    changeMode()
    persistDraft()
    status.stringValue = "Новая заметка"
    if floatingWorkspace?.standardLayout == true { floatingWorkspace?.recordActiveNote() }
    window.makeFirstResponder(titleField)
  }
  @objc func changeMode() {
    if isBoardWorkspaceActive {
      mode.selectedSegment = 0
      editorScroll.isHidden = true; previewContainer.isHidden = true
      floatingWorkspace?.refreshControls()
      return
    }
    let isPreview = mode.selectedSegment == 1
    editorScroll.isHidden = isPreview
    previewContainer.isHidden = !isPreview
    if isPreview { renderMarkdown() }
    updateQuickReadingButton()
    updateNoteFind(reset: true)
    floatingWorkspace?.refreshControls()
  }
  func showError(_ message: String) {
    let alert = NSAlert()
    alert.messageText = "knota"
    alert.informativeText = message
    alert.runModal()
  }

  // The home router is an overlay on the same live workspace. Neither
  // showing it nor continuing the current note reloads a file/editor.
  private func installHome() {
    guard homeView == nil, let host = window.contentView else { return }
    let home = NativeHomeView(onAction: { [weak self] action in
      self?.routeHome(action) ?? false
    })
    home.translatesAutoresizingMaskIntoConstraints = false
    home.isHidden = true
    host.addSubview(home, positioned: .above, relativeTo: nil)
    NSLayoutConstraint.activate([
      home.leadingAnchor.constraint(equalTo: host.leadingAnchor),
      home.trailingAnchor.constraint(equalTo: host.trailingAnchor),
      home.topAnchor.constraint(equalTo: host.topAnchor),
      home.bottomAnchor.constraint(equalTo: host.bottomAnchor),
    ])
    homeView = home
    home.enableConnectionMap()
    let accessory = NSTitlebarAccessoryViewController()
    accessory.layoutAttribute = .left
    let button = ModernButton(title: "Главная", target: self, action: #selector(showHomeFromMenu))
    button.image = NSImage(systemSymbolName: "house", accessibilityDescription: nil)
    button.imagePosition = .imageLeading
    button.role = .muted
    button.controlSize = .small
    button.font = .systemFont(ofSize: 13, weight: .medium)
    button.compactTitlebar = true
    button.frame = NSRect(origin: .zero, size: NSSize(width: button.intrinsicContentSize.width, height: 26))
    button.isBordered = false
    button.setAccessibilityLabel("Главная")
    button.setAccessibilityIdentifier("workspaceHome")
    button.identifier = NSUserInterfaceItemIdentifier("workspaceHome")
    accessory.view = button
    window.addTitlebarAccessoryViewController(accessory)
    homeTitlebarAccessory = accessory
    refreshHomeTitlebar()
  }

  func refreshHomeTitlebar() {
    homeTitlebarAccessory?.view.isHidden = isHomeVisible || quickMode
  }

  @objc func showHomeFromMenu() { showHome() }

  func showHome() {
    guard startupComplete, let home = homeView, let host = window.contentView else { return }
    if quickMode { expandQuickNoteImmediately() }
    guard !quickMode else { return }
    if !isHomeVisible {
      let responder: NSResponder? = floatingWorkspace?.isFullPlanningVisible == true
        ? (floatingWorkspace?.planningReturnResponder ?? (mode.selectedSegment == 0 ? editor : previewContainer))
        : window.firstResponder
      // Shared AppKit field editors can be reused by Home's search/capture;
      // keep the actual original field instead of a reused field editor.
      if let field = [titleField, searchField, noteFindField].first(where: { $0.currentEditor() === responder }) {
        homeReturnResponder = field
      } else { homeReturnResponder = responder }
      isHomeVisible = true
      floatingWorkspace?.setHomeVisible(true)
      host.addSubview(home, positioned: .above, relativeTo: nil)
      home.isHidden = false
      home.showLanding()
      home.focusCapture()
      // State commits immediately; optional transition is only the new chrome.
      home.layer?.removeAnimation(forKey: "homeTransition")
      if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.88; fade.toValue = 1; fade.duration = 0.18
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        home.layer?.add(fade, forKey: "homeTransition")
      }
    } else { home.showLanding() }
    refreshHomeTitlebar()
    refreshHomePlan()
    refreshHomeIfVisible(forceSketchRefresh: true)
  }

  func showWorkArea() {
    floatingWorkspace?.leaveFullPlanning()
    guard isHomeVisible else { refreshHomeTitlebar(); return }
    isHomeVisible = false
    homeView?.layer?.removeAnimation(forKey: "homeTransition")
    homeView?.isHidden = true
    floatingWorkspace?.setHomeVisible(false)
    refreshHomeTitlebar()
    if let responder = homeReturnResponder, responder !== homeView,
       window.makeFirstResponder(responder) {
      // The exact existing responder remains available; selection/scroll/undo
      // belong to the unchanged live editor.
    } else if mode.selectedSegment == 0 && floatingWorkspace?.canvasBoard == nil {
      window.makeFirstResponder(editor)
    }
    homeReturnResponder = nil
  }

  private func refreshHomeIfVisible(forceSketchRefresh: Bool = false) {
    guard isHomeVisible, let home = homeView else { return }
    home.refresh(root: root, notes: indexedRoot == root ? allNotes : [],
      recent: defaults.stringArray(forKey: "recentNotes") ?? [],
      currentURL: currentURL, plan: homePlanRoot == root ? homePlan : [],
      indexLoading: homeIndexLoading, indexError: homeIndexError,
      forceSketchRefresh: forceSketchRefresh,
      hasDraft: currentURL == nil && (dirty || !editor.string.isEmpty || !titleField.stringValue.isEmpty),
      planError: homePlanError, planLoading: homePlanLoading,
      dateBoard: homePlanRoot == root ? homeDateBoard : nil)
    home.refreshConnections(graph: noteLinkGraph, currentURL: currentURL, loading: homeIndexLoading, error: noteLinkGraphError)
  }

  func refreshVisibleHomeOnActivation() { if isHomeVisible { refreshHomePlan() } }

  private func refreshHomePlan() {
    let directory = root, preferences = defaults
    homePlanGeneration += 1
    homePlanLoading = true
    let generation = homePlanGeneration
    if homePlanRoot != directory { homePlan = []; homeDateBoard = nil; homePlanRoot = directory; homePlanError = nil }
    homePlanQueue.async { [weak self] in
      let result = Result { try DateDayPlanStore(defaults: preferences).previewTasks(directory) }
      let dateBoard = try? DateBoardStore(defaults: preferences).load(directory)
      let tasks = (try? result.get()) ?? []
      let today = DateBoardCard.day(Date())
      let upcoming = tasks.filter { !$0.completed && $0.day >= today }
        .sorted { ($0.day, $0.time.isEmpty ? "99:99" : $0.time) < ($1.day, $1.time.isEmpty ? "99:99" : $1.time) }
      let preview = upcoming.prefix(3).map { NativeHomePlanPreview(day: $0.day, time: $0.time, text: $0.text) }
      DispatchQueue.main.async { [weak self] in
        guard let self, self.root == directory, self.homePlanGeneration == generation else { return }
        self.homePlan = preview
        self.homeDateBoard = dateBoard
        self.homePlanLoading = false
        if case .failure(let error) = result { self.homePlanError = error.localizedDescription } else { self.homePlanError = nil }
        self.refreshHomeIfVisible()
      }
    }
  }

  /// Home's document routes intentionally switch scopes. Preserve dirty
  /// changes before choosing a document of the other kind; entering an empty
  /// Boards section does not manufacture a file.
  @objc func showBoardsFromLibrary() { _ = openDocumentScope(.boards, kind: .board) }
  @objc func showNotesFromLibrary() { _ = showNotesFromLibrary(scope: .all) }
  @discardableResult func showNotesFromLibrary(scope: NativeLibraryScope) -> Bool { openDocumentScope(scope, kind: .note) }
  // Only an explicit entrance into Boards separates previously authored
  // drawings. The migrator never edits original Markdown or its artwork.
  private func separateLegacyBoards() -> [URL] {
    let report = LegacyCanvasSeparation.migrate(nodes: allNotes, root: root)
    if !report.createdURLs.isEmpty { refreshTree() }
    if !report.errors.isEmpty {
      let summary = report.errors.prefix(4).joined(separator: "\n")
      showError("Не удалось перенести некоторые старые рисунки. Оригиналы сохранены.\n" + summary)
    }
    return report.createdURLs
  }
  private func openDocumentScope(_ scope: NativeLibraryScope, kind: NoteDocumentKind) -> Bool {
    var created: [URL] = []
    if kind == .board {
      if homeIndexLoading { requestedLegacyBoardSeparationRoot = root }
      else { created = separateLegacyBoards() }
    }
    func documents(_ nodes: [NoteNode]) -> [NoteNode] {
      nodes.flatMap { $0.isFolder ? documents($0.children) : [$0] }
    }
    let next = documents(allNotes).first(where: { node in
      guard node.documentKind == kind else { return false }
      switch scope {
      case .folder(let path): return node.url.deletingLastPathComponent().standardizedFileURL == root.appendingPathComponent(path).standardizedFileURL
      case .sketches: return node.sketchID != nil
      default: return true
      }
    })
    let nextURL = next?.url ?? created.first
    let wasEmptyBoardScope = floatingWorkspace?.isEmptyBoardScopeVisible == true
    let wasEmptyWithoutDocument = currentURL == nil && !dirty && floatingWorkspace?.isEmptyDocumentScopeVisible == true
    let matchesCurrent = currentDocumentKind == kind && (currentURL != nil || kind == .note)
    // An empty board section overlays the existing note; simply entering it
    // is not a request to discard a draft or to manufacture a board file.
    let emptyBoards = kind == .board && !matchesCurrent && nextURL == nil
    if !matchesCurrent && !emptyBoards && !canLeaveNote() { return false }
    showWorkArea()
    if readingFocus.isActive { leaveReadingFocus() }
    floatingWorkspace?.recordActiveNote()
    floatingWorkspace?.setVisible("sidebar", true)
    nativeLibraryNavigation?.selectScope(scope)
    if wasEmptyWithoutDocument {
      // An explicit switch to a different document scope can open an
      // existing document, but an empty scope remains an explicit Create
      // surface, never an automatically materialized draft.
      if let nextURL, findNode(nextURL, in: tree)?.isFolder == false {
        openNote(nextURL)
        return currentURL?.standardizedFileURL == nextURL.standardizedFileURL
      }
      if kind == .board { floatingWorkspace?.showEmptyBoardScope() }
      else { floatingWorkspace?.showEmptyNoteScope(filtered: scope != .all) }
      let hasDocuments = (0..<outline.numberOfRows).contains {
        (outline.item(atRow: $0) as? NoteNode)?.isFolder == false
      }
      floatingWorkspace?.updateEmptyDocumentScope(filtered: scope != .all && scope != .boards, hasVisibleDocuments: hasDocuments)
      synchronizeLibrarySelection()
      return true
    }
    if emptyBoards {
      floatingWorkspace?.showEmptyBoardScope()
      synchronizeLibrarySelection()
      return true
    }
    floatingWorkspace?.hideEmptyDocumentScope()
    if matchesCurrent {
      if wasEmptyBoardScope { floatingWorkspace?.showSavedCanvasMode(for: currentURL); if floatingWorkspace?.canvasBoard == nil { changeMode() } }
      return true
    }
    if let nextURL {
      // Earlier canLeaveNote() saved or explicitly discarded the draft; avoid
      // a second confirmation on the same abandoned document.
      dirty = false
      openNote(nextURL)
      return currentURL == nextURL
    }
    resetNoteForWriting()
    synchronizeLibrarySelection()
    return true
  }

  @discardableResult private func routeHome(_ action: NativeHomeAction) -> Bool {
    switch action {
    case .settings:
      showSettings(); return true
    case .resume:
      showWorkArea(); return true
    case .openBoardScope:
      return openDocumentScope(.boards, kind: .board)
    case .notes:
      return openDocumentScope(.all, kind: .note)
    case .taskBoard:
      showWorkArea()
      if readingFocus.isActive { leaveReadingFocus() }
      showDateBoard(); return true
    case .openMap:
      showNoteMap(); return true
    case .sketchFilter:
      return openDocumentScope(.boards, kind: .board)
    case .plan:
      showWorkArea()
      if readingFocus.isActive { leaveReadingFocus() }
      showDayPlan(day: nil); return true
    case .search(let query):
      showWorkArea()
      if readingFocus.isActive { leaveReadingFocus() }
      searchField.stringValue = query
      if nativeLibraryRowsActive { focusNativeLibrarySearch() }
      else { setMenuVisible(true, animated: true); window.makeFirstResponder(searchField); applySearch() }
      return true
    case .insertLink(let source):
      return showNoteLinkPicker(source: source)
    case .continueNote(let url):
      if url == currentURL { showWorkArea(); return true }
      openNote(url)
      return currentURL == url && !isHomeVisible
    case .capture(let text):
      guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            canLeaveNote() else { return false }
      showWorkArea()
      resetNoteForWriting()
      if let folder = nativeLibraryNavigation?.creationFolder { refreshTopics(select: folder) }
      window.makeFirstResponder(editor)
      editor.insertText(text, replacementRange: NSRange(location: 0, length: 0))
      dirty = true
      persistDraft()
      scheduleMarkdownRender()
      return true
    case .openSketch(let url):
      guard let raw = try? String(contentsOf: url, encoding: .utf8),
            NoteLinkIdentity.documentKind(from: raw) == .board else { return false }
      if url != currentURL { openNote(url) } else { showWorkArea() }
      return currentURL == url && currentDocumentKind == .board && !isHomeVisible
    case .createSketch:
      return createBoardNote()
    }
  }

  private func materialError(_ text: String) -> NSError {
    NSError(domain: "SimpleNotes.Materials", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
  }

  /// Allocating the identity must not discard the open editor's dirty buffer.
  /// Only the invisible marker is written to the exact disk baseline; the
  /// in-memory baseline advances without replacing text, selection or undo.
  func ensureMaterialNoteID(_ url: URL, library: URL) throws -> UUID {
    let target = url.standardizedFileURL
    guard root == library, !saveInProgress,
      NoteLinkIdentity.containedRegularNote(target, root: library) else {
      throw materialError("Заметка недоступна в этой библиотеке.")
    }
    let raw = try String(contentsOf: target, encoding: .utf8)
    let active = currentURL?.standardizedFileURL == target
    if let id = try NoteLinkIdentity.read(from: raw) {
      guard try freshMaterialIdentities(library: library)[id] == target else {
        throw materialError("Идентификатор заметки неоднозначен или индекс устарел. Обнови библиотеку.")
      }
      return id
    }
    if active && loadedContent != raw { throw SafeNoteWrite.conflict(target) }
    let previousFileIdentity = (try? target.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject
    let id = try NoteLinkIdentity.ensure(for: target, root: library, expected: raw)
    let expected = try NoteLinkIdentity.attach(id, to: raw)
    guard try String(contentsOf: target, encoding: .utf8) == expected else { throw SafeNoteWrite.conflict(target) }
    if active {
      loadedContent = expected
      configureExternalNoteWatchers(force: true)
      persistDraft()
    }
    identifyMapHistoryEntry(at: target, id: id, previousFileIdentity: previousFileIdentity)
    recentMaterialIDs[id] = target
    noteBodyCache.removeValue(forKey: target)
    refreshTree()
    return id
  }

  /// Use the fast index for presentation, but never trust a possibly stale
  /// index for an explicit document operation. A copied UUID in another file
  /// (even before the asynchronous index has refreshed) invalidates all owners.
  /// Unreadable files prevent proving uniqueness; no arbitrary owner wins.
  func freshMaterialIdentities(library: URL) throws -> [UUID: URL] {
    guard root == library else { throw materialError("Библиотека изменилась.") }
    var result: [UUID: URL] = [:], conflicts = Set<UUID>()
    func scan(_ folder: URL) throws {
      for url in try orderedNoteEntries(in: folder, root: library, order: [:]) {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
        if values.isSymbolicLink == true { continue }
        if values.isDirectory == true { try scan(url); continue }
        guard values.isRegularFile == true, NoteLinkIdentity.containedRegularNote(url, root: library) else { continue }
        let raw = try String(contentsOf: url, encoding: .utf8)
        do {
          if let id = try NoteLinkIdentity.read(from: raw) {
            if result[id] != nil { conflicts.insert(id) }
            result[id] = url.standardizedFileURL
          }
        } catch { conflicts.formUnion(NoteLinkIdentity.conflictingIDs(in: raw)) }
      }
    }
    try scan(library)
    for id in conflicts { result.removeValue(forKey: id) }
    return result
  }

  func resolveMaterialNote(_ id: UUID, library: URL) -> URL? {
    guard root == library, noteLinkGraph?.ambiguousIDs.contains(id) != true,
          let target = noteLinkGraph?.resolve(id: id) ?? recentMaterialIDs[id],
          NoteLinkIdentity.containedRegularNote(target, root: library),
          let raw = try? String(contentsOf: target, encoding: .utf8),
          (try? NoteLinkIdentity.read(from: raw)) == id else { return nil }
    return target.standardizedFileURL
  }

  @discardableResult func openMaterialNote(_ id: UUID, library: URL) -> Bool {
    let target: URL
    do {
      guard let unique = try freshMaterialIdentities(library: library)[id],
        NoteLinkIdentity.containedRegularNote(unique, root: library),
        (try? NoteLinkIdentity.read(from: String(contentsOf: unique, encoding: .utf8))) == id else {
        refreshTree(); return false
      }
      target = unique
    } catch { showError(error.localizedDescription); return false }
    if quickMode { expandQuickNoteImmediately() }
    showWindow()
    openNote(target)
    return currentURL?.standardizedFileURL == target && !isHomeVisible
  }

  private func addContextGraphMenu(for url: URL, to menu: NSMenu) {
    guard NoteLinkIdentity.containedRegularNote(url, root: root) else { return }
    let item = NSMenuItem(title: "В граф связей…", action: nil, keyEquivalent: "")
    item.image = NSImage(systemSymbolName: "point.3.connected.trianglepath.dotted", accessibilityDescription: nil)
    let maps = NSMenu(title: "Выбрать карту")
    item.submenu = maps
    func choice(_ title: String, id: String, icon: String) -> NSMenuItem {
      let entry = NSMenuItem(title: title, action: #selector(contextAddDocumentToGraph(_:)), keyEquivalent: "")
      entry.target = self
      entry.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
      entry.representedObject = ["path": relativePath(url), "library": root.path, "map": id]
      return entry
    }
    do {
      let catalog = try ConnectionsMapStore(root: root).load().catalog
      let documentID = try? NoteLinkIdentity.read(from: String(contentsOf: url, encoding: .utf8))
      for record in catalog.maps {
        let entry = choice(record.name, id: record.id.uuidString, icon: "point.3.connected.trianglepath.dotted")
        entry.state = record.document.cards.contains(where: { $0.noteID == documentID }) ? .on : .off
        maps.addItem(entry)
      }
      if !catalog.maps.isEmpty { maps.addItem(.separator()) }
      maps.addItem(choice("Новая карта…", id: "new", icon: "plus"))
    } catch {
      let warning = NSMenuItem(title: "Не удалось прочитать карты", action: nil, keyEquivalent: "")
      warning.isEnabled = false
      maps.addItem(warning)
    }
    menu.addItem(item)
  }

  @objc private func contextAddDocumentToGraph(_ sender: NSMenuItem) {
    guard let info = sender.representedObject as? [String: String], info["library"] == root.path,
      let choice = info["map"], let target = contextURL(sender),
      NoteLinkIdentity.containedRegularNote(target, root: root) else { return }
    let directory = root
    let controller = ensureConnectionsMapController()
    let name: String?, mapID: UUID?
    if choice == "new" {
      guard let input = controller.askNewMapName()?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
      guard !input.isEmpty else { showError("Введите название карты."); return }
      name = input; mapID = nil
    } else if let id = UUID(uuidString: choice) { name = nil; mapID = id }
    else { return }
    guard root == directory, window.attachedSheet == nil, controller.canMountInWorkspace,
      NoteLinkIdentity.containedRegularNote(target, root: directory) else { return }
    do {
      // Resolve the clicked file and validate a still-current map before
      // leaving the editor. A cancelled prompt touches neither file nor map.
      let catalog = try ConnectionsMapStore(root: directory).load().catalog
      if let mapID, !catalog.maps.contains(where: { $0.id == mapID }) {
        throw materialError("Эта карта больше недоступна.")
      }
      let documentID = try ensureMaterialNoteID(target, library: directory)
      guard floatingWorkspace?.showFullGraph(controller) == true else { return }
      if let name { _ = controller.addVerifiedDocument(documentID, toNewMapNamed: name) }
      else if let mapID { _ = controller.addVerifiedDocument(documentID, toMap: mapID) }
    } catch { showError(error.localizedDescription) }
  }

  @objc func showNoteMap() {
    _ = floatingWorkspace?.showFullGraph(ensureConnectionsMapController())
  }

  func ensureConnectionsMapController() -> ConnectionsMapController {
    if let controller = connectionsMapController { return controller }
    let directory = root
    let controller = ConnectionsMapController(root: directory,
        candidates: { [weak self] in
          guard let self, self.root == directory else { return [] }
          return self.noteLinkGraph?.nodes ?? []
        }, ensureID: { [weak self] url in
          guard let self else { throw CocoaError(.fileNoSuchFile) }
          return try self.ensureMaterialNoteID(url, library: directory)
        }, resolve: { [weak self] id in self?.resolveMaterialNote(id, library: directory) },
        openNote: { [weak self] id in self?.openGraphDocument(id, library: directory) ?? false },
        exportResolver: { [weak self] in
          guard let self else { throw CocoaError(.fileNoSuchFile) }
          let snapshot = try self.freshMaterialIdentities(library: directory)
          return { snapshot[$0] }
        }, prepareExport: { [weak self] in
          guard let self, self.root == directory else { throw CocoaError(.fileNoSuchFile) }
          guard !self.dirty, !self.saveInProgress else {
            throw self.materialError("Сначала сохрани текущую заметку, затем экспортируй карту.")
          }
          self.floatingWorkspace?.canvasBoard?.finishEditing()
          guard self.floatingWorkspace?.flushPendingCanvases() != false else {
            throw self.materialError("Не удалось сохранить наброски. Экспорт отменён.")
          }
        }, createNote: { [weak self] title in
          guard let self, self.root == directory else { throw CocoaError(.fileNoSuchFile) }
          let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
          guard self.validEntryName(name) else { throw self.materialError("Недопустимое название заметки.") }
          let url = directory.appendingPathComponent(name + ".md")
          let id = UUID()
          try SafeNoteWrite.publish(try NoteLinkIdentity.attach(id, to: ""), to: url)
          self.recentMaterialIDs[id] = url
          self.refreshTree()
          return url
        })
    connectionsMapController = controller
    return controller
  }

  private func attachmentResolution(_ id: UUID, library: URL) -> AttachmentTargetResolution {
    guard root == library else { return .missing }
    if noteLinkGraph?.ambiguousIDs.contains(id) == true { return .ambiguous }
    return resolveMaterialNote(id, library: library).map { .resolved($0) } ?? .missing
  }

  func describeAttachmentSource(_ item: AttachmentSource, library: URL) -> String? {
    guard root == library else { return nil }
    switch item.kind {
    case .note:
      return resolveMaterialNote(item.id, library: library)?.deletingPathExtension().lastPathComponent
    case .dateCard:
      return (try? DateBoardStore(defaults: defaults).load(library))?.first(where: { UUID(uuidString: $0.id) == item.id })?.text
    case .dayTask:
      return (try? DateDayPlanStore(defaults: defaults).previewTasks(library))?.first(where: { $0.id == item.id })?.text
    }
  }

  private func openAttachmentSource(_ item: AttachmentSource, library: URL) {
    guard root == library else { return }
    switch item.kind {
    case .note: _ = openMaterialNote(item.id, library: library)
    case .dateCard:
      showWorkArea(); showDateBoard()
      dateBoardController?.revealMaterialCard(id: item.id)
    case .dayTask:
      guard let task = (try? DateDayPlanStore(defaults: defaults).previewTasks(library))?.first(where: { $0.id == item.id }) else { return }
      showWorkArea(); showDayPlan(day: task.day)
    }
  }

  @objc func showNoteAttachments() {
    guard floatingWorkspace?.isEmptyDocumentScopeVisible != true, floatingWorkspace?.isFullPlanningVisible != true else { return }
    guard let target = menuDocumentURL(), NoteLinkIdentity.containedRegularNote(target, root: root) else {
      status.stringValue = "Сначала сохрани заметку"; return
    }
    let targetURL = target.standardizedFileURL, directory = root
    let existingID: UUID?, originalRaw: String
    do { originalRaw = try String(contentsOf: targetURL, encoding: .utf8); existingID = try NoteLinkIdentity.read(from: originalRaw) }
    catch { showError(error.localizedDescription); return }
    let source = existingID.map { AttachmentSource(kind: .note, id: $0) }
    let originalStamp = try? ExternalNoteStamp(targetURL)
    var assignedByPanel: UUID?
    presentAttachments(source: source, currentNote: targetURL,
      title: "Материалы · " + targetURL.deletingPathExtension().lastPathComponent,
      owner: window,
      validateSource: { [weak self] in
        guard let self, self.root == directory, NoteLinkIdentity.containedRegularNote(targetURL, root: directory) else { return false }
        if let existingID { return self.resolveMaterialNote(existingID, library: directory) == targetURL }
        return true
      }, ensureSource: { [weak self] in
        guard let self else { throw CocoaError(.fileNoSuchFile) }
        if existingID == nil {
          let currentRaw = try String(contentsOf: targetURL, encoding: .utf8)
          if let assignedByPanel {
            guard try NoteLinkIdentity.read(from: currentRaw) == assignedByPanel else { throw SafeNoteWrite.conflict(targetURL) }
          } else {
            guard originalStamp != nil, try ExternalNoteStamp(targetURL) == originalStamp,
                  currentRaw == originalRaw else { throw SafeNoteWrite.conflict(targetURL) }
          }
        }
        let identity = try self.ensureMaterialNoteID(targetURL, library: directory)
        assignedByPanel = identity
        return AttachmentSource(kind: .note, id: identity)
      })
  }

  func showAttachments(for source: AttachmentSource, title: String, owner: NSWindow,
                       validateSource: @escaping () -> Bool) {
    let directory = root
    presentAttachments(source: source, currentNote: nil, title: "Материалы · " + title, owner: owner,
      validateSource: validateSource, ensureSource: { [weak self] in
        guard let self, self.root == directory, validateSource() else { throw CocoaError(.fileNoSuchFile) }
        try ensurePortablePlanningSource(source, root: directory, defaults: self.defaults)
        return source
      })
  }

  private func presentAttachments(source: AttachmentSource?, currentNote: URL?, title: String, owner: NSWindow,
                                  validateSource: @escaping () -> Bool,
                                  ensureSource: @escaping () throws -> AttachmentSource) {
    let directory = root
    materialAttachmentsController?.close()
    let controller = NativeAttachmentsController(root: directory, source: source, currentNote: currentNote,
      title: title, sourceTitle: source.flatMap { describeAttachmentSource($0, library: directory) } ?? currentNote?.deletingPathExtension().lastPathComponent,
      candidates: { [weak self] in
        guard let self, self.root == directory else { return [] }
        return self.noteLinkGraph?.nodes ?? []
      }, ensureSource: ensureSource,
      ensureID: { [weak self] target in
        guard let self else { throw CocoaError(.fileNoSuchFile) }
        return try self.ensureMaterialNoteID(target, library: directory)
      }, resolve: { [weak self] id in self?.attachmentResolution(id, library: directory) ?? .missing },
      openNote: { [weak self] id in self?.openMaterialNote(id, library: directory) ?? false }, describeSource: { [weak self] source in self?.describeAttachmentSource(source, library: directory) },
      openSource: { [weak self] source in self?.openAttachmentSource(source, library: directory) },
      isCurrent: { [weak self] in self?.root == directory && validateSource() },
      validateSourceForMutation: { [weak self] source in
        guard let self, self.root == directory, validateSource() else { return false }
        if source.kind == .note {
          guard let expected = currentNote?.standardizedFileURL else { return false }
          let unique = try? self.freshMaterialIdentities(library: directory)[source.id]
          if unique != expected { self.refreshTree(); return false }
          return true
        }
        return self.describeAttachmentSource(source, library: directory) != nil
      })
    materialAttachmentsController = controller
    controller.present(owner: owner)
  }

  @objc func showNoteLinkDetails() {
    showHome()
    homeView?.showLinkDetails()
  }

  @objc func showNoteLinkPickerFromMenu() { _ = showNoteLinkPicker(source: currentURL) }

  @discardableResult func showNoteLinkPicker(source: URL?) -> Bool {
    guard !saveInProgress, noteLinkPicker == nil, !homeIndexLoading, noteLinkGraph != nil else {
      status.stringValue = "Дождись обновления библиотеки…"
      return false
    }
    if let source, source != currentURL {
      openNote(source)
      guard currentURL == source else { return false }
    }
    showWorkArea()
    if quickMode { expandQuickNoteImmediately() }
    guard !saveInProgress, !isBoardWorkspaceActive else { return false }
    setNoteReading(false)
    let directory = root, sourceURL = currentURL, original = editor.selectedRange()
    let picker = NativeNoteLinkPicker(owner: window, candidates: noteLinkGraph?.nodes ?? [],
      current: sourceURL, root: directory, completion: { [weak self] selected in
        guard let self else { return }
        self.noteLinkPicker = nil
        guard let target = selected, self.root == directory, self.currentURL == sourceURL,
          !self.saveInProgress else { return }
        self.insertNoteLink(to: target, at: original)
      })
    noteLinkPicker = picker
    picker.present()
    return true
  }

  /// Real editor operation shared by the picker and synthetic integration
  /// tests. Identity allocation is never done while opening or cancelling
  /// the picker; the source remains an ordinary native undoable edit.
  @discardableResult func insertNoteLink(to target: URL, at range: NSRange) -> Bool {
    guard !saveInProgress, !isBoardWorkspaceActive, target.standardizedFileURL != currentURL?.standardizedFileURL,
          NoteLinkIdentity.containedRegularNote(target, root: root),
          NSMaxRange(range) <= (editor.string as NSString).length else { return false }
    do {
      let raw = try String(contentsOf: target, encoding: .utf8)
      if let id = try NoteLinkIdentity.read(from: raw),
         noteLinkGraph?.resolve(id: id) != target.standardizedFileURL {
        throw NSError(domain: "SimpleNotes.Links", code: 1, userInfo: [NSLocalizedDescriptionKey: "Идентификатор цели неоднозначен или индекс устарел. Обнови библиотеку."])
      }
      let id = try NoteLinkIdentity.ensure(for: target, root: root, expected: raw)
      let selected = (editor.string as NSString).substring(with: range)
      let label = (selected.isEmpty ? target.deletingPathExtension().lastPathComponent : selected)
        .replacingOccurrences(of: #"\"#, with: #"\\"#)
        .replacingOccurrences(of: "[", with: #"\["#)
        .replacingOccurrences(of: "]", with: #"\]"#)
      window.makeFirstResponder(editor)
      editor.breakUndoCoalescing()
      editor.insertText("[\(label)](\(NoteLinkIdentity.url(for: id).absoluteString))", replacementRange: range)
      editor.breakUndoCoalescing()
      dirty = true
      persistDraft()
      scheduleMarkdownRender()
      refreshTree()
      return true
    } catch { showError(error.localizedDescription); return false }
  }

  @discardableResult func openInternalNoteLink(_ url: URL) -> Bool {
    guard let id = NoteLinkIdentity.id(from: url) else { return false }
    if noteLinkGraph == nil && homeIndexLoading {
      pendingInternalNoteLink = (root, url)
      showWorkArea(); showWindow()
      return false
    }
    guard let target = noteLinkGraph?.resolve(id: id),
          NoteLinkIdentity.containedRegularNote(target, root: root),
          let raw = try? String(contentsOf: target, encoding: .utf8),
          (try? NoteLinkIdentity.read(from: raw)) == id else {
      refreshTree()
      showError("Цель ссылки недоступна или её идентификатор неоднозначен. Исходная ссылка сохранена.")
      return false
    }
    if quickMode { expandQuickNote() }
    showWindow()
    if currentURL == target { showWorkArea(); return true }
    openNote(target)
    return currentURL == target && !isHomeVisible
  }
}
