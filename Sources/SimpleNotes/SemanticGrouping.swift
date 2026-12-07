import Foundation
import CryptoKit

struct SemanticDocument {
  let path: String
  let fingerprint: String
  let text: String
  var folder: String { (path as NSString).deletingLastPathComponent }
}
struct SemanticLibrarySnapshot {
  let root: URL
  let documents: [SemanticDocument]
  let folders: [String]
  let occupiedNames: Set<String>
  let exclusions: Set<String>

  static func read(root: URL, exclusions: Set<String>, cancelled: () -> Bool = { false }) throws -> Self {
    var documents: [SemanticDocument] = [], folders: [String] = [], occupied = Set<String>()
    func scan(_ directory: URL) throws {
      if cancelled() { throw CancellationError() }
      let entries = try orderedNoteEntries(in: directory, root: root, order: [:])
      for url in entries {
        let path = String(url.path.dropFirst(root.path.count + 1))
        let values = try url.resourceValues(forKeys: [.isDirectoryKey])
        if values.isDirectory == true {
          folders.append(path); try scan(url)
        } else {
          let data = try Data(contentsOf: url)
          guard let content = String(data: data, encoding: .utf8) else {
            throw SemanticError.message("Не удалось прочитать \(path) как UTF-8. Файлы не перемещены.")
          }
          let note = NoteVersion.read(content, url: url)
          documents.append(SemanticDocument(path: path,
            fingerprint: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
            text: note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              ? "" : note.title + "\n" + note.body))
        }
      }
    }
    try scan(root)
    // Include unsupported files, apps and hidden entries when allocating new group names.
    occupied = Set(try FileManager.default.contentsOfDirectory(atPath: root.path).map { $0.lowercased() })
    return Self(root: root, documents: documents.sorted { $0.path < $1.path }, folders: folders.sorted(),
      occupiedNames: occupied, exclusions: exclusions)
  }
  var candidates: [SemanticDocument] { documents.filter { $0.folder.isEmpty && !exclusions.contains($0.path) && !$0.text.isEmpty } }
  func validate(exclusions: Set<String>) throws {
    let latest = try Self.read(root: root, exclusions: exclusions)
    guard self.exclusions == exclusions, folders == latest.folders,
      documents.map({ $0.path + ":" + $0.fingerprint }) == latest.documents.map({ $0.path + ":" + $0.fingerprint })
    else { throw SemanticError.message("Заметки или исключения изменились во время анализа. Запусти группировку заново.") }
  }
}

struct SemanticMove: Equatable {
  let source: String
  let destination: String
}
struct SemanticGroupingPlan {
  let snapshot: SemanticLibrarySnapshot
  let moves: [SemanticMove]
  let newFolders: [String]
  var remainingCount: Int { snapshot.candidates.count - moves.count }
}

/// Existing folders are represented by their direct notes, so nested folders remain distinct.
/// Complete-link insertion prevents a chain of vaguely related notes from swallowing a topic.
enum SemanticGrouping {
  static let threshold = 0.57

  static func plan(snapshot: SemanticLibrarySnapshot,
    vector: (String) throws -> [Double], cancelled: () -> Bool = { false },
    progress: (Int, Int) -> Void = { _, _ in }) throws -> SemanticGroupingPlan {
    let relevant = snapshot.documents.filter { !$0.text.isEmpty && (!$0.folder.isEmpty || !snapshot.exclusions.contains($0.path)) }
    var vectors: [String: [Double]] = [:]
    for (index, note) in relevant.enumerated() {
      if cancelled() { throw CancellationError() }
      vectors[note.path] = try vector(note.text)
      progress(index + 1, relevant.count)
    }
    struct Folder {
      let path: String
      let vectors: [[Double]]
      let centroid: [Double]
    }
    let folders: [Folder] = snapshot.folders.compactMap { path in
      let members = relevant.filter { $0.folder == path }.compactMap { vectors[$0.path] }.filter { !$0.isEmpty }
      guard let first = members.first else { return nil }
      var mean = [Double](repeating: 0, count: first.count)
      for member in members { for i in mean.indices { mean[i] += member[i] } }
      return Folder(path: path, vectors: members, centroid: semanticNormalize(mean))
    }
    var destinations: [String: String] = [:], remaining: [SemanticDocument] = []
    for note in snapshot.candidates {
      if cancelled() { throw CancellationError() }
      guard let embedding = vectors[note.path], !embedding.isEmpty else { continue }
      var best: (String, Double)?
      for folder in folders {
        let centroid = semanticSimilarity(embedding, folder.centroid)
        let nearest = folder.vectors.map { semanticSimilarity(embedding, $0) }.max() ?? -1
        let score = centroid * 0.65 + nearest * 0.35
        if centroid >= threshold - 0.08 && nearest >= threshold && score >= threshold,
          best == nil || score > best!.1 { best = (folder.path, score) }
      }
      if let best = best { destinations[note.path] = best.0 }
      else { remaining.append(note) }
    }
    // Compute pair similarities once. Seed from strongest pairs and require complete-link
    // agreement for each additional note, avoiding repeated model/vector work.
    let unassigned = remaining
    var similarities = [[Double]](repeating: [], count: unassigned.count)
    var edges: [(Int, Int, Double)] = []
    for i in unassigned.indices {
      if cancelled() { throw CancellationError() }
      similarities[i] = [Double](repeating: -1, count: i)
      for j in 0..<i {
        let score = semanticSimilarity(vectors[unassigned[i].path]!, vectors[unassigned[j].path]!)
        similarities[i][j] = score
        if score >= threshold { edges.append((i, j, score)) }
      }
    }
    edges.sort { $0.2 == $1.2 ? ($0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0) : $0.2 > $1.2 }
    func similarity(_ i: Int, _ j: Int) -> Double { i == j ? 1 : similarities[max(i, j)][min(i, j)] }
    var used = Set<Int>(), groups: [[SemanticDocument]] = []
    for (i, j, _) in edges where !used.contains(i) && !used.contains(j) {
      if cancelled() { throw CancellationError() }
      var group = [i, j]
      used.formUnion(group)
      while true {
        var bestIndex: Int?, bestScore = threshold
        for index in unassigned.indices where !used.contains(index) {
          let minimum = group.map { similarity(index, $0) }.min() ?? -1
          if minimum >= bestScore { bestIndex = index; bestScore = minimum }
        }
        guard let index = bestIndex else { break }
        group.append(index); used.insert(index)
      }
      groups.append(group.map { unassigned[$0] })
    }
    var occupied = snapshot.occupiedNames, counter = 0
    for name in occupied where name.hasPrefix("группа ") {
      if let number = Int(name.dropFirst("группа ".count)), number >= 0 { counter = max(counter, number) }
    }
    var newFolders: [String] = []
    for group in groups {
      var name: String
      repeat {
        guard counter < Int.max else { throw SemanticError.message("Не удалось подобрать номер новой группы.") }
        counter += 1; name = "Группа \(counter)"
      } while occupied.contains(name.lowercased())
      occupied.insert(name.lowercased()); newFolders.append(name)
      for note in group { destinations[note.path] = name }
    }
    var targetNames = Set(snapshot.documents.map { $0.path.lowercased() })
    // Include non-note entries in existing folders too; never overwrite any file.
    for folder in Set(destinations.values) where !newFolders.contains(folder) {
      let entries = try FileManager.default.contentsOfDirectory(atPath: snapshot.root.appendingPathComponent(folder).path)
      targetNames.formUnion(entries.map { (folder + "/" + $0).lowercased() })
    }
    var moves: [SemanticMove] = []
    for source in destinations.keys.sorted() {
      let folder = destinations[source]!
      let filename = source as NSString
      var destination = folder + "/" + source, suffix = 1
      while targetNames.contains(destination.lowercased()) {
        suffix += 1
        destination = folder + "/" + filename.deletingPathExtension + " (\(suffix))." + filename.pathExtension
      }
      targetNames.insert(destination.lowercased())
      moves.append(SemanticMove(source: source, destination: destination))
    }
    return SemanticGroupingPlan(snapshot: snapshot, moves: moves, newFolders: newFolders)
  }
}

/// Preflight before all writes; reverse completed moves on failure, including metadata.
/// The application remaps history, reminders, colors, recent items and exclusions together.
enum SemanticGroupingTransaction {
  static func apply(_ plan: SemanticGroupingPlan, exclusions: Set<String>,
    remap: (URL, URL) throws -> Void) throws {
    try plan.snapshot.validate(exclusions: exclusions)
    let root = plan.snapshot.root, manager = FileManager.default
    func safeURL(_ path: String) throws -> URL {
      let url = root.appendingPathComponent(path).standardizedFileURL
      guard url.path.hasPrefix(root.standardizedFileURL.path + "/"),
        url.resolvingSymlinksInPath().path == root.resolvingSymlinksInPath().appendingPathComponent(path).standardizedFileURL.path else {
        throw SemanticError.message("Небезопасный путь: \(path)")
      }
      return url
    }
    for folder in plan.newFolders {
      let url = try safeURL(folder)
      guard !manager.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteFileExists) }
    }
    for move in plan.moves {
      let source = try safeURL(move.source), target = try safeURL(move.destination)
      guard source.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path,
        !exclusions.contains(move.source), manager.fileExists(atPath: source.path),
        !manager.fileExists(atPath: target.path) else {
        throw SemanticError.message("Файлы изменились. Запусти группировку заново.")
      }
    }
    var created: [URL] = [], completed: [SemanticMove] = []
    do {
      for folder in plan.newFolders {
        let url = try safeURL(folder)
        try manager.createDirectory(at: url, withIntermediateDirectories: false); created.append(url)
      }
      for move in plan.moves {
        let source = try safeURL(move.source), target = try safeURL(move.destination)
        try manager.moveItem(at: source, to: target)
        completed.append(move)
        try remap(source, target)
      }
    } catch {
      var recoveryErrors: [String] = []
      for move in completed.reversed() {
        do {
          let source = root.appendingPathComponent(move.source), target = root.appendingPathComponent(move.destination)
          try manager.moveItem(at: target, to: source)
          try remap(target, source)
        } catch { recoveryErrors.append("\(move.destination): \(error.localizedDescription)") }
      }
      for url in created.reversed() {
        // Never delete files another process may have put into a newly created folder.
        if (try? manager.contentsOfDirectory(atPath: url.path).isEmpty) == true { try? manager.removeItem(at: url) }
      }
      if !recoveryErrors.isEmpty {
        throw SemanticError.message("Не удалось завершить группировку: \(error.localizedDescription)\nПроверь расположение файлов:\n" + recoveryErrors.joined(separator: "\n"))
      }
      throw error
    }
  }
}
