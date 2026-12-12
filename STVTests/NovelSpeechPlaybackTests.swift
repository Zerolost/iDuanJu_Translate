import XCTest
@testable import STV

@MainActor
final class NovelSpeechPlaybackTests: XCTestCase {
  func testPreparedLocalSpeechKeepsPauseWhenSkippingSentences() {
    let speaker: NovelSpeaker = NovelSpeaker()
    defer { speaker.stop() }
    speaker.start(chapter: 3, text: "第一句。第二句。第三句。", from: 0, startPaused: true)

    XCTAssertTrue(speaker.active)
    XCTAssertTrue(speaker.paused)
    XCTAssertEqual(speaker.sentence?.location, 0)
    speaker.skip(1)
    XCTAssertTrue(speaker.active)
    XCTAssertTrue(speaker.paused)
    XCTAssertEqual(speaker.chapter, 3)
    XCTAssertEqual(speaker.sentence?.location, ("第一句。" as NSString).length)
  }

  func testChangingSpeedWhilePreparedPreservesPauseAndPosition() {
    let speaker: NovelSpeaker = NovelSpeaker()
    let originalSpeed: Double = speaker.speed
    defer {
      speaker.stop()
      speaker.speed = originalSpeed
    }
    let offset: Int = ("第一句。" as NSString).length
    speaker.start(chapter: 2, text: "第一句。第二句。", from: offset, startPaused: true)
    speaker.speed = originalSpeed == 1.25 ? 1.5 : 1.25

    XCTAssertTrue(speaker.active)
    XCTAssertTrue(speaker.paused)
    XCTAssertEqual(speaker.chapter, 2)
    XCTAssertEqual(speaker.sentence?.location, offset)
  }

  func testStoppingPreparedSpeechClearsActivePauseAndSentence() {
    let speaker: NovelSpeaker = NovelSpeaker()
    speaker.start(chapter: 1, text: "准备但不播放。", from: 0, startPaused: true)
    speaker.stop()

    XCTAssertFalse(speaker.active)
    XCTAssertFalse(speaker.paused)
    XCTAssertFalse(speaker.isPreparing)
    XCTAssertNil(speaker.sentence)
    XCTAssertNil(speaker.speechError)
  }
}
