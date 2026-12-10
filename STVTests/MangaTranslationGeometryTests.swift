import XCTest
import Foundation
@testable import STV

final class MangaTranslationGeometryTests: XCTestCase {
  func testRecognitionTilesCoverTheWholeTallPage() {
    let size: CGSize = CGSize(width: 800, height: 8192)
    let tiles: [CGRect] = MangaTranslationGeometry.recognitionTiles(in: size)
    XCTAssertEqual(tiles.first?.minY, 0)
    XCTAssertEqual(tiles.last?.maxY, size.height)
    XCTAssertTrue(tiles.allSatisfy { (rect: CGRect) -> Bool in rect.width == size.width && rect.height <= 1600 })
    for index: Int in 1..<tiles.count {
      XCTAssertLessThan(tiles[index].minY, tiles[index - 1].maxY)
    }
    let local: CGRect = CGRect(x: 0.1, y: 0.5, width: 0.2, height: 0.1)
    let global: CGRect = MangaTranslationGeometry.globalRect(local, tile: tiles[1], pageSize: size)
    XCTAssertEqual(global.minX, 0.1, accuracy: 0.0001)
    XCTAssertEqual(global.minY, (tiles[1].minY + tiles[1].height * 0.5) / size.height, accuracy: 0.0001)
  }

  func testAdjacentSpeechLinesAreGroupedWithoutJoiningSeparateBubbles() {
    let rects: [CGRect] = [
      CGRect(x: 20, y: 20, width: 140, height: 22),
      CGRect(x: 28, y: 49, width: 128, height: 22),
      CGRect(x: 290, y: 26, width: 110, height: 25),
      CGRect(x: 24, y: 280, width: 130, height: 23)
    ]
    let groups: [[Int]] = MangaTranslationGeometry.groupedTextRects(rects)
    XCTAssertTrue(groups.contains([0, 1]))
    XCTAssertTrue(groups.contains([2]))
    XCTAssertTrue(groups.contains([3]))
    XCTAssertEqual(groups.count, 3)
  }

  func testInpaintingClearsFullGlyphsAndAntialiasedEdges() throws {
    let width: Int = 40
    let height: Int = 20
    var pixels: [UInt8] = Array(repeating: 255, count: width * height * 4)
    for y: Int in 5..<15 {
      for x: Int in 12..<25 {
        let offset: Int = (y * width + x) * 4
        let value: UInt8 = x == 12 || x == 24 ? 215 : 0
        for channel: Int in 0..<3 { pixels[offset + channel] = value }
      }
    }
    let output: [UInt8] = try XCTUnwrap(MangaTranslationInpainting.cleanedPixels(pixels, width: width, height: height, background: [255, 255, 255]))
    XCTAssertEqual(output, Array(repeating: UInt8(255), count: pixels.count))
  }

  func testInpaintingPreservesCleanBackgroundOutsideInk() throws {
    let width: Int = 50
    let height: Int = 24
    var pixels: [UInt8] = Array(repeating: 255, count: width * height * 4)
    for y: Int in 0..<height {
      for x: Int in 0..<width {
        for channel: Int in 0..<3 { pixels[(y * width + x) * 4 + channel] = UInt8(244 + x / 5) }
      }
    }
    let original: [UInt8] = pixels
    for y: Int in 8..<16 {
      for x: Int in 18..<30 {
        for channel: Int in 0..<3 { pixels[(y * width + x) * 4 + channel] = 0 }
      }
    }
    let output: [UInt8] = try XCTUnwrap(MangaTranslationInpainting.cleanedPixels(pixels, width: width, height: height, background: [249, 249, 249]))
    for y: Int in 0..<height {
      for x: Int in 0..<width where x < 15 || x > 32 || y < 5 || y > 18 {
        let offset: Int = (y * width + x) * 4
        XCTAssertEqual(Array(output[offset..<(offset + 4)]), Array(original[offset..<(offset + 4)]))
      }
    }
    XCTAssertGreaterThan(output[(12 * width + 24) * 4], 240)
  }

  func testInpaintingRejectsDenseArtworkInsteadOfErasingIt() {
    let pixels: [UInt8] = Array(repeating: 0, count: 12 * 12 * 4)
    XCTAssertNil(MangaTranslationInpainting.cleanedPixels(pixels, width: 12, height: 12, background: [255, 255, 255]))
    XCTAssertNil(MangaTranslationInpainting.cleanedPixels([], width: 1, height: 1, background: [255, 255, 255]))
  }
}
