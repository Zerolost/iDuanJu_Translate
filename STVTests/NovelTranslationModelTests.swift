import XCTest
@testable import STV

final class NovelTranslationModelTests: XCTestCase {
  func testLegacySingleModelMigratesAndExplicitEmptyModelsStayEmpty() throws {
    let legacyData: Data = Data(#"{"providerName":"OpenAI","model":"legacy-model"}"#.utf8)
    let legacy: NovelTranslationConfiguration = try JSONDecoder().decode(NovelTranslationConfiguration.self, from: legacyData)
    XCTAssertEqual(legacy.models.map(\.modelID), ["legacy-model"])
    XCTAssertEqual(legacy.activeModelProfile?.modelID, "legacy-model")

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
    XCTAssertEqual(catalogProfile.contextWindow, 0)
    XCTAssertEqual(catalogProfile.maxOutputTokens, 0)
    XCTAssertEqual(catalogProfile.effectiveContextWindow, 96000)
    XCTAssertEqual(catalogProfile.defaultContextWindow, 96000)
    XCTAssertEqual(catalogProfile.defaultMaxOutputTokens, 7000)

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
    XCTAssertEqual(defaultsProfile.contextWindow, 0)
    XCTAssertEqual(defaultsProfile.maxOutputTokens, 0)
    XCTAssertEqual(defaultsProfile.supportsReasoning, true)
    XCTAssertFalse(defaultsProfile.isHidden)
    XCTAssertTrue(defaultsProfile.supportsImageInput)
    XCTAssertTrue(defaultsProfile.supportsPDFInput)
    XCTAssertTrue(defaultsProfile.supportsAudioInput)
    XCTAssertTrue(defaultsProfile.supportsVideoInput)
    XCTAssertTrue(defaultsProfile.supportsImageOutput)
    XCTAssertTrue(defaultsProfile.supportsAudioOutput)
  }

  func testManualProfileRestoresInferredDefaults() {
    let profile: NovelTranslationModelProfile = NovelTranslationModelProfile(modelID: "o3-manual", displayName: "Custom", providerName: "Local", contextWindow: 4000, maxOutputTokens: 900, supportsReasoning: false, isHidden: true, supportsImageInput: true, supportsAudioOutput: true)
    let restored: NovelTranslationModelProfile = profile.restoredDefaults()
    XCTAssertEqual(restored.identifier, profile.identifier)
    XCTAssertEqual(restored.modelID, profile.modelID)
    XCTAssertEqual(restored.displayName, "o3-manual")
    XCTAssertEqual(restored.providerName, "Local")
    XCTAssertEqual(restored.contextWindow, 0)
    XCTAssertEqual(restored.maxOutputTokens, 0)
    XCTAssertEqual(restored.defaultContextWindow, 0)
    XCTAssertEqual(restored.defaultMaxOutputTokens, 0)
    XCTAssertTrue(restored.supportsReasoning)
    XCTAssertFalse(restored.isHidden)
    XCTAssertFalse(restored.supportsImageInput)
    XCTAssertFalse(restored.supportsAudioOutput)
    XCTAssertNil(restored.upstreamDefaults)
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
    XCTAssertEqual(configuration.models.last?.contextWindow, 0)
    XCTAssertEqual(configuration.models.last?.maxOutputTokens, 0)
    XCTAssertEqual(configuration.models.last?.defaultContextWindow, 48000)
    XCTAssertEqual(configuration.models.last?.defaultMaxOutputTokens, 6000)
    XCTAssertEqual(configuration.models.last?.supportsImageInput, true)
  }
}
