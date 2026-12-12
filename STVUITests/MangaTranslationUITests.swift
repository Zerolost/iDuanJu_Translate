import XCTest

final class MangaTranslationUITests: XCTestCase {
  private var app: XCUIApplication!

  private func launchApp(translationTestAPIKey: String? = nil) {
    app = XCUIApplication()
    app.launchEnvironment["STV_HERO_STILL"] = "1"
    app.launchEnvironment["STV_HOME_TAB"] = "manga"
    app.launchEnvironment["STV_MANGA_FIXTURE"] = "1"
    app.launchEnvironment["STV_TRANSLATION_TEST_SCOPE"] = UUID().uuidString
    if let translationTestAPIKey {
      app.launchEnvironment["STV_TRANSLATION_TEST_API_KEY"] = translationTestAPIKey
    }
    app.launch()
  }

  private func element(_ identifier: String) -> XCUIElement {
    app.descendants(matching: .any)[identifier].firstMatch
  }

  private func tap(_ identifier: String, in scrollViewIdentifier: String? = nil) {
    let target: XCUIElement = element(identifier)
    XCTAssertTrue(target.waitForExistence(timeout: 15))
    scrollTo(target, in: scrollViewIdentifier)
    target.tap()
  }

  private func screenshot(_ name: String) {
    let attachment: XCTAttachment = XCTAttachment(screenshot: app.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  func testSettingsExposeExactlyOnePersistentServiceStatus() {
    continueAfterFailure = false
    launchApp(translationTestAPIKey: "offline-status-test")
    openTranslationSettings()
    tap("translation.settings.save")
    let readerButton: XCUIElement = element("manga.translation")
    XCTAssertTrue(readerButton.waitForExistence(timeout: 10))
    readerButton.press(forDuration: 0.8)
    let status: XCUIElement = element("translation.settings.statusText")
    XCTAssertTrue(status.waitForExistence(timeout: 10))
    XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "translation.settings.statusText").count, 1)
    let statusText: String = status.label
    XCTAssertFalse(statusText.isEmpty)
    XCTAssertEqual(statusText, "服务已连接")
    XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", statusText)).count, 1)
    let initialFrame: CGRect = status.frame
    screenshot("translation-settings-single-status-top")
    let preview: XCUIElement = element("translation.preview.run")
    reveal(preview, in: "translation.settings.scroll", limit: 16)
    XCTAssertTrue(preview.isHittable)
    XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", statusText)).count, 1)
    XCTAssertEqual(preview.descendants(matching: .activityIndicator).count, 0)
    let finalFrame: CGRect = status.frame
    XCTAssertEqual(initialFrame.minY, finalFrame.minY, accuracy: 1)
    XCTAssertEqual(initialFrame.height, finalFrame.height, accuracy: 1)
    screenshot("translation-settings-single-status-preview")
  }

  func testStreamingDefaultsOnAndRemainsDraftUntilExplicitSave() {
    continueAfterFailure = false
    launchApp()
    openTranslationSettings()
    let toggle: XCUIElement = app.switches["translation.settings.streaming"].firstMatch
    XCTAssertTrue(toggle.waitForExistence(timeout: 10))
    reveal(toggle, in: "translation.settings.scroll", limit: 8)
    XCTAssertEqual(toggle.value as? String, "1")
    toggle.tap()
    XCTAssertEqual(toggle.value as? String, "0")
    tap("translation.settings.close")
    let readerButton: XCUIElement = element("manga.translation")
    XCTAssertTrue(readerButton.waitForExistence(timeout: 10))
    readerButton.press(forDuration: 0.8)
    XCTAssertTrue(toggle.waitForExistence(timeout: 10))
    reveal(toggle, in: "translation.settings.scroll", limit: 8)
    XCTAssertEqual(toggle.value as? String, "1")
    toggle.tap()
    tap("translation.settings.save")
    XCTAssertTrue(readerButton.waitForExistence(timeout: 10))
    readerButton.press(forDuration: 0.8)
    XCTAssertTrue(toggle.waitForExistence(timeout: 10))
    reveal(toggle, in: "translation.settings.scroll", limit: 8)
    XCTAssertEqual(toggle.value as? String, "0")
    screenshot("translation-settings-streaming-off-saved")
  }

  func testMangaAllPagesSettingStaysDraftUntilExplicitSave() {
    continueAfterFailure = false
    launchApp()
    openTranslationSettings()
    let toggle: XCUIElement = app.switches["translation.settings.mangaAllPages"].firstMatch
    XCTAssertTrue(toggle.waitForExistence(timeout: 10))
    scrollTo(toggle, useFirstScrollView: true, limit: 8)
    XCTAssertEqual(toggle.value as? String, "0")
    toggle.tap()
    XCTAssertEqual(toggle.value as? String, "1")
    tap("translation.settings.close")
    let readerButton: XCUIElement = element("manga.translation")
    XCTAssertTrue(readerButton.waitForExistence(timeout: 10))
    readerButton.press(forDuration: 0.8)
    XCTAssertTrue(toggle.waitForExistence(timeout: 10))
    scrollTo(toggle, useFirstScrollView: true, limit: 8)
    XCTAssertEqual(toggle.value as? String, "0")
    toggle.tap()
    tap("translation.settings.save")
    XCTAssertTrue(readerButton.waitForExistence(timeout: 10))
    readerButton.press(forDuration: 0.8)
    XCTAssertTrue(toggle.waitForExistence(timeout: 10))
    scrollTo(toggle, useFirstScrollView: true, limit: 8)
    XCTAssertEqual(toggle.value as? String, "1")
    screenshot("translation-settings-manga-all-pages-saved")
  }

  func testVerticalScrollRoundTripAndChromeVisibility() {
    continueAfterFailure = false
    launchApp()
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
    XCTAssertTrue(cover.isHittable)
    XCTAssertEqual(cover.label, "漫画封面")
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
    launchApp()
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
    let modelID: XCUIElement = element("translation.modelDetail.id")
    XCTAssertTrue(modelID.waitForExistence(timeout: 10))
    for identifier in [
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
      "translation.modelDetail.audioOutput"
    ] {
      XCTAssertTrue(element(identifier).exists, identifier)
    }
    XCTAssertTrue(element("translation.modelDetail.quickTest").exists)
    XCTAssertFalse(element("translation.modelDetail.restoreDefaults").exists)
    screenshot("translation-model-details")
    reveal(element("translation.modelDetail.hidden"), in: "translation.modelDetail.scroll")
    screenshot("translation-model-capabilities")
    reveal(element("translation.modelDetail.quickTest"), in: "translation.modelDetail.scroll")
    screenshot("translation-model-test-controls")
  }

  private func reveal(_ target: XCUIElement, in scrollViewIdentifier: String, limit: Int = 8) {
    guard !target.isHittable else { return }
    let scrollView: XCUIElement = app.scrollViews[scrollViewIdentifier].firstMatch
    XCTAssertTrue(scrollView.waitForExistence(timeout: 10), scrollViewIdentifier)
    let appFrame: CGRect = app.frame
    let viewport: CGRect = scrollView.frame.intersection(appFrame).insetBy(dx: 16, dy: 24)
    guard !viewport.isNull, viewport.width > 0, viewport.height > 80 else {
      XCTFail("Invalid scroll viewport: \(scrollViewIdentifier)")
      return
    }
    let origin: XCUICoordinate = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
    let start: XCUICoordinate = origin.withOffset(CGVector(dx: viewport.midX - appFrame.minX, dy: viewport.minY + viewport.height * 0.76 - appFrame.minY))
    let end: XCUICoordinate = origin.withOffset(CGVector(dx: viewport.midX - appFrame.minX, dy: viewport.minY + viewport.height * 0.36 - appFrame.minY))
    for _: Int in 0..<limit {
      if target.isHittable { return }
      start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0.1)
    }
    XCTAssertTrue(target.isHittable, target.identifier)
  }

  private func scrollTo(_ target: XCUIElement, in scrollViewIdentifier: String? = nil, useFirstScrollView: Bool = false, limit: Int = 5) {
    guard !target.isHittable else { return }
    let scrollView: XCUIElement?
    if let scrollViewIdentifier {
      let matchedScrollView = app.scrollViews[scrollViewIdentifier].firstMatch
      XCTAssertTrue(matchedScrollView.waitForExistence(timeout: 10), scrollViewIdentifier)
      scrollView = matchedScrollView
    } else {
      scrollView = useFirstScrollView ? app.scrollViews.firstMatch : nil
    }
    for _: Int in 0..<limit {
      if let scrollView { drag(scrollView, upward: true) }
      else { app.swipeUp() }
      if target.isHittable { return }
    }
    for _: Int in 0..<(limit * 2) {
      if let scrollView { drag(scrollView, upward: false) }
      else { app.swipeDown() }
      if target.isHittable { return }
    }
    XCTAssertTrue(target.isHittable, target.identifier)
  }

  private func drag(_ scrollView: XCUIElement, upward: Bool) {
    let start: CGVector = CGVector(dx: 0.5, dy: upward ? 0.84 : 0.16)
    let end: CGVector = CGVector(dx: 0.5, dy: upward ? 0.16 : 0.84)
    scrollView.coordinate(withNormalizedOffset: start).press(forDuration: 0.05, thenDragTo: scrollView.coordinate(withNormalizedOffset: end))
  }

  private func openTranslationSettings() {
    tap("manga.cell.fx0")
    tap("manga.read")
    let translation: XCUIElement = element("manga.translation")
    XCTAssertTrue(translation.waitForExistence(timeout: 10))
    translation.press(forDuration: 0.8)
    XCTAssertTrue(element("translation.settings.endpoint").waitForExistence(timeout: 10))
  }

  private func replaceText(_ field: XCUIElement, with text: String, in scrollViewIdentifier: String? = nil) {
    scrollTo(field, in: scrollViewIdentifier, useFirstScrollView: scrollViewIdentifier == nil)
    field.tap()
    if let value = field.value as? String, !value.isEmpty {
      field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
    }
    field.typeText(text)
  }

  func testTranslationSettingsKeepsDraftCredentialsAndWarnsOnPlaintextHTTP() {
    continueAfterFailure = false
    launchApp()
    openTranslationSettings()
    let apiKey: XCUIElement = element("translation.settings.apiKey")
    replaceText(apiKey, with: "sk-draft-keep")
    let displayedKey: String = apiKey.value as? String ?? ""
    XCTAssertFalse(displayedKey.isEmpty)
    let endpoint: XCUIElement = element("translation.settings.endpoint")
    replaceText(endpoint, with: "http://127.0.0.1:8080/v1")
    XCTAssertTrue(element("translation.settings.httpWarning").waitForExistence(timeout: 5))
    XCTAssertTrue(apiKey.exists)
    XCTAssertEqual(apiKey.value as? String, displayedKey)
    screenshot("translation-settings-http-warning")
    tap("translation.settings.save")
    XCTAssertTrue(element("manga.translation").waitForExistence(timeout: 10))
    element("manga.translation").press(forDuration: 0.8)
    XCTAssertTrue(element("translation.settings.apiKey").waitForExistence(timeout: 10))
    XCTAssertEqual(element("translation.settings.apiKey").value as? String, displayedKey)
    XCTAssertEqual(element("translation.settings.endpoint").value as? String, "http://127.0.0.1:8080/v1")
    screenshot("translation-settings-saved-plaintext")
  }

  func testTranslationSettingsDoNotPersistWithoutExplicitSave() {
    continueAfterFailure = false
    launchApp()
    openTranslationSettings()
    let userAgent: XCUIElement = element("translation.settings.userAgent")
    replaceText(userAgent, with: "DraftUA/1.0")
    tap("translation.settings.close")
    let readerButton: XCUIElement = element("manga.translation")
    XCTAssertTrue(readerButton.waitForExistence(timeout: 10))
    readerButton.press(forDuration: 0.8)
    XCTAssertTrue(element("translation.settings.userAgent").waitForExistence(timeout: 10))
    XCTAssertNotEqual(element("translation.settings.userAgent").value as? String, "DraftUA/1.0")
    let reopened: XCUIElement = element("translation.settings.userAgent")
    replaceText(reopened, with: "SavedUA/1.0")
    tap("translation.settings.save")
    XCTAssertTrue(element("manga.translation").waitForExistence(timeout: 10))
    element("manga.translation").press(forDuration: 0.8)
    XCTAssertTrue(element("translation.settings.userAgent").waitForExistence(timeout: 10))
    XCTAssertEqual(element("translation.settings.userAgent").value as? String, "SavedUA/1.0")
    screenshot("translation-settings-explicit-save")
  }

  func testTranslationModelManagerRejectsDuplicateManualModel() {
    continueAfterFailure = false
    launchApp()
    openTranslationSettings()
    tap("translation.models.open")
    let manual: XCUIElement = element("translation.models.manualID")
    XCTAssertTrue(manual.waitForExistence(timeout: 10))
    replaceText(manual, with: "gpt-4o-mini", in: "translation.models.scroll")
    manual.typeText(XCUIKeyboardKey.return.rawValue)
    tap("translation.models.manualAdd", in: "translation.models.scroll")
    XCTAssertTrue(app.staticTexts["该模型已存在，已切换到现有档案。"].waitForExistence(timeout: 5))
    XCTAssertTrue(element("translation.models.settings.gpt-4o-mini").exists)
    screenshot("translation-model-duplicate-guard")
  }
}
