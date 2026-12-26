import Cocoa

enum LibrarySortOrder: Int, CaseIterable {
  case modified, title, added, manual

  var titleText: String {
    switch self {
    case .modified: return "По времени изменения"
    case .title: return "По названию"
    case .added: return "По времени добавления"
    case .manual: return "Вручную"
    }
  }

  func precedes(_ lhs: String, _ rhs: String, _ lhsModified: Date, _ rhsModified: Date,
    _ lhsAdded: Date, _ rhsAdded: Date, _ lhsIndex: Int, _ rhsIndex: Int, _ priorities: [String: Int]) -> Bool
  {
    let lp = priorities[lhs] ?? Int.max, rp = priorities[rhs] ?? Int.max
    if lp != rp { return lp < rp }
    switch self {
    case .modified where lhsModified != rhsModified: return lhsModified > rhsModified
    case .added where lhsAdded != rhsAdded: return lhsAdded > rhsAdded
    case .manual: return lhsIndex < rhsIndex
    default: break
    }
    let names = URL(fileURLWithPath: lhs).deletingPathExtension().lastPathComponent
      .localizedStandardCompare(URL(fileURLWithPath: rhs).deletingPathExtension().lastPathComponent)
    if names != .orderedSame { return names == .orderedAscending }
    return lhs.localizedStandardCompare(rhs) == .orderedAscending
  }
}

extension NotesApp {
  private var favoriteLibraryKey: String { root.standardizedFileURL.path }
  var librarySortOrder: LibrarySortOrder {
    (defaults.object(forKey: "librarySort") as? Int).flatMap(LibrarySortOrder.init(rawValue:)) ?? .manual
  }
  func setLibrarySortOrder(_ order: LibrarySortOrder) {
    defaults.set(order.rawValue, forKey: "librarySort")
    applySearch()
  }
  var prioritizeFavoriteNotes: Bool { defaults.bool(forKey: "prioritizeFavoriteNotes") }
  var pinnedNotePaths: [String] {
    defaults.dictionary(forKey: "pinnedLibraryNotes")?[favoriteLibraryKey] as? [String] ?? []
  }
  var libraryPriorityPaths: [String: Int] {
    var result: [String: Int] = [:]
    for path in pinnedNotePaths + (prioritizeFavoriteNotes ? favoritePaths : []) where result[path] == nil {
      result[path] = result.count
    }
    return result
  }
  private func writePinnedNotes(_ paths: [String]) {
    var libraries = defaults.dictionary(forKey: "pinnedLibraryNotes") ?? [:]
    libraries[favoriteLibraryKey] = paths
    defaults.set(libraries, forKey: "pinnedLibraryNotes")
  }
  @objc func contextPinNote(_ sender: NSMenuItem) {
    guard let note = contextURL(sender) else { return }
    let path = relativePath(note)
    guard validatedFavoriteURL(path) != nil else { return }
    var pinned = pinnedNotePaths
    if pinned.contains(path) { pinned.removeAll { $0 == path } }
    else { pinned.insert(path, at: 0) }
    writePinnedNotes(pinned)
    applySearch()
  }
  var favoritePaths: [String] {
    defaults.dictionary(forKey: "favoriteLibraryNotes")?[favoriteLibraryKey] as? [String] ?? []
  }
  private func writeFavorites(_ paths: [String]) {
    var libraries = defaults.dictionary(forKey: "favoriteLibraryNotes") ?? [:]
    libraries[favoriteLibraryKey] = paths
    defaults.set(libraries, forKey: "favoriteLibraryNotes")
  }
  func isFavorite(_ url: URL) -> Bool { favoritePaths.contains(relativePath(url)) }
  func validatedFavoriteURL(_ path: String) -> URL? {
    guard !path.isEmpty, !path.hasPrefix("/"),
      !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." || $0.hasPrefix(".") }) else { return nil }
    let url = root.appendingPathComponent(path).standardizedFileURL
    let base = root.resolvingSymlinksInPath().path
    guard ["md", "markdown", "txt"].contains(url.pathExtension.lowercased()),
      url.resolvingSymlinksInPath().path.hasPrefix(base + "/"),
      (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
    return url
  }
  func publishFavoriteNotes() {
    guard defaults.bool(forKey: "widgetEnabled") else { return }
    let key = WidgetBoardBridge.libraryKey(root)
    let notes = favoritePaths.prefix(100).compactMap { path -> WidgetBoardBridge.FavoriteNote? in
      guard let url = validatedFavoriteURL(path) else { return nil }
      return .init(id: path, title: url.deletingPathExtension().lastPathComponent, libraryKey: key)
    }
    WidgetBoardBridge.publishFavorites(notes, library: root)
  }
  func remapFavoritePaths(from old: String, to new: String?) {
    guard !old.isEmpty else { return }
    func remap(_ paths: [String]) -> [String] {
      var seen = Set<String>()
      return paths.compactMap { path -> String? in
        let updated: String?
        if path == old || path.hasPrefix(old + "/") { updated = new.map { $0 + path.dropFirst(old.count) } }
        else { updated = path }
        guard let updated, seen.insert(updated).inserted else { return nil }
        return updated
      }
    }
    let pins = pinnedNotePaths
    let mappedPins = remap(pins)
    if pins != mappedPins { writePinnedNotes(mappedPins) }
    let favorites = favoritePaths
    let mappedFavorites = remap(favorites)
    if favorites != mappedFavorites { writeFavorites(mappedFavorites); publishFavoriteNotes() }
  }
  func favoriteButton(for note: URL) -> NSButton {
    let pinned = isFavorite(note)
    let title = pinned ? "Убрать из избранного" : "В избранное"
    let button = ModernButton(image: NSImage(systemSymbolName: pinned ? "star.fill" : "star", accessibilityDescription: title)!,
      target: self, action: #selector(toggleFavoriteButton(_:)))
    button.identifier = NSUserInterfaceItemIdentifier(relativePath(note))
    button.isBordered = false
    button.toolTip = title
    button.setAccessibilityLabel(title)
    button.contentTintColor = pinned ? ModernPalette.accent : .secondaryLabelColor
    button.iconTintOverride = button.contentTintColor
    button.controlSize = .small
    return button
  }
  @objc private func toggleFavoriteButton(_ sender: NSButton) {
    if let path = sender.identifier?.rawValue { toggleFavorite(path) }
  }
  @objc func contextFavorite(_ sender: NSMenuItem) {
    if let note = contextURL(sender) { toggleFavorite(relativePath(note)) }
  }
  private func toggleFavorite(_ path: String) {
    guard validatedFavoriteURL(path) != nil else { return }
    var paths = favoritePaths
    if paths.contains(path) { paths.removeAll { $0 == path } }
    else { paths.insert(path, at: 0) }
    writeFavorites(paths)
    applySearch()
  }
}


final class WorkspaceLibraryTrash: NSButton {
  unowned let app: NotesApp
  init(app: NotesApp) {
    self.app = app
    super.init(frame: .zero)
    title = "Корзина"
    font = .systemFont(ofSize: 11)
    image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
    imagePosition = .imageLeading
    isBordered = false
    alignment = .left
    toolTip = "Перетащи сюда заметку или нажми, чтобы открыть Корзину"
    target = self; action = #selector(openTrash)
    registerForDraggedTypes([app.noteDragType])
  }
  required init?(coder: NSCoder) { fatalError() }
  @objc private func openTrash() {
    if let url = try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask,
      appropriateFor: app.root, create: false) { NSWorkspace.shared.open(url) }
  }
  private func draggedNote(_ sender: NSDraggingInfo) -> URL? {
    guard let url = app.draggedURL(sender),
      app.validatedFavoriteURL(app.relativePath(url)) != nil else { return nil }
    return url
  }
  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    let allowed = draggedNote(sender) != nil
    highlight(allowed)
    return allowed ? .move : []
  }
  override func draggingExited(_ sender: NSDraggingInfo?) { highlight(false) }
  override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { draggedNote(sender) != nil }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    defer { highlight(false) }
    guard var url = draggedNote(sender) else { return false }
    if app.currentURL == url {
      guard app.canLeaveNote(), let current = app.currentURL else { return false }
      url = current
    }
    return app.trashLibraryEntry(url, confirm: false)
  }
}

extension NotesApp {
  @objc func showNotesSidebar() { revealNotesSidebar(favoritesOnly: false) }

  func revealNotesSidebar(favoritesOnly: Bool) {
    if quickMode { expandQuickNote() }
    if readingFocus.isActive { leaveReadingFocus() }
    hoverTimer?.invalidate()
    showWindow()
    if nativeLibraryRowsActive, let navigation = nativeLibraryNavigation {
      navigation.selectScope(favoritesOnly ? .favorites : .all)
      setMenuVisible(true)
    } else {
      if let workspace = floatingWorkspace { workspace.setVisible("sidebar", true) }
      else { setMenuVisible(true) }
      searchField.stringValue = favoritesOnly ? "is:favorite" : ""
      applySearch()
    }
  }
}
