import Cocoa
import WebKit

struct MapReadingPosition {
  var y: Double = 0
  var path: [Int] = []
  var character: Int? = nil
  var offset: Double = 0
  var json: String {
    var values: [String: Any] = ["y": y, "path": path, "offset": offset]
    if let character { values["character"] = character }
    guard let data = try? JSONSerialization.data(withJSONObject: values) else { return "null" }
    return String(decoding: data, as: UTF8.self)
  }
}

struct MapNavigationEntry {
  var id: UUID?
  var path: URL
  var fileIdentity: NSObject?
  let reading: Bool
  let selection: NSRange
  let editorAnchor: NotesApp.EditorScrollAnchor?
  let editorOrigin: NSPoint
  let readingPosition: MapReadingPosition
}

struct MapHistoryKnownWrite {
  let source: URL
  let destination: URL
  let previousIdentity: NSObject
  let newIdentity: NSObject
  let id: UUID?

  func apply(to entry: MapNavigationEntry) -> MapNavigationEntry {
    guard entry.path == source, let identity = entry.fileIdentity,
      identity.isEqual(previousIdentity) else { return entry }
    var next = entry
    next.path = destination; next.fileIdentity = newIdentity
    if next.id == nil { next.id = id }
    return next
  }
}

final class MapReadingPositionHandler: NSObject, WKScriptMessageHandler {
  weak var owner: NotesApp?
  init(owner: NotesApp) { self.owner = owner }
  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    guard let owner, message.webView === owner.preview, message.frameInfo.isMainFrame,
      let body = message.body as? [String: Any], let identity = body["identity"] as? String,
      identity == owner.currentURL?.standardizedFileURL.path, let number = body["y"] as? NSNumber,
      number.doubleValue.isFinite else { return }
    let offset = (body["offset"] as? NSNumber)?.doubleValue ?? 0
    let path = (body["path"] as? [Int] ?? []).prefix(100).filter { $0 >= 0 }
    owner.previewReadingPositions[identity] = MapReadingPosition(y: max(0, number.doubleValue),
      path: Array(path), character: (body["character"] as? Int).flatMap { $0 >= 0 ? $0 : nil },
      offset: offset.isFinite ? offset : 0)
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
    guard currentDocumentKind != .board, floatingWorkspace?.isEmptyDocumentScopeVisible != true else {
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
    button.configureCompactCommand()
    button.focusRingType = .default
    button.setAccessibilityIdentifier(identifier)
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

extension NotesApp {
  /// No identity allocation simply to display a map or remember a transition.
  func currentMapDocumentID() -> UUID? {
    guard let url = currentURL, NoteLinkIdentity.containedRegularNote(url, root: root),
      let raw = try? String(contentsOf: url, encoding: .utf8),
      let id = try? NoteLinkIdentity.read(from: raw),
      noteLinkGraph?.ambiguousIDs.contains(id) != true else { return nil }
    return id
  }

  func mapNavigationEntry() -> MapNavigationEntry? {
    guard let path = currentURL else { return nil }
    return MapNavigationEntry(id: currentMapDocumentID(), path: path.standardizedFileURL,
      fileIdentity: (try? path.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject,
      reading: mode.selectedSegment == 1, selection: editor.selectedRange(),
      editorAnchor: captureEditorScrollAnchor(), editorOrigin: editorScroll.contentView.bounds.origin,
      readingPosition: previewReadingPositions[path.standardizedFileURL.path] ?? .init())
  }

  @discardableResult func openGraphDocument(_ id: UUID, library: URL) -> Bool {
    guard root == library, !isMapNavigation else { return false }
    mapNavigationControlsEnabled = true
    let previous = mapNavigationEntry()
    let reading = mode.selectedSegment == 1
    isMapNavigation = true
    defer { isMapNavigation = false; floatingWorkspace?.syncBottomMap() }
    guard openMaterialNote(id, library: library) else { return false }
    if let previous, previous.path != currentURL?.standardizedFileURL {
      recordMapTransition(from: previous)
      if currentDocumentKind != .board { setNoteReading(reading) }
    }
    return true
  }

  private func updatedMapEntry(_ entry: MapNavigationEntry) -> MapNavigationEntry {
    lastMapHistoryKnownWrite?.apply(to: entry) ?? entry
  }

  /// A successful application-owned atomic replace can legitimately change
  /// inode and title. Update only history entries matching the exact old file
  /// identity; do not make a similar external replacement trusted.
  func remapMapHistoryAfterKnownWrite(from source: URL, to destination: URL,
    previousIdentity: NSObject?, id: UUID?) {
    guard let previousIdentity,
      let newIdentity = (try? destination.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject
    else { return }
    let change = MapHistoryKnownWrite(source: source.standardizedFileURL,
      destination: destination.standardizedFileURL, previousIdentity: previousIdentity,
      newIdentity: newIdentity, id: id)
    lastMapHistoryKnownWrite = change
    mapBackHistory = mapBackHistory.map { change.apply(to: $0) }
    mapForwardHistory = mapForwardHistory.map { change.apply(to: $0) }
  }

  func recordMapTransition(from previous: MapNavigationEntry) {
    let previous = updatedMapEntry(previous)
    guard previous.path != currentURL?.standardizedFileURL else { return }
    mapBackHistory.append(previous)
    if mapBackHistory.count > 100 { mapBackHistory.removeFirst() }
    mapForwardHistory.removeAll()
  }

  /// A move performed by this app is known exactly; a rename observed only
  /// from the outside cannot relocate an unidentified history entry safely.
  func remapMapHistoryPaths(from source: URL, to target: URL) {
    func remap(_ entry: MapNavigationEntry) -> MapNavigationEntry {
      var next = entry
      let old = source.standardizedFileURL.path
      let path = entry.path.standardizedFileURL.path
      if path == old || path.hasPrefix(old + "/") {
        next.path = URL(fileURLWithPath: target.standardizedFileURL.path + path.dropFirst(old.count))
      }
      return next
    }
    mapBackHistory = mapBackHistory.map(remap); mapForwardHistory = mapForwardHistory.map(remap)
  }

  /// Explicitly assigning a UUID upgrades old exact-file history entries.
  func identifyMapHistoryEntry(at url: URL, id: UUID, previousFileIdentity: NSObject?) {
    func upgrade(_ entry: MapNavigationEntry) -> MapNavigationEntry {
      var next = entry
      if entry.id == nil, entry.path == url.standardizedFileURL,
        let identity = entry.fileIdentity, let previousFileIdentity,
        identity.isEqual(previousFileIdentity) { next.id = id }
      return next
    }
    mapBackHistory = mapBackHistory.map(upgrade); mapForwardHistory = mapForwardHistory.map(upgrade)
  }

  /// Use exact portable UUID or, for a note without ID, exact file identity.
  /// A supplied snapshot is freshly scanned by the calling operation; no
  /// title/path guessing and no fallback from a missing UUID.
  func resolveMapHistoryEntry(_ entry: MapNavigationEntry, freshIdentities: [UUID: URL]?) -> URL? {
    if let id = entry.id { return freshIdentities?[id] }
    guard NoteLinkIdentity.containedRegularNote(entry.path, root: root),
      let previousIdentity = entry.fileIdentity,
      let currentIdentity = (try? entry.path.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject,
      previousIdentity.isEqual(currentIdentity) else { return nil }
    return entry.path
  }

  func prepareMapHistoryPresentation(_ entry: MapNavigationEntry, target: URL) {
    pendingMapReadingPosition = entry.reading ? (target.standardizedFileURL.path, entry.readingPosition) : nil
  }

  func restoreMapHistoryPresentation(_ entry: MapNavigationEntry) {
    guard currentDocumentKind != .board else { return }
    setNoteReading(entry.reading)
    if entry.reading {
      restorePendingMapReadingPosition()
    } else {
      let length = (editor.string as NSString).length
      let start = min(entry.selection.location, length)
      editor.setSelectedRange(NSRange(location: start, length: min(entry.selection.length, length - start)))
      editor.layoutSubtreeIfNeeded()
      if let anchor = entry.editorAnchor { restoreEditorScrollAnchor(anchor) }
      else {
        let clip = editorScroll.contentView
        let rect = clip.constrainBoundsRect(NSRect(origin: entry.editorOrigin, size: clip.bounds.size))
        clip.scroll(to: rect.origin); editorScroll.reflectScrolledClipView(clip)
      }
    }
  }

  @objc func mapNavigateBack() { navigateMapHistory(back: true) }
  @objc func mapNavigateForward() { navigateMapHistory(back: false) }
  private func navigateMapHistory(back: Bool) {
    guard !isMapNavigation, let entry = (back ? mapBackHistory.last : mapForwardHistory.last),
      let outgoing = mapNavigationEntry() else { return }
    let fresh = entry.id != nil ? (try? freshMaterialIdentities(library: root)) : nil
    guard let target = resolveMapHistoryEntry(entry, freshIdentities: fresh) else {
      status.stringValue = "Заметка в истории недоступна"; return
    }
    isMapNavigation = true
    defer { isMapNavigation = false; floatingWorkspace?.syncBottomMap() }
    prepareMapHistoryPresentation(entry, target: target)
    openNote(target)
    guard currentURL?.standardizedFileURL == target.standardizedFileURL else {
      pendingMapReadingPosition = nil; return
    }
    if back {
      mapBackHistory.removeLast(); mapForwardHistory.append(updatedMapEntry(outgoing))
    } else {
      mapForwardHistory.removeLast(); mapBackHistory.append(updatedMapEntry(outgoing))
    }
    restoreMapHistoryPresentation(entry)
  }

  @objc func toggleBottomMap() { floatingWorkspace?.toggleBottomMap() }
}
