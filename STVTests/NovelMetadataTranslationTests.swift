import XCTest
@testable import STV

final class NovelMetadataTranslationTests: XCTestCase {
  func testIdleProgressDoesNotInventACompletionValue() {
    let presentation: NovelTranslationProgressPresentation = NovelTranslationProgressPresentation(progress: nil, isActive: false)
    XCTAssertNil(presentation.fraction)
    XCTAssertFalse(presentation.isVisible)
    XCTAssertEqual(presentation.accessibilityValue, "")
  }

  func testUnknownProgressHasNoPercentage() {
    let presentation: NovelTranslationProgressPresentation = NovelTranslationProgressPresentation(progress: nil, isActive: true)
    XCTAssertTrue(presentation.isVisible)
    XCTAssertTrue(presentation.isIndeterminate)
    XCTAssertNil(presentation.fraction)
    XCTAssertEqual(presentation.accessibilityValue, "正在处理")
    XCTAssertFalse(presentation.accessibilityValue.contains("%"))
  }

  func testKnownProgressUsesActualFractionAndClampsInvalidBounds() {
    let presentation: NovelTranslationProgressPresentation = NovelTranslationProgressPresentation(progress: 3.0 / 8.0, isActive: true)
    XCTAssertEqual(presentation.fraction, 0.375)
    XCTAssertEqual(presentation.accessibilityValue, "37%")
    XCTAssertEqual(NovelTranslationProgressPresentation(progress: 0, isActive: true).fraction, 0)
    XCTAssertEqual(NovelTranslationProgressPresentation(progress: -1, isActive: true).fraction, 0)
    XCTAssertEqual(NovelTranslationProgressPresentation(progress: 2, isActive: true).fraction, 1)
    XCTAssertNil(NovelTranslationProgressPresentation(progress: .nan, isActive: true).fraction)
    XCTAssertNil(NovelTranslationProgressPresentation(progress: .infinity, isActive: true).fraction)
  }

  func testOptionalFieldsStayWithTheirOriginalWorks() throws {
    let fields = NovelMetadataFields(entries: [
      .init(sourceID: "a", title: "A", intro: ""),
      .init(sourceID: "b", title: "  ", intro: "B synopsis"),
      .init(sourceID: "c", title: "C", intro: "C synopsis")
    ])
    XCTAssertEqual(fields.lines, ["A", "B synopsis", "C", "C synopsis"])
    let result = try fields.restore(["甲", "乙的简介", "丙", "丙的简介"])
    XCTAssertEqual(result.map { $0.0 }, ["甲", nil, "丙"])
    XCTAssertEqual(result.map { $0.1 }, [nil, "乙的简介", "丙的简介"])
    XCTAssertThrowsError(try fields.restore(["少一个字段"]))
  }
}
