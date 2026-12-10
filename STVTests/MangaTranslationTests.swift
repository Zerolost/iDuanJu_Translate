import XCTest
import UIKit
@testable import STV

final class MangaTranslationTests: XCTestCase {
    func testNormalizedRectMapsToImagePixelsAndClips() {
        let size = CGSize(width: 1000, height: 2000)
        let mapped = MangaTranslationRenderer.pixelRect(CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.05), in: size)
        XCTAssertEqual(mapped.minX, 100, accuracy: 0.001)
        XCTAssertEqual(mapped.minY, 400, accuracy: 0.001)
        XCTAssertEqual(mapped.width, 300, accuracy: 0.001)
        XCTAssertEqual(mapped.height, 100, accuracy: 0.001)
        let clipped = MangaTranslationRenderer.pixelRect(CGRect(x: -0.1, y: 0.9, width: 0.2, height: 0.2), in: size)
        XCTAssertEqual(clipped.minX, 0, accuracy: 0.001)
        XCTAssertEqual(clipped.minY, 1800, accuracy: 0.001)
        XCTAssertEqual(clipped.width, 100, accuracy: 0.001)
        XCTAssertEqual(clipped.height, 200, accuracy: 0.001)
        XCTAssertEqual(MangaTranslationRenderer.pixelRect(CGRect(x: 2, y: 2, width: 1, height: 1), in: size), .zero)
        XCTAssertFalse(MangaTranslationRenderer.isSafeTextRect(CGRect(x: 0, y: 0, width: 0.8, height: 0.6)))
        XCTAssertTrue(MangaTranslationRenderer.isSafeTextRect(CGRect(x: 0.15, y: 0.2, width: 0.25, height: 0.05)))
    }

    func testRendererPreservesOutlineAndArtworkWithLongTranslation() throws {
        let source = makeSource()
        let region = makeRegion(text: String(repeating: "很长的译文", count: 100))
        let result = try MangaTranslationRenderer.render(source, regions: [region])
        XCTAssertEqual(result.size, source.size)
        XCTAssertEqual(result.scale, source.scale)
        XCTAssertEqual(result.cgImage?.width, source.cgImage?.width)
        XCTAssertEqual(result.cgImage?.height, source.cgImage?.height)
        let before = try pixels(source)
        let after = try pixels(result)
        let rect = MangaTranslationRenderer.pixelRect(region.rect, in: source.size).integral
        var changed = 0
        for y in 0..<400 {
            for x in 0..<400 {
                let offset = (y * 400 + x) * 4
                let equal = before[offset..<(offset + 4)].elementsEqual(after[offset..<(offset + 4)])
                if !rect.contains(CGPoint(x: CGFloat(x), y: CGFloat(y))) { XCTAssertTrue(equal, "Artwork changed at \(x),\(y)") }
                if !equal { changed += 1 }
            }
        }
        XCTAssertGreaterThan(changed, 0)
        XCTAssertLessThanOrEqual(changed, Int(rect.width * rect.height))
        for (name, image) in [("manga-before", source), ("manga-after", result)] {
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
            try image.pngData()?.write(to: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name + ".png"))
        }
    }

    func testRendererRejectsOversizeAndOverlappingRegions() throws {
        let source = makeSource()
        let region = makeRegion(text: "译文")
        let duplicate = MangaTranslationRegion(id: 1, rect: region.rect, text: "不应重复覆盖", background: .red, foreground: .red, eraseImage: region.eraseImage)
        let giant = MangaTranslationRegion(id: 2, rect: CGRect(x: 0, y: 0, width: 1, height: 0.9), text: "巨型框", background: .red, foreground: .red, eraseImage: region.eraseImage)
        let single = try MangaTranslationRenderer.render(source, regions: [region])
        let combined = try MangaTranslationRenderer.render(source, regions: [region, duplicate, giant])
        XCTAssertEqual(try pixels(single), try pixels(combined))
        let rejected = try MangaTranslationRenderer.render(source, regions: [giant])
        XCTAssertEqual(try pixels(source), try pixels(rejected))
    }

    @MainActor
    func testRepeatedSetContentAndTranslationPreserveZoom() {
        let source = makeSource()
        let view = MangaTranslationScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        view.setContent(image: source, pageKey: "page-1")
        view.layoutIfNeeded()
        view.setZoomScale(2, animated: false)
        view.setContent(image: source, pageKey: "page-1")
        XCTAssertEqual(view.zoomScale, 2, accuracy: 0.001)
        view.setContent(image: makeSource(), pageKey: "page-1")
        view.layoutIfNeeded()
        XCTAssertEqual(view.zoomScale, 2, accuracy: 0.001)
        view.setContent(image: source, pageKey: "page-2")
        XCTAssertEqual(view.zoomScale, 1, accuracy: 0.001)
    }

    @MainActor
    func testOriginalLoadKeepsTranslatedImageAndReleaseIsRecoverable() {
        let state = MangaTranslationPageState()
        let source = makeSource()
        let translated = makeSource()
        state.setTranslation(translated, visible: true)
        state.setOriginal(source)
        XCTAssertTrue(state.image === translated)
        state.setVisible(false)
        XCTAssertTrue(state.image === source)
        state.releaseImages()
        XCTAssertNil(state.image)
        state.setOriginal(source)
        state.setTranslation(translated, visible: true)
        XCTAssertTrue(state.image === translated)
    }

    func testWholePageRecognitionGroupsSpeechAndRemovesOriginalEnglish() throws {
        let format: UIGraphicsImageRendererFormat = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let source: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 500, height: 850), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 500, height: 850))
            UIColor.black.setStroke()
            UIBezierPath(ovalIn: CGRect(x: 35, y: 90, width: 350, height: 210)).stroke()
            UIBezierPath(ovalIn: CGRect(x: 235, y: 585, width: 230, height: 180)).stroke()
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 32, weight: .medium), .foregroundColor: UIColor.black]
            ("I want\nto understand." as NSString).draw(in: CGRect(x: 75, y: 150, width: 285, height: 100), withAttributes: attributes)
            ("...senpai," as NSString).draw(in: CGRect(x: 268, y: 650, width: 180, height: 50), withAttributes: attributes)
        }
        let lines: [MangaOCRLine] = try MangaTextRecognizer.recognize(source, sourceLanguage: "英语")
        XCTAssertTrue(lines.contains { $0.text.lowercased().contains("senpai") })
        XCTAssertTrue(lines.contains { $0.text.lowercased().contains("want") && $0.text.lowercased().contains("understand") })
        let regions: [MangaTranslationRegion] = lines.enumerated().map { index, line in
            let text: String = line.text.lowercased().contains("senpai") ? "前辈。" : "我想弄明白。"
            return MangaTranslationRegion(id: index, rect: line.rect, text: text, background: line.background, foreground: line.foreground, eraseImage: line.eraseImage)
        }
        let result: UIImage = try MangaTranslationRenderer.render(source, regions: regions)
        let after: String = try MangaTextRecognizer.recognize(result, sourceLanguage: "英语").map(\.text).joined(separator: " ").lowercased()
        XCTAssertFalse(after.contains("senpai"))
        XCTAssertFalse(after.contains("understand"))
        let attachment: XCTAttachment = XCTAttachment(image: result)
        attachment.name = "manga-whole-page-cleaned"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testTallPageRecognitionIncludesTextFarBelowViewport() throws {
        let format: UIGraphicsImageRendererFormat = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let source: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 5000), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 5000))
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 30), .foregroundColor: UIColor.black]
            ("The window is open." as NSString).draw(in: CGRect(x: 80, y: 330, width: 450, height: 70), withAttributes: attributes)
            ("I am still here." as NSString).draw(in: CGRect(x: 100, y: 4410, width: 380, height: 70), withAttributes: attributes)
        }
        let lines: [MangaOCRLine] = try MangaTextRecognizer.recognize(source, sourceLanguage: "英语")
        let recognized: String = lines.map { "text=\($0.text) rect=\($0.rect)" }.joined(separator: "; ")
        XCTAssertTrue(lines.contains { $0.text.lowercased().contains("window") }, "window not recognized; lines: \(recognized)")
        XCTAssertTrue(lines.contains { $0.text.lowercased().contains("still") }, "still not recognized; lines: \(recognized)")
        XCTAssertTrue(lines.contains { $0.rect.minY > 0.8 }, "no line below 80%; lines: \(recognized)")
    }

    private func makeRegion(text: String) -> MangaTranslationRegion {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let patch = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 20), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 10, y: 3, width: 5, height: 13))
            context.fill(CGRect(x: 25, y: 3, width: 5, height: 13))
        }
        return MangaTranslationRegion(id: 0, rect: CGRect(x: 0.15, y: 0.2, width: 0.25, height: 0.05), text: text, background: .white, foreground: .black, eraseImage: patch)
    }

    private func makeSource() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 240, y: 10, width: 150, height: 380))
            UIColor.black.setStroke()
            let bubble = UIBezierPath(ovalIn: CGRect(x: 30, y: 30, width: 180, height: 210))
            bubble.lineWidth = 3
            bubble.stroke()
            UIColor.black.setFill()
            context.fill(CGRect(x: 70, y: 83, width: 5, height: 13))
            context.fill(CGRect(x: 85, y: 83, width: 5, height: 13))
        }
    }

    private func pixels(_ image: UIImage) throws -> [UInt8] {
        let cgImage = try XCTUnwrap(image.cgImage)
        var bytes = [UInt8](repeating: 0, count: cgImage.width * cgImage.height * 4)
        let success = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: cgImage.width, height: cgImage.height, bitsPerComponent: 8, bytesPerRow: cgImage.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: CGFloat(cgImage.width), height: CGFloat(cgImage.height)))
            return true
        }
        XCTAssertTrue(success)
        return bytes
    }
}
