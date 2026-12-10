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
            context.translateBy(x: 0, y: CGFloat(cgImage.height))
            context.scaleBy(x: 1, y: -1)
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: CGFloat(cgImage.width), height: CGFloat(cgImage.height)))
            return true
        }
        XCTAssertTrue(success)
        return bytes
    }
}
