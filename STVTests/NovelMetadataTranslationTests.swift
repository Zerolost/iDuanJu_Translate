import XCTest
@testable import STV

final class NovelMetadataTranslationTests: XCTestCase {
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
