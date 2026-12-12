import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(UIKit)
import UIKit
#endif

enum MangaTranslationVisionError: LocalizedError, Equatable {
  case unavailableModel
  case invalidMode
  case invalidImage
  case pageTooLong
  case unsafeRegions

  var errorDescription: String? {
    switch self {
    case .unavailableModel: return "请选择未隐藏且支持图片输入的视觉模型。"
    case .invalidMode: return "当前漫画翻译模式不使用视觉模型。"
    case .invalidImage: return "漫画图片无法安全编码为视觉模型输入。"
    case .pageTooLong: return "漫画长页超过视觉翻译分块上限，请使用本地 OCR 或拆分页。"
    case .unsafeRegions: return "视觉模型没有返回可安全擦除的文字区域，已保留原图。"
    }
  }
}

struct MangaVisionTile: Equatable, Sendable {
  let index: Int
  let rect: CGRect
  let pageSize: CGSize

  var encodedSize: CGSize {
    let scale: CGFloat = min(1, min(1600 / rect.width, min(2048 / rect.height, sqrt(2_500_000 / (rect.width * rect.height)))))
    return CGSize(width: max(1, floor(rect.width * scale)), height: max(1, floor(rect.height * scale)))
  }

  func pageRect(_ rect: NovelTranslationNormalizedRect) -> CGRect? {
    let local: CGRect = CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    guard MangaVisionGeometry.isSafe(local), MangaVisionGeometry.isValidSize(pageSize),
          self.rect.minX >= 0, self.rect.minY >= 0,
          self.rect.maxX <= pageSize.width, self.rect.maxY <= pageSize.height else { return nil }
    let mapped: CGRect = MangaTranslationGeometry.globalRect(local, tile: self.rect, pageSize: pageSize)
    return MangaVisionGeometry.isSafe(mapped) ? mapped : nil
  }
}

enum MangaVisionGeometry {
  static let maximumTiles: Int = 16
  static let maximumJPEGBytes: Int = 4 * 1024 * 1024

  static func isValidSize(_ size: CGSize) -> Bool {
    size.width.isFinite && size.height.isFinite && size.width >= 1 && size.height >= 1 && size.width <= 100_000 && size.height <= 100_000
  }

  static func isSafe(_ rect: CGRect) -> Bool {
    rect.origin.x.isFinite && rect.origin.y.isFinite && rect.width.isFinite && rect.height.isFinite &&
      rect.origin.x >= 0 && rect.origin.y >= 0 && rect.width > 0 && rect.height > 0 &&
      rect.maxX <= 1 && rect.maxY <= 1 && rect.width * rect.height <= 0.035 &&
      min(rect.width, rect.height) <= 0.22 && max(rect.width, rect.height) <= 0.65
  }

  static func tiles(in size: CGSize) throws -> [MangaVisionTile] {
    guard isValidSize(size) else { throw MangaTranslationVisionError.invalidImage }
    let height: CGFloat = min(size.height, max(768, min(3200, floor(size.width * 1.8))))
    let overlap: CGFloat = min(256, floor(height * 0.12))
    let count: Int = size.height <= height ? 1 : Int(ceil((size.height - height) / (height - overlap))) + 1
    guard count <= maximumTiles else { throw MangaTranslationVisionError.pageTooLong }
    return MangaTranslationGeometry.recognitionTiles(in: size, maximumHeight: height, overlap: overlap).enumerated().map { (index: Int, rect: CGRect) -> MangaVisionTile in
      MangaVisionTile(index: index, rect: rect.integral, pageSize: size)
    }
  }
}

struct MangaVisionPayload: Sendable {
  let tile: MangaVisionTile
  let imageData: Data
  let mimeType: String
}

enum MangaTranslationVisionPlan: Equatable {
  case localOCR
  case visionTranslate(visionModelID: String)
  case visionThenText(visionModelID: String, textModelID: String)
}

enum MangaTranslationVision {
  static let pipelineRevision: String = "safe-glyph-vision-tile-layout-v9"

  static func plan(for configuration: NovelTranslationConfiguration) throws -> MangaTranslationVisionPlan {
    switch configuration.normalizedMangaVisionMode {
    case .localOCR:
      return .localOCR
    case .visionTranslate:
      guard let vision: NovelTranslationConfiguration = configuration.configuration(for: .vision) else { throw MangaTranslationVisionError.unavailableModel }
      return .visionTranslate(visionModelID: vision.model)
    case .visionThenText:
      guard let vision: NovelTranslationConfiguration = configuration.configuration(for: .vision),
            let text: NovelTranslationConfiguration = configuration.configuration(for: .text) else { throw MangaTranslationVisionError.unavailableModel }
      return .visionThenText(visionModelID: vision.model, textModelID: text.model)
    }
  }

  static func translateTile(_ payload: MangaVisionPayload, configuration: NovelTranslationConfiguration, apiKey: String, authorizationHeader: String, context: String, session: URLSession? = nil, progress: NovelTranslationProgress? = nil) async throws -> NovelTranslationVisionResult {
    try Task.checkCancellation()
    guard !payload.imageData.isEmpty, payload.imageData.count <= MangaVisionGeometry.maximumJPEGBytes else { throw MangaTranslationVisionError.invalidImage }
    let prompt: String = configuration.visionPrompt
    switch try plan(for: configuration) {
    case .localOCR:
      throw MangaTranslationVisionError.invalidMode
    case .visionTranslate:
      guard let vision: NovelTranslationConfiguration = configuration.configuration(for: .vision) else { throw MangaTranslationVisionError.unavailableModel }
      return try await NovelTranslationClient(config: vision, key: apiKey, authorizationHeader: authorizationHeader, session: session).translateMangaPage(imageData: payload.imageData, mimeType: payload.mimeType, sourceLanguage: configuration.source, targetLanguage: configuration.target, mode: .translate, prompt: prompt)
    case .visionThenText:
      guard let vision: NovelTranslationConfiguration = configuration.configuration(for: .vision),
            let text: NovelTranslationConfiguration = configuration.configuration(for: .text) else { throw MangaTranslationVisionError.unavailableModel }
      let client: NovelTranslationClient = NovelTranslationClient(config: vision, key: apiKey, authorizationHeader: authorizationHeader, session: session)
      let translator: NovelTranslationClient = NovelTranslationClient(config: text, key: apiKey, authorizationHeader: authorizationHeader, session: session)
      return try await client.recognizeMangaPage(imageData: payload.imageData, mimeType: payload.mimeType, sourceLanguage: configuration.source, targetLanguage: configuration.target, prompt: prompt, context: context, translator: translator, progress: progress)
    }
  }

  #if canImport(UIKit)
  static func payload(page: CGImage, tile: MangaVisionTile) throws -> MangaVisionPayload {
    guard MangaVisionGeometry.isValidSize(tile.pageSize), page.width == Int(tile.pageSize.width), page.height == Int(tile.pageSize.height),
          let crop: CGImage = page.cropping(to: tile.rect.integral) else { throw MangaTranslationVisionError.invalidImage }
    var size: CGSize = tile.encodedSize
    while size.width >= 256 && size.height >= 256 {
      let format: UIGraphicsImageRendererFormat = UIGraphicsImageRendererFormat()
      format.scale = 1
      format.opaque = true
      let resized: UIImage = UIGraphicsImageRenderer(size: size, format: format).image { _ in
        UIImage(cgImage: crop, scale: 1, orientation: .up).draw(in: CGRect(origin: .zero, size: size))
      }
      for quality: CGFloat in [0.82, 0.68, 0.52] {
        if let data: Data = resized.jpegData(compressionQuality: quality), !data.isEmpty, data.count <= MangaVisionGeometry.maximumJPEGBytes {
          return MangaVisionPayload(tile: tile, imageData: data, mimeType: "image/jpeg")
        }
      }
      size = CGSize(width: floor(size.width * 0.78), height: floor(size.height * 0.78))
    }
    throw MangaTranslationVisionError.invalidImage
  }

  static func mergedRows(_ result: NovelTranslationVisionResult, tile: MangaVisionTile, accepted: inout [NovelTranslationVisionRow], rects: inout [CGRect]) -> Int {
    var rejected: Int = result.quarantinedRowCount
    for row: NovelTranslationVisionRow in result.rows {
      guard let rect: CGRect = tile.pageRect(row.rect), !rects.contains(where: { existing in
        let intersection: CGRect = existing.intersection(rect)
        return !intersection.isNull && intersection.width * intersection.height >= min(existing.width * existing.height, rect.width * rect.height) * 0.25
      }) else {
        rejected += 1
        continue
      }
      let mapped: NovelTranslationNormalizedRect = NovelTranslationNormalizedRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
      accepted.append(NovelTranslationVisionRow(id: "\(tile.index)-\(row.id)", source: row.source, text: row.text, rect: mapped))
      rects.append(rect)
    }
    return rejected
  }
  #endif
}
