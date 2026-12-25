import Cocoa

final class SemanticGroupingJob {
  private let lock = NSLock()
  private var stopped = false
  var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
  func cancel() { lock.lock(); stopped = true; lock.unlock() }
}

extension NotesApp {
  var groupingExclusions: Set<String> { Set(defaults.stringArray(forKey: "groupingExclusions") ?? []) }

  @objc func contextToggleGroupingExclusion(_ sender: NSMenuItem) {
    guard let url = contextURL(sender),
      (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true else { return }
    let path = relativePath(url)
    var excluded = groupingExclusions
    if excluded.contains(path) { excluded.remove(path) } else { excluded.insert(path) }
    defaults.set(excluded.sorted(), forKey: "groupingExclusions")
    outline.reloadData()
  }

  func remapGroupingExclusions(from source: URL, to target: URL) {
    let old = relativePath(source), new = relativePath(target)
    defaults.set(groupingExclusions.map { path in
      path == old || path.hasPrefix(old + "/") ? new + path.dropFirst(old.count) : path
    }.sorted(), forKey: "groupingExclusions")
  }

  @objc func groupNotesByMeaning() {
    if let job = groupingJob {
      job.cancel()
      groupingButton.title = "Отмена…"
      groupingButton.isEnabled = false
      groupingStatus.stringValue = "Отмена…"
      nativeLibraryNavigation?.refreshLibraryChrome()
      return
    }
    guard !saveInProgress, canLeaveNote() else { return }
    guard #available(macOS 15, *) else {
      showError("Локальная группировка по смыслу требует macOS 15 или новее."); return
    }
    let library = root, exclusions = groupingExclusions
    let job = SemanticGroupingJob()
    groupingJob = job
    groupingButton.title = "Отменить анализ"
    groupingButton.toolTip = "Анализ выполняется на Mac. Нажми, чтобы отменить."
    groupingStatus.stringValue = "Чтение заметок…"
    nativeLibraryNavigation?.refreshLibraryChrome()
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let result = Result { () throws -> SemanticGroupingPlan in
        let snapshot = try SemanticLibrarySnapshot.read(root: library, exclusions: exclusions, cancelled: { job.cancelled })
        if job.cancelled { throw CancellationError() }
        if snapshot.candidates.isEmpty {
          return SemanticGroupingPlan(snapshot: snapshot, moves: [], newFolders: [])
        }
        let embedder = try SemanticEmbedder()
        return try SemanticGrouping.plan(snapshot: snapshot,
          vector: { try embedder.vector(for: $0, cancelled: { job.cancelled }) },
          cancelled: { job.cancelled }, progress: { done, total in
            DispatchQueue.main.async { [weak self] in
              guard let self = self, self.groupingJob === job, self.root == library, !job.cancelled else { return }
              self.groupingStatus.stringValue = "Анализ заметок: \(done) из \(total)"
              self.nativeLibraryNavigation?.refreshLibraryChrome()
            }
          })
      }
      DispatchQueue.main.async { [weak self] in
        guard let self = self, self.groupingJob === job else { return }
        self.groupingJob = nil
        self.groupingButton.title = "Группировать по смыслу"
        self.groupingButton.isEnabled = true
        self.groupingButton.toolTip = "Разложить заметки без папки по смыслу. Заметки с флагом «Не группировать» остаются на месте."
        self.groupingStatus.stringValue = ""
        self.nativeLibraryNavigation?.refreshLibraryChrome()
        guard self.root == library, !job.cancelled else { return }
        switch result {
        case .success(let plan): self.previewSemanticGrouping(plan)
        case .failure(let error):
          if !(error is CancellationError) { self.showError(error.localizedDescription) }
        }
      }
    }
  }

  func previewSemanticGrouping(_ plan: SemanticGroupingPlan) {
    guard !plan.moves.isEmpty else {
      let alert = NSAlert()
      alert.messageText = "Нет заметок для группировки"
      alert.informativeText = plan.snapshot.candidates.isEmpty
        ? "Нет непустых заметок без папки, доступных для группировки. Флаг «Не группировать» можно снять через правую кнопку мыши или касание двумя пальцами."
        : "Достаточно близких заметок и подходящих папок не найдено. Все заметки остались на месте."
      alert.runModal(); return
    }
    let alert = makeSemanticGroupingPreview(plan)
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    guard root == plan.snapshot.root, canLeaveNote() else { return }
    do {
      try applySemanticGrouping(plan)
      groupingStatus.stringValue = "Разложено заметок: \(plan.moves.count)"
      nativeLibraryNavigation?.refreshLibraryChrome()
    } catch { showError(error.localizedDescription) }
  }

  func makeSemanticGroupingPreview(_ plan: SemanticGroupingPlan) -> NSAlert {
    let alert = NSAlert()
    alert.messageText = "Группировка по смыслу"
    alert.informativeText = "Будет перемещено заметок: \(plan.moves.count). Новых папок: \(plan.newFolders.count).\nСуществующие папки не перегруппировываются. Отмеченные и несхожие заметки остаются на месте."
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 580, height: 300))
    scroll.hasVerticalScroller = true
    scroll.borderType = .bezelBorder
    let text = NSTextView(frame: scroll.bounds)
    text.isEditable = false
    text.isRichText = false
    text.font = .systemFont(ofSize: 13)
    text.textContainerInset = NSSize(width: 10, height: 10)
    text.autoresizingMask = [.width]
    text.isVerticallyResizable = true
    text.textContainer?.widthTracksTextView = true
    let groups = Dictionary(grouping: plan.moves) { ($0.destination as NSString).deletingLastPathComponent }
    text.string = groups.keys.sorted().map { folder in
      let caption = plan.newFolders.contains(folder) ? "\(folder) · новая папка" : "\(folder) · существующая папка"
      return caption + "\n" + groups[folder]!.map { move in
        let sourceName = (move.source as NSString).lastPathComponent
        let destinationName = (move.destination as NSString).lastPathComponent
        return sourceName == destinationName
          ? "  • \(sourceName)" : "  • \(sourceName) → \(destinationName)"
      }.joined(separator: "\n")
    }.joined(separator: "\n\n")
    scroll.documentView = text
    alert.accessoryView = scroll
    alert.addButton(withTitle: "Разложить заметки")
    alert.addButton(withTitle: "Отмена")
    return alert
  }

  func applySemanticGrouping(_ plan: SemanticGroupingPlan) throws {
    guard root == plan.snapshot.root, !dirty, !saveInProgress else {
      throw SemanticError.message("Сначала сохрани изменения и запусти группировку заново.")
    }
    let preferences = Dictionary(uniqueKeysWithValues: Self.libraryKeys.compactMap { key in
      defaults.object(forKey: key).map { (key, $0) }
    })
    do {
      try SemanticGroupingTransaction.apply(plan, exclusions: groupingExclusions) { source, target in
        try NoteVersionHistory(root: self.root).remap(from: source, to: target)
        self.remapColors(from: source, to: target)
      }
    } catch {
      for key in Self.libraryKeys {
        if let value = preferences[key] { defaults.set(value, forKey: key) }
        else { defaults.removeObject(forKey: key) }
      }
      refreshAfterFileOperation()
      throw error
    }
    if let current = currentURL, let move = plan.moves.first(where: { root.appendingPathComponent($0.source) == current }) {
      let target = root.appendingPathComponent(move.destination)
      let content = try String(contentsOf: target, encoding: .utf8)
      loadNote(content, url: target)
      dirty = false
      persistDraft()
      if mode.selectedSegment == 1 { renderMarkdown() }
    }
    refreshAfterFileOperation()
    status.stringValue = "Разложено по смыслу: \(plan.moves.count)"
  }
}
