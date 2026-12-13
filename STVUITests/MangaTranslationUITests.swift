import XCTest

final class MangaTranslationUITests: XCTestCase {
  private var app: XCUIApplication!

  private func launchApp(translationTestAPIKey: String? = nil) {
    app = XCUIApplication()
    app.launchArguments += ["-stv.onboarding.done", "YES"]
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

  private func openFirstManga() {
    let card: XCUIElement = element("manga.cell.fx0")
    guard card.waitForExistence(timeout: 15) else {
      screenshot("translation-manga-grid-missing")
      XCTFail("manga.cell.fx0 missing")
      return
    }
    if !card.isHittable {
      let skip: XCUIElement = app.buttons["跳过"].firstMatch
      if app.staticTexts["快速上手"].exists, skip.exists, skip.isHittable {
        skip.tap()
      }
      let ready: XCTNSPredicateExpectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: card)
      if XCTWaiter().wait(for: [ready], timeout: 5) != .completed {
        screenshot("translation-manga-grid-obstructed")
        let frame: CGRect = app.frame
        for _: Int in 0..<3 {
          if card.isHittable { break }
          let rect: CGRect = card.frame
          if rect.minX >= frame.maxX { app.swipeLeft() }
          else if rect.maxX <= frame.minX { app.swipeRight() }
          else { break }
        }
        scrollTo(card)
      }
    }
    XCTAssertTrue(card.isHittable, "manga.cell.fx0")
    card.tap()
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
    reveal(toggle, in: "translation.settings.scroll")
    XCTAssertEqual(toggle.value as? String, "0")
    toggle.tap()
    XCTAssertEqual(toggle.value as? String, "1")
    tap("translation.settings.close")
    let readerButton: XCUIElement = element("manga.translation")
    XCTAssertTrue(readerButton.waitForExistence(timeout: 10))
    readerButton.press(forDuration: 0.8)
    XCTAssertTrue(toggle.waitForExistence(timeout: 10))
    reveal(toggle, in: "translation.settings.scroll")
    XCTAssertEqual(toggle.value as? String, "0")
    toggle.tap()
    tap("translation.settings.save")
    XCTAssertTrue(readerButton.waitForExistence(timeout: 10))
    readerButton.press(forDuration: 0.8)
    XCTAssertTrue(toggle.waitForExistence(timeout: 10))
    reveal(toggle, in: "translation.settings.scroll")
    XCTAssertEqual(toggle.value as? String, "1")
    screenshot("translation-settings-manga-all-pages-saved")
  }

  func testVerticalScrollRoundTripAndChromeVisibility() {
    continueAfterFailure = false
    launchApp()
    openFirstManga()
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
    openFirstManga()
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
    openFirstManga()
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

  private func jumpToSettingsGroup(_ group: String) {
    tap("translation.settings.groups")
    tap("translation.settings.jump.\(group)")
  }

  private func tapSegment(_ title: String, in identifier: String) {
    let picker: XCUIElement = app.segmentedControls[identifier].firstMatch
    XCTAssertTrue(picker.waitForExistence(timeout: 10), identifier)
    let option: XCUIElement = picker.buttons[title]
    XCTAssertTrue(option.exists, title)
    option.tap()
  }

  private func segmentIsSelected(_ title: String, in identifier: String) -> Bool {
    let picker: XCUIElement = app.segmentedControls[identifier].firstMatch
    return picker.buttons[title].isSelected
  }

  private func addRoleTestModel(_ modelID: String, imageInput: Bool = false, audioOutput: Bool = false) {
    let manual: XCUIElement = element("translation.models.manualID")
    replaceText(manual, with: modelID, in: "translation.models.scroll")
    manual.typeText(XCUIKeyboardKey.return.rawValue)
    tap("translation.models.manualAdd", in: "translation.models.scroll")
    tap("translation.models.settings.\(modelID)", in: "translation.models.scroll")
    let capabilitySettings: [(String, Bool)] = [
      ("translation.modelDetail.imageInput", imageInput),
      ("translation.modelDetail.audioOutput", audioOutput)
    ]
    for (identifier, enabled) in capabilitySettings {
      let toggle: XCUIElement = app.switches[identifier].firstMatch
      XCTAssertTrue(toggle.waitForExistence(timeout: 10))
      scrollTo(toggle, in: "translation.modelDetail.scroll")
      if toggle.value as? String != (enabled ? "1" : "0") { toggle.tap() }
    }
    tap("translation.modelDetail.save")
  }

  func testTranslationRoleSelectorsStayDraftUntilExplicitSave() {
    executionTimeAllowance = 600
    continueAfterFailure = false
    launchApp()
    openTranslationSettings()
    jumpToSettingsGroup("models")
    XCTAssertTrue(element("translation.settings.sharedServiceNotice").waitForExistence(timeout: 10))
    jumpToSettingsGroup("service")
    tap("translation.models.open")
    let modelSettings: XCUIElement = element("translation.models.settings.gpt-4o-mini")
    XCTAssertTrue(modelSettings.waitForExistence(timeout: 10))
    modelSettings.tap()
    let imageInput: XCUIElement = app.switches["translation.modelDetail.imageInput"].firstMatch
    XCTAssertTrue(imageInput.waitForExistence(timeout: 10))
    reveal(imageInput, in: "translation.modelDetail.scroll")
    if imageInput.value as? String != "1" { imageInput.tap() }
    let audioOutput: XCUIElement = app.switches["translation.modelDetail.audioOutput"].firstMatch
    reveal(audioOutput, in: "translation.modelDetail.scroll")
    if audioOutput.value as? String != "1" { audioOutput.tap() }
    tap("translation.modelDetail.save")
    addRoleTestModel("translation-text-only")
    tap("translation.models.done")
    tap("translation.settings.save")

    let readerButton: XCUIElement = element("manga.translation")
    XCTAssertTrue(readerButton.waitForExistence(timeout: 10))
    readerButton.press(forDuration: 0.8)
    jumpToSettingsGroup("models")
    let textModel: XCUIElement = element("translation.settings.textModel")
    let visionModel: XCUIElement = element("translation.settings.visionModel")
    let speechModel: XCUIElement = element("translation.settings.speechModel")
    XCTAssertTrue(textModel.waitForExistence(timeout: 10))
    XCTAssertTrue(visionModel.exists)
    XCTAssertTrue(speechModel.exists)
    XCTAssertTrue(element("translation.settings.capabilityNotice").exists)
    XCTAssertTrue(element("translation.settings.speechVoice").exists)
    XCTAssertEqual(visionModel.value as? String, "未配置（本机 OCR）")
    XCTAssertEqual(speechModel.value as? String, "系统朗读")
    visionModel.tap()
    let visionOption: XCUIElement = element("translation.settings.visionModel.option.gpt-4o-mini")
    XCTAssertTrue(visionOption.waitForExistence(timeout: 5))
    XCTAssertFalse(element("translation.settings.visionModel.option.translation-text-only").exists)
    visionOption.tap()
    speechModel.tap()
    let speechOption: XCUIElement = element("translation.settings.speechModel.option.gpt-4o-mini")
    XCTAssertTrue(speechOption.waitForExistence(timeout: 5))
    XCTAssertFalse(element("translation.settings.speechModel.option.translation-text-only").exists)
    speechOption.tap()
    XCTAssertEqual(visionModel.value as? String, "gpt-4o-mini")
    XCTAssertEqual(speechModel.value as? String, "gpt-4o-mini")
    tap("translation.settings.close")

    readerButton.press(forDuration: 0.8)
    jumpToSettingsGroup("models")
    XCTAssertTrue(element("translation.settings.visionModel").waitForExistence(timeout: 10))
    XCTAssertEqual(element("translation.settings.visionModel").value as? String, "未配置（本机 OCR）")
    XCTAssertEqual(element("translation.settings.speechModel").value as? String, "系统朗读")
    let reopenedVision: XCUIElement = element("translation.settings.visionModel")
    let reopenedSpeech: XCUIElement = element("translation.settings.speechModel")
    reopenedVision.tap()
    element("translation.settings.visionModel.option.gpt-4o-mini").tap()
    reopenedSpeech.tap()
    element("translation.settings.speechModel.option.gpt-4o-mini").tap()
    tap("translation.settings.save")

    readerButton.press(forDuration: 0.8)
    jumpToSettingsGroup("models")
    XCTAssertTrue(element("translation.settings.visionModel").waitForExistence(timeout: 10))
    XCTAssertEqual(element("translation.settings.visionModel").value as? String, "gpt-4o-mini")
    XCTAssertEqual(element("translation.settings.speechModel").value as? String, "gpt-4o-mini")
    screenshot("translation-settings-model-roles-saved")
  }

  func testMultimodalOptionsRemainDraftAndPersistOnlyAfterSave() {
    executionTimeAllowance = 600
    continueAfterFailure = false
    launchApp()
    openTranslationSettings()
    jumpToSettingsGroup("manga")
    let modePicker: XCUIElement = app.segmentedControls["translation.settings.mangaMode"].firstMatch
    XCTAssertTrue(modePicker.waitForExistence(timeout: 10))
    XCTAssertTrue(segmentIsSelected("本机 OCR", in: "translation.settings.mangaMode"))
    tapSegment("视觉＋文本", in: "translation.settings.mangaMode")
    XCTAssertTrue(element("translation.settings.visionCostWarning").waitForExistence(timeout: 5))
    XCTAssertTrue(element("translation.settings.visionUnconfiguredWarning").exists)
    let prompt: XCUIElement = element("translation.settings.visionPrompt")
    replaceText(prompt, with: "Read right to left", in: "translation.settings.scroll")
    jumpToSettingsGroup("speech")
    let voice: XCUIElement = element("translation.settings.speechVoice")
    XCTAssertEqual(voice.value as? String, "alloy")
    replaceText(voice, with: "nova", in: "translation.settings.scroll")
    jumpToSettingsGroup("reading")
    XCTAssertTrue(segmentIsSelected("下一章", in: "translation.settings.prefetch"))
    tapSegment("后 2 章", in: "translation.settings.prefetch")
    XCTAssertTrue(segmentIsSelected("后 2 章", in: "translation.settings.prefetch"))
    tap("translation.settings.close")

    let readerButton: XCUIElement = element("manga.translation")
    XCTAssertTrue(readerButton.waitForExistence(timeout: 10))
    readerButton.press(forDuration: 0.8)
    jumpToSettingsGroup("manga")
    XCTAssertTrue(segmentIsSelected("本机 OCR", in: "translation.settings.mangaMode"))
    XCTAssertFalse(element("translation.settings.visionCostWarning").exists)
    XCTAssertNotEqual(element("translation.settings.visionPrompt").value as? String, "Read right to left")
    tapSegment("视觉＋文本", in: "translation.settings.mangaMode")
    replaceText(element("translation.settings.visionPrompt"), with: "Read right to left", in: "translation.settings.scroll")
    jumpToSettingsGroup("speech")
    XCTAssertEqual(element("translation.settings.speechVoice").value as? String, "alloy")
    replaceText(element("translation.settings.speechVoice"), with: "nova", in: "translation.settings.scroll")
    jumpToSettingsGroup("reading")
    XCTAssertTrue(segmentIsSelected("下一章", in: "translation.settings.prefetch"))
    tapSegment("后 2 章", in: "translation.settings.prefetch")
    tap("translation.settings.save")

    XCTAssertTrue(readerButton.waitForExistence(timeout: 10))
    readerButton.press(forDuration: 0.8)
    jumpToSettingsGroup("manga")
    XCTAssertTrue(segmentIsSelected("视觉＋文本", in: "translation.settings.mangaMode"))
    XCTAssertTrue(element("translation.settings.visionCostWarning").exists)
    XCTAssertEqual(element("translation.settings.visionPrompt").value as? String, "Read right to left")
    jumpToSettingsGroup("speech")
    XCTAssertEqual(element("translation.settings.speechVoice").value as? String, "nova")
    jumpToSettingsGroup("reading")
    XCTAssertTrue(segmentIsSelected("后 2 章", in: "translation.settings.prefetch"))
    screenshot("translation-settings-multimodal-options-saved")
  }

  func testSpeechSettingsWarnForUnsupportedSharedAPIFormatWithoutProbing() {
    continueAfterFailure = false
    launchApp()
    openTranslationSettings()
    jumpToSettingsGroup("api")
    let formats: XCUIElement = app.segmentedControls["translation.settings.apiFormat"].firstMatch
    XCTAssertTrue(formats.waitForExistence(timeout: 10))
    formats.buttons["Anthropic"].tap()
    jumpToSettingsGroup("speech")
    let warning: XCUIElement = element("translation.settings.speechFormatWarning")
    XCTAssertTrue(warning.waitForExistence(timeout: 5))
    XCTAssertTrue(warning.label.contains("OpenAI 兼容 audio/speech"))
    jumpToSettingsGroup("models")
    tap("translation.settings.speechModel")
    XCTAssertTrue(element("translation.settings.speechModel.option.none").waitForExistence(timeout: 5))
    XCTAssertFalse(element("translation.settings.speechModel.option.gpt-4o-mini").exists)
    tap("translation.settings.speechModel.option.none")
    tap("translation.settings.close")
    let readerButton: XCUIElement = element("manga.translation")
    XCTAssertTrue(readerButton.waitForExistence(timeout: 10))
    readerButton.press(forDuration: 0.8)
    jumpToSettingsGroup("api")
    XCTAssertTrue(element("translation.settings.openAIRequestFormat").exists)
    jumpToSettingsGroup("speech")
    XCTAssertFalse(element("translation.settings.speechFormatWarning").exists)
    XCTAssertEqual(element("translation.settings.speechVoice").value as? String, "alloy")
    screenshot("translation-settings-speech-format-warning-draft-discarded")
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
