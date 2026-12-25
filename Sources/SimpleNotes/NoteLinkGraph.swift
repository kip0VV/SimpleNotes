import Foundation
import JavaScriptCore

/// Only explicitly created board documents use this type; older notes with
/// attached sketch xattrs remain text notes and retain their original content.
enum NoteDocumentKind: String, Codable, Equatable { case note, board }

/// Identity is portable Markdown metadata, not a path or a filesystem xattr.
/// Only an explicit link insertion writes an ID. Reading/indexing never does.
enum NoteLinkIdentity {
  private static let prefix = "<!-- simplenotes:id="
  private static let suffix = " -->"
  private static let boardMarker = "<!-- simplenotes:type=board -->"
  private static let allowedExtensions = Set(["md", "markdown", "txt"])

  private static func invalid(_ message: String) -> NSError {
    NSError(domain: "SimpleNotes.NoteLink", code: 1,
      userInfo: [NSLocalizedDescriptionKey: message])
  }

  // Recognize only exact column-zero markers outside fenced code. Fences use
  // CommonMark's 0...3 space indentation, matching delimiter and closing
  // length. A marker example inside a closed or unfinished fence is text.
  // An indented code line cannot be a column-zero metadata line.
  private static func markersOutsideCode(_ content: String) -> (lines: [String], openFence: Bool) {
    var fence: (character: Character, length: Int)?
    var markers: [String] = []
    for raw in content.components(separatedBy: "\n") {
      let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
      let indent = line.prefix(while: { $0 == " " }).count
      let rest = line.dropFirst(indent)
      let delimiter = rest.first
      let run = delimiter.map { character in rest.prefix(while: { $0 == character }).count } ?? 0
      if let active = fence {
        if indent <= 3, delimiter == active.character, run >= active.length,
          rest.dropFirst(run).allSatisfy({ $0 == " " || $0 == "\t" }) { fence = nil }
        continue
      }
      if indent <= 3, let delimiter, (delimiter == "`" || delimiter == "~"), run >= 3,
        delimiter != "`" || !rest.dropFirst(run).contains("`") {
        fence = (delimiter, run)
        continue
      }
      if line.hasPrefix(prefix) { markers.append(line) }
    }
    return (markers, fence != nil)
  }

  /// A reserved standalone final line (plus at most one terminal newline).
  /// Our writer adds a separate newline delimiter so removing it restores the
  /// original text exactly, including whether the original ended in a newline.
  static func split(_ content: String) throws -> (body: String, id: UUID?) {
    let parsed = try splitMetadata(content)
    return (parsed.body, parsed.id)
  }

  private static func splitMetadata(_ content: String) throws -> (body: String, id: UUID?, declaredKind: NoteDocumentKind) {
    guard content.contains(prefix) else { return (content, nil, .note) }
    let scanned = markersOutsideCode(content)
    guard scanned.lines.count <= 1 else { throw invalid("В заметке несколько идентификаторов связи.") }
    let source = content as NSString
    var end = source.length
    if end > 0, source.character(at: end - 1) == 10 {
      end -= 1
      if end > 0, source.character(at: end - 1) == 13 { end -= 1 }
    }
    let previous = source.range(of: "\n", options: .backwards, range: NSRange(location: 0, length: end))
    let start = previous.location == NSNotFound ? 0 : previous.location + previous.length
    let line = source.substring(with: NSRange(location: start, length: end - start))
    guard line.hasPrefix(prefix), !scanned.openFence, scanned.lines.last == line else { return (content, nil, .note) }
    guard line.hasSuffix(suffix), line.count == prefix.count + 36 + suffix.count,
      let id = UUID(uuidString: String(line.dropFirst(prefix.count).dropLast(suffix.count))) else {
      throw invalid("Некорректный идентификатор связи в конце заметки.")
    }
    var bodyEnd = start
    if previous.location != NSNotFound {
      bodyEnd = previous.location
      if bodyEnd > 0, source.character(at: bodyEnd - 1) == 13 { bodyEnd -= 1 }
    }
    let body = source.substring(to: bodyEnd)
    // The type line is reserved only immediately before the valid terminal ID.
    // The same newline delimiter rule recovers the prior body exactly. A lone
    // marker in user content, an incomplete pair or a code example isn't a type.
    let preceding = body as NSString
    let typeBreak = preceding.range(of: "\n", options: .backwards)
    let typeStart = typeBreak.location == NSNotFound ? 0 : typeBreak.location + typeBreak.length
    if preceding.substring(from: typeStart) == boardMarker {
      var beforeType = typeStart
      if typeBreak.location != NSNotFound {
        beforeType = typeBreak.location
        if beforeType > 0, preceding.character(at: beforeType - 1) == 13 { beforeType -= 1 }
      }
      return (preceding.substring(to: beforeType), id, .board)
    }
    return (body, id, .note)
  }

  private static func hasEmptyVisibleBody(_ content: String) -> Bool {
    let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
    let lines = normalized.components(separatedBy: "\n")
    let body = NoteMetadata.hasHeader(lines)
      ? lines.dropFirst(lines[3].isEmpty ? 4 : 3).joined(separator: "\n") : normalized
    return body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  /// A paired board marker is a declaration, but if an external editor adds
  /// any prose, it must stay visible and be editable as a note. Never hide it.
  static func documentKind(from content: String) -> NoteDocumentKind {
    guard let parsed = try? splitMetadata(content), parsed.declaredKind == .board,
      hasEmptyVisibleBody(parsed.body) else { return .note }
    return .board
  }
  static func declaredDocumentKind(from content: String) -> NoteDocumentKind {
    (try? splitMetadata(content))?.declaredKind ?? .note
  }

  static func attachBoard(_ id: UUID, to bodyWithHeader: String) throws -> String {
    let parsed = try splitMetadata(bodyWithHeader)
    if let existing = parsed.id {
      guard parsed.declaredKind == .board, existing == id, hasEmptyVisibleBody(parsed.body) else {
        throw invalid("Нельзя автоматически превращать существующую заметку в доску.")
      }
      return bodyWithHeader
    }
    guard hasEmptyVisibleBody(parsed.body) else { throw invalid("Нельзя скрыть текст заметки при создании доски.") }
    let newline = bodyWithHeader.hasSuffix("\r") || bodyWithHeader.contains("\r\n") ? "\r\n" : "\n"
    let result = bodyWithHeader + newline + boardMarker + newline + prefix + id.uuidString + suffix + newline
    guard documentKind(from: result) == .board else { throw invalid("Не удалось записать тип доски.") }
    return result
  }

  /// Invalid files may claim several IDs. Do not select a different note with
  /// one of those IDs merely because the conflicting file could not be parsed.
  static func conflictingIDs(in content: String) -> Set<UUID> {
    Set(markersOutsideCode(content).lines.compactMap { line in
      guard line.hasSuffix(suffix), line.count == prefix.count + 36 + suffix.count else { return nil }
      return UUID(uuidString: String(line.dropFirst(prefix.count).dropLast(suffix.count)))
    })
  }

  static func read(from content: String) throws -> UUID? { try split(content).id }
  static func strip(from content: String) throws -> String { try split(content).body }
  static func displayContent(_ content: String) -> String { (try? strip(from: content)) ?? content }

  static func attach(_ id: UUID, to content: String) throws -> String {
    let parsed = try split(content)
    if let existing = parsed.id {
      guard existing == id else { throw invalid("У заметки уже другой идентификатор связи.") }
      return content
    }
    let scanned = markersOutsideCode(content)
    // Never let an earlier reserved marker turn into a second identity. An
    // unfinished fence also cannot contain metadata; do not close it by editing
    // the user's text just to add a marker.
    guard scanned.lines.isEmpty else { throw invalid("В заметке уже есть идентификатор вне служебной строки.") }
    guard !scanned.openFence else { throw invalid("Закрой незавершённый блок кода, чтобы сохранить постоянную ссылку.") }
    let newline = content.hasSuffix("\r") || content.contains("\r\n") ? "\r\n" : "\n"
    let result = content + newline + prefix + id.uuidString + suffix + newline
    guard try read(from: result) == id else { throw invalid("Не удалось записать идентификатор заметки.") }
    // Ordinary ID assignment must not make an authored terminal type-marker
    // example into metadata just by appending an adjacent identity line.
    guard declaredDocumentKind(from: result) == .note else {
      throw invalid("Последняя строка совпадает со служебной меткой доски. Перенеси её в блок кода или добавь пустую строку.")
    }
    return result
  }

  /// Verify both a lexical descendant and the actual existing filesystem entry.
  /// The chosen library itself may be a symlink, but no child may escape or
  /// change identity through a symbolic link. Never accept device/FIFO files.
  private static func containedEntry(_ url: URL, root: URL) -> Bool {
    guard root.isFileURL, url.isFileURL else { return false }
    let base = root.standardizedFileURL, target = url.standardizedFileURL
    let prefix = base.path == "/" ? "/" : base.path + "/"
    guard target.path != base.path, target.path.hasPrefix(prefix) else { return false }
    let relative = String(target.path.dropFirst(prefix.count))
    let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
    guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return false }
    var current = base
    for part in parts {
      current.appendPathComponent(String(part))
      guard let values = try? current.resourceValues(forKeys: [.isSymbolicLinkKey]),
        values.isSymbolicLink == false else { return false }
    }
    let actualRoot = base.resolvingSymlinksInPath().path
    let actualPrefix = actualRoot == "/" ? "/" : actualRoot + "/"
    return target.resolvingSymlinksInPath().path.hasPrefix(actualPrefix)
  }

  static func containedRegularNote(_ url: URL, root: URL) -> Bool {
    containedEntry(url, root: root) && allowedExtensions.contains(url.pathExtension.lowercased())
      && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
  }

  static func ensure(for url: URL, root: URL, expected: String? = nil) throws -> UUID {
    guard containedRegularNote(url, root: root) else { throw invalid("Заметка не найдена в текущей библиотеке.") }
    let raw = try String(contentsOf: url, encoding: .utf8)
    if let expected, raw != expected { throw SafeNoteWrite.conflict(url) }
    if let id = try read(from: raw) { return id }
    // Atomic replacement can otherwise make a read-only file writable again
    // when its directory is writable. Respect its own permissions explicitly.
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0
    guard mode & 0o222 != 0, FileManager.default.isWritableFile(atPath: url.path) else {
      throw invalid("Заметка доступна только для чтения. Не удалось создать постоянную ссылку.")
    }
    let id = UUID()
    let content = try attach(id, to: raw)
    try SafeNoteWrite.replace(url, expected: raw, content: content, root: root)
    return id
  }

  /// Call only for a newly-created app duplicate before exposing it in the
  /// index. Preserve outbound link destinations and all non-metadata text.
  /// The root copy can be a hidden staging file; descendants use note extensions.
  static func clearCopiedNotes(at url: URL, root: URL) throws {
    guard containedEntry(url, root: root) else { throw invalid("Копия находится вне библиотеки.") }
    func stripTree(_ item: URL, top: Bool) throws {
      let values = try item.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
      if values.isSymbolicLink == true { return }
      if values.isDirectory == true {
        guard top || item.pathExtension.lowercased() != "app" else { return }
        for child in try FileManager.default.contentsOfDirectory(at: item,
          includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]) {
          try stripTree(child, top: false)
        }
      } else if values.isRegularFile == true, top || allowedExtensions.contains(item.pathExtension.lowercased()) {
        let raw = try String(contentsOf: item, encoding: .utf8)
        let body = try strip(from: raw)
        // An app-created duplicate of a board is another usable board, with a
        // fresh document UUID. Ordinary text duplicates remain unassigned.
        let copy = documentKind(from: raw) == .board ? try attachBoard(UUID(), to: body) : body
        if copy != raw { try Data(copy.utf8).write(to: item, options: .atomic) }
      }
    }
    try stripTree(url, top: true)
  }

  static func url(for id: UUID) -> URL {
    var parts = URLComponents()
    parts.scheme = "simplenotes"; parts.host = "note-id"
    parts.queryItems = [URLQueryItem(name: "id", value: id.uuidString)]
    return parts.url! // UUID is a fixed, URL-safe format.
  }

  static func id(from url: URL) -> UUID? {
    guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
      parts.scheme?.lowercased() == "simplenotes", parts.host?.lowercased() == "note-id",
      parts.path.isEmpty, parts.user == nil, parts.password == nil, parts.port == nil,
      parts.fragment == nil, let items = parts.queryItems, items.count == 1,
      items[0].name == "id", let text = items[0].value, text.count == 36 else { return nil }
    return UUID(uuidString: text)
  }
}

/// The renderer's existing Markdown-it parser is reused without a WKWebView or
/// extra runtime. It emits actual parsed link tokens, not regex guesses (inline
/// code, fences, escapes and images cannot be mistaken for note relationships).
private final class NoteMarkdownLinkParser {
  struct Destination { let url: URL; let label: String? }
  private let context: JSContext
  private let extract: JSValue

  init(script: String, pluginScripts: [String]) throws {
    guard let context = JSContext() else { throw Self.failure() }
    self.context = context
    context.evaluateScript(script)
    guard context.exception == nil else { throw Self.failure() }
    for plugin in pluginScripts {
      context.evaluateScript(plugin) // bundled, trusted resources; never note text
      guard context.exception == nil else { throw Self.failure() }
    }
    let program = """
      (function () {
        const parser = markdownit({html:false,linkify:true,breaks:true});
        if (typeof noteMath === 'function') parser.use(noteMath);
        if (typeof noteColors === 'function') parser.use(noteColors);
        return function (body) {
          const links = [];
          for (const token of parser.parse(body, {})) {
            if (token.type !== 'inline') continue;
            let active = null;
            for (const child of (token.children || [])) {
              if (child.type === 'link_open') {
                const href = child.attrGet('href');
                active = typeof href === 'string' ? {href, text:'', complex:false,
                  automatic:child.markup === 'autolink' || child.markup === 'linkify' || child.info === 'auto'} : null;
              } else if (child.type === 'link_close') {
                if (active) links.push([active.href, !active.complex && !active.automatic ? active.text : '']);
                active = null;
              } else if (active) {
                if (child.type === 'text' || child.type === 'text_special' || child.type === 'code_inline') {
                  // Bound the stored caption before bridging across to Swift.
                  active.text += child.content.slice(0, Math.max(0, 320-active.text.length));
                } else if (child.type === 'softbreak' || child.type === 'hardbreak') {
                  if (active.text.length < 320) active.text += ' ';
                } else if (child.nesting === 0) {
                  // Images/math/other non-text renderers may have confusing
                  // alt text or no readable caption: use UUID fallback instead.
                  active.complex = true;
                }
              }
            }
          }
          return links;
        };
      })()
      """
    guard let extract = context.evaluateScript(program), !extract.isUndefined,
      context.exception == nil else { throw Self.failure() }
    self.extract = extract
  }

  func destinations(in body: String) throws -> [Destination] {
    // Pass note text as a value, never as executable JavaScript source.
    guard let result = extract.call(withArguments: [body]), context.exception == nil,
      let links = result.toArray() as? [[String]] else { throw Self.failure() }
    return links.compactMap { fields in
      guard fields.count == 2, let url = URL(string: fields[0]) else { return nil }
      let clean = fields[1].components(separatedBy: .whitespacesAndNewlines.union(.controlCharacters))
        .filter { !$0.isEmpty }.joined(separator: " ")
      let label = !clean.isEmpty && !clean.lowercased().hasPrefix("simplenotes://")
        ? String(clean.prefix(160)) : nil
      return Destination(url: url, label: label)
    }
  }

  private static func failure() -> NSError {
    NSError(domain: "SimpleNotes.NoteLink", code: 2,
      userInfo: [NSLocalizedDescriptionKey: "Не удалось прочитать связи Markdown."])
  }
}

/// Immutable derived read-only index for one library snapshot. A UUID may be
/// resolved only when exactly one indexed note possesses it. The caller must
/// validate the actual path and marker again before opening a deep link.
struct NoteLinkGraph {
  struct Edge: Equatable, Hashable { let source: URL; let target: URL }
  struct UnresolvedLink: Equatable {
    let id: UUID
    let label: String?
    let ambiguous: Bool
  }
  let root: URL
  let nodes: [URL]
  let links: [Edge]
  let ambiguousIDs: Set<UUID>
  private let uniqueIDs: [UUID: URL]
  private let outgoingByNote: [URL: [URL]]
  private let incomingByNote: [URL: [URL]]
  private let unresolvedByNote: [URL: [UnresolvedLink]]

  init(root: URL, nodes tree: [NoteNode], markdownScript: String, pluginScripts: [String] = [], isCancelled: () -> Bool = { false }) throws {
    let root = root.standardizedFileURL
    self.root = root
    let prefix = root.path == "/" ? "/" : root.path + "/"
    func flat(_ nodes: [NoteNode]) -> [NoteNode] {
      nodes.flatMap { $0.isFolder ? flat($0.children) : [$0] }
    }
    // The scanner already validates filesystem entries; this is pure snapshot
    // work. Re-check lexical root containment to avoid foreign fixture nodes.
    let notes = flat(tree).filter { $0.url.standardizedFileURL.path.hasPrefix(prefix) }
    let byURL = Dictionary(notes.map { ($0.url.standardizedFileURL, $0) }, uniquingKeysWith: { first, _ in first })
    let paths = byURL.keys.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    self.nodes = paths
    var owners: [UUID: [URL]] = [:]
    for (url, node) in byURL {
      if let id = node.noteID { owners[id, default: []].append(url) }
    }
    let conflicting = byURL.values.reduce(into: Set<UUID>()) { result, node in result.formUnion(node.conflictingNoteIDs) }
    let ambiguous = Set(owners.filter { $0.value.count != 1 }.keys).union(conflicting)
    ambiguousIDs = ambiguous
    let unique = owners.filter { !ambiguous.contains($0.key) }.compactMapValues { $0.count == 1 ? $0.first : nil }
    uniqueIDs = unique
    var parser: NoteMarkdownLinkParser?
    var edges: [Edge] = []
    var outgoing: [URL: [URL]] = [:], incoming: [URL: [URL]] = [:]
    var unresolved: [URL: [UnresolvedLink]] = [:]
    for source in paths {
      if isCancelled() { throw CancellationError() }
      guard let body = byURL[source]?.searchBody,
        body.contains("[") || body.contains("<") || body.range(of: "simplenotes", options: .caseInsensitive) != nil else { continue }
      if parser == nil { parser = try NoteMarkdownLinkParser(script: markdownScript, pluginScripts: pluginScripts) }
      guard let parser else { continue }
      var seen = Set<URL>(), missingIndex: [UUID: Int] = [:]
      var missing: [UnresolvedLink] = []
      for destination in try parser.destinations(in: body) {
        guard let id = NoteLinkIdentity.id(from: destination.url) else { continue }
        if let target = unique[id] {
          if seen.insert(target).inserted {
            edges.append(Edge(source: source, target: target))
            outgoing[source, default: []].append(target)
            incoming[target, default: []].append(source)
          }
        } else if let index = missingIndex[id] {
          if missing[index].label == nil, let label = destination.label {
            missing[index] = UnresolvedLink(id: id, label: label, ambiguous: ambiguous.contains(id))
          }
        } else {
          missingIndex[id] = missing.count
          missing.append(UnresolvedLink(id: id, label: destination.label, ambiguous: ambiguous.contains(id)))
        }
      }
      if !missing.isEmpty { unresolved[source] = missing }
    }
    links = edges
    outgoingByNote = outgoing; incomingByNote = incoming; unresolvedByNote = unresolved
  }

  func resolve(id: UUID) -> URL? { uniqueIDs[id] }
  func outgoing(from url: URL) -> [URL] { outgoingByNote[url.standardizedFileURL] ?? [] }
  func incoming(to url: URL) -> [URL] { incomingByNote[url.standardizedFileURL] ?? [] }
  func unresolvedDetails(from url: URL) -> [UnresolvedLink] { unresolvedByNote[url.standardizedFileURL] ?? [] }
  func unresolved(from url: URL) -> [UUID] { unresolvedDetails(from: url).map(\.id) }
  func containsLinks(for url: URL) -> Bool {
    !outgoing(from: url).isEmpty || !incoming(to: url).isEmpty || !unresolved(from: url).isEmpty
  }
}
