import Foundation

struct NovelSpeechSegment: Equatable {
  let range: NSRange
  let sentenceRanges: [NSRange]
}

struct NovelSpeechRequestIdentity: Equatable {
  let bookID: String
  let chapter: Int
  let offset: Int
  let expectedPreviousChapter: Int?
  let configurationRevision: String

  func accepts(bookID currentBookID: String, currentChapter: Int, configurationRevision currentRevision: String, speakerActive: Bool, speakerChapter: Int) -> Bool {
    guard bookID == currentBookID, configurationRevision == currentRevision else { return false }
    if let expectedPreviousChapter {
      return chapter == expectedPreviousChapter + 1 && currentChapter == expectedPreviousChapter && speakerActive && speakerChapter == expectedPreviousChapter
    }
    return chapter == currentChapter
  }
}

enum NovelSpeechSegments {
  static let defaultLimit: Int = 800

  static func make(_ text: String, from rawOffset: Int = 0, limit rawLimit: Int = defaultLimit) -> [NovelSpeechSegment] {
    let ns: NSString = text as NSString
    guard ns.length > 0 else { return [] }
    let offset: Int = min(max(0, rawOffset), ns.length)
    guard offset < ns.length else { return [] }
    let safeOffset: Int = ns.rangeOfComposedCharacterSequence(at: offset).location
    let limit: Int = min(NovelTranslationSpeechClient.maximumInputCharacters, max(1, rawLimit))
    let enders: Set<Character> = Set("。！？!?…；;\n\r")
    let closers: Set<Character> = Set("”’」』）》】〕〉》)\"'")
    var sentences: [NSRange] = []
    var sentenceStart: Int = safeOffset
    var cursor: String.Index = String.Index(utf16Offset: safeOffset, in: text)
    var utf16Offset: Int = safeOffset
    var pendingEnder: Bool = false

    while cursor < text.endIndex {
      let character: Character = text[cursor]
      if pendingEnder && !enders.contains(character) && !closers.contains(character) {
        sentences.append(NSRange(location: sentenceStart, length: utf16Offset - sentenceStart))
        sentenceStart = utf16Offset
        pendingEnder = false
      }
      if enders.contains(character) { pendingEnder = true }
      utf16Offset += String(character).utf16.count
      cursor = text.index(after: cursor)
    }
    if sentenceStart < utf16Offset { sentences.append(NSRange(location: sentenceStart, length: utf16Offset - sentenceStart)) }

    var result: [NovelSpeechSegment] = []
    var groupedSentences: [NSRange] = []
    var groupedCharacters: Int = 0
    for sentence in sentences {
      let piece: String = ns.substring(with: sentence)
      if piece.count > limit {
        flush(&result, sentences: &groupedSentences, characterCount: &groupedCharacters)
        var pieceIndex: String.Index = piece.startIndex
        var absoluteOffset: Int = sentence.location
        while pieceIndex < piece.endIndex {
          var pieceEnd: String.Index = pieceIndex
          var count: Int = 0
          while pieceEnd < piece.endIndex && count < limit {
            pieceEnd = piece.index(after: pieceEnd)
            count += 1
          }
          let pieceRange: NSRange = NSRange(pieceIndex..<pieceEnd, in: piece)
          let absoluteRange: NSRange = NSRange(location: absoluteOffset, length: pieceRange.length)
          result.append(NovelSpeechSegment(range: absoluteRange, sentenceRanges: [absoluteRange]))
          absoluteOffset += pieceRange.length
          pieceIndex = pieceEnd
        }
      } else if groupedCharacters + piece.count > limit {
        flush(&result, sentences: &groupedSentences, characterCount: &groupedCharacters)
        groupedSentences.append(sentence)
        groupedCharacters = piece.count
      } else {
        groupedSentences.append(sentence)
        groupedCharacters += piece.count
      }
    }
    flush(&result, sentences: &groupedSentences, characterCount: &groupedCharacters)
    return result
  }

  static func acceptsResult(targetChapter: Int, readerChapter: Int, expectedPreviousChapter: Int?, speakerActive: Bool, speakerChapter: Int) -> Bool {
    if let expectedPreviousChapter {
      return readerChapter == expectedPreviousChapter && speakerActive && speakerChapter == expectedPreviousChapter && targetChapter == expectedPreviousChapter + 1
    }
    return targetChapter == readerChapter
  }

  private static func flush(_ result: inout [NovelSpeechSegment], sentences: inout [NSRange], characterCount: inout Int) {
    guard let first: NSRange = sentences.first, let last: NSRange = sentences.last else { return }
    result.append(NovelSpeechSegment(range: NSRange(location: first.location, length: NSMaxRange(last) - first.location), sentenceRanges: sentences))
    sentences.removeAll(keepingCapacity: true)
    characterCount = 0
  }
}
