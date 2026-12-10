import XCTest

final class MangaTranslationUITests: XCTestCase {
  private var app: XCUIApplication!

  private func element(_ identifier: String) -> XCUIElement {
    app.descendants(matching: .any)[identifier].firstMatch
  }

  private func tap(_ identifier: String) {
    let target: XCUIElement = element(identifier)
    XCTAssertTrue(target.waitForExistence(timeout: 15))
    target.tap()
  }

  private func screenshot(_ name: String) {
    let attachment: XCTAttachment = XCTAttachment(screenshot: app.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  func testVerticalScrollRoundTripAndChromeVisibility() {
    continueAfterFailure = false
    app = XCUIApplication()
    app.launchEnvironment["STV_HERO_STILL"] = "1"
    app.launchEnvironment["STV_HOME_TAB"] = "manga"
    app.launchEnvironment["STV_MANGA_FIXTURE"] = "1"
    app.launch()
    tap("manga.cell.fx0")
    let favorite = element("manga.favorite")
    XCTAssertTrue(favorite.waitForExistence(timeout: 10))
    XCTAssertTrue(favorite.isHittable)
    let readButton = element("manga.read")
    XCTAssertTrue(readButton.waitForExistence(timeout: 10))
    XCTAssertFalse(favorite.frame.intersects(readButton.frame))
    let cover = element("manga.detail.cover")
    let metadata = element("manga.detail.metadata")
    XCTAssertTrue(cover.exists)
    XCTAssertTrue(metadata.exists)
    XCTAssertLessThan(abs(cover.frame.minY - metadata.frame.minY), 8)
    let originalFavoriteLabel = favorite.label
    favorite.tap()
    XCTAssertNotEqual(favorite.label, originalFavoriteLabel)
    favorite.tap()
    screenshot("translation-detail-favorite")
    tap("manga.read")
    let reader: XCUIElement = element("manga.reader")
    XCTAssertTrue(reader.waitForExistence(timeout: 10))
    if element("manga.mode").label.contains("上下") {
      tap("manga.mode")
    }
    let translation: XCUIElement = element("manga.translation")
    let counter: XCUIElement = element("manga.pageCounter")
    XCTAssertTrue(translation.waitForExistence(timeout: 5))
    XCTAssertGreaterThanOrEqual(translation.frame.minX, counter.frame.maxX)
    XCTAssertLessThan(abs(translation.frame.midY - counter.frame.midY), 12)
    XCTAssertLessThanOrEqual(translation.frame.maxX, reader.frame.maxX)
    screenshot("translation-reader-toolbar")
    reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    XCTAssertTrue(translation.waitForNonExistence(timeout: 5))
    XCTAssertFalse(counter.exists)
    reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    XCTAssertTrue(translation.waitForExistence(timeout: 5))
    for _ in 0..<3 {
      reader.swipeUp(velocity: .slow)
    }
    screenshot("translation-reader-scrolled-down")
    for _ in 0..<4 {
      reader.swipeDown(velocity: .slow)
    }
    XCTAssertTrue(element("manga.page.0").exists)
    XCTAssertTrue(element("manga.page.0").isHittable)
    screenshot("translation-reader-returned-to-first-page")
    reader.swipeUp(velocity: .slow)
    XCTAssertTrue(reader.exists)
    if !element("manga.close").exists {
      reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }
    tap("manga.close")
    XCTAssertTrue(element("manga.favorite").waitForExistence(timeout: 5))
  }

  func testTranslationModelSettingsExposeProtocolAndPerModelCapabilities() {
    continueAfterFailure = false
    app = XCUIApplication()
    app.launchEnvironment["STV_HERO_STILL"] = "1"
    app.launchEnvironment["STV_HOME_TAB"] = "manga"
    app.launchEnvironment["STV_MANGA_FIXTURE"] = "1"
    app.launch()
    tap("manga.cell.fx0")
    tap("manga.read")
    let translation: XCUIElement = element("manga.translation")
    XCTAssertTrue(translation.waitForExistence(timeout: 10))
    translation.press(forDuration: 0.8)
    let settings: XCUIElement = element("translation.models.open")
    XCTAssertTrue(settings.waitForExistence(timeout: 10))
    XCTAssertTrue(element("translation.settings.openAIRequestFormat").exists)
    settings.tap()
    let modelSettings: XCUIElement = element("translation.models.settings.gpt-4o-mini")
    XCTAssertTrue(modelSettings.waitForExistence(timeout: 10))
    modelSettings.tap()
    for identifier in [
      "translation.modelDetail.id",
      "translation.modelDetail.name",
      "translation.modelDetail.provider",
      "translation.modelDetail.contextWindow",
      "translation.modelDetail.maxOutputTokens",
      "translation.modelDetail.reasoning",
      "translation.modelDetail.hidden",
      "translation.modelDetail.imageInput",
      "translation.modelDetail.pdfInput",
      "translation.modelDetail.audioInput",
      "translation.modelDetail.videoInput",
      "translation.modelDetail.imageOutput",
      "translation.modelDetail.audioOutput",
      "translation.modelDetail.restoreDefaults",
      "translation.modelDetail.quickTest"
    ] {
      XCTAssertTrue(element(identifier).waitForExistence(timeout: 5), identifier)
    }
    screenshot("translation-model-details")
  }
}
