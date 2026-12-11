import XCTest
import SwiftUI
import UIKit
@testable import STV

@MainActor
final class NovelTranslationProgressUITests: XCTestCase {
  func testProgressOverlayPreservesCircleCapsuleAndRoundedButtonLayout() {
    let cases: [(CGSize, NovelTranslationProgressShape)] = [
      (CGSize(width: 46, height: 46), .circle),
      (CGSize(width: 180, height: 52), .capsule),
      (CGSize(width: 220, height: 48), .roundedRectangle(14))
    ]
    for (size, shape): (CGSize, NovelTranslationProgressShape) in cases {
      let idle: UIHostingController<AnyView> = makeHost(size: size, shape: shape, progress: nil, isActive: false, reduceMotion: false)
      let known: UIHostingController<AnyView> = makeHost(size: size, shape: shape, progress: 0.5, isActive: true, reduceMotion: false)
      let unknown: UIHostingController<AnyView> = makeHost(size: size, shape: shape, progress: nil, isActive: true, reduceMotion: false)
      let reduced: UIHostingController<AnyView> = makeHost(size: size, shape: shape, progress: nil, isActive: true, reduceMotion: true)
      let proposed: CGSize = CGSize(width: 320, height: 150)
      let baseline: CGSize = idle.sizeThatFits(in: proposed)
      for host: UIHostingController<AnyView> in [known, unknown, reduced] {
        let measured: CGSize = host.sizeThatFits(in: proposed)
        XCTAssertEqual(measured.width, baseline.width, accuracy: 0.5)
        XCTAssertEqual(measured.height, baseline.height, accuracy: 0.5)
      }
      for (name, host): (String, UIHostingController<AnyView>) in [("idle", idle), ("known", known), ("unknown", unknown), ("reduced", reduced)] {
        host.view.frame = CGRect(origin: .zero, size: CGSize(width: 320, height: 150))
        host.view.layoutIfNeeded()
        let image: UIImage = UIGraphicsImageRenderer(size: host.view.bounds.size).image { (context: UIGraphicsImageRendererContext) -> Void in
          host.view.layer.render(in: context.cgContext)
        }
        let attachment: XCTAttachment = XCTAttachment(image: image)
        attachment.name = "translation-outline-\(Int(size.width))-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
      }
    }
  }

  private func makeHost(size: CGSize, shape: NovelTranslationProgressShape, progress: Double?, isActive: Bool, reduceMotion: Bool) -> UIHostingController<AnyView> {
    let content: AnyView = AnyView(
      Button {} label: {
        Label("翻译", systemImage: "character.book.closed")
          .frame(width: size.width, height: size.height)
          .translationProgressRing(progress: progress, inset: 2, isActive: isActive, shape: shape)
      }
      .buttonStyle(.plain)
      .environment(\.accessibilityReduceMotion, reduceMotion)
    )
    return UIHostingController(rootView: content)
  }
}
