import Cocoa
import Darwin

struct ConnectionsMapExportResult {
  let destination: URL
  let copiedNotes: Int
  let missingNotes: [UUID]
  let warnings: [String]
}

/// A package is a new library folder, not the existing Markdown-only export.
/// UUIDs and actual source files remain intact; unavailable targets are kept in
/// the composition and listed in a small report, never replaced by guessed files.
enum ConnectionsMapExport {
  static func write(record: ConnectionsMapRecord, root: URL, destination: URL,
                    resolve: (UUID) -> URL?) throws -> ConnectionsMapExportResult {
    let fm = FileManager.default
    let logicalRoot = root.standardizedFileURL
    let root = logicalRoot.resolvingSymlinksInPath()
    let requested = destination.standardizedFileURL
    let parent = requested.deletingLastPathComponent().resolvingSymlinksInPath()
    let destination = parent.appendingPathComponent(requested.lastPathComponent, isDirectory: true)
    guard !destination.path.hasPrefix(root.path + "/"), destination.path != root.path,
      !fm.fileExists(atPath: destination.path) else { throw ConnectionsMapError.inaccessible }
    let stage = parent.appendingPathComponent(".simplenotes-map-export-" + UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: stage, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: stage) }
    var missing: [UUID] = [], warnings: [String] = [], copied = 0
    var seen = Set<UUID>()
    var queue = record.document.cards.map(\.noteID)
    var relations: [NoteAttachment] = []
    do {
      let relationIndex = Dictionary(grouping: try AttachmentStore(root: root).all().filter { $0.source.kind == .note },
        by: { $0.source.id })
      var cursor = 0
      while cursor < queue.count {
        let id = queue[cursor]; cursor += 1
        guard seen.insert(id).inserted else { continue }
        let adjacent = relationIndex[id] ?? []
        relations.append(contentsOf: adjacent)
        queue.append(contentsOf: adjacent.map(\.target))
      }
    } catch { throw error }
    seen.removeAll()
    for id in queue where seen.insert(id).inserted {
      guard let url = resolve(id), NoteLinkIdentity.containedRegularNote(url, root: logicalRoot) else {
        missing.append(id); continue
      }
      let source = url.standardizedFileURL.resolvingSymlinksInPath()
      guard source.path.hasPrefix(root.path + "/"),
        let raw = try? String(contentsOf: source, encoding: .utf8),
        (try? NoteLinkIdentity.read(from: raw)) == id else {
        missing.append(id); continue
      }
      let boardOnly = NoteLinkIdentity.documentKind(from: raw) == .board
      // Snapshot the sketch identity before copying the real note. If it
      // changes during export, report instead of attaching unrelated assets.
      let originalCanvasID: UUID?
      do { originalCanvasID = try FreeCanvasStore.id(for: source) }
      catch { originalCanvasID = nil; warnings.append("Не удалось прочитать идентификатор наброска «" + source.lastPathComponent + "».") }
      // Separated source notes retain a local recovery xattr and drawing,
      // not a hybrid user-facing document. Export the text alone; only a
      // separately selected Board exports that drawing. Pending migration
      // keeps the legacy backup so the recipient can recover it safely.
      let recoveryOnly: Bool
      if !boardOnly, originalCanvasID != nil {
        recoveryOnly = try LegacyCanvasSeparation.isCompleted(source: source, root: root)
      } else { recoveryOnly = false }
      let relative = String(source.path.dropFirst(root.path.count + 1))
      let target = stage.appendingPathComponent(relative)
      try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      try fm.copyItem(at: source, to: target)
      guard try String(contentsOf: target, encoding: .utf8) == raw else { throw ConnectionsMapError.conflict }
      copied += 1
      if recoveryOnly {
        guard try FreeCanvasStore.id(for: source) == originalCanvasID else { throw ConnectionsMapError.conflict }
        if removexattr(target.path, FreeCanvasStore.attribute, XATTR_NOFOLLOW) != 0, errno != ENOATTR {
          throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: target.path])
        }
        continue
      }
      do {
        guard try FreeCanvasStore.id(for: source) == originalCanvasID else { throw ConnectionsMapError.conflict }
        if let canvasID = originalCanvasID {
          let copiedID = try FreeCanvasStore.id(for: target)
          guard copiedID == nil || copiedID == canvasID else { throw ConnectionsMapError.conflict }
          if copiedID == nil { try FreeCanvasStore.setID(canvasID, on: target) }
          let original = FreeCanvasStore(root: root), exported = FreeCanvasStore(root: stage)
          let canvas = try original.load(canvasID, requirePersisted: true)
          try exported.save(canvas, id: canvasID)
          let folder = stage.appendingPathComponent(".simplenotes-canvases/images", isDirectory: true)
          var imageIDs = Set<UUID>()
          for object in canvas.objects {
            guard let imageID = object.imageID, imageIDs.insert(imageID).inserted else { continue }
            if let bytes = original.loadImageData(imageID) {
              try fm.createDirectory(at: folder, withIntermediateDirectories: true)
              let asset = folder.appendingPathComponent(imageID.uuidString + ".png")
              if !fm.fileExists(atPath: asset.path) { try bytes.write(to: asset, options: .withoutOverwriting) }
            } else { warnings.append("Нет изображения \(imageID.uuidString), заметка «\(source.lastPathComponent)».") }
          }
        } else if boardOnly {
          warnings.append("Не найден рисунок доски «" + source.lastPathComponent + "». Файл доски сохранён, полотно недоступно.")
        }
      } catch {
        warnings.append("Не удалось полностью экспортировать набросок «\(source.lastPathComponent)»: \(error.localizedDescription)")
      }
    }
    // Preserve exactly the reachable note→note attachment metadata. An
    // unavailable target remains a broken relation in the exported library;
    // task/date-card relations belong to other planning tools and are omitted.
    let attachments = AttachmentStore(root: stage)
    for relation in relations {
      try attachments.add(source: relation.source, target: relation.target,
        sourceTitle: relation.sourceTitle, targetTitle: relation.targetTitle)
    }
    // Markdown links are separate from attachments and never implicitly expand
    // an export. Report real unresolved destinations using the existing parser.
    if let url = Bundle.main.url(forResource: "markdown-it.min", withExtension: "js") {
      do {
        let script = try String(contentsOf: url, encoding: .utf8)
        let plugins = try ["markdown-math", "note-colors"].compactMap { name in
          try Bundle.main.url(forResource: name, withExtension: "js").map { try String(contentsOf: $0, encoding: .utf8) }
        }
        var scanner = NoteIndexScanner(root: stage, order: [:], cache: [:])
        let graph = try NoteLinkGraph(root: stage, nodes: scanner.scan(), markdownScript: script, pluginScripts: plugins)
        for source in graph.nodes {
          for unavailable in graph.unresolvedDetails(from: source) {
            warnings.append("Markdown-ссылка из «" + source.lastPathComponent + "» недоступна: " +
              (unavailable.label ?? unavailable.id.uuidString) + " (UUID " + unavailable.id.uuidString + ").")
          }
        }
      } catch { warnings.append("Не удалось проверить Markdown-ссылки: " + error.localizedDescription) }
    } else { warnings.append("Markdown-ссылки не проверены: недоступен встроенный анализатор.") }
    let store = ConnectionsMapStore(root: stage)
    try store.save(ConnectionsMapCatalog(maps: [record]), expected: nil)
    var report = ["Карта: " + record.name, "Заметок: \(copied)"]
    if !missing.isEmpty { report += ["Недоступные заметки (UUID):"] + missing.map(\.uuidString) }
    report += warnings
    try Data(report.joined(separator: "\n").utf8).write(
      to: store.folder.appendingPathComponent("export-summary.txt"), options: .withoutOverwriting)
    guard renamex_np(stage.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: destination.path])
    }
    return ConnectionsMapExportResult(destination: destination, copiedNotes: copied, missingNotes: missing, warnings: warnings)
  }
}

struct ConnectionsMapCardPresentation {
  let title: String
  let available: Bool
  var kind: NoteDocumentKind = .note
  var kindLabel: String { kind == .board ? "Доска" : "Заметка" }
}

/// Local view state. The saved map viewport remains a compatibility seed,
/// not something that two visible navigation surfaces continuously overwrite.
private final class ConnectionsCameraCache {
  private var values: [UUID: ConnectionsMapViewport] = [:]
  private let storageKey: String?
  init(root: URL, role: String?) {
    storageKey = role.map { "connectionsCamera.\($0).\(root.standardizedFileURL.path)" }
    if let key = storageKey, let bytes = UserDefaults.standard.data(forKey: key),
      let decoded = try? JSONDecoder().decode([UUID: ConnectionsMapViewport].self, from: bytes) {
      values = decoded.filter { $0.value.zoom.isFinite && (0.2...4).contains($0.value.zoom)
        && $0.value.offset.x.isFinite && $0.value.offset.y.isFinite }
    }
  }
  func camera(for id: UUID) -> ConnectionsMapViewport? { values[id] }
  func save(_ camera: ConnectionsMapViewport, for id: UUID) {
    guard values[id] != camera else { return }
    values[id] = camera
    if let key = storageKey, let encoded = try? JSONEncoder().encode(values) { UserDefaults.standard.set(encoded, forKey: key) }
  }
}

/// One searchable temporary picker implements map selection, in-map document
/// navigation, and the full editor's Add command. The displayed value is not a
/// system spinner, and the currently selected option has a textual check.
struct ConnectionsChoice {
  let key: String
  let title: String
  let detail: String
  var selected = false
}

final class ConnectionsChoicePopup: NSViewController, NSPopoverDelegate, NSSearchFieldDelegate,
  NSTableViewDataSource, NSTableViewDelegate {
  private var popover: NSPopover?
  private let choices: [ConnectionsChoice]
  private var matches: [ConnectionsChoice] = []
  private let search = NSSearchField()
  private let table = NSTableView()
  private let feedback = NSTextField(labelWithString: "")
  private let prompt: String
  private let empty: String
  private let newTitle: String?
  private let onChoose: (ConnectionsChoice) -> Void
  private let onNew: (() -> Void)?
  var onClose: (() -> Void)?
  init(choices: [ConnectionsChoice], prompt: String, empty: String,
       newTitle: String? = nil, onChoose: @escaping (ConnectionsChoice)->Void, onNew: (()->Void)? = nil) {
    self.choices=choices; self.prompt=prompt; self.empty=empty; self.newTitle=newTitle
    self.onChoose=onChoose; self.onNew=onNew
    super.init(nibName:nil,bundle:nil)
  }
  required init?(coder: NSCoder) { nil }
  override func loadView() {
    let body=NSView(frame:NSRect(x:0,y:0,width:300,height:290)); body.wantsLayer=true
    body.layer?.backgroundColor=ModernPalette.surface.cgColor; view=body
    search.placeholderString=prompt; search.delegate=self; search.target=self; search.action=#selector(filter)
    search.sendsSearchStringImmediately=true; search.sendsWholeSearchString=false
    search.identifier=NSUserInterfaceItemIdentifier("connectionsChoiceSearch"); search.setAccessibilityLabel(prompt)
    let column=NSTableColumn(identifier:NSUserInterfaceItemIdentifier("connectionsChoiceTitle")); column.resizingMask = .autoresizingMask
    table.addTableColumn(column); table.headerView=nil; table.rowHeight=34; table.intercellSpacing=NSSize(width:0,height:1)
    table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle; table.dataSource=self; table.delegate=self
    table.target=self; table.action=#selector(clicked); table.backgroundColor=ModernPalette.surface
    table.identifier=NSUserInterfaceItemIdentifier("connectionsChoiceResults"); table.setAccessibilityLabel("Результаты поиска")
    let scroll=NSScrollView(); scroll.documentView=table; scroll.drawsBackground=false; scroll.hasVerticalScroller=true; scroll.autohidesScrollers=true
    feedback.font = .systemFont(ofSize:11); feedback.textColor=ModernPalette.muted
    let add=ModernButton(title:newTitle ?? "",target:self,action:#selector(newClicked)); add.role = .secondary
    add.identifier=NSUserInterfaceItemIdentifier("connectionsChoiceNew"); add.setAccessibilityLabel(newTitle ?? "Создать")
    add.isHidden = newTitle == nil
    for control in [search,scroll,feedback,add] as [NSView] { control.translatesAutoresizingMaskIntoConstraints=false; body.addSubview(control) }
    NSLayoutConstraint.activate([
      search.topAnchor.constraint(equalTo:body.topAnchor,constant:ModernSpacing.md),search.leadingAnchor.constraint(equalTo:body.leadingAnchor,constant:ModernSpacing.md),search.trailingAnchor.constraint(equalTo:body.trailingAnchor,constant:-ModernSpacing.md),search.heightAnchor.constraint(equalToConstant:28),
      scroll.topAnchor.constraint(equalTo:search.bottomAnchor,constant:ModernSpacing.sm),scroll.leadingAnchor.constraint(equalTo:search.leadingAnchor),scroll.trailingAnchor.constraint(equalTo:search.trailingAnchor),
      feedback.topAnchor.constraint(equalTo:scroll.bottomAnchor,constant:ModernSpacing.xs),feedback.leadingAnchor.constraint(equalTo:search.leadingAnchor),feedback.trailingAnchor.constraint(equalTo:search.trailingAnchor),feedback.heightAnchor.constraint(equalToConstant:16),
      add.topAnchor.constraint(equalTo:feedback.bottomAnchor,constant:ModernSpacing.xs),add.leadingAnchor.constraint(equalTo:search.leadingAnchor),add.trailingAnchor.constraint(lessThanOrEqualTo:search.trailingAnchor),add.heightAnchor.constraint(equalToConstant:newTitle == nil ? 0 : 28),add.bottomAnchor.constraint(equalTo:body.bottomAnchor,constant:-ModernSpacing.sm)
    ])
    filter()
  }
  func present(anchor: NSView) {
    guard anchor.window != nil else { return }
    let popup=NSPopover(); popup.behavior = .transient; popup.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    popup.contentViewController=self; popup.contentSize=NSSize(width:300,height:290); popup.delegate=self
    popup.appearance=anchor.effectiveAppearance; popover=popup
    popup.show(relativeTo:anchor.bounds,of:anchor,preferredEdge:anchor.isFlipped ? .maxY : .minY)
    popup.contentViewController?.view.window?.makeFirstResponder(search)
  }
  func close() { popover?.performClose(nil) }
  func popoverDidClose(_ notification: Notification) { popover=nil; onClose?() }
  @objc private func filter() {
    let query=search.stringValue.trimmingCharacters(in:.whitespacesAndNewlines).folding(options:[.caseInsensitive,.diacriticInsensitive],locale:.current)
    matches=choices.filter{query.isEmpty || ($0.title+" "+$0.detail).folding(options:[.caseInsensitive,.diacriticInsensitive],locale:.current).contains(query)}
    table.reloadData(); feedback.stringValue=matches.isEmpty ? empty : "\(matches.count)"
    if !matches.isEmpty { table.selectRowIndexes(IndexSet(integer:matches.firstIndex(where:{$0.selected}) ?? 0),byExtendingSelection:false) }
  }
  func controlTextDidChange(_ notification: Notification) { filter() }
  func control(_ control:NSControl,textView:NSTextView,doCommandBy commandSelector:Selector)->Bool {
    if commandSelector == #selector(NSResponder.cancelOperation(_:)) { close(); return true }
    if commandSelector == #selector(NSResponder.insertNewline(_:)) { choose(table.selectedRow); return true }
    if commandSelector == #selector(NSResponder.moveDown(_:)) || commandSelector == #selector(NSResponder.moveUp(_:)) {
      guard !matches.isEmpty else { return true }
      let row=max(0,min(matches.count-1,table.selectedRow+(commandSelector == #selector(NSResponder.moveDown(_:)) ? 1 : -1)))
      table.selectRowIndexes(IndexSet(integer:row),byExtendingSelection:false); table.scrollRowToVisible(row); return true
    }
    return false
  }
  func numberOfRows(in tableView:NSTableView)->Int { matches.count }
  func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int)->NSView? {
    guard matches.indices.contains(row) else {return nil}
    let choice=matches[row]; let host=NSTableCellView()
    let name=NSTextField(labelWithString:(choice.selected ? "✓  " : "")+choice.title); name.font = .systemFont(ofSize:13,weight:.medium); name.lineBreakMode = .byTruncatingTail
    let detail=NSTextField(labelWithString:choice.detail); detail.font = .systemFont(ofSize:10);detail.textColor=ModernPalette.muted;detail.lineBreakMode = .byTruncatingMiddle
    name.setContentCompressionResistancePriority(.defaultLow,for:.horizontal);detail.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
    let stack=NSStackView(views:[name,detail]); stack.orientation = .vertical;stack.alignment = .leading;stack.spacing=0
    stack.translatesAutoresizingMaskIntoConstraints=false;host.addSubview(stack);host.toolTip=choice.title+" · "+choice.detail
    NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo:host.leadingAnchor,constant:ModernSpacing.sm),stack.trailingAnchor.constraint(equalTo:host.trailingAnchor,constant:-ModernSpacing.sm),stack.centerYAnchor.constraint(equalTo:host.centerYAnchor),name.widthAnchor.constraint(lessThanOrEqualTo:stack.widthAnchor),detail.widthAnchor.constraint(lessThanOrEqualTo:stack.widthAnchor)])
    return host
  }
  @objc private func clicked() { if table.clickedRow>=0 { choose(table.clickedRow) } }
  private func choose(_ index:Int) { guard matches.indices.contains(index) else { return }; let choice=matches[index]; close(); onChoose(choice) }
  @objc private func newClicked() { close(); onNew?() }
}

private func connectionsSelector(title:String,target:AnyObject,action:Selector,id:String)->ModernButton {
  let button=ModernButton(title:title,target:target,action:action); button.role = .plain;button.controlSize = .small
  button.image=NSImage(systemSymbolName:"chevron.down",accessibilityDescription:nil);button.imagePosition = .imageTrailing
  button.identifier=NSUserInterfaceItemIdentifier(id);button.setAccessibilityIdentifier(id);button.setAccessibilityLabel("Выбрать карту")
  button.lineBreakMode = .byTruncatingTail; button.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
  return button
}

private func connectionIcon(_ title:String,symbol:String,target:AnyObject,action:Selector,id:String)->ModernButton {
  let button=ModernButton(title:"",target:target,action:action); button.role = .plain;button.controlSize = .small
  button.image=NSImage(systemSymbolName:symbol,accessibilityDescription:nil);button.imagePosition = .imageOnly
  button.identifier=NSUserInterfaceItemIdentifier(id);button.setAccessibilityIdentifier(id);button.setAccessibilityLabel(title);button.toolTip=title
  return button
}

private func connectionsPresentation(_ document:ConnectionsMapDocument, root:URL, resolve:(UUID)->URL?) -> [UUID:ConnectionsMapCardPresentation] {
  var info:[UUID:ConnectionsMapCardPresentation]=[:]
  for card in document.cards where info[card.noteID] == nil {
    if let url=resolve(card.noteID), NoteLinkIdentity.containedRegularNote(url,root:root),
      let raw=try? String(contentsOf:url,encoding:.utf8), (try? NoteLinkIdentity.read(from:raw))==card.noteID {
      info[card.noteID]=ConnectionsMapCardPresentation(title:url.deletingPathExtension().lastPathComponent,available:true,kind:NoteLinkIdentity.documentKind(from:raw))
    } else { info[card.noteID]=ConnectionsMapCardPresentation(title:"Недоступная заметка",available:false) }
  }
  return info
}

private func mapFileStamp(_ store:ConnectionsMapStore)->String {
  guard let a=try? FileManager.default.attributesOfItem(atPath:store.file.path) else {return "missing"}
  return "\(a[.systemFileNumber] ?? 0)-\(a[.modificationDate] ?? Date.distantPast)-\(a[.size] ?? 0)"
}

final class ConnectionsMapCanvas: NSView {
  private enum Gesture {
    case move(UUID, start: CGPoint, original: CGPoint)
    case connect(UUID)
    case pan(start: CGPoint, original: CGPoint)
  }
  private let cardSize = CGSize(width: 188, height: 64)
  private var gesture: Gesture?
  private var draggedPosition: CGPoint?
  private var pointer = CGPoint.zero
  private var viewportWork: DispatchWorkItem?
  private var presentation: [UUID: ConnectionsMapCardPresentation] = [:]
  private(set) var document = ConnectionsMapDocument()
  private var cardsByID: [UUID: ConnectionsMapCard] = [:]
  private(set) var viewport = ConnectionsMapViewport()
  private(set) var selectedCard: UUID?
  private(set) var selectedEdge: UUID?
  private(set) var connectionSource: UUID?
  var navigationOnly = false { didSet {
    if navigationOnly {setAccessibilityHelp("Карта для переходов. Tab и стрелки выбирают карточку, Return открывает её. Контекстное меню карты (Shift-F10) позволяет показать текущую заметку и свернуть панель. Редактирование связей доступно в полном графе.")}
    needsDisplay=true; refreshSelectionActions()
  } }
  var localCamera = false
  var panTool = false { didSet { if panTool { cancelConnection() }; updateSelection() } }
  private(set) var connectionMode = false
  var currentDocumentID: UUID? { didSet { updateSelection() } }
  var isInteracting: Bool { gesture != nil || viewportWork != nil }
  var onRevealFull: (() -> Void)?
  /// The lower panel owns its navigation commands. The renderer exposes them
  /// in both the canvas context menu and the existing selected-card menu.
  var appendNavigationMenuItems: ((NSMenu) -> Void)?
  /// Floating siblings (tools, zoom, lower-panel status) occupy real canvas
  /// coordinates but are not part of the stored graph.
  var selectionExclusionRects: (() -> [CGRect])?
  private static let noteDragType=NSPasteboard.PasteboardType("local.personal.quicknotes.tree-item")
  var canDropDocument: ((URL)->Bool)?
  var onDropDocument: ((URL,CGPoint)->Bool)?
  private lazy var goButton = ModernButton(title:"Перейти",target:self,action:#selector(openSelection))
  private lazy var actionsButton = ModernButton.menuTrigger("Действия карточки",target:self,action:#selector(showSelectionMenu(_:)))
  private lazy var selectedActions = NSStackView(views:[goButton,actionsButton])
  var onMove: ((UUID, CGPoint) -> Bool)?
  var onConnect: ((UUID, UUID) -> Bool)?
  var onViewport: ((ConnectionsMapViewport) -> Bool)?
  var onOpen: ((UUID) -> Void)?
  var onDelete: (() -> Void)?
  var onSelection: (() -> Void)?
  override var isFlipped: Bool { true }
  override var wantsDefaultClipping: Bool { true }
  override var acceptsFirstResponder: Bool { true }

  override init(frame: NSRect) {
    super.init(frame: frame)
    identifier = NSUserInterfaceItemIdentifier("connectionsMapCanvas")
    wantsLayer = true; layer?.masksToBounds = true
    setAccessibilityIdentifier("connectionsMapCanvas")
    setAccessibilityLabel("Карта заметок")
    setAccessibilityHelp("Стрелки и Tab выбирают карточку, Return открывает её. В полном графе Delete убирает карточку с карты.")
    goButton.identifier=NSUserInterfaceItemIdentifier("connectionsMapOpen")
    goButton.setAccessibilityIdentifier("connectionsMapOpen");goButton.setAccessibilityLabel("Перейти к выбранной заметке")
    goButton.image=NSImage(systemSymbolName:"arrow.up.right",accessibilityDescription:nil); goButton.imagePosition = .imageLeading
    goButton.role = .primary; goButton.controlSize = .small
    actionsButton.identifier=NSUserInterfaceItemIdentifier("connectionsMapSelectedActions")
    actionsButton.controlSize = .small
    selectedActions.identifier=NSUserInterfaceItemIdentifier("connectionsMapSelectionActions")
    selectedActions.orientation = .horizontal; selectedActions.spacing=ModernSpacing.xs
    selectedActions.wantsLayer=true;selectedActions.layer?.cornerRadius=8;selectedActions.isHidden=true
    addSubview(selectedActions);registerForDraggedTypes([Self.noteDragType])
  }
  required init?(coder: NSCoder) { nil }
  deinit { viewportWork?.cancel() }

  func install(document: ConnectionsMapDocument, presentation: [UUID: ConnectionsMapCardPresentation], resetViewport: Bool = false) {
    self.document = document; self.presentation = presentation
    cardsByID = Dictionary(document.cards.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    if !localCamera && (resetViewport || viewportWork == nil) { viewport = document.viewport }
    if selectedCard.map({ id in !document.cards.contains { $0.id == id } }) == true { selectedCard = nil }
    if selectedEdge.map({ id in !document.edges.contains { $0.id == id } }) == true { selectedEdge = nil }
    if connectionSource.map({ id in !document.cards.contains { $0.id == id } }) == true { connectionSource = nil }
    updateSelection()
    needsDisplay = true
  }
  func selectCard(_ id: UUID?) { selectedCard = id; selectedEdge = nil; updateSelection() }
  func selectEdge(_ id: UUID?) { selectedEdge = id; selectedCard = nil; updateSelection() }
  private func updateSelection() {
    setAccessibilityValue(selectedCard.flatMap { card in document.cards.first { $0.id == card } }
      .flatMap { card in presentation[card.noteID].map { $0.title + " · " + $0.kindLabel + (card.noteID == currentDocumentID ? " · Текущая" : "") + ($0.available ? "" : " · Недоступна") } }
      ?? (selectedEdge != nil ? "Соединение" : "Нет выделения"))
    refreshSelectionActions(); onSelection?(); needsDisplay = true
  }
  func installCamera(_ camera: ConnectionsMapViewport) { viewportWork?.cancel(); viewportWork=nil;viewport=camera;refreshSelectionActions();needsDisplay=true }
  func focusCard(_ id:UUID, zoom:CGFloat?=nil) {
    guard let card=cardsByID[id],bounds.width>0,bounds.height>0 else{return}
    let next=zoom.map{min(4,max(0.2,$0))} ?? viewport.zoom
    viewport=ConnectionsMapViewport(offset:CGPoint(x:bounds.midX-(card.position.x+cardSize.width/2)*next,y:bounds.midY-(card.position.y+cardSize.height/2)*next),zoom:next)
    _=flushViewport();refreshSelectionActions();needsDisplay=true
  }
  func documentID(for cardID:UUID)->UUID? {cardsByID[cardID]?.noteID}
  func canOpen(_ cardID:UUID)->Bool {guard let id=documentID(for:cardID) else{return false};return presentation[id]?.available==true}
  func cardChoices()->[ConnectionsChoice] {
    // Existing imported maps may contain several card instances referring to
    // the same document. Keep their true IDs and disambiguate only repeated
    // visible titles; an ordinal is readable and does not expose UUIDs.
    let titles=document.cards.map{presentation[$0.noteID]?.title ?? "Недоступная заметка"}
    let counts=Dictionary(grouping:titles,by:{$0}).mapValues(\.count)
    var seen:[String:Int]=[:]
    return zip(document.cards,titles).map { card,title in
      let info=presentation[card.noteID] ?? ConnectionsMapCardPresentation(title:title,available:false)
      seen[title,default:0]+=1
      let ordinal=counts[title,default:0]>1 ? " · Карточка \(seen[title,default:1])" : ""
      return ConnectionsChoice(key:card.id.uuidString,title:title,detail:(info.available ? info.kindLabel : "Недоступна")+ordinal,selected:selectedCard==card.id)
    }
  }
  override func layout(){super.layout();refreshSelectionActions()}
  private func refreshSelectionActions() {
    guard let id=selectedCard,let rect=cardRect(id:id),rect.intersects(bounds),!panTool,gesture==nil else {selectedActions.isHidden=true;return}
    let available=canOpen(id)
    goButton.isHidden = !available
    goButton.isEnabled=available
    let actionWidth=max(28,actionsButton.intrinsicContentSize.width),goWidth=max(28,goButton.intrinsicContentSize.width)
    let size=NSSize(width:ceil(actionWidth+(available ? goWidth+selectedActions.spacing : 0)),height:max(28,actionsButton.intrinsicContentSize.height,available ? goButton.intrinsicContentSize.height : 0))
    let inner=bounds.insetBy(dx:4,dy:4)
    guard inner.width>=size.width,inner.height>=size.height else {selectedActions.isHidden=true;return}
    // Reserve the bottom dock strip even during a resize before the sibling
    // layout pass has placed all floating controls. Measured exclusions also
    // guarantee the menu cannot cover the bottom status or an enlarged dock.
    let measured=(selectionExclusionRects?() ?? []).filter{!$0.isEmpty}.map{$0.insetBy(dx:-4,dy:-4)}
    let stripHeight=min(48,max(0,inner.height-size.height-4))
    let strip=CGRect(x:inner.minX,y:bounds.maxY-stripHeight,width:inner.width,height:stripHeight)
    let exclusions=measured+(stripHeight>0 ? [strip] : [])
    func x(_ value:CGFloat)->CGFloat{min(max(inner.minX,value),inner.maxX-size.width)}
    func frame(_ left:CGFloat,_ top:CGFloat)->CGRect{CGRect(origin:CGPoint(x:x(left),y:top),size:size)}
    func valid(_ candidate:CGRect)->Bool{inner.contains(candidate) && !exclusions.contains(where:{$0.intersects(candidate)})}
    let preferred=[frame(rect.minX,rect.maxY+4),frame(rect.minX,rect.minY-size.height-4),
      frame(rect.maxX+4,rect.midY-size.height/2),frame(rect.minX-size.width-4,rect.midY-size.height/2)]
    let nonCovering=preferred.first(where:{valid($0) && !$0.intersects(rect)})
    // If the card is only partly visible or near a viewport edge, clamp to
    // the nearest free space. Do not cover live dock hit targets.
    let maxY=max(inner.minY,inner.maxY-size.height)
    let nearY=min(max(inner.minY,rect.midY-size.height/2),maxY)
    var fallbacks=[frame(rect.minX,nearY),frame(rect.minX,inner.minY),frame(inner.minX,nearY),frame(inner.maxX-size.width,nearY)]
    for exclusion in exclusions {
      fallbacks += [frame(rect.minX,exclusion.minY-size.height-4),frame(rect.minX,exclusion.maxY+4),frame(exclusion.minX-size.width-4,nearY),frame(exclusion.maxX+4,nearY)]
    }
    let chosen=nonCovering ?? fallbacks.first(where:{valid($0) && !$0.intersects(rect)}) ?? fallbacks.first(where:valid)
    guard let chosen else {selectedActions.isHidden=true;return}
    selectedActions.isHidden=false;selectedActions.layer?.backgroundColor=ModernPalette.surface.cgColor
    selectedActions.layer?.borderColor=ModernPalette.line.cgColor;selectedActions.layer?.borderWidth=0.5
    selectedActions.frame=chosen;selectedActions.layoutSubtreeIfNeeded()
  }
  @objc private func openSelection() {if let selectedCard,canOpen(selectedCard){onOpen?(selectedCard)}}
  @objc private func showSelectionMenu(_ sender:NSButton) {
    ModernDropdown.present(menu:selectionMenu(includeCard:true),anchor:sender)
  }
  private func selectionMenu(includeCard:Bool)->NSMenu {
    let menu=NSMenu()
    func item(_ title:String,_ action:Selector,_ enabled:Bool=true){let row=NSMenuItem(title:title,action:action,keyEquivalent:"");row.target=self;row.isEnabled=enabled;menu.addItem(row)}
    menu.autoenablesItems=false
    if includeCard {
      item("Перейти",#selector(openSelection),selectedCard.map(canOpen) ?? false)
      if navigationOnly {item("Открыть карту полностью",#selector(revealFull))}
      else {item("Соединить",#selector(connectFromSelected));item("Убрать карточку",#selector(deleteSelection))}
    }
    if navigationOnly,let appendNavigationMenuItems {
      if !menu.items.isEmpty {menu.addItem(.separator())}
      appendNavigationMenuItems(menu)
    }
    return menu
  }
  override func menu(for event:NSEvent)->NSMenu? {
    guard navigationOnly else{return super.menu(for:event)}
    // Blank canvas has map actions; right-clicking a card additionally offers
    // its actual navigation actions. A blank click does not discard selection.
    let cardID=card(at:point(event))
    if let cardID {selectCard(cardID)}
    return selectionMenu(includeCard:cardID != nil)
  }
  override func accessibilityPerformShowMenu()->Bool {
    guard navigationOnly else{return super.accessibilityPerformShowMenu()}
    let menu=selectionMenu(includeCard:selectedCard != nil)
    guard !menu.items.isEmpty else{return false}
    let visible=selectedCard.flatMap{cardRect(id:$0)}.map{$0.intersection(bounds)}
    let anchor=visible.flatMap{$0.isEmpty ? nil : CGPoint(x:$0.midX,y:$0.midY)} ?? CGPoint(x:bounds.midX,y:bounds.midY)
    _=menu.popUp(positioning:nil,at:anchor,in:self)
    return true
  }
  @objc private func revealFull(){onRevealFull?()}
  @objc private func connectFromSelected(){beginConnection()}
  @objc private func deleteSelection(){if !navigationOnly {onDelete?()}}
  func cancelConnection(){connectionSource=nil;connectionMode=false;needsDisplay=true}
  private func draggedDocument(_ info:NSDraggingInfo)->URL? {
    guard !navigationOnly,let path=info.draggingPasteboard.string(forType:Self.noteDragType) else{return nil}
    let url=URL(fileURLWithPath:path).standardizedFileURL
    return canDropDocument?(url)==true ? url : nil
  }
  override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation {draggedDocument(sender) == nil ? [] : .copy}
  override func draggingUpdated(_ sender:NSDraggingInfo)->NSDragOperation {draggingEntered(sender)}
  override func performDragOperation(_ sender:NSDraggingInfo)->Bool {
    guard let url=draggedDocument(sender) else{return false}
    return onDropDocument?(url,worldPoint(convert(sender.draggingLocation,from:nil))) ?? false
  }
  func worldPoint(_ point: CGPoint) -> CGPoint {
    CGPoint(x: (point.x - viewport.offset.x) / viewport.zoom,
      y: (point.y - viewport.offset.y) / viewport.zoom)
  }
  /// Keep newly added documents nearby and readable, without moving any
  /// existing cards. Prefer a completely visible free slot at the current
  /// zoom, then a nearby free slot if this viewport is already full.
  func suggestedPosition() -> CGPoint {
    let center = worldPoint(CGPoint(x: bounds.midX, y: bounds.midY))
    let origin = CGPoint(x: center.x-cardSize.width/2, y: center.y-cardSize.height/2)
    let visible = CGRect(origin: worldPoint(bounds.origin),
      size: CGSize(width: bounds.width/viewport.zoom, height: bounds.height/viewport.zoom))
    let occupied = document.cards.map { CGRect(origin: $0.position, size: cardSize).insetBy(dx: -16, dy: -16) }
    let step = CGSize(width: cardSize.width + 32, height: cardSize.height + 32)
    func slot(_ dx: Int, _ dy: Int) -> CGRect {
      CGRect(origin: CGPoint(x: origin.x+CGFloat(dx)*step.width, y: origin.y+CGFloat(dy)*step.height), size: cardSize)
    }
    var candidates = [slot(0,0)]
    for ring in 1...8 {
      candidates += [slot(ring,0),slot(-ring,0),slot(0,ring),slot(0,-ring)]
      for dy in -ring...ring {
        for dx in -ring...ring where dx != 0 && dy != 0 && max(abs(dx),abs(dy)) == ring {
          candidates.append(slot(dx,dy))
        }
      }
    }
    func free(_ candidate: CGRect) -> Bool { !occupied.contains { $0.intersects(candidate) } }
    if let candidate = candidates.first(where: { visible.contains($0) && free($0) }) { return candidate.origin }
    if let candidate = candidates.first(where: free) { return candidate.origin }
    // Bounded search: a point beyond the rightmost card's padded extent is
    // guaranteed empty, even on an unusually densely populated map.
    let right = occupied.map(\.maxX).max() ?? origin.x
    return CGPoint(x: right+16, y: origin.y)
  }
  private func viewPoint(_ point: CGPoint) -> CGPoint {
    CGPoint(x: point.x * viewport.zoom + viewport.offset.x,
      y: point.y * viewport.zoom + viewport.offset.y)
  }
  func cardRect(id: UUID) -> CGRect? {
    guard let card = cardsByID[id] else { return nil }
    let position: CGPoint
    if case .move(let dragged, _, _) = gesture, dragged == id, let draggedPosition { position = draggedPosition }
    else { position = card.position }
    return CGRect(origin: viewPoint(position),
      size: CGSize(width: cardSize.width * viewport.zoom, height: cardSize.height * viewport.zoom))
  }
  func outHandle(id: UUID) -> CGPoint? { cardRect(id: id).map { CGPoint(x: $0.maxX, y: $0.midY) } }
  func inHandle(id: UUID) -> CGPoint? { cardRect(id: id).map { CGPoint(x: $0.minX, y: $0.midY) } }
  private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
  private func card(at point: CGPoint) -> UUID? {
    document.cards.reversed().first { cardRect(id: $0.id)?.contains(point) == true }?.id
  }
  private func handle(at point: CGPoint, output: Bool) -> UUID? {
    document.cards.reversed().first { card in
      guard let p = output ? outHandle(id: card.id) : inHandle(id: card.id) else { return false }
      return hypot(p.x - point.x, p.y - point.y) <= 11
    }?.id
  }
  private func edge(at point: CGPoint) -> UUID? {
    document.edges.reversed().first { edge in
      guard let a = outHandle(id: edge.source), let b = inHandle(id: edge.target) else { return false }
      let dx = b.x-a.x, dy = b.y-a.y, length = dx*dx+dy*dy
      guard length > 0 else { return false }
      let t = min(1, max(0, ((point.x-a.x)*dx+(point.y-a.y)*dy)/length))
      return hypot(point.x-(a.x+t*dx), point.y-(a.y+t*dy)) <= 7
    }?.id
  }
  private func connect(_ source: UUID, _ target: UUID) {
    guard source != target else { return }
    _ = onConnect?(source, target)
    connectionSource = nil; connectionMode=false; updateSelection(); needsDisplay = true
  }
  func beginConnection() {
    guard !navigationOnly else {return}
    if connectionMode { cancelConnection();updateSelection();return }
    panTool=false;connectionMode=true;connectionSource=selectedCard;updateSelection()
  }
  override func mouseDown(with event: NSEvent) {
    window?.makeFirstResponder(self)
    let p = point(event); pointer = p
    if panTool {gesture = .pan(start:p,original:viewport.offset);refreshSelectionActions();return}
    if !navigationOnly, let source = connectionSource, let target = card(at: p), source != target {
      connect(source, target); return
    }
    if !navigationOnly, let id = handle(at: p, output: true) {
      selectCard(id); gesture = .connect(id); needsDisplay = true; return
    }
    if let id = card(at: p) {
      selectCard(id)
      if event.clickCount >= 2 { if canOpen(id){onOpen?(id)}; return }
      if !navigationOnly,connectionMode {connectionSource=id;updateSelection();return}
      if !navigationOnly,let original = document.cards.first(where: { $0.id == id })?.position {
        gesture = .move(id, start: p, original: original)
      }
    } else if !navigationOnly,let id = edge(at: p) {
      selectEdge(id)
    } else {
      connectionSource = nil; selectCard(nil)
      gesture = .pan(start: p, original: viewport.offset)
    }
  }
  override func mouseDragged(with event: NSEvent) {
    let p = point(event); pointer = p
    switch gesture {
    case .move(_, let start, let original):
      draggedPosition = CGPoint(x: original.x + (p.x-start.x)/viewport.zoom, y: original.y + (p.y-start.y)/viewport.zoom)
    case .pan(let start, let original):
      viewport.offset = CGPoint(x: original.x+p.x-start.x, y: original.y+p.y-start.y)
    case .connect, .none: break
    }
    refreshSelectionActions();needsDisplay = true
  }
  override func mouseUp(with event: NSEvent) {
    let p = point(event)
    let finished = gesture; gesture = nil
    switch finished {
    case .move(let id, _, _):
      if let position = draggedPosition { _ = onMove?(id, position) }
    case .connect(let id):
      if let target = handle(at: p, output: false) ?? card(at: p), target != id { connect(id, target) }
    case .pan: _ = flushViewport()
    case .none: break
    }
    draggedPosition = nil; refreshSelectionActions();needsDisplay = true
  }
  override func rightMouseDown(with event:NSEvent) {
    if navigationOnly {
      if let menu=menu(for:event),!menu.items.isEmpty {NSMenu.popUpContextMenu(menu,with:event,for:self)}
      return
    }
    if let id=card(at:point(event)) {selectCard(id);if !selectedActions.isHidden {showSelectionMenu(actionsButton)}}
    else if !navigationOnly,let id=edge(at:point(event)) {selectEdge(id);let menu=NSMenu();let remove=NSMenuItem(title:"Убрать соединение",action:#selector(deleteSelection),keyEquivalent:"");remove.target=self;menu.addItem(remove);NSMenu.popUpContextMenu(menu,with:event,for:self)}
  }
  private func scheduleViewport() {
    viewportWork?.cancel()
    let work = DispatchWorkItem { [weak self] in _ = self?.flushViewport() }
    viewportWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
  }
  @discardableResult func flushViewport() -> Bool {
    viewportWork?.cancel(); viewportWork = nil
    if localCamera { _=onViewport?(viewport);refreshSelectionActions();return true }
    guard viewport != document.viewport else { return true }
    let success = onViewport?(viewport) ?? false
    if !success { viewport = document.viewport; needsDisplay = true }
    return success
  }
  func zoom(by multiplier: CGFloat, around pivot: CGPoint? = nil, persist: Bool = true) {
    let pivot = pivot ?? CGPoint(x: bounds.midX, y: bounds.midY)
    let fixed = worldPoint(pivot)
    viewport.zoom = min(4, max(0.2, viewport.zoom * multiplier))
    viewport.offset = CGPoint(x: pivot.x-fixed.x*viewport.zoom, y: pivot.y-fixed.y*viewport.zoom)
    needsDisplay = true
    if persist { _ = flushViewport() } else { scheduleViewport() }
  }
  func fit() {
    guard !document.cards.isEmpty else { viewport = ConnectionsMapViewport(); _ = flushViewport(); needsDisplay = true; return }
    let extent = document.cards.reduce(CGRect.null) { $0.union(CGRect(origin: $1.position, size: cardSize)) }
    let z = max(0.2, min(1.5, (bounds.width - 80)/max(1, extent.width), (bounds.height - 80)/max(1, extent.height)))
    viewport.zoom = z; viewport.offset = CGPoint(x: bounds.midX-extent.midX*z, y: bounds.midY-extent.midY*z)
    _ = flushViewport(); needsDisplay = true
  }
  override func scrollWheel(with event: NSEvent) {
    if event.modifierFlags.contains(.command) {
      zoom(by: exp(-event.scrollingDeltaY * 0.012), around: point(event), persist: false)
    } else {
      viewport.offset.x += event.scrollingDeltaX
      viewport.offset.y += event.scrollingDeltaY
      needsDisplay = true; scheduleViewport()
    }
  }
  override func magnify(with event: NSEvent) {
    zoom(by: max(0.1, 1 + event.magnification), around: point(event), persist: false)
  }
  override func keyDown(with event: NSEvent) {
    // Conventional keyboard context menu, scoped to this bottom canvas. The
    // same menu is exposed by VoiceOver's show-menu accessibility action.
    if navigationOnly,event.keyCode==109,event.modifierFlags.contains(.shift),
      event.modifierFlags.intersection([.command,.control,.option]).isEmpty {
      _=accessibilityPerformShowMenu();return
    }
    switch event.keyCode {
    case 48, 123, 124, 125, 126: // Tab/arrows cycle real cards.
      let ids = document.cards.map(\.id)
      guard !ids.isEmpty else { return }
      let current = selectedCard.flatMap { ids.firstIndex(of: $0) } ?? -1
      let reverse = event.modifierFlags.contains(.shift) || event.keyCode==123 || event.keyCode==126
      let next = reverse ? (current-1+max(2,ids.count)*2)%ids.count : (current+1)%ids.count
      selectCard(ids[next]);if let rect=cardRect(id:ids[next]),!bounds.contains(rect){focusCard(ids[next])}
    case 36, 76:
      if let source = connectionSource, let target = selectedCard, source != target { connect(source, target) }
      else if let selectedCard,canOpen(selectedCard) { onOpen?(selectedCard) }
    case 51, 117: if !navigationOnly {onDelete?()}
    case 53: cancelConnection();gesture=nil;draggedPosition=nil;selectCard(nil)
    default: super.keyDown(with: event)
    }
  }

  private func path(_ from: CGPoint, _ to: CGPoint, color: NSColor, dashed: Bool = false) {
    color.setStroke(); color.setFill()
    let line = NSBezierPath(); line.move(to: from); line.line(to: to); line.lineWidth = 1.8
    if dashed { line.setLineDash([5,4], count: 2, phase: 0) }
    line.stroke()
    let angle = atan2(to.y-from.y,to.x-from.x), size: CGFloat = 9
    let arrow = NSBezierPath()
    arrow.move(to: to)
    arrow.line(to: CGPoint(x: to.x-size*cos(angle-0.44), y: to.y-size*sin(angle-0.44)))
    arrow.line(to: CGPoint(x: to.x-size*cos(angle+0.44), y: to.y-size*sin(angle+0.44)))
    arrow.close(); arrow.fill()
  }
  override func draw(_ dirtyRect: NSRect) {
    ModernPalette.workspaceBackground.setFill(); dirtyRect.fill()
    let grid = max(18, 30 * viewport.zoom)
    let dx = viewport.offset.x.truncatingRemainder(dividingBy: grid)
    let dy = viewport.offset.y.truncatingRemainder(dividingBy: grid)
    ModernPalette.muted.withAlphaComponent(0.25).setFill()
    for x in stride(from: dx + floor((dirtyRect.minX-dx)/grid)*grid, through: dirtyRect.maxX, by: grid) {
      for y in stride(from: dy + floor((dirtyRect.minY-dy)/grid)*grid, through: dirtyRect.maxY, by: grid) {
        NSBezierPath(ovalIn: CGRect(x: x, y: y, width: 1.5, height: 1.5)).fill()
      }
    }
    for edge in document.edges {
      guard let from = outHandle(id: edge.source), let to = inHandle(id: edge.target) else { continue }
      path(from, to, color: selectedEdge == edge.id ? ModernPalette.accent : ModernPalette.muted)
    }
    if case .connect(let source) = gesture, let from = outHandle(id: source) {
      path(from, pointer, color: ModernPalette.accent, dashed: true)
    }
    for card in document.cards {
      guard let rect = cardRect(id: card.id), rect.insetBy(dx: -10, dy: -10).intersects(dirtyRect) else { continue }
      let info = presentation[card.noteID] ?? ConnectionsMapCardPresentation(title: "Недоступная заметка", available: false)
      let selected = selectedCard == card.id || connectionSource == card.id
      let target = { if case .connect(let source) = gesture { return source != card.id && rect.insetBy(dx: -8, dy: -8).contains(pointer) }; return false }()
      let box = NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9)
      (currentDocumentID == card.noteID ? ModernPalette.opaqueTint(ModernPalette.selection,over:ModernPalette.cardSurface) : ModernPalette.cardSurface).setFill(); box.fill()
      (selected || target ? ModernPalette.accent : info.available ? ModernPalette.line : NSColor.systemOrange).setStroke()
      box.lineWidth = selected || target ? 2 : 1; box.stroke()
      let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
      let titleFont = NSFont.systemFont(ofSize: max(7, min(22, 14*viewport.zoom)), weight: .medium)
      let detailsFont = NSFont.systemFont(ofSize: max(6, min(15, 11*viewport.zoom)))
      let padding = min(16, 12*viewport.zoom)
      let titleRect = CGRect(x: rect.minX+padding, y: rect.minY+max(2, 12*viewport.zoom),
        width: max(1, rect.width-2*padding), height: max(1, 20*viewport.zoom))
      (info.title as NSString).draw(in: titleRect, withAttributes: [.font: titleFont, .foregroundColor: ModernPalette.text, .paragraphStyle: paragraph])
      let detail = info.available ? (currentDocumentID == card.noteID ? "Текущая · " : "")+info.kindLabel : "Не найдена · …" + String(card.noteID.uuidString.suffix(8))
      (detail as NSString).draw(in: CGRect(x: titleRect.minX, y: titleRect.maxY+2, width: titleRect.width,
        height: max(1, 15*viewport.zoom)), withAttributes: [.font: detailsFont,
        .foregroundColor: info.available ? ModernPalette.muted : NSColor.systemOrange, .paragraphStyle: paragraph])
      for center in [inHandle(id: card.id), outHandle(id: card.id)].compactMap({ $0 }) {
        let radius:CGFloat=navigationOnly ? 3 : 5
        let handle = NSBezierPath(ovalIn: CGRect(x:center.x-radius,y:center.y-radius,width:radius*2,height:radius*2))
        ModernPalette.cardSurface.setFill(); handle.fill()
        (!navigationOnly && (selected || target) ? ModernPalette.accent : ModernPalette.muted).setStroke(); handle.lineWidth = navigationOnly ? 1 : 1.5;handle.stroke()
      }
    }
  }
}

/// One controller owns one editable map session at a time. Additional windows
/// have independent session revisions; stale edits never overwrite live maps.
final class ConnectionsMapController: NSWindowController, NSWindowDelegate {
  let root: URL
  private let candidates: () -> [URL]
  private let ensureID: (URL) throws -> UUID
  private let resolve: (UUID) -> URL?
  private let openNote: (UUID) -> Bool
  private let exportResolver: (() throws -> (UUID) -> URL?)?
  private let prepareExport: (() throws -> Void)?
  private let store: ConnectionsMapStore
  private(set) var session: ConnectionsMapSession?
  private(set) var maps: [ConnectionsMapRecord] = []
  let canvas = ConnectionsMapCanvas()
  let content = NSView()
  private(set) var isHostedInWorkspace = false
  var canMountInWorkspace: Bool { window?.attachedSheet == nil && picker == nil }
  private var picker: ConnectionsChoicePopup?
  private let cameraCache: ConnectionsCameraCache
  private let createNote: ((String) throws -> URL)?
  private var syncTimer: Timer?
  private var fileStamp = ""
  var onDetach: (() -> Void)?
  private let toolsDock = NSStackView()
  private let zoomDock = NSStackView()
  private var children: [ConnectionsMapController] = []
  private var onClosed: (() -> Void)?
  private lazy var mapPicker=connectionsSelector(title:"Выбрать карту",target:self,action:#selector(showMapPicker(_:)),id:"connectionsMapPicker")
  private let status = NSTextField(labelWithString: "")
  private let zoomLabel = NSTextField(labelWithString: "100%")
  private var controls: [String: ModernButton] = [:]
  private var compactToolbar: Bool?
  private var stale = false
  private var messageIsError = false
  private var loadFailed = false
  private var selectedMapID: UUID?
  private var presentationCache: [UUID: ConnectionsMapCardPresentation] = [:]
  var currentMapID: UUID? { session?.record.id }

  init(root: URL, candidates: @escaping () -> [URL], ensureID: @escaping (URL) throws -> UUID,
       resolve: @escaping (UUID) -> URL?, openNote: @escaping (UUID) -> Bool,
       exportResolver: (() throws -> (UUID) -> URL?)? = nil,
       prepareExport: (() throws -> Void)? = nil,
       createNote: ((String) throws -> URL)? = nil, cameraRole: String? = "full") {
    self.createNote=createNote;cameraCache=ConnectionsCameraCache(root:root,role:cameraRole)
    self.root = root.standardizedFileURL
    self.candidates = candidates; self.ensureID = ensureID; self.resolve = resolve; self.openNote = openNote
    self.exportResolver = exportResolver; self.prepareExport = prepareExport
    store = ConnectionsMapStore(root: root)
    let window = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 1020,height: 660),
      styleMask: [.titled,.closable,.miniaturizable,.resizable], backing: .buffered, defer: false)
    super.init(window: window)
    window.identifier = NSUserInterfaceItemIdentifier("connectionsMapWindow")
    window.title = "Граф связей · knota"
    window.minSize = CGSize(width: 720,height: 430)
    window.isReleasedWhenClosed = false; window.delegate = self
    window.center()
    setup(window)
    canvas.onMove = { [weak self] id, position in self?.change { try $0.move(id, to: position) } ?? false }
    canvas.canDropDocument={[weak self] url in guard let self else{return false};return self.session != nil && !self.stale && !self.loadFailed && NoteLinkIdentity.containedRegularNote(url,root:self.root)}
    canvas.onDropDocument={[weak self] url,position in self?.addNote(url,at:position) ?? false}
    canvas.onConnect = { [weak self] a,b in self?.change { _ = try $0.connect(from:a,to:b) } ?? false }
    canvas.localCamera=true
    canvas.onViewport = { [weak self] viewport in
      guard let self,let id=self.currentMapID else{return true}
      self.cameraCache.save(viewport,for:id);self.refreshControls();return true
    }
    canvas.onOpen = { [weak self] id in self?.openCard(id) }
    canvas.onDelete = { [weak self] in self?.removeSelected() }
    canvas.onSelection = { [weak self] in self?.refreshControls() }
    syncTimer=Timer.scheduledTimer(withTimeInterval:0.65,repeats:true){[weak self] _ in self?.refreshExternalMapIfVisible()}
  }
  deinit {syncTimer?.invalidate()}
  required init?(coder: NSCoder) { nil }
  private func button(_ title: String, id: String, symbol: String? = nil, action: Selector,
                      role: ModernButton.Role = .plain) -> ModernButton {
    let button = ModernButton(title: title, target: self, action: action)
    button.identifier = NSUserInterfaceItemIdentifier(id); button.setAccessibilityIdentifier(id)
    button.setAccessibilityLabel(title); button.role = role; button.controlSize = .small
    if let symbol { button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil); button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading }
    controls[id] = button
    return button
  }
  private func setup(_ window: NSWindow) {
    let host=content;host.identifier=NSUserInterfaceItemIdentifier("connectionsMapContent");host.wantsLayer=true
    host.layer?.backgroundColor=ModernPalette.surface.cgColor;window.contentView=host
    let search=connectionIcon("Найти карточку",symbol:"magnifyingglass",target:self,action:#selector(showCardSearch(_:)),id:"connectionsMapSearch")
    controls["connectionsMapSearch"]=search
    let actions=ModernButton.menuTrigger("Действия карты",target:self,action:#selector(showMapActions(_:)));actions.identifier=NSUserInterfaceItemIdentifier("connectionsMapActions")
    let spacer=NSView();spacer.setContentHuggingPriority(.defaultLow,for:.horizontal)
    status.font = .systemFont(ofSize:11);status.textColor=ModernPalette.muted;status.lineBreakMode = .byTruncatingTail
    status.identifier=NSUserInterfaceItemIdentifier("connectionsMapStatus");status.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
    let top=NSStackView(views:[mapPicker,search,spacer,status,actions]);top.orientation = .horizontal;top.alignment = .centerY;top.spacing=ModernSpacing.controlGap
    top.identifier=NSUserInterfaceItemIdentifier("connectionsMapTopBar")
    let add=button("Добавить заметку",id:"connectionsMapAdd",symbol:"plus",action:#selector(pickNote(_:)),role:.primary)
    let connect=connectionIcon("Соединить карточки",symbol:"link",target:self,action:#selector(beginConnection),id:"connectionsMapConnect")
    let hand=connectionIcon("Перемещение поля",symbol:"hand.raised",target:self,action:#selector(togglePan),id:"connectionsMapPan")
    let undo=connectionIcon("Отменить действие",symbol:"arrow.uturn.backward",target:self,action:#selector(undoMap),id:"connectionsMapUndo")
    let redo=connectionIcon("Повторить действие",symbol:"arrow.uturn.forward",target:self,action:#selector(redoMap),id:"connectionsMapRedo")
    undo.keyEquivalent="z";undo.keyEquivalentModifierMask=[.command];redo.keyEquivalent="z";redo.keyEquivalentModifierMask=[.command,.shift]
    for (id,control) in [("connectionsMapConnect",connect),("connectionsMapPan",hand),("connectionsMapUndo",undo),("connectionsMapRedo",redo)]{controls[id]=control}
    toolsDock.setViews([add,connect,hand,undo,redo],in:.center);toolsDock.identifier=NSUserInterfaceItemIdentifier("connectionsMapToolsBar")
    let minus=connectionIcon("Уменьшить масштаб",symbol:"minus",target:self,action:#selector(zoomOut),id:"connectionsMapZoomOut")
    let plus=connectionIcon("Увеличить масштаб",symbol:"plus",target:self,action:#selector(zoomIn),id:"connectionsMapZoomIn")
    let fit=connectionIcon("Вместить граф",symbol:"arrow.up.left.and.arrow.down.right",target:self,action:#selector(fitMap),id:"connectionsMapFit")
    controls["connectionsMapZoomOut"]=minus;controls["connectionsMapZoomIn"]=plus;controls["connectionsMapFit"]=fit
    zoomLabel.font = .monospacedDigitSystemFont(ofSize:11,weight:.medium);zoomLabel.alignment = .center
    zoomDock.setViews([fit,minus,zoomLabel,plus],in:.center);zoomDock.identifier=NSUserInterfaceItemIdentifier("connectionsMapZoomDock")
    for dock in [toolsDock,zoomDock] {dock.orientation = .horizontal;dock.alignment = .centerY;dock.spacing=ModernSpacing.controlGap;dock.edgeInsets=NSEdgeInsets(top:4,left:8,bottom:4,right:8);dock.wantsLayer=true;dock.layer?.cornerRadius=15;dock.layer?.borderWidth=0.5}
    for view in [canvas,top,toolsDock,zoomDock] {view.translatesAutoresizingMaskIntoConstraints=false;host.addSubview(view)}
    canvas.selectionExclusionRects={[weak self] in
      guard let self else{return []}
      return [self.toolsDock,self.zoomDock].filter{!$0.isHiddenOrHasHiddenAncestor && $0.window===self.canvas.window}.map{$0.convert($0.bounds,to:self.canvas)}
    }
    let center=toolsDock.centerXAnchor.constraint(equalTo:host.centerXAnchor);center.priority = .defaultHigh
    NSLayoutConstraint.activate([
      top.topAnchor.constraint(equalTo:host.topAnchor,constant:ModernSpacing.xs),top.leadingAnchor.constraint(equalTo:host.leadingAnchor,constant:ModernSpacing.md),top.trailingAnchor.constraint(equalTo:host.trailingAnchor,constant:-ModernSpacing.md),top.heightAnchor.constraint(equalToConstant:32),mapPicker.widthAnchor.constraint(lessThanOrEqualToConstant:300),mapPicker.widthAnchor.constraint(greaterThanOrEqualToConstant:110),
      canvas.topAnchor.constraint(equalTo:top.bottomAnchor,constant:ModernSpacing.xs),canvas.leadingAnchor.constraint(equalTo:host.leadingAnchor),canvas.trailingAnchor.constraint(equalTo:host.trailingAnchor),canvas.bottomAnchor.constraint(equalTo:host.bottomAnchor),
      center,toolsDock.leadingAnchor.constraint(greaterThanOrEqualTo:host.leadingAnchor,constant:ModernSpacing.md),toolsDock.trailingAnchor.constraint(lessThanOrEqualTo:zoomDock.leadingAnchor,constant:-ModernSpacing.sm),toolsDock.bottomAnchor.constraint(equalTo:host.bottomAnchor,constant:-ModernSpacing.md),
      zoomDock.trailingAnchor.constraint(equalTo:host.trailingAnchor,constant:-ModernSpacing.md),zoomDock.bottomAnchor.constraint(equalTo:toolsDock.bottomAnchor),zoomLabel.widthAnchor.constraint(equalToConstant:40)
    ])
    for control in controls.values {control.heightAnchor.constraint(equalToConstant:28).isActive=true;control.setContentHuggingPriority(.required,for:.horizontal)}
  }
  private func adaptToolbar(width:CGFloat) {
    let compact=width<620;guard compactToolbar != compact else{return};compactToolbar=compact
    if let add=controls["connectionsMapAdd"] {add.title=compact ? "" : "Добавить заметку";add.imagePosition=compact ? .imageOnly : .imageLeading;add.setAccessibilityLabel("Добавить заметку");add.toolTip="Добавить заметку";add.invalidateIntrinsicContentSize()}
  }
  @objc private func togglePan(){canvas.panTool.toggle()}
  @objc private func showMapActions(_ sender:NSButton){
    let menu=NSMenu();menu.autoenablesItems=false
    let ready=session != nil && !stale && !loadFailed
    func add(_ title:String,_ action:Selector,_ id:String,_ enabled:Bool=true){let row=NSMenuItem(title:title,action:action,keyEquivalent:"");row.target=self;row.identifier=NSUserInterfaceItemIdentifier(id);row.isEnabled=enabled;menu.addItem(row)}
    add("Новая карта…",#selector(promptNewMap),"connectionsMapNew",!loadFailed)
    add("Переименовать…",#selector(promptRename),"connectionsMapRename",ready)
    if onDetach != nil {add("Вынести в отдельное окно",#selector(detachCurrent),"connectionsMapDetach")}
    add("Новое окно той же карты",#selector(openAnotherWindow),"connectionsMapNewWindow",ready)
    add("Перечитать",#selector(reloadMap),"connectionsMapReload")
    add("Экспорт…",#selector(promptExport),"connectionsMapExport",ready)
    if canvas.selectedEdge != nil {add("Убрать соединение",#selector(removeSelected),"connectionsMapDelete",ready)}
    menu.addItem(.separator());add("Удалить карту…",#selector(promptRemoveMap),"connectionsMapRemoveMap",ready)
    ModernDropdown.present(menu:menu,anchor:sender)
  }
  @objc private func detachCurrent(){onDetach?()}
  private func showChoice(anchor:NSView,choices:[ConnectionsChoice],prompt:String,empty:String,newTitle:String?=nil,
                          choose:@escaping(ConnectionsChoice)->Void,create:(()->Void)?=nil) {
    picker?.close();let popup=ConnectionsChoicePopup(choices:choices,prompt:prompt,empty:empty,newTitle:newTitle,onChoose:choose,onNew:create)
    popup.onClose={[weak self,weak popup] in if self?.picker===popup {self?.picker=nil}}
    picker=popup;popup.present(anchor:anchor)
  }
  @objc private func showMapPicker(_ sender:NSButton){refreshCatalog();showChoice(anchor:sender,
    choices:maps.map{ConnectionsChoice(key:$0.id.uuidString,title:$0.name,detail:"\($0.document.cards.count) карточек",selected:$0.id==currentMapID)},prompt:"Поиск карты",empty:"Нет подходящих карт",newTitle:loadFailed ? nil : "Новая карта…",choose:{[weak self] option in if let id=UUID(uuidString:option.key){_=self?.chooseMap(id)}},create:{[weak self] in self?.promptNewMap()})}
  @objc private func showCardSearch(_ sender:NSButton){showChoice(anchor:sender,choices:canvas.cardChoices(),prompt:"Поиск на карте",empty:"Нет подходящих карточек",choose:{[weak self] option in guard let self,let id=UUID(uuidString:option.key) else{return};self.canvas.selectCard(id);self.canvas.focusCard(id);self.content.window?.makeFirstResponder(self.canvas)})}
  private func refreshExternalMapIfVisible(){
    guard content.window?.isVisible==true,!content.isHiddenOrHasHiddenAncestor,!canvas.isInteracting,picker==nil else{return}
    let stamp=mapFileStamp(store);guard fileStamp != stamp else{return};fileStamp=stamp
    refreshCatalog();guard stale,!loadFailed else{return}
    reloadMap()
  }
  func windowDidResize(_ notification: Notification) {
    if !isHostedInWorkspace { refreshHostedLayout() }
  }
  func refreshHostedLayout() {
    content.effectiveAppearance.performAsCurrentDrawingAppearance {
      content.layer?.backgroundColor = ModernPalette.surface.cgColor
      status.textColor = messageIsError ? .systemRed : ModernPalette.muted
      for dock in [toolsDock,zoomDock]{dock.layer?.backgroundColor=ModernPalette.surface.cgColor;dock.layer?.borderColor=ModernPalette.line.cgColor}
    }
    adaptToolbar(width: content.bounds.width)
    canvas.needsDisplay = true
  }
  func applyTheme(owner: NSWindow) {
    window?.appearance = owner.effectiveAppearance
    refreshHostedLayout()
    children.forEach { $0.applyTheme(owner: owner) }
  }
  private func preparePresentation(owner: NSWindow?, mapID: UUID? = nil) {
    if let owner { window?.appearance = owner.effectiveAppearance }
    refreshCatalog()
    // Selecting the already-active map again would replace its session and
    // erase undo/redo history. Moving between surfaces retains this session.
    if let id = mapID ?? selectedMapID ?? maps.first?.id, session?.record.id != id { _ = selectMap(id) }
    else { refreshResolvedNotes() }
    if session == nil && maps.isEmpty && !loadFailed { message("Создай именованную карту, чтобы добавить заметки.") }
  }
  /// One live map content tree is reparented between the main workspace and
  /// its own window. Never steal the owner of an in-progress picker sheet.
  @discardableResult func mountInWorkspace(owner: NSWindow, target: NSView) -> Bool {
    guard let window, window.attachedSheet == nil, owner.attachedSheet == nil, picker == nil else { return false }
    if !isHostedInWorkspace {
      _ = canvas.flushViewport()
      preparePresentation(owner: owner)
      window.orderOut(nil)
      if window.contentView === content { window.contentView = NSView() }
      isHostedInWorkspace = true
    }
    if content.superview !== target { content.removeFromSuperview(); target.addSubview(content) }
    content.translatesAutoresizingMaskIntoConstraints = true
    content.autoresizingMask = [.width, .height]; content.frame = target.bounds
    refreshHostedLayout()
    return true
  }
  /// Return the same content to its window without opening either window.
  /// Caller decides whether an explicit detach should show it.
  func restoreStandalone(cancelPicker: Bool = false) -> Bool {
    guard let window else { return false }
    if !isHostedInWorkspace { return true }
    if cancelPicker { picker?.close(); picker = nil }
    guard picker == nil else { return false }
    _ = canvas.flushViewport()
    content.removeFromSuperview()
    content.translatesAutoresizingMaskIntoConstraints = true
    content.autoresizingMask = [.width, .height]
    window.contentView = content
    isHostedInWorkspace = false
    refreshHostedLayout()
    return true
  }
  func present(owner: NSWindow?, mapID: UUID? = nil) {
    guard restoreStandalone() else { return }
    preparePresentation(owner: owner, mapID: mapID)
    showWindow(nil)
    refreshHostedLayout()
    content.layoutSubtreeIfNeeded()
    window?.makeKeyAndOrderFront(nil); window?.makeFirstResponder(canvas)
  }
  private func message(_ text: String, error: Bool = false) {
    messageIsError = error
    status.stringValue = text; status.textColor = error ? .systemRed : ModernPalette.muted
    status.toolTip = text
  }
  private func refreshCatalog() {
    do {
      maps = try store.load().catalog.maps; loadFailed = false;fileStamp=mapFileStamp(store)
      if let session, maps.first(where: { $0.id == session.record.id })?.revision != session.record.revision {
        stale = true; message("Карта изменена в другом окне. Перечитай её перед редактированием.",error:true)
      }
    } catch { loadFailed = true; message(error.localizedDescription,error:true) }
    rebuildPicker()
    refreshControls()
  }
  private func rebuildPicker() {
    mapPicker.title=session?.record.name ?? "Выбрать карту";mapPicker.toolTip=mapPicker.title;mapPicker.invalidateIntrinsicContentSize()
  }
  @discardableResult func chooseMap(_ id:UUID)->Bool {
    refreshCatalog();guard !loadFailed else{return false}
    if currentMapID==id && !stale {return true}
    return selectMap(id)
  }
  @discardableResult func createMap(named name: String) -> Bool {
    guard !loadFailed, canvas.flushViewport() else { return false }
    do {
      let record = try store.create(name:name); refreshCatalog()
      return selectMap(record.id)
    } catch { message(error.localizedDescription,error:true); return false }
  }
  @discardableResult func selectMap(_ id: UUID) -> Bool {
    guard canvas.flushViewport() else { return false }
    do {
      session = try ConnectionsMapSession(root:root,mapID:id)
      selectedMapID=id; stale=false; loadFailed=false
      canvas.selectCard(nil);refreshCatalog();refreshResolvedNotes(resetViewport:true)
      canvas.installCamera(cameraCache.camera(for:id) ?? session?.document.viewport ?? ConnectionsMapViewport())
      message("")
      window?.title=(session?.record.name ?? "Карта заметок")+" · knota"
      return true
    } catch { message(error.localizedDescription,error:true); return false }
  }
  func askNewMapName() -> String? { askName(title: "Новая карта") }
  private func askName(title: String, value: String = "", placeholder: String = "Название карты") -> String? {
    let alert=NSAlert(); alert.messageText=title
    let field=NSTextField(frame:NSRect(x:0,y:0,width:260,height:24)); field.stringValue=value; field.placeholderString=placeholder
    alert.accessoryView=field; alert.addButton(withTitle:"Сохранить"); alert.addButton(withTitle:"Отмена")
    guard alert.runModal() == .alertFirstButtonReturn else { return nil }
    return field.stringValue
  }
  @objc private func promptNewMap() { if let name=askName(title:"Новая карта") { _ = createMap(named:name) } }
  @objc private func promptRename() {
    guard let session, let name=askName(title:"Переименовать карту",value:session.record.name) else { return }
    _ = change { try $0.rename(name) }
    window?.title=(self.session?.record.name ?? "Карта заметок")+" · knota"
  }
  @objc private func promptRemoveMap() {
    guard let session, canvas.flushViewport() else { return }
    let alert=NSAlert(); alert.messageText="Удалить карту «\(session.record.name)»?"
    alert.informativeText="Заметки и их Markdown-ссылки останутся без изменений."
    alert.addButton(withTitle:"Удалить карту"); alert.addButton(withTitle:"Отмена")
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    do {
      try store.remove(session.record); self.session=nil; selectedMapID=nil
      stale=false; refreshCatalog()
      if let id=maps.first?.id { _ = selectMap(id) } else { refreshResolvedNotes(resetViewport:true); message("Карта удалена. Заметки сохранены.") }
    } catch { mutationFailed(error) }
  }
  @objc private func openAnotherWindow() {
    guard let id=currentMapID else { return }
    let other=ConnectionsMapController(root:root,candidates:candidates,ensureID:ensureID,resolve:resolve,openNote:openNote,exportResolver:exportResolver,prepareExport:prepareExport,createNote:createNote,cameraRole:nil)
    children.append(other)
    other.onClosed={ [weak self,weak other] in self?.children.removeAll { $0 === other } }
    other.present(owner:content.window ?? window,mapID:id)
  }
  @objc func reloadMap() {
    do {
      if let session { try session.reload() }
      stale=false; loadFailed=false; refreshCatalog()
      if session == nil, let id=maps.first?.id { _ = selectMap(id) }
      refreshResolvedNotes(resetViewport:true); message("Карта перечитана")
    } catch {
      // A damaged/unreadable file is not an empty writable map. Keep the
      // last known composition visible but block writes until a good reload.
      refreshCatalog()
      if !loadFailed,let id=currentMapID,!maps.contains(where:{$0.id==id}) {
        session=nil;selectedMapID=nil;refreshResolvedNotes(resetViewport:false)
      } else {stale=true;refreshControls()}
      message(error.localizedDescription,error:true)
    }
  }
  func refreshResolvedNotes() {
    refreshResolvedNotes(resetViewport:false)
    children.forEach { $0.refreshResolvedNotes() }
  }
  /// Called before switching library roots so no descendant keeps an old root
  /// presentation alive. Each window flushes its own pending viewport.
  func closeAll() {
    picker?.close(); picker = nil
    let descendants = children
    descendants.forEach { $0.closeAll() }
    children.removeAll()
    _ = canvas.flushViewport()
    _ = restoreStandalone(cancelPicker: true)
    window?.close()
  }
  private func refreshResolvedNotes(resetViewport:Bool, reResolve:Bool = true) {
    let document=session?.document ?? ConnectionsMapDocument()
    let ids=Set(document.cards.map(\.noteID))
    var info=reResolve ? [:] : presentationCache.filter{ids.contains($0.key)}
    let missing=ConnectionsMapDocument(cards:document.cards.filter{info[$0.noteID]==nil})
    info.merge(connectionsPresentation(missing,root:root,resolve:resolve)){_,new in new}
    presentationCache = info
    canvas.install(document:session?.document ?? ConnectionsMapDocument(),presentation:info,resetViewport:resetViewport)
    refreshControls()
  }
  private func refreshControls() {
    let ready=session != nil && !stale && !loadFailed
    mapPicker.isEnabled = !loadFailed
    for id in ["connectionsMapAdd","connectionsMapConnect","connectionsMapPan","connectionsMapFit","connectionsMapZoomIn","connectionsMapZoomOut","connectionsMapSearch"] {controls[id]?.isEnabled=ready}
    controls["connectionsMapUndo"]?.isEnabled=ready && session?.canUndo==true
    controls["connectionsMapRedo"]?.isEnabled=ready && session?.canRedo==true
    controls["connectionsMapConnect"]?.showsSelection=true;controls["connectionsMapConnect"]?.state=canvas.connectionMode ? .on : .off
    controls["connectionsMapPan"]?.showsSelection=true;controls["connectionsMapPan"]?.state=canvas.panTool ? .on : .off
    zoomLabel.stringValue="\(Int((canvas.viewport.zoom*100).rounded()))%"
  }
  private func mutationFailed(_ error: Error) {
    if let mapError=error as? ConnectionsMapError, case .conflict = mapError { stale=true }
    message(error.localizedDescription,error:true)
    refreshResolvedNotes(resetViewport:true)
  }
  @discardableResult private func change(_ operation:(ConnectionsMapSession)throws->Void) -> Bool {
    guard let session,!stale,!loadFailed else { return false }
    do {
      try operation(session); refreshCatalog(); refreshResolvedNotes(resetViewport:false,reResolve:false)
      if !stale { message("Сохранено") }
      return true
    }
    catch { mutationFailed(error); return false }
  }
  @objc private func pickNote(_ sender:NSButton) {
    guard session != nil,!stale else{return}
    let entries=candidates().filter{NoteLinkIdentity.containedRegularNote($0,root:root)}.sorted{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}
    showChoice(anchor:sender,choices:entries.map{url in ConnectionsChoice(key:url.path,title:url.deletingPathExtension().lastPathComponent,
      detail:String(url.path.dropFirst(min(url.path.count,root.path.count+1))))},prompt:"Найти заметку или доску",empty:"Нет подходящих документов",newTitle:createNote == nil ? nil : "Создать заметку…",choose:{[weak self] option in _=self?.addNote(URL(fileURLWithPath:option.key))},create:{[weak self] in self?.promptCreateNote()})
  }
  private func promptCreateNote(){
    guard let createNote,let name=askName(title:"Новая заметка",placeholder:"Название заметки") else{return}
    do {let url=try createNote(name);_=addNote(url)} catch {message(error.localizedDescription,error:true)}
  }
  /// Explicit library intent selects the named map. Reuse its current undo
  /// session when it is still fresh, but reload a stale window explicitly
  /// before adding to avoid replacing somebody else's intervening edits.
  @discardableResult func addVerifiedDocument(_ noteID: UUID, toMap id: UUID) -> Bool {
    refreshCatalog()
    guard !loadFailed else { return false }
    if session?.record.id != id || stale { guard selectMap(id) else { return false } }
    guard canvas.flushViewport() else { return false }
    return insertNoteIdentity(noteID)
  }
  @discardableResult func addVerifiedDocument(_ noteID: UUID, toNewMapNamed name: String) -> Bool {
    guard createMap(named: name) else { return false }
    return insertNoteIdentity(noteID)
  }
  @discardableResult func addNote(_ url: URL, at position: CGPoint? = nil) -> Bool {
    guard session != nil,!stale,!loadFailed,NoteLinkIdentity.containedRegularNote(url,root:root),canvas.flushViewport() else { return false }
    do { return insertNoteIdentity(try ensureID(url), at: position) }
    catch { mutationFailed(error); return false }
  }
  private func insertNoteIdentity(_ id: UUID, at position: CGPoint? = nil) -> Bool {
    if let existing = session?.document.cards.first(where: { $0.noteID == id }) {
      canvas.selectCard(existing.id)
      message("Документ уже на этой карте")
      return true
    }
    let p=position ?? canvas.suggestedPosition()
    var added:UUID?
    let success=change{ added=try $0.add(noteID:id,at:p) }
    if success { canvas.selectCard(added) }
    return success
  }
  private func openCard(_ card:UUID) {
    guard let note=session?.document.cards.first(where:{$0.id==card})?.noteID else{return}
    guard canvas.flushViewport() else{return}
    let wasHosted = isHostedInWorkspace
    if openNote(note) { if !wasHosted { window?.close() } }
    else { message("Заметка недоступна или её открытие отменено.",error:true) }
  }
  @objc private func openSelected(){if let id=canvas.selectedCard {openCard(id)}}
  @objc private func beginConnection(){canvas.beginConnection();message(canvas.connectionMode ? "Выбери две карточки для соединения." : "") }
  @objc func removeSelected(){
    if let id=canvas.selectedEdge {_=change{try $0.remove(edge:id)}}
    else if let id=canvas.selectedCard {_=change{try $0.remove(card:id)}}
  }
  @objc func undoMap(){_=change{try $0.undo()}}
  @objc func redoMap(){_=change{try $0.redo()}}
  @objc private func zoomIn(){canvas.zoom(by:1.2)}
  @objc private func zoomOut(){canvas.zoom(by:1/1.2)}
  @objc private func fitMap(){canvas.fit()}
  @objc private func promptExport(){
    guard let record=session?.record,!stale,canvas.flushViewport() else{return}
    let panel=NSSavePanel(); panel.title="Экспорт карты и заметок"
    panel.nameFieldStringValue=record.name.replacingOccurrences(of:"/",with:"-")
    panel.message="Будет создана новая папка. Существующие файлы не перезаписываются."
    guard panel.runModal() == .OK,let destination=panel.url else{return}
    do {
      let result=try exportMap(to:destination)
      message("Экспортировано заметок: \(result.copiedNotes) · Недоступно: \(result.missingNotes.count)"+(result.warnings.isEmpty ? "" : " · Есть предупреждения"),error:!result.missingNotes.isEmpty || !result.warnings.isEmpty)
    } catch {message(error.localizedDescription,error:true)}
  }
  @discardableResult func exportMap(to destination:URL)throws->ConnectionsMapExportResult{
    guard !stale, canvas.flushViewport(), let record = session?.record,
      try store.load().catalog.maps.first(where: { $0.id == record.id })?.revision == record.revision
    else { throw ConnectionsMapError.conflict }
    try prepareExport?()
    let snapshotResolver = try exportResolver?() ?? resolve
    return try ConnectionsMapExport.write(record:record,root:root,destination:destination,resolve:snapshotResolver)
  }
  func windowShouldClose(_ sender:NSWindow)->Bool { picker?.close(); _=canvas.flushViewport();return true }
  func windowWillClose(_ notification:Notification){ picker?.close(); picker=nil; onClosed?() }
}

/// The lower panel is a genuine view of a saved map, not a separately editable
/// copy. Navigation has independent pan/zoom and cannot move/delete cards or
/// edges. Explicit Add/Create are persisted through the existing CAS store.
final class BottomConnectionsMapView: NSView {
  let root:URL
  let canvas=ConnectionsMapCanvas()
  private let store:ConnectionsMapStore
  private let cameraCache:ConnectionsCameraCache
  private let resolve:(UUID)->URL?
  private let openDocument:(UUID)->Bool
  private let currentDocument:()->UUID?
  private let ensureCurrentID:() throws -> UUID
  private let expand:(UUID?)->Void
  private let closePanel:()->Void
  private(set) var currentMapID:UUID?
  var onMapChanged:((UUID?)->Void)?
  var onCollapse:(()->Void)?
  private var currentID:UUID?
  private var maps:[ConnectionsMapRecord]=[]
  private var picker:ConnectionsChoicePopup?
  private var fileStamp=""
  private var loadFailed=false
  private var initialized=false
  private var initialFocus:UUID?
  private var timer:Timer?
  private lazy var mapPicker=connectionsSelector(title:"Выбрать карту",target:self,action:#selector(showMapPicker(_:)),id:"bottomConnectionsMapPicker")
  private lazy var search=connectionIcon("Поиск на карте",symbol:"magnifyingglass",target:self,action:#selector(showCardSearch(_:)),id:"bottomConnectionsMapSearch")
  private lazy var expandButton=connectionIcon("Открыть карту полностью",symbol:"arrow.up.right.and.arrow.down.left",target:self,action:#selector(expandMap),id:"bottomConnectionsMapExpand")
  private lazy var closeButton=connectionIcon("Закрыть карту",symbol:"xmark",target:self,action:#selector(closeMap),id:"bottomConnectionsMapClose")
  private lazy var addCurrent=ModernButton(title:"Добавить текущую заметку",target:self,action:#selector(addCurrentDocument))
  private let feedback=NSTextField(labelWithString:"")
  private let zoomLabel=NSTextField(labelWithString:"100%")
  private let banner=NSStackView()
  private let zoomDock=NSStackView()
  init(root:URL,preferredMapID:UUID?,resolve:@escaping(UUID)->URL?,openDocument:@escaping(UUID)->Bool,
       currentDocument:@escaping()->UUID?,ensureCurrentID:@escaping()throws->UUID,
       expand:@escaping(UUID?)->Void,close:@escaping()->Void) {
    self.root=root.standardizedFileURL;store=ConnectionsMapStore(root:root);cameraCache=ConnectionsCameraCache(root:root,role:"bottom")
    self.currentMapID=preferredMapID;self.resolve=resolve;self.openDocument=openDocument;self.currentDocument=currentDocument
    self.ensureCurrentID=ensureCurrentID;self.expand=expand;closePanel=close
    super.init(frame:.zero)
    identifier=NSUserInterfaceItemIdentifier("bottomConnectionsMap");setAccessibilityIdentifier("bottomConnectionsMap");setAccessibilityLabel("Карта под заметкой")
    wantsLayer=true;layer?.cornerRadius=ModernPalette.panelRadius;layer?.masksToBounds=true;layer?.borderWidth=0.5
    canvas.identifier=NSUserInterfaceItemIdentifier("bottomConnectionsMapCanvas");canvas.setAccessibilityIdentifier("bottomConnectionsMapCanvas")
    canvas.navigationOnly=true;canvas.localCamera=true
    canvas.onOpen={[weak self] card in
      guard let self,let id=self.canvas.documentID(for:card),self.canvas.canOpen(card) else{return}
      if self.openDocument(id) {self.sync(currentID:self.currentDocument())}
    }
    canvas.onRevealFull={[weak self] in self?.expandMap()}
    canvas.appendNavigationMenuItems={[weak self] menu in self?.appendMapContextItems(menu)}
    canvas.onViewport={[weak self] viewport in
      guard let self else{return true};if let id=self.currentMapID{self.cameraCache.save(viewport,for:id)};self.updateControls();return true
    }
    canvas.onSelection={[weak self] in self?.updateControls()}
    setup();applyAppearance()
    timer=Timer.scheduledTimer(withTimeInterval:0.65,repeats:true){[weak self] _ in
      guard let self,self.window?.isVisible==true,!self.isHiddenOrHasHiddenAncestor,!self.canvas.isInteracting,self.picker==nil else{return}
      let stamp=mapFileStamp(self.store);if stamp != self.fileStamp{self.reloadIfNeeded()}
    }
  }
  required init?(coder:NSCoder){nil}
  deinit{timer?.invalidate()}
  private func setup(){
    let spacer=NSView();spacer.setContentHuggingPriority(.defaultLow,for:.horizontal)
    let header=NSStackView(views:[mapPicker,search,spacer,expandButton,closeButton])
    header.orientation = .horizontal;header.alignment = .centerY;header.spacing=ModernSpacing.controlGap
    header.identifier=NSUserInterfaceItemIdentifier("bottomConnectionsMapHeader")
    addCurrent.role = .primary;addCurrent.controlSize = .small;addCurrent.identifier=NSUserInterfaceItemIdentifier("bottomConnectionsMapAddCurrent");addCurrent.setAccessibilityLabel("Добавить текущую заметку")
    feedback.font = .systemFont(ofSize:11);feedback.textColor=ModernPalette.muted;feedback.lineBreakMode = .byTruncatingTail
    feedback.identifier=NSUserInterfaceItemIdentifier("bottomConnectionsMapStatus");feedback.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
    banner.setViews([feedback,addCurrent],in:.center);banner.orientation = .vertical;banner.alignment = .leading;banner.spacing=ModernSpacing.xs
    banner.edgeInsets=NSEdgeInsets(top:6,left:8,bottom:6,right:8);banner.wantsLayer=true;banner.layer?.cornerRadius=8;banner.layer?.borderWidth=0.5
    let minus=connectionIcon("Уменьшить масштаб",symbol:"minus",target:self,action:#selector(zoomOut),id:"bottomConnectionsMapZoomOut")
    let plus=connectionIcon("Увеличить масштаб",symbol:"plus",target:self,action:#selector(zoomIn),id:"bottomConnectionsMapZoomIn")
    let fit=connectionIcon("Вместить граф",symbol:"arrow.up.left.and.arrow.down.right",target:self,action:#selector(fitMap),id:"bottomConnectionsMapFit")
    zoomDock.setViews([fit,minus,zoomLabel,plus],in:.center);zoomDock.identifier=NSUserInterfaceItemIdentifier("bottomConnectionsMapZoomDock");zoomDock.orientation = .horizontal;zoomDock.alignment = .centerY;zoomDock.spacing=ModernSpacing.controlGap
    zoomDock.edgeInsets=NSEdgeInsets(top:3,left:6,bottom:3,right:6);zoomDock.wantsLayer=true;zoomDock.layer?.cornerRadius=12;zoomDock.layer?.borderWidth=0.5
    zoomLabel.font = .monospacedDigitSystemFont(ofSize:11,weight:.medium);zoomLabel.alignment = .center
    for view in [canvas,header,banner,zoomDock] {view.translatesAutoresizingMaskIntoConstraints=false;addSubview(view)}
    canvas.selectionExclusionRects={[weak self] in
      guard let self else{return []}
      return [self.banner,self.zoomDock].filter{!$0.isHiddenOrHasHiddenAncestor && $0.window===self.canvas.window}.map{$0.convert($0.bounds,to:self.canvas)}
    }
    NSLayoutConstraint.activate([
      header.topAnchor.constraint(equalTo:topAnchor,constant:ModernSpacing.xs),header.leadingAnchor.constraint(equalTo:leadingAnchor,constant:ModernSpacing.md),header.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-ModernSpacing.sm),header.heightAnchor.constraint(equalToConstant:28),mapPicker.widthAnchor.constraint(lessThanOrEqualToConstant:200),mapPicker.widthAnchor.constraint(greaterThanOrEqualToConstant:80),
      canvas.topAnchor.constraint(equalTo:header.bottomAnchor,constant:ModernSpacing.xs),canvas.leadingAnchor.constraint(equalTo:leadingAnchor),canvas.trailingAnchor.constraint(equalTo:trailingAnchor),canvas.bottomAnchor.constraint(equalTo:bottomAnchor),
      banner.leadingAnchor.constraint(equalTo:leadingAnchor,constant:ModernSpacing.sm),banner.topAnchor.constraint(equalTo:canvas.topAnchor,constant:ModernSpacing.sm),banner.trailingAnchor.constraint(lessThanOrEqualTo:trailingAnchor,constant:-ModernSpacing.sm),
      zoomDock.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-ModernSpacing.sm),zoomDock.bottomAnchor.constraint(equalTo:bottomAnchor,constant:-ModernSpacing.sm),zoomLabel.widthAnchor.constraint(equalToConstant:38)
    ])
  }
  override func viewDidChangeEffectiveAppearance(){super.viewDidChangeEffectiveAppearance();applyAppearance()}
  private func applyAppearance(){layer?.backgroundColor=ModernPalette.surface.cgColor;layer?.borderColor=ModernPalette.line.cgColor;feedback.textColor=ModernPalette.muted;for group in [banner,zoomDock]{group.layer?.backgroundColor=ModernPalette.surface.cgColor;group.layer?.borderColor=ModernPalette.line.cgColor};canvas.needsDisplay=true}
  override func layout(){super.layout();if let initialFocus,canvas.bounds.width>80,canvas.bounds.height>40 {self.initialFocus=nil;canvas.focusCard(initialFocus,zoom:0.9)}}
  private func readMaps()->Bool {
    do {maps=try store.load().catalog.maps;fileStamp=mapFileStamp(store);loadFailed=false;return true}
    catch {fileStamp=mapFileStamp(store);loadFailed=true;feedback.stringValue=error.localizedDescription;feedback.toolTip=feedback.stringValue;banner.isHidden=false;addCurrent.isHidden=true;return false}
  }
  /// Only initial entry considers membership. Subsequent document transitions
  /// and external map edits never silently change the explicitly chosen map.
  func sync(currentID:UUID?,chooseInitial:Bool=false){
    self.currentID=currentID;canvas.currentDocumentID=currentID
    guard readMaps() else {updateControls();return}
    if chooseInitial || !initialized {
      let preferred=currentMapID.flatMap{id in maps.first{$0.id==id}}
      let containing=currentID.flatMap{id in maps.first{$0.document.cards.contains{$0.noteID==id}}}
      let next=(preferred.flatMap{record in currentID.map{id in record.document.cards.contains{$0.noteID==id}}==true ? record : nil} ?? containing ?? preferred ?? maps.first)?.id
      initialized=true;selectMap(next,notify:true)
    } else {installSelectedMap(resetCamera:false)}
  }
  func reloadIfNeeded(){sync(currentID:currentDocument(),chooseInitial:false)}
  private func selectMap(_ id:UUID?,notify:Bool){
    let changed=currentMapID != id || canvas.document.cards.isEmpty
    if let previous=currentMapID,previous != id {cameraCache.save(canvas.viewport,for:previous)}
    currentMapID=id
    if changed {canvas.selectCard(nil)}
    installSelectedMap(resetCamera:changed)
    if notify {onMapChanged?(id)}
  }
  private func installSelectedMap(resetCamera:Bool){
    guard !loadFailed else{return}
    let record=maps.first{$0.id==currentMapID}
    let document=record?.document ?? ConnectionsMapDocument()
    canvas.install(document:document,presentation:connectionsPresentation(document,root:root,resolve:resolve))
    mapPicker.title=record?.name ?? "Выбрать карту";mapPicker.toolTip=mapPicker.title;mapPicker.invalidateIntrinsicContentSize()
    if resetCamera {
      if let id=record?.id,let saved=cameraCache.camera(for:id){canvas.installCamera(saved)}
      else if let card=document.cards.first(where:{$0.noteID==currentID}) ?? document.cards.first {initialFocus=card.id;needsLayout=true;layoutSubtreeIfNeeded()}
      else{canvas.installCamera(ConnectionsMapViewport())}
    }
    updateControls()
  }
  private func updateControls(){
    let record=maps.first{$0.id==currentMapID},hasCurrent=record?.document.cards.contains{$0.noteID==currentID}==true
    if !loadFailed {feedback.stringValue=record==nil ? "Заметка пока не добавлена на карту" : hasCurrent ? "" : "Заметка пока не добавлена на карту";feedback.toolTip=feedback.stringValue}
    banner.isHidden = !loadFailed && hasCurrent
    addCurrent.isHidden=loadFailed || record==nil || hasCurrent;addCurrent.isEnabled=record != nil && !loadFailed && !hasCurrent
    search.isEnabled=record?.document.cards.isEmpty==false && !loadFailed;expandButton.isEnabled=record != nil && !loadFailed
    zoomLabel.stringValue="\(Int((canvas.viewport.zoom*100).rounded()))%"
  }
  private func present(_ popup:ConnectionsChoicePopup,anchor:NSView){picker?.close();picker=popup;popup.onClose={[weak self,weak popup] in if self?.picker===popup {self?.picker=nil}};popup.present(anchor:anchor)}
  @objc private func showMapPicker(_ sender:NSButton){
    _=readMaps();present(ConnectionsChoicePopup(choices:maps.map{ConnectionsChoice(key:$0.id.uuidString,title:$0.name,detail:"\($0.document.cards.count) карточек",selected:$0.id==currentMapID)},prompt:"Поиск карты",empty:"Нет подходящих карт",newTitle:loadFailed ? nil : "Новая карта…",onChoose:{[weak self] option in self?.selectMap(UUID(uuidString:option.key),notify:true)},onNew:{[weak self] in self?.createMap()}),anchor:sender)
  }
  @objc private func showCardSearch(_ sender:NSButton){present(ConnectionsChoicePopup(choices:canvas.cardChoices(),prompt:"Поиск на карте",empty:"Нет подходящих карточек",onChoose:{[weak self] option in guard let self,let id=UUID(uuidString:option.key) else{return};self.canvas.selectCard(id);self.canvas.focusCard(id);self.window?.makeFirstResponder(self.canvas)}),anchor:sender)}
  private func createMap(){
    let alert=NSAlert();alert.messageText="Новая карта";let field=NSTextField(frame:NSRect(x:0,y:0,width:260,height:24));field.placeholderString="Название карты";alert.accessoryView=field;alert.addButton(withTitle:"Создать");alert.addButton(withTitle:"Отмена")
    guard alert.runModal() == .alertFirstButtonReturn else{return}
    do{let record=try store.create(name:field.stringValue);guard readMaps() else{return};selectMap(record.id,notify:true)}catch{feedback.stringValue=error.localizedDescription;banner.isHidden=false;feedback.toolTip=feedback.stringValue}
  }
  @objc private func addCurrentDocument(){
    guard let id=currentMapID,!loadFailed else{return}
    do{let noteID=try ensureCurrentID();let session=try ConnectionsMapSession(root:root,mapID:id);let card=try session.add(noteID:noteID,at:canvas.suggestedPosition());currentID=noteID;canvas.currentDocumentID=noteID;guard readMaps() else{return};installSelectedMap(resetCamera:false);canvas.selectCard(card);canvas.focusCard(card)}catch{feedback.stringValue=error.localizedDescription;feedback.toolTip=feedback.stringValue;banner.isHidden=false}
  }
  private func appendMapContextItems(_ menu:NSMenu) {
    let reveal=NSMenuItem(title:"Показать текущую заметку",action:#selector(showCurrent),keyEquivalent:"")
    reveal.target=self;reveal.identifier=NSUserInterfaceItemIdentifier("bottomConnectionsMapCurrent")
    reveal.isEnabled = !loadFailed && currentID.map { id in canvas.document.cards.contains(where:{$0.noteID==id}) }==true
    menu.addItem(reveal)
    if onCollapse != nil {
      let collapse=NSMenuItem(title:"Свернуть карту",action:#selector(collapseMap),keyEquivalent:"")
      collapse.target=self;collapse.identifier=NSUserInterfaceItemIdentifier("bottomConnectionsMapCollapse")
      menu.addItem(collapse)
    }
  }
  @objc private func showCurrent(){
    guard let currentID else{return}
    let selected=canvas.selectedCard.flatMap{id in canvas.document.cards.first{$0.id==id && $0.noteID==currentID}}
    guard let card=selected ?? canvas.document.cards.first(where:{$0.noteID==currentID}) else{return}
    canvas.selectCard(card.id);canvas.focusCard(card.id)
  }
  @objc private func expandMap(){picker?.close();expand(currentMapID)}
  @objc private func collapseMap(){picker?.close();onCollapse?()}
  @objc private func closeMap(){picker?.close();closePanel()}
  @objc private func zoomOut(){canvas.zoom(by:1/1.2)}
  @objc private func zoomIn(){canvas.zoom(by:1.2)}
  @objc private func fitMap(){canvas.fit()}
}
