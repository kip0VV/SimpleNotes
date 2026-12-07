import Foundation
import CoreML
import CryptoKit

/// XLM-R Unigram tokenizer. Uses the model's SentencePiece character map,
/// including longest-prefix normalization, rather than approximating it with NFKC.
final class SemanticTokenizer {
  private struct Piece { let id: Int; let score: Double }
  private var pieces: [String: Piece] = [:]
  private var maxPieceLength = 0
  private var characterMap: [UInt32] = []
  private var replacements: [UInt8] = []
  private var unknownScore = -100.0

  init(url: URL) throws {
    let data = try Data(contentsOf: url)
    guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let model = json["model"] as? [String: Any], model["type"] as? String == "Unigram",
      let vocab = model["vocab"] as? [[Any]],
      let normalizer = json["normalizer"] as? [String: Any],
      let encoded = normalizer["precompiled_charsmap"] as? String,
      let map = Data(base64Encoded: encoded), map.count > 4
    else { throw SemanticError.message("Повреждён токенизатор модели.") }
    let bytes = [UInt8](map)
    func word(_ i: Int) -> UInt32 {
      UInt32(bytes[i]) | UInt32(bytes[i+1]) << 8 | UInt32(bytes[i+2]) << 16 | UInt32(bytes[i+3]) << 24
    }
    let size = Int(word(0))
    guard size > 0, size % 4 == 0, size + 4 < bytes.count else {
      throw SemanticError.message("Повреждена таблица нормализации модели.")
    }
    characterMap = stride(from: 4, to: size + 4, by: 4).map(word)
    replacements = Array(bytes[(size + 4)...])
    for (id, row) in vocab.enumerated() {
      guard let text = row.first as? String, let score = row.last as? Double else { continue }
      pieces[text] = Piece(id: id, score: score)
      maxPieceLength = max(maxPieceLength, text.unicodeScalars.count)
      unknownScore = min(unknownScore == -100 ? score : unknownScore, score)
    }
    unknownScore -= 10
  }

  private func normalize(_ text: String) -> String {
    let bytes = Array(text.utf8)
    var result: [UInt8] = [], start = 0
    func offset(_ unit: UInt32) -> Int { Int((unit >> 10) << ((unit & (1 << 9)) >> 6)) }
    while start < bytes.count {
      var node = offset(characterMap[0]), end = start, bestEnd = start, bestValue = 0
      while end < bytes.count {
        node ^= Int(bytes[end])
        guard node < characterMap.count else { break }
        let unit = characterMap[node]
        guard unit & 0x800000ff == UInt32(bytes[end]) else { break }
        node ^= offset(unit)
        end += 1
        if unit & 0x100 != 0, node < characterMap.count {
          bestEnd = end
          bestValue = Int(characterMap[node] & 0x7fffffff)
        }
      }
      if bestEnd > start, bestValue < replacements.count {
        var i = bestValue
        while i < replacements.count && replacements[i] != 0 { result.append(replacements[i]); i += 1 }
        start = bestEnd
      } else {
        result.append(bytes[start]); start += 1
      }
    }
    return String(decoding: result, as: UTF8.self)
  }

  func tokens(_ text: String) -> [Int] {
    let specials = ["<s>": 0, "<pad>": 1, "</s>": 2, "<unk>": 3, "<mask>": 250001]
    var remaining = text[...], result: [Int] = []
    while !remaining.isEmpty {
      let match = specials.compactMap { token, id -> (Range<String.Index>, Int)? in
        remaining.range(of: token).map { ($0, id) }
      }.min { $0.0.lowerBound < $1.0.lowerBound }
      guard let (range, id) = match else { result += ordinaryTokens(String(remaining)); break }
      result += ordinaryTokens(String(remaining[..<range.lowerBound]))
      result.append(id)
      remaining = remaining[range.upperBound...]
    }
    return result
  }

  private func ordinaryTokens(_ text: String) -> [Int] {
    var result: [Int] = []
    for word in normalize(text).split(whereSeparator: { $0.isWhitespace || $0 == "▁" }) {
      let chars = Array(("▁" + word).unicodeScalars)
      // Viterbi segmentation by Unigram log probability, with one-scalar unknown fallback.
      var scores = [Double](repeating: -.infinity, count: chars.count + 1)
      var previous = [Int](repeating: 0, count: chars.count + 1)
      var ids = [Int](repeating: 3, count: chars.count + 1)
      scores[0] = 0
      for start in chars.indices {
        var piece = "", hasSingle = false
        for end in start..<min(chars.count, start + maxPieceLength) {
          piece.unicodeScalars.append(chars[end])
          guard let entry = pieces[piece] else { continue }
          if end == start { hasSingle = true }
          let score = scores[start] + entry.score
          if score > scores[end + 1] {
            scores[end + 1] = score; previous[end + 1] = start; ids[end + 1] = entry.id
          }
        }
        if !hasSingle, scores[start] + unknownScore > scores[start + 1] {
          scores[start + 1] = scores[start] + unknownScore
          previous[start + 1] = start; ids[start + 1] = 3
        }
      }
      var segment: [Int] = [], pos = chars.count
      while pos > 0 { segment.append(ids[pos]); pos = previous[pos] }
      var lastUnknown = false
      for id in segment.reversed() {
        if id != 3 || !lastUnknown { result.append(id) }
        lastUnknown = id == 3
      }
    }
    return result
  }
}

enum SemanticError: LocalizedError {
  case message(String)
  var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

func semanticNormalize(_ vector: [Double]) -> [Double] {
  let length = sqrt(vector.reduce(0) { $0 + $1 * $1 })
  return length > 0 ? vector.map { $0 / length } : vector
}
func semanticSimilarity(_ lhs: [Double], _ rhs: [Double]) -> Double {
  guard lhs.count == rhs.count else { return -1 }
  return zip(lhs, rhs).reduce(0) { $0 + $1.0 * $1.1 }
}

/// One instance per background analysis. No network calls, keys or subprocesses.
final class SemanticEmbedder {
  static let revision = "multilingual-minilm-l12-int8-2f5c60f0-v1"
  let tokenizer: SemanticTokenizer
  private let model: MLModel
  private var memoryCache: [String: [Double]] = [:]
  private let cacheDirectory: URL

  init(resources: URL = Bundle.main.resourceURL!) throws {
    guard #available(macOS 15, *) else {
      throw SemanticError.message("Локальная группировка по смыслу требует macOS 15 или новее.")
    }
    let directory = resources.appendingPathComponent("SemanticModel")
    tokenizer = try SemanticTokenizer(url: directory.appendingPathComponent("tokenizer.json"))
    let configuration = MLModelConfiguration()
    configuration.computeUnits = .cpuOnly
    model = try MLModel(contentsOf: directory.appendingPathComponent("MeaningEncoder.mlmodelc"), configuration: configuration)
    cacheDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("io.github.kip0vv.SimpleNotes/embeddings/" + Self.revision)
  }

  func vector(for text: String, cancelled: () -> Bool = { false }) throws -> [Double] {
    let key = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    if let cached = memoryCache[key] { return cached }
    let file = cacheDirectory.appendingPathComponent(key + ".json")
    if let data = try? Data(contentsOf: file), let vector = try? JSONDecoder().decode([Double].self, from: data),
      vector.count == 384, vector.allSatisfy({ $0.isFinite }), vector.contains(where: { $0 != 0 }) {
      memoryCache[key] = vector; return vector
    }
    let tokens = tokenizer.tokens(text)
    guard !tokens.isEmpty else { return [] }
    var sum = [Double](repeating: 0, count: 384)
    for start in stride(from: 0, to: tokens.count, by: 126) {
      if cancelled() { throw CancellationError() }
      let chunk = Array(tokens[start..<min(start + 126, tokens.count)])
      let ids = try MLMultiArray(shape: [1, 128], dataType: .int32)
      let mask = try MLMultiArray(shape: [1, 128], dataType: .int32)
      let input = [0] + chunk + [2]
      for i in 0..<128 {
        ids[i] = NSNumber(value: i < input.count ? input[i] : 1)
        mask[i] = NSNumber(value: i < input.count ? 1 : 0)
      }
      let prediction = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["input_ids": ids, "attention_mask": mask]))
      guard let output = prediction.featureValue(for: "token_embeddings")?.multiArrayValue else {
        throw SemanticError.message("Модель не вернула эмбеддинг заметки.")
      }
      var pooled = [Double](repeating: 0, count: 384)
      for token in 0..<input.count {
        for dimension in 0..<384 { pooled[dimension] += output[[0, NSNumber(value: token), NSNumber(value: dimension)]].doubleValue }
      }
      let vector = semanticNormalize(pooled)
      for dimension in 0..<384 { sum[dimension] += vector[dimension] * Double(chunk.count) }
    }
    let vector = semanticNormalize(sum)
    guard vector.allSatisfy({ $0.isFinite }), vector.contains(where: { $0 != 0 }) else {
      throw SemanticError.message("Не удалось вычислить смысл заметки.")
    }
    memoryCache[key] = vector
    try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    if let data = try? JSONEncoder().encode(vector) { try? data.write(to: file, options: .atomic) }
    return vector
  }
}
