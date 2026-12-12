import XCTest
@testable import STV

final class NovelTranslationModelTests: XCTestCase {
  func testStreamingDefaultsEnabledAndLegacyConfigurationMigrates() throws {
    XCTAssertTrue(NovelTranslationConfiguration().streamResponses)
    let legacy: Data = Data(#"{"providerName":"OpenAI","model":"legacy-model","openAIRequestFormat":"responses"}"#.utf8)
    let configuration: NovelTranslationConfiguration = try JSONDecoder().decode(NovelTranslationConfiguration.self, from: legacy)
    XCTAssertTrue(configuration.streamResponses)
    XCTAssertEqual(configuration.normalizedOpenAIRequestFormat, .responses)
    XCTAssertEqual(configuration.visionModelID, "")
    XCTAssertEqual(configuration.speechModelID, "")
    XCTAssertEqual(configuration.normalizedMangaVisionMode, .localOCR)
    XCTAssertEqual(configuration.visionPrompt, "")
    XCTAssertEqual(configuration.speechVoice, "alloy")
  }

  func testStreamingOffAndOnSurviveConfigurationPersistence() throws {
    var configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(streamResponses: false)
    let disabledData: Data = try JSONEncoder().encode(configuration)
    let disabled: NovelTranslationConfiguration = try JSONDecoder().decode(NovelTranslationConfiguration.self, from: disabledData)
    XCTAssertFalse(disabled.streamResponses)
    XCTAssertEqual(disabled, configuration)
    configuration.streamResponses = true
    let enabledData: Data = try JSONEncoder().encode(configuration)
    let enabled: NovelTranslationConfiguration = try JSONDecoder().decode(NovelTranslationConfiguration.self, from: enabledData)
    XCTAssertTrue(enabled.streamResponses)
    XCTAssertEqual(enabled, configuration)
    XCTAssertFalse(enabled == disabled)
  }

  func testModelRolesPersistAndRequireDeclaredCapabilities() throws {
    let text: NovelTranslationModelProfile = NovelTranslationModelProfile(identifier: "text", modelID: "text-model")
    let vision: NovelTranslationModelProfile = NovelTranslationModelProfile(identifier: "vision", modelID: "vision-model", supportsImageInput: true)
    let speech: NovelTranslationModelProfile = NovelTranslationModelProfile(identifier: "speech", modelID: "speech-model", supportsAudioOutput: true)
    var configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: text.modelID, models: [text, vision, speech], visionModelID: vision.modelID, speechModelID: speech.modelID, mangaVisionMode: "visionThenText", visionPrompt: "Keep sound effects distinct.", speechVoice: "nova")
    XCTAssertEqual(configuration.configuration(for: .text)?.model, text.modelID)
    XCTAssertEqual(configuration.configuration(for: .vision)?.model, vision.modelID)
    XCTAssertEqual(configuration.configuration(for: .speech)?.model, speech.modelID)
    XCTAssertNil(configuration.configuration(for: .vision)?.visionModels.first(where: { $0.modelID == text.modelID }))
    let encoded: Data = try JSONEncoder().encode(configuration)
    let restored: NovelTranslationConfiguration = try JSONDecoder().decode(NovelTranslationConfiguration.self, from: encoded)
    XCTAssertEqual(restored, configuration)
    var changedVision: NovelTranslationModelProfile = vision
    changedVision.supportsImageInput = false
    configuration.upsertModel(changedVision)
    XCTAssertEqual(configuration.visionModelID, "")
    XCTAssertNil(configuration.configuration(for: .vision))
    configuration.removeModel(speech.identifier)
    XCTAssertEqual(configuration.speechModelID, "")
    XCTAssertNil(configuration.configuration(for: .speech))
  }

  func testInvalidVisionModeFallsBackToLocalOCR() {
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(mangaVisionMode: "unexpected")
    XCTAssertEqual(configuration.normalizedMangaVisionMode, .localOCR)
  }

  func testLegacySingleModelMigratesAndExplicitEmptyModelsStayEmpty() throws {
    let legacyData: Data = Data(#"{"providerName":"OpenAI","model":"legacy-model"}"#.utf8)
    let legacy: NovelTranslationConfiguration = try JSONDecoder().decode(NovelTranslationConfiguration.self, from: legacyData)
    XCTAssertEqual(legacy.models.map(\.modelID), ["legacy-model"])
    XCTAssertEqual(legacy.activeModelProfile?.modelID, "legacy-model")
    XCTAssertFalse(legacy.mangaTranslateAllPages)
    var enabled: NovelTranslationConfiguration = legacy
    enabled.mangaTranslateAllPages = true
    let persisted: Data = try JSONEncoder().encode(enabled)
    let restored: NovelTranslationConfiguration = try JSONDecoder().decode(NovelTranslationConfiguration.self, from: persisted)
    XCTAssertTrue(restored.mangaTranslateAllPages)

    let emptyData: Data = Data(#"{"model":"stale-model","models":[]}"#.utf8)
    let empty: NovelTranslationConfiguration = try JSONDecoder().decode(NovelTranslationConfiguration.self, from: emptyData)
    XCTAssertTrue(empty.models.isEmpty)
    XCTAssertEqual(empty.model, "")
  }

  func testCatalogDefaultsSurvivePersistenceAndRestoreCustomValues() throws {
    let entry: NovelTranslationModelCatalogEntry = NovelTranslationModelCatalogEntry(
      modelID: "o3-catalog",
      displayName: "Upstream name",
      contextWindow: 96000,
      maxOutputTokens: 7000,
      supportsReasoning: true,
      supportsImageInput: true,
      supportsPDFInput: true,
      supportsAudioInput: true,
      supportsVideoInput: true,
      supportsImageOutput: true,
      supportsAudioOutput: true
    )
    let catalogProfile: NovelTranslationModelProfile = entry.makeProfile(providerName: "Upstream provider")
    XCTAssertEqual(catalogProfile.contextWindow, 96000)
    XCTAssertEqual(catalogProfile.maxOutputTokens, 7000)
    XCTAssertEqual(catalogProfile.effectiveContextWindow, 96000)
    XCTAssertEqual(catalogProfile.defaultContextWindow, 96000)
    XCTAssertEqual(catalogProfile.defaultMaxOutputTokens, 7000)
    XCTAssertFalse(catalogProfile.hasModifiedUpstreamDefaults)

    let customized: NovelTranslationModelProfile = NovelTranslationModelProfile(
      identifier: catalogProfile.identifier,
      modelID: catalogProfile.modelID,
      displayName: "Custom name",
      providerName: "Custom provider",
      contextWindow: 32000,
      maxOutputTokens: 1500,
      supportsReasoning: false,
      isHidden: true,
      upstreamDefaults: catalogProfile.upstreamDefaults
    )
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: customized.modelID, models: [customized])
    let encoded: Data = try JSONEncoder().encode(configuration)
    let restoredConfiguration: NovelTranslationConfiguration = try JSONDecoder().decode(NovelTranslationConfiguration.self, from: encoded)
    let persistedProfile: NovelTranslationModelProfile = try XCTUnwrap(restoredConfiguration.models.first)
    let defaultsProfile: NovelTranslationModelProfile = persistedProfile.restoredDefaults()
    XCTAssertEqual(defaultsProfile.displayName, "Upstream name")
    XCTAssertEqual(defaultsProfile.providerName, "Upstream provider")
    XCTAssertEqual(defaultsProfile.contextWindow, 96000)
    XCTAssertEqual(defaultsProfile.maxOutputTokens, 7000)
    XCTAssertFalse(defaultsProfile.hasModifiedUpstreamDefaults)
    XCTAssertEqual(defaultsProfile.supportsReasoning, true)
    XCTAssertFalse(defaultsProfile.isHidden)
    XCTAssertTrue(defaultsProfile.supportsImageInput)
    XCTAssertTrue(defaultsProfile.supportsPDFInput)
    XCTAssertTrue(defaultsProfile.supportsAudioInput)
    XCTAssertTrue(defaultsProfile.supportsVideoInput)
    XCTAssertTrue(defaultsProfile.supportsImageOutput)
    XCTAssertTrue(defaultsProfile.supportsAudioOutput)
  }

  func testManualProfileWithoutSnapshotKeepsCustomValuesAndHasNoResetFlag() {
    let profile: NovelTranslationModelProfile = NovelTranslationModelProfile(modelID: "o3-manual", displayName: "Custom", providerName: "Local", contextWindow: 4000, maxOutputTokens: 900, supportsReasoning: false, isHidden: true, supportsImageInput: true, supportsAudioOutput: true)
    XCTAssertFalse(profile.hasModifiedUpstreamDefaults)
    XCTAssertNil(profile.upstreamDefaults)
    XCTAssertEqual(profile.defaultContextWindow, 0)
    XCTAssertEqual(profile.defaultMaxOutputTokens, 0)
    let restored: NovelTranslationModelProfile = profile.restoredDefaults()
    XCTAssertEqual(restored, profile)
    XCTAssertEqual(restored.identifier, profile.identifier)
    XCTAssertEqual(restored.modelID, profile.modelID)
    XCTAssertEqual(restored.displayName, "Custom")
    XCTAssertEqual(restored.providerName, "Local")
    XCTAssertEqual(restored.contextWindow, 4000)
    XCTAssertEqual(restored.maxOutputTokens, 900)
    XCTAssertFalse(restored.supportsReasoning)
    XCTAssertTrue(restored.isHidden)
    XCTAssertTrue(restored.supportsImageInput)
    XCTAssertTrue(restored.supportsAudioOutput)
    XCTAssertNil(restored.upstreamDefaults)
    XCTAssertFalse(restored.hasModifiedUpstreamDefaults)
  }

  func testMultipleCustomizedModelsAndActiveSelectionPersist() throws {
    let first: NovelTranslationModelProfile = NovelTranslationModelProfile(identifier: "first", modelID: "first-model", displayName: "First", maxOutputTokens: 1234)
    let second: NovelTranslationModelProfile = NovelTranslationModelProfile(identifier: "second", modelID: "second-model", displayName: "Second", contextWindow: 32000, supportsReasoning: true)
    var configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: first.modelID, models: [first, second])
    configuration.setActiveModel(second.modelID)
    let data: Data = try JSONEncoder().encode(configuration)
    let decoded: NovelTranslationConfiguration = try JSONDecoder().decode(NovelTranslationConfiguration.self, from: data)
    XCTAssertEqual(decoded, configuration)
    XCTAssertEqual(decoded.models, [first, second])
    XCTAssertEqual(decoded.activeModelProfile, second)
  }

  func testRemovingLastModelStaysEmptyAfterPersistence() throws {
    let profile: NovelTranslationModelProfile = NovelTranslationModelProfile(identifier: "only", modelID: "only-model")
    var configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: profile.modelID, models: [profile])
    configuration.removeModel(profile.identifier)
    configuration.normalizeModels()
    let data: Data = try JSONEncoder().encode(configuration)
    let decoded: NovelTranslationConfiguration = try JSONDecoder().decode(NovelTranslationConfiguration.self, from: data)
    XCTAssertTrue(decoded.models.isEmpty)
    XCTAssertEqual(decoded.model, "")
    XCTAssertNil(decoded.activeModelProfile)
  }

  func testHiddenModelsCannotBeSelectedAndHidingActiveModelFallsBack() {
    var first: NovelTranslationModelProfile = NovelTranslationModelProfile(identifier: "first", modelID: "first-model")
    let second: NovelTranslationModelProfile = NovelTranslationModelProfile(identifier: "second", modelID: "second-model")
    let hidden: NovelTranslationModelProfile = NovelTranslationModelProfile(identifier: "hidden", modelID: "hidden-model", isHidden: true)
    var configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: first.modelID, models: [first, hidden, second])
    configuration.setActiveModel(hidden.modelID)
    XCTAssertEqual(configuration.model, first.modelID)
    XCTAssertEqual(configuration.selectableModels.map(\.modelID), [first.modelID, second.modelID])
    first.isHidden = true
    configuration.upsertModel(first)
    XCTAssertEqual(configuration.activeModelProfile, second)
    configuration.removeModel(second.identifier)
    XCTAssertEqual(configuration.model, "")
    XCTAssertNil(configuration.activeModelProfile)
    XCTAssertEqual(configuration.models.count, 2)
  }

  func testNormalizationDeduplicatesModelIDsAndRepairsIdentifiersAndBlankNames() {
    var first: NovelTranslationModelProfile = NovelTranslationModelProfile(identifier: "shared", modelID: "first-model")
    first.modelID = " first-model \n"
    first.displayName = " \n"
    first.providerName = " "
    first.contextWindow = -1
    first.maxOutputTokens = -1
    let duplicate: NovelTranslationModelProfile = NovelTranslationModelProfile(identifier: "duplicate", modelID: "first-model")
    let second: NovelTranslationModelProfile = NovelTranslationModelProfile(identifier: "shared", modelID: "second-model")
    let blank: NovelTranslationModelProfile = NovelTranslationModelProfile(modelID: " \n")
    var configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(providerName: "Provider", model: "missing", models: [first, duplicate, second, blank])
    XCTAssertEqual(configuration.models.map(\.modelID), ["first-model", "second-model"])
    XCTAssertEqual(Set(configuration.models.map(\.identifier)).count, 2)
    XCTAssertEqual(configuration.models.first?.identifier, "shared")
    XCTAssertEqual(configuration.models.first?.displayName, "first-model")
    XCTAssertEqual(configuration.models.first?.providerName, "Provider")
    XCTAssertEqual(configuration.models.first?.contextWindow, 0)
    XCTAssertEqual(configuration.models.first?.maxOutputTokens, 0)
    XCTAssertEqual(configuration.model, "first-model")
    let normalized: NovelTranslationConfiguration = configuration
    configuration.normalizeModels()
    XCTAssertEqual(configuration, normalized)
  }

  func testUpsertKeepsUnrelatedProfilesAndStableIdentityForDuplicateModelID() throws {
    let entry: NovelTranslationModelCatalogEntry = NovelTranslationModelCatalogEntry(modelID: "first-model", displayName: "Upstream", contextWindow: 64000)
    let first: NovelTranslationModelProfile = entry.makeProfile(providerName: "Provider")
    let second: NovelTranslationModelProfile = NovelTranslationModelProfile(identifier: "second", modelID: "second-model", displayName: "Unrelated")
    var configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: first.modelID, models: [first, second])
    let duplicate: NovelTranslationModelProfile = NovelTranslationModelProfile(identifier: "new-identity", modelID: first.modelID, displayName: "Edited", maxOutputTokens: 1024)
    configuration.upsertModel(duplicate)
    let updated: NovelTranslationModelProfile = try XCTUnwrap(configuration.models.first)
    XCTAssertEqual(updated.identifier, first.identifier)
    XCTAssertEqual(updated.displayName, "Edited")
    XCTAssertEqual(updated.upstreamDefaults, first.upstreamDefaults)
    XCTAssertEqual(configuration.models.count, 2)
    XCTAssertEqual(configuration.models.last, second)
    let beforeCollision: NovelTranslationConfiguration = configuration
    configuration.upsertModel(NovelTranslationModelProfile(identifier: first.identifier, modelID: second.modelID, displayName: "Collision"))
    XCTAssertEqual(configuration, beforeCollision)
  }

  func testSelectiveCatalogAdditionPreservesCustomizedSavedModels() {
    let custom: NovelTranslationModelProfile = NovelTranslationModelProfile(identifier: "custom", modelID: "saved-model", displayName: "My name", contextWindow: 12000, maxOutputTokens: 800, supportsReasoning: false, isHidden: true)
    var configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(providerName: "Provider", model: "", models: [custom])
    let entries: [NovelTranslationModelCatalogEntry] = [
      NovelTranslationModelCatalogEntry(modelID: custom.modelID, displayName: "Upstream replacement"),
      NovelTranslationModelCatalogEntry(modelID: "selected-model", displayName: "Selected", contextWindow: 48000, maxOutputTokens: 6000, supportsImageInput: true),
      NovelTranslationModelCatalogEntry(modelID: "skipped-model", displayName: "Skipped"),
      NovelTranslationModelCatalogEntry(modelID: "selected-model", displayName: "Duplicate")
    ]
    configuration.addCatalogModels(entries: entries, selectedIDs: [custom.modelID, "selected-model"])
    XCTAssertEqual(configuration.models.first, custom)
    XCTAssertEqual(configuration.models.map(\.modelID), [custom.modelID, "selected-model"])
    XCTAssertEqual(configuration.model, "selected-model")
    XCTAssertEqual(configuration.models.last?.contextWindow, 48000)
    XCTAssertEqual(configuration.models.last?.maxOutputTokens, 6000)
    XCTAssertEqual(configuration.models.last?.effectiveContextWindow, 48000)
    XCTAssertEqual(configuration.models.last?.defaultContextWindow, 48000)
    XCTAssertEqual(configuration.models.last?.defaultMaxOutputTokens, 6000)
    XCTAssertEqual(configuration.models.last?.supportsImageInput, true)
  }

  func testCatalogAliasesAndNestedModalityMetadataMapWithoutInferredCaps() throws {
    let data: Data = Data(#"""
    {"data":[
      {"id":"aliased-model","context_max":128000,"output_max":8192},
      {"id":"nested-model","limits":{"context_max":64000,"output_max":4096},"top_provider":{"max_completion_tokens":2048},"architecture":{"input_modalities":["text","image"],"output_modalities":["text"]}},
      {"id":"capability-model","capabilities":{"pdf_input":{"supported":true},"audio_input":true,"image_output":false},"modalities":{"input":["audio","text"],"output":["image"]}},
      {"id":"gemini-shape","inputTokenLimit":32000,"outputTokenLimit":4000},
      {"id":"unlisted-model"}
    ]}
    """#.utf8)
    let entries: [NovelTranslationModelCatalogEntry] = try NovelTranslationClient.decodeModelCatalog(data)
    let byID: [String: NovelTranslationModelCatalogEntry] = Dictionary(uniqueKeysWithValues: entries.map { (entry: NovelTranslationModelCatalogEntry) -> (String, NovelTranslationModelCatalogEntry) in (entry.modelID, entry) })
    XCTAssertEqual(byID["aliased-model"]?.contextWindow, 128000)
    XCTAssertEqual(byID["aliased-model"]?.maxOutputTokens, 8192)
    XCTAssertEqual(byID["nested-model"]?.contextWindow, 64000)
    XCTAssertEqual(byID["nested-model"]?.maxOutputTokens, 4096)
    XCTAssertEqual(byID["nested-model"]?.supportsImageInput, true)
    XCTAssertEqual(byID["nested-model"]?.supportsImageOutput, false)
    XCTAssertEqual(byID["capability-model"]?.supportsPDFInput, true)
    XCTAssertEqual(byID["capability-model"]?.supportsAudioInput, true)
    XCTAssertEqual(byID["capability-model"]?.supportsImageOutput, false)
    XCTAssertEqual(byID["gemini-shape"]?.contextWindow, 32000)
    XCTAssertEqual(byID["gemini-shape"]?.maxOutputTokens, 4000)
    XCTAssertEqual(byID["unlisted-model"]?.contextWindow, 0)
    XCTAssertEqual(byID["unlisted-model"]?.maxOutputTokens, 0)
    XCTAssertEqual(byID["unlisted-model"]?.supportsImageInput, false)
    XCTAssertEqual(byID["unlisted-model"]?.supportsPDFInput, false)
    XCTAssertEqual(byID["unlisted-model"]?.supportsAudioOutput, false)
    let profile: NovelTranslationModelProfile = byID["unlisted-model"]!.makeProfile(providerName: "Provider")
    XCTAssertEqual(profile.contextWindow, 0)
    XCTAssertEqual(profile.maxOutputTokens, 0)
    XCTAssertEqual(profile.effectiveContextWindow, 0)
    XCTAssertEqual(profile.effectiveMaxOutputTokens, 0)
    XCTAssertFalse(profile.hasModifiedUpstreamDefaults)
  }

  func testUpstreamDefaultModificationFlagTracksLimitsNamesFlagsAndHiddenState() {
    let entry: NovelTranslationModelCatalogEntry = NovelTranslationModelCatalogEntry(modelID: "flag-model", displayName: "Upstream", contextWindow: 96000, maxOutputTokens: 7000, supportsReasoning: true, supportsImageInput: true)
    let profile: NovelTranslationModelProfile = entry.makeProfile(providerName: "Upstream provider")
    XCTAssertEqual(profile.contextWindow, 96000)
    XCTAssertEqual(profile.maxOutputTokens, 7000)
    XCTAssertFalse(profile.hasModifiedUpstreamDefaults)
    var limits: NovelTranslationModelProfile = profile
    limits.contextWindow = 32000
    limits.maxOutputTokens = 1500
    XCTAssertTrue(limits.hasModifiedUpstreamDefaults)
    var hidden: NovelTranslationModelProfile = profile
    hidden.isHidden = true
    XCTAssertTrue(hidden.hasModifiedUpstreamDefaults)
    var renamed: NovelTranslationModelProfile = profile
    renamed.displayName = "Custom"
    XCTAssertTrue(renamed.hasModifiedUpstreamDefaults)
    var provider: NovelTranslationModelProfile = profile
    provider.providerName = "Other"
    XCTAssertTrue(provider.hasModifiedUpstreamDefaults)
    var flag: NovelTranslationModelProfile = profile
    flag.supportsPDFInput = true
    XCTAssertTrue(flag.hasModifiedUpstreamDefaults)
    var reasoning: NovelTranslationModelProfile = profile
    reasoning.supportsReasoning = false
    XCTAssertTrue(reasoning.hasModifiedUpstreamDefaults)
    var resetLimits: NovelTranslationModelProfile = profile
    resetLimits.contextWindow = 0
    resetLimits.maxOutputTokens = 0
    XCTAssertFalse(resetLimits.hasModifiedUpstreamDefaults)
    XCTAssertEqual(resetLimits.effectiveContextWindow, 96000)
    XCTAssertEqual(resetLimits.effectiveMaxOutputTokens, 7000)
  }

  func testRestoredDefaultsReturnsActualUpstreamLimitsAndKeepsIdentity() throws {
    let entry: NovelTranslationModelCatalogEntry = NovelTranslationModelCatalogEntry(modelID: "restore-model", displayName: "Upstream name", contextWindow: 96000, maxOutputTokens: 7000, supportsReasoning: true, supportsImageInput: true, supportsPDFInput: true, supportsAudioInput: true, supportsVideoInput: true, supportsImageOutput: true, supportsAudioOutput: true)
    let catalog: NovelTranslationModelProfile = entry.makeProfile(providerName: "Upstream provider")
    let customized: NovelTranslationModelProfile = NovelTranslationModelProfile(identifier: catalog.identifier, modelID: catalog.modelID, displayName: "Custom name", providerName: "Custom provider", contextWindow: 32000, maxOutputTokens: 1500, supportsReasoning: false, isHidden: true, upstreamDefaults: catalog.upstreamDefaults)
    XCTAssertTrue(customized.hasModifiedUpstreamDefaults)
    let restored: NovelTranslationModelProfile = customized.restoredDefaults()
    XCTAssertEqual(restored.identifier, customized.identifier)
    XCTAssertEqual(restored.modelID, "restore-model")
    XCTAssertEqual(restored.displayName, "Upstream name")
    XCTAssertEqual(restored.providerName, "Upstream provider")
    XCTAssertEqual(restored.contextWindow, 96000)
    XCTAssertEqual(restored.maxOutputTokens, 7000)
    XCTAssertEqual(restored.effectiveContextWindow, 96000)
    XCTAssertEqual(restored.effectiveMaxOutputTokens, 7000)
    XCTAssertTrue(restored.supportsReasoning)
    XCTAssertFalse(restored.isHidden)
    XCTAssertTrue(restored.supportsImageInput)
    XCTAssertTrue(restored.supportsPDFInput)
    XCTAssertTrue(restored.supportsAudioInput)
    XCTAssertTrue(restored.supportsVideoInput)
    XCTAssertTrue(restored.supportsImageOutput)
    XCTAssertTrue(restored.supportsAudioOutput)
    XCTAssertFalse(restored.hasModifiedUpstreamDefaults)
    var configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(providerName: "Custom provider", model: customized.modelID, models: [customized])
    configuration.upsertModel(restored)
    configuration.setActiveModel(restored.modelID)
    XCTAssertEqual(configuration.activeModelProfile?.identifier, restored.identifier)
    XCTAssertEqual(configuration.models.count, 1)
    XCTAssertEqual(configuration.models.first?.identifier, restored.identifier)
    let encoded: Data = try JSONEncoder().encode(configuration)
    let decoded: NovelTranslationConfiguration = try JSONDecoder().decode(NovelTranslationConfiguration.self, from: encoded)
    XCTAssertEqual(decoded.models.first?.identifier, restored.identifier)
    XCTAssertEqual(decoded.models.first?.contextWindow, 96000)
    XCTAssertFalse(decoded.models.first?.hasModifiedUpstreamDefaults ?? true)
  }

  func testThinkingLevelDefaultsOffAndPreservesExplicitSettings() throws {
    let legacy: NovelTranslationConfiguration = try JSONDecoder().decode(NovelTranslationConfiguration.self, from: Data(#"{"model":"legacy-model"}"#.utf8))
    XCTAssertEqual(legacy.thinkingLevel, "off")
    let fresh: NovelTranslationConfiguration = NovelTranslationConfiguration(model: "fresh-model")
    XCTAssertEqual(fresh.thinkingLevel, "off")
    for saved: String in ["auto", "low", "medium", "high"] {
      let data: Data = try JSONSerialization.data(withJSONObject: ["model": "saved-model", "thinkingLevel": saved])
      let decoded: NovelTranslationConfiguration = try JSONDecoder().decode(NovelTranslationConfiguration.self, from: data)
      XCTAssertEqual(decoded.thinkingLevel, saved)
    }
    let profile: NovelTranslationModelProfile = NovelTranslationModelProfile(modelID: "gpt-6-test", maxOutputTokens: 2400, supportsReasoning: true)
    let off: NovelTranslationConfiguration = NovelTranslationConfiguration(model: profile.modelID, models: [profile])
    let offRequest: URLRequest = try NovelTranslationClient(config: off, key: "test-key").makeRequest(prompt: "system", input: "sample")
    let offBody: [String: Any] = try XCTUnwrap((try JSONSerialization.jsonObject(with: XCTUnwrap(offRequest.httpBody))) as? [String: Any])
    XCTAssertEqual(offBody["max_completion_tokens"] as? Int, 2400)
    let high: NovelTranslationConfiguration = NovelTranslationConfiguration(model: profile.modelID, models: [profile], thinkingLevel: "high")
    let highRequest: URLRequest = try NovelTranslationClient(config: high, key: "test-key").makeRequest(prompt: "system", input: "sample")
    let highBody: [String: Any] = try XCTUnwrap((try JSONSerialization.jsonObject(with: XCTUnwrap(highRequest.httpBody))) as? [String: Any])
    XCTAssertEqual(highBody["reasoning_effort"] as? String, "high")
    XCTAssertNil(offBody["reasoning_effort"])
  }

}
