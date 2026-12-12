import XCTest
import UIKit
@testable import STV

final class MangaTranslationVisionTests: XCTestCase {
  private actor Gate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var open: Bool = false

    func wait() async {
      if open { return }
      await withCheckedContinuation { continuation = $0 }
    }

    func release() {
      open = true
      continuation?.resume()
      continuation = nil
    }
  }

  func testDefaultAndVisionModeDispatchUseEligibleSharedModels() throws {
    var configuration: NovelTranslationConfiguration = makeConfiguration()
    XCTAssertEqual(configuration.normalizedMangaVisionMode, .localOCR)
    XCTAssertEqual(try MangaTranslationVision.plan(for: configuration), .localOCR)
    configuration.mangaVisionMode = "visionTranslate"
    XCTAssertEqual(try MangaTranslationVision.plan(for: configuration), .visionTranslate(visionModelID: "vision-fixture"))
    configuration.mangaVisionMode = "visionThenText"
    XCTAssertEqual(try MangaTranslationVision.plan(for: configuration), .visionThenText(visionModelID: "vision-fixture", textModelID: "text-fixture"))
    configuration.models[1].supportsImageInput = false
    XCTAssertThrowsError(try MangaTranslationVision.plan(for: configuration))
  }

  func testVisionTilesMapTopLeftCoordinatesAndBoundLongPages() throws {
    let size: CGSize = CGSize(width: 600, height: 5000)
    let tiles: [MangaVisionTile] = try MangaVisionGeometry.tiles(in: size)
    XCTAssertGreaterThan(tiles.count, 1)
    XCTAssertEqual(tiles.first?.rect.minY, 0)
    XCTAssertEqual(tiles.last?.rect.maxY, size.height)
    for index: Int in 1..<tiles.count {
      XCTAssertLessThan(tiles[index].rect.minY, tiles[index - 1].rect.maxY)
    }
    let tile: MangaVisionTile = try XCTUnwrap(tiles.dropFirst().first)
    let local: NovelTranslationNormalizedRect = NovelTranslationNormalizedRect(x: 0.2, y: 0.25, width: 0.1, height: 0.04)
    let page: CGRect = try XCTUnwrap(tile.pageRect(local))
    XCTAssertEqual(page.minX, 0.2, accuracy: 0.0001)
    XCTAssertEqual(page.width, 0.1, accuracy: 0.0001)
    XCTAssertEqual(page.minY, (tile.rect.minY + tile.rect.height * 0.25) / size.height, accuracy: 0.0001)
    XCTAssertNil(tile.pageRect(NovelTranslationNormalizedRect(x: 0.01, y: 0.01, width: 0.9, height: 0.4)))
    XCTAssertThrowsError(try MangaVisionGeometry.tiles(in: CGSize(width: 1000, height: 90_000)))
  }

  func testQuarantinesLargeAndOverlappingVisionRectsBeforeErasure() throws {
    let tile: MangaVisionTile = try XCTUnwrap(MangaVisionGeometry.tiles(in: CGSize(width: 800, height: 1200)).first)
    let safe: NovelTranslationVisionRow = NovelTranslationVisionRow(id: "safe", source: "Hello", text: "你好", rect: NovelTranslationNormalizedRect(x: 0.2, y: 0.3, width: 0.2, height: 0.04))
    let overlap: NovelTranslationVisionRow = NovelTranslationVisionRow(id: "overlap", source: "again", text: "再见", rect: safe.rect)
    let panel: NovelTranslationVisionRow = NovelTranslationVisionRow(id: "panel", source: "panel", text: "panel", rect: NovelTranslationNormalizedRect(x: 0.02, y: 0.02, width: 0.9, height: 0.4))
    let result: NovelTranslationVisionResult = NovelTranslationVisionResult(rows: [safe, overlap, panel], quarantinedRowCount: 0)
    var accepted: [NovelTranslationVisionRow] = []
    var rects: [CGRect] = []
    let rejected: Int = MangaTranslationVision.mergedRows(result, tile: tile, accepted: &accepted, rects: &rects)
    XCTAssertEqual(accepted.map(\.id), ["0-safe"])
    XCTAssertEqual(rejected, 2)
    XCTAssertEqual(rects.count, 1)
  }

  func testPageTileEncodesBoundedNonemptyJPEG() throws {
    let format: UIGraphicsImageRendererFormat = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let image: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 2000), format: format).image { context in
      UIColor.white.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 600, height: 2000))
      UIColor.black.setFill()
      context.fill(CGRect(x: 120, y: 400, width: 250, height: 60))
    }
    let page: CGImage = try XCTUnwrap(image.cgImage)
    let tile: MangaVisionTile = try XCTUnwrap(MangaVisionGeometry.tiles(in: CGSize(width: page.width, height: page.height)).first)
    let payload: MangaVisionPayload = try MangaTranslationVision.payload(page: page, tile: tile)
    XCTAssertEqual(payload.mimeType, "image/jpeg")
    XCTAssertFalse(payload.imageData.isEmpty)
    XCTAssertLessThanOrEqual(payload.imageData.count, MangaVisionGeometry.maximumJPEGBytes)
    XCTAssertLessThanOrEqual(max(tile.encodedSize.width, tile.encodedSize.height), 2048)
  }

  func testCancellationStopsBeforeAnyProviderRequest() async throws {
    MockURLProtocol.reset()
    MockURLProtocol.responder = { _ in MockReply(500, Data()) }
    let configuration: NovelTranslationConfiguration = makeConfiguration()
    var visionConfiguration: NovelTranslationConfiguration = configuration
    visionConfiguration.mangaVisionMode = "visionTranslate"
    let payload: MangaVisionPayload = MangaVisionPayload(tile: try XCTUnwrap(MangaVisionGeometry.tiles(in: CGSize(width: 1, height: 1)).first), imageData: Data([0xFF, 0xD8, 0xFF]), mimeType: "image/jpeg")
    let gate: Gate = Gate()
    let task: Task<NovelTranslationVisionResult, Error> = Task {
      await gate.wait()
      return try await MangaTranslationVision.translateTile(payload, configuration: visionConfiguration, apiKey: "fixture", authorizationHeader: "", context: "", session: MockURLProtocol.makeSession())
    }
    task.cancel()
    await gate.release()
    do {
      _ = try await task.value
      XCTFail("Expected cancellation")
    } catch is CancellationError {
    }
    XCTAssertEqual(MockURLProtocol.newsCount(), 0)
  }

  func testNarrowBalloonLayoutAvoidsHangingPunctuation() throws {
    let layout: MangaTextLayout = try XCTUnwrap(MangaTextLayout.fit("（这是很长的中文对白，也包括标点。）", in: CGSize(width: 52, height: 180), maximumFontSize: 18))
    XCTAssertTrue(layout.lines.allSatisfy { !$0.hasPrefix("，") && !$0.hasPrefix("。") && !$0.hasPrefix("！") && !$0.hasPrefix("？") })
    XCTAssertGreaterThan(layout.fontSize, 1)
  }

  private func makeConfiguration() -> NovelTranslationConfiguration {
    NovelTranslationConfiguration(
      endpoint: "https://fixture.invalid/v1",
      model: "text-fixture",
      models: [
        NovelTranslationModelProfile(modelID: "text-fixture"),
        NovelTranslationModelProfile(modelID: "vision-fixture", supportsImageInput: true)
      ],
      visionModelID: "vision-fixture"
    )
  }
}
