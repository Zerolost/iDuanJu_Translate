import XCTest
@testable import STV

final class NovelSpeechSegmentsTests: XCTestCase {
  func testSegmentsCoverTextWithoutExceedingCharacterLimit() {
    let text: String = String(repeating: "甲乙。", count: 480) + "末尾"
    let segments: [NovelSpeechSegment] = NovelSpeechSegments.make(text, limit: 37)
    let ns: NSString = text as NSString

    XCTAssertFalse(segments.isEmpty)
    XCTAssertEqual(segments.first?.range.location, 0)
    XCTAssertEqual(segments.last.map { NSMaxRange($0.range) }, ns.length)
    XCTAssertTrue(segments.allSatisfy { $0.range.length > 0 && NSMaxRange($0.range) <= ns.length })
    XCTAssertTrue(segments.allSatisfy { ns.substring(with: $0.range).count <= 37 })
    XCTAssertTrue(zip(segments, segments.dropFirst()).allSatisfy { NSMaxRange($0.range) == $1.range.location })
  }

  func testOffsetInsideComposedCharacterStartsAtItsBoundary() {
    let text: String = "A👩‍👩‍👧‍👦B。"
    let ns: NSString = text as NSString
    let familyRange: NSRange = ns.range(of: "👩‍👩‍👧‍👦")
    let segments: [NovelSpeechSegment] = NovelSpeechSegments.make(text, from: familyRange.location + 2, limit: 20)

    XCTAssertEqual(segments.first?.range.location, familyRange.location)
    XCTAssertTrue(segments.first.map { ns.substring(with: $0.range).hasPrefix("👩‍👩‍👧‍👦") } ?? false)
    XCTAssertTrue(segments.allSatisfy { NSMaxRange($0.range) <= ns.length })
  }

  func testNextChapterIdentityRequiresVisiblePreviousChapterAndCurrentSpeaker() {
    let identity: NovelSpeechRequestIdentity = NovelSpeechRequestIdentity(bookID: "book", chapter: 5, offset: 0, expectedPreviousChapter: 4, configurationRevision: "revision")

    XCTAssertTrue(identity.accepts(bookID: "book", currentChapter: 4, configurationRevision: "revision", speakerActive: true, speakerChapter: 4))
    XCTAssertFalse(identity.accepts(bookID: "book", currentChapter: 5, configurationRevision: "revision", speakerActive: true, speakerChapter: 4))
    XCTAssertFalse(identity.accepts(bookID: "book", currentChapter: 3, configurationRevision: "revision", speakerActive: true, speakerChapter: 4))
    XCTAssertFalse(identity.accepts(bookID: "book", currentChapter: 4, configurationRevision: "updated", speakerActive: true, speakerChapter: 4))
    XCTAssertFalse(identity.accepts(bookID: "book", currentChapter: 4, configurationRevision: "revision", speakerActive: false, speakerChapter: 4))
  }

  func testCurrentChapterIdentityRejectsStaleReaderLocation() {
    let identity: NovelSpeechRequestIdentity = NovelSpeechRequestIdentity(bookID: "book", chapter: 2, offset: 128, expectedPreviousChapter: nil, configurationRevision: "revision")

    XCTAssertTrue(identity.accepts(bookID: "book", currentChapter: 2, configurationRevision: "revision", speakerActive: false, speakerChapter: 0))
    XCTAssertFalse(identity.accepts(bookID: "book", currentChapter: 3, configurationRevision: "revision", speakerActive: false, speakerChapter: 2))
    XCTAssertFalse(identity.accepts(bookID: "other", currentChapter: 2, configurationRevision: "revision", speakerActive: false, speakerChapter: 2))
  }
}
