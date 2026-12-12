import Foundation

enum NovelTranslationText {
  static func upcoming(after chapter: Int, total: Int, count: Int) -> [Int] {
    guard chapter >= 0, chapter < total, count > 0 else { return [] }
    let next: Int = chapter + 1
    let n: Int = min(3, min(count, total - next))
    return Array(next..<(next + n))
  }

  static func visibleText(original: String, translated: String?, readerEnabled: Bool) -> String {
    guard readerEnabled, let translated, !translated.isEmpty else { return original }
    return translated
  }

  static func speechText(original: String, translated: String?, translationEnabled: Bool) -> String? {
    guard translationEnabled else { return original }
    guard let translated, !translated.isEmpty else { return nil }
    return translated
  }

  static func mapOffset(_ offset: Int, from currentText: String, through sourceText: String, to targetText: String) -> Int {
    let sourceOffset: Int = Positions(currentText).map(offset, into: Positions(sourceText))
    return Positions(sourceText).map(sourceOffset, into: Positions(targetText))
  }

  static func lines(_ text: String) -> [String] {
    text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
  }

  struct Piece {
    let line: Int
    let text: String
  }

  static func batches(_ lines: [String], keepingTitle title: String?, characterLimit: Int = 1500) -> [[Piece]] {
    let limit: Int = min(24000, max(500, characterLimit))
    var result: [[Piece]] = []
    var batch: [Piece] = []
    var size: Int = 0
    for (i, line) in lines.enumerated() {
      let trimmed: String = line.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty, !(i == 0 && trimmed == title), !line.localizedCaseInsensitiveContains("<img") else { continue }
      var start: String.Index = line.startIndex
      while start < line.endIndex {
        let end: String.Index = line.index(start, offsetBy: limit, limitedBy: line.endIndex) ?? line.endIndex
        let piece: String = String(line[start..<end])
        let length: Int = piece.count
        if !batch.isEmpty && (size + length > limit || batch.count >= 32) {
          result.append(batch)
          batch = []
          size = 0
        }
        batch.append(Piece(line: i, text: piece))
        size += length
        start = end
      }
    }
    if !batch.isEmpty { result.append(batch) }
    return result
  }

  static func decodeRows(_ value: String, expecting count: Int) throws -> [String] {
    var reply: String = value.trimmingCharacters(in: .whitespacesAndNewlines)
    if reply.hasPrefix("```"), reply.hasSuffix("```"), let split = reply.firstIndex(of: "\n") {
      reply = String(reply[reply.index(after: split)...].dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    guard let rows: [String] = try? JSONDecoder().decode([String].self, from: Data(reply.utf8)), rows.count == count else {
      throw NovelTranslationTextError.invalidParagraphs
    }
    return try rows.map { (row: String) -> String in
      let text: String = row.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty else { throw NovelTranslationTextError.invalidParagraphs }
      return text
    }
  }

  struct Positions {
    let starts: [Int]
    let ends: [Int]
    let length: Int

    init(_ text: String) {
      let units: String.UTF16View = text.utf16
      var starts: [Int] = []
      var ends: [Int] = []
      var lineStart: Int = 0
      var offset: Int = 0
      var index: String.UTF16View.Index = units.startIndex
      while index < units.endIndex {
        let unit: UInt16 = units[index]
        index = units.index(after: index)
        if unit == 10 || unit == 13 {
          starts.append(lineStart)
          ends.append(offset)
          if unit == 13 && index < units.endIndex && units[index] == 10 {
            index = units.index(after: index)
            offset += 1
          }
          offset += 1
          lineStart = offset
        } else {
          offset += 1
        }
      }
      if lineStart < offset || starts.isEmpty || (offset > 0 && lineStart == offset) {
        starts.append(lineStart)
        ends.append(offset)
      }
      self.starts = starts
      self.ends = ends
      self.length = offset
    }

    func map(_ raw: Int, into other: Self) -> Int {
      guard !starts.isEmpty, starts.count == other.starts.count else {
        return raw >= length ? other.length : min(max(0, raw), other.length)
      }
      let value: Int = min(max(0, raw), length)
      var low: Int = 0
      var high: Int = starts.count
      while low + 1 < high {
        let mid: Int = low + (high - low) / 2
        if starts[mid] <= value { low = mid } else { high = mid }
      }
      let sourceSpan: Int = max(1, ends[low] - starts[low])
      let targetSpan: Int = max(0, other.ends[low] - other.starts[low])
      let delta: Int = min(max(0, value - starts[low]), sourceSpan)
      return min(other.length, other.starts[low] + Int(Double(delta) / Double(sourceSpan) * Double(targetSpan)))
    }
  }
}

enum NovelTranslationTextError: Error {
  case invalidParagraphs
}
