import XCTest
import Foundation
@testable import STV

final class MangaTranslationPolicyTests: XCTestCase {
  func testPropSideNoteAndEffectTextAreIncludedWithoutOpeningScenePrints() {
    let texts: [String] = ["...that", "face", "DROPS", "BOOKS", "—she", "“quiet"]
    let rects: [CGRect] = [
      CGRect(x: 1002, y: 377, width: 182, height: 68),
      CGRect(x: 1031, y: 450, width: 121, height: 57),
      CGRect(x: 1091, y: 882, width: 81, height: 49),
      CGRect(x: 400, y: 200, width: 90, height: 45),
      CGRect(x: 600, y: 300, width: 75, height: 40),
      CGRect(x: 700, y: 300, width: 90, height: 40)
    ]
    let evidence: [MangaTextEvidence] = texts.indices.map { index in MangaTextEvidence(component: index == 0 || index == 1 ? 7 : index, role: .prop) }
    let roles: [MangaTextRole] = MangaTextPolicy.translationRoles(texts: texts, rects: rects, evidence: evidence)
    XCTAssertTrue(roles[0].shouldTranslate)
    XCTAssertTrue(roles[1].shouldTranslate)
    XCTAssertTrue(roles[2].shouldTranslate)
    XCTAssertFalse(roles[3].shouldTranslate)
    XCTAssertTrue(roles[4].shouldTranslate)
    XCTAssertTrue(roles[5].shouldTranslate)
    let groups: [[Int]] = MangaTranslationGeometry.groupedTextRects(Array(rects.prefix(2)), evidence: Array(evidence.prefix(2).enumerated().map { index, item in MangaTextEvidence(component: item.component, role: roles[index]) }))
    XCTAssertTrue(groups.contains([0, 1]))
  }

  func testPixelScaleGroupingKeepsArticleAndWholeSentence() {
    let size: CGSize = CGSize(width: 1290, height: 1833)
    let pixels: [CGRect] = [
      CGRect(x: 886, y: 926, width: 72, height: 37),
      CGRect(x: 733, y: 1078, width: 160, height: 39),
      CGRect(x: 740, y: 1117, width: 144, height: 46),
      CGRect(x: 800, y: 1169, width: 27, height: 32),
      CGRect(x: 768, y: 1207, width: 85, height: 37),
      CGRect(x: 750, y: 1246, width: 124, height: 48),
      CGRect(x: 990, y: 877, width: 207, height: 138)
    ]
    let normalized: [CGRect] = pixels.map { (rect: CGRect) -> CGRect in CGRect(x: rect.minX / size.width, y: rect.minY / size.height, width: rect.width / size.width, height: rect.height / size.height) }
    let evidence: [MangaTextEvidence] = Array(repeating: MangaTextEvidence(component: 1, role: .narration), count: 6) + [MangaTextEvidence(component: 2, role: .prop)]
    let groups: [[Int]] = MangaTranslationGeometry.groupedTextRects(normalized, pageSize: size, evidence: evidence)
    XCTAssertTrue(groups.contains([1, 2, 3, 4, 5]))
    XCTAssertTrue(groups.contains([0]))
    XCTAssertFalse(groups.contains { (group: [Int]) -> Bool in group.contains(0) && group.contains(6) })
    let words: [String] = ["she was", "reading", "a", "love", "story."]
    XCTAssertEqual(MangaTextPolicy.joinedText(words), "she was reading a love story.")
    XCTAssertEqual(MangaTextPolicy.joinedText(["But"]), "But")
    XCTAssertEqual(MangaTextPolicy.joinedText(["a"]), "a")
  }

  func testComponentBoundaryPreventsCrossBalloonMerge() {
    let rects: [CGRect] = [CGRect(x: 20, y: 20, width: 50, height: 22), CGRect(x: 22, y: 49, width: 48, height: 22)]
    let evidence: [MangaTextEvidence] = [MangaTextEvidence(component: 1, role: .speech), MangaTextEvidence(component: 2, role: .speech)]
    XCTAssertEqual(MangaTranslationGeometry.groupedTextRects(rects, evidence: evidence).count, 2)
    XCTAssertEqual(MangaTranslationGeometry.groupedTextRects(rects).count, 1)
  }

  func testSurfaceRejectsSlantedBookWithoutLanguageOrLengthFilter() {
    let width: Int = 240
    let height: Int = 240
    var pixels: [UInt8] = Array(repeating: 130, count: width * height * 4)
    for y: Int in 0..<height {
      for x: Int in 0..<width {
        let bubble: Bool = x > 10 && x < 86 && y > 10 && y < 130
        let book: Bool = y > 25 && y < 180 && x > 104 + y / 4 && x < 174 + y / 4
        let offset: Int = (y * width + x) * 4
        for channel: Int in 0..<3 { pixels[offset + channel] = bubble || book ? 255 : 130 }
        pixels[offset + 3] = 255
      }
    }
    let surface: MangaTextSurface = MangaTextSurface(pixels: pixels, width: width, height: height)
    let short: MangaTextEvidence = surface.evidence(for: CGRect(x: 40, y: 40, width: 10, height: 20))
    let book: MangaTextEvidence = surface.evidence(for: CGRect(x: 139, y: 70, width: 40, height: 20))
    XCTAssertTrue(short.role.shouldTranslate)
    XCTAssertEqual(book.role, .prop)
    XCTAssertNotEqual(short.component, book.component)
    XCTAssertEqual(MangaTextPolicy.joinedText(["Look", "this", "way"]), "Look this way")
  }

  func testInverseRotationAndPolygonBounds() {
    let size: CGSize = CGSize(width: 100, height: 80)
    let canvas: CGSize = CGSize(width: 260, height: 240)
    let center: CGPoint = MangaTranslationGeometry.inverseRotatedPoint(CGPoint(x: 130, y: 120), sourceSize: size, canvasSize: canvas, angle: .pi / 9, scale: 2)
    XCTAssertEqual(center.x, 50, accuracy: 0.0001)
    XCTAssertEqual(center.y, 40, accuracy: 0.0001)
    let polygon: [CGPoint] = [CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 5), CGPoint(x: 25, y: 15), CGPoint(x: 15, y: 20)]
    XCTAssertTrue(MangaTranslationGeometry.contains(CGPoint(x: 16, y: 12), in: polygon))
    XCTAssertFalse(MangaTranslationGeometry.contains(CGPoint(x: 10, y: 20), in: polygon))
    let crops: [CGRect] = MangaTranslationGeometry.recoveryTiles(in: CGSize(width: 1290, height: 1600))
    XCTAssertTrue(crops.contains { (rect: CGRect) -> Bool in rect.contains(CGRect(x: 220, y: 560, width: 90, height: 90)) })
  }

  func testRecoveryBudgetRanksAllPageCandidatesInsteadOfFirstTiles() {
    let candidates: [MangaRecoveryCandidate] = (0..<20).map { (index: Int) -> MangaRecoveryCandidate in
      let rect: CGRect = CGRect(x: 0, y: index * 500, width: 480, height: 480)
      return MangaRecoveryCandidate(rect: rect, focus: rect.insetBy(dx: 100, dy: 100), score: Double(index))
    }
    let selected: [Int] = MangaTextPolicy.boundedRecoveryIndices(candidates)
    XCTAssertEqual(selected.count, 8)
    XCTAssertEqual(selected.first, 19)
    XCTAssertTrue(selected.contains(12))
    XCTAssertFalse(selected.contains(0))
    XCTAssertEqual(MangaTextPolicy.boundedRecoveryIndices(candidates, maximum: 0), [])
  }

  func testClearRecognizedTextDoesNotTriggerRecoveryButUncoveredTextDoes() {
    let width: Int = 600
    let height: Int = 1200
    var pixels: [UInt8] = Array(repeating: 255, count: width * height * 4)
    let glyphs: [CGRect] = [CGRect(x: 50, y: 1030, width: 12, height: 20), CGRect(x: 69, y: 1030, width: 12, height: 20), CGRect(x: 88, y: 1030, width: 12, height: 20)]
    for rect: CGRect in glyphs {
      for y: Int in Int(rect.minY)..<Int(rect.maxY) {
        for x: Int in Int(rect.minX)..<Int(rect.maxX) where x < Int(rect.minX) + 3 || y >= Int(rect.maxY) - 3 {
          for channel: Int in 0..<3 { pixels[(y * width + x) * 4 + channel] = 0 }
        }
      }
    }
    let recognized: [CGRect] = [CGRect(x: 45, y: 1025, width: 65, height: 30)]
    XCTAssertTrue(MangaTextPolicy.recoveryCandidates(pixels: pixels, width: width, height: height, recognizedRects: recognized).isEmpty)
    let uncovered: [MangaRecoveryCandidate] = MangaTextPolicy.recoveryCandidates(pixels: pixels, width: width, height: height, recognizedRects: [])
    XCTAssertFalse(uncovered.isEmpty)
    XCTAssertTrue(uncovered.contains { (candidate: MangaRecoveryCandidate) -> Bool in candidate.rect.maxY > 1100 })
    XCTAssertTrue(MangaTextPolicy.recoveryCandidates(pixels: Array(repeating: 255, count: pixels.count), width: width, height: height, recognizedRects: []).isEmpty)
  }

  func testUncertainHyphenIsPreservedWithoutChangingShortWords() {
    XCTAssertEqual(MangaTextPolicy.joinedText(["Moko-", "chan is", "so cute"]), "Moko-chan is so cute")
    XCTAssertEqual(MangaTextPolicy.joinedText(["I won-", "der..."]), "I won-der...")
    XCTAssertEqual(MangaTextPolicy.joinedText(["well-", "known"]), "well-known")
    XCTAssertEqual(MangaTextPolicy.joinedText(["But"]), "But")
    XCTAssertEqual(MangaTextPolicy.joinedText(["a"]), "a")
  }

  func testGlyphMaskPreservesArtworkAcrossTextBoxBoundary() throws {
    let width: Int = 40
    let height: Int = 30
    var pixels: [UInt8] = Array(repeating: 255, count: width * height * 4)
    var allowed: [Bool] = Array(repeating: false, count: width * height)
    for y: Int in 5..<25 {
      for x: Int in 8..<30 { allowed[y * width + x] = true }
    }
    for y: Int in 0..<height {
      for channel: Int in 0..<3 { pixels[(y * width + 26) * 4 + channel] = 0 }
    }
    for y: Int in 12..<18 {
      for x: Int in 12..<17 {
        for channel: Int in 0..<3 { pixels[(y * width + x) * 4 + channel] = 0 }
      }
    }
    let result: [UInt8] = try XCTUnwrap(MangaTranslationInpainting.cleanedPixels(pixels, width: width, height: height, background: [255, 255, 255], allowedMask: allowed))
    for y: Int in 0..<height { XCTAssertEqual(result[(y * width + 26) * 4], 0) }
    XCTAssertGreaterThan(result[(14 * width + 14) * 4], 240)
    for index: Int in allowed.indices where !allowed[index] { XCTAssertEqual(Array(result[index * 4..<(index * 4 + 4)]), Array(pixels[index * 4..<(index * 4 + 4)])) }
  }
}
