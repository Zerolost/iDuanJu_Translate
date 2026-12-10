import Foundation
import Combine
import CryptoKit
import Security

struct NovelTranslationModelProfile: Codable, Equatable, Identifiable {
  var identifier: String
  var modelID: String
  var displayName: String
  var providerName: String
  var contextWindow: Int
  var maxOutputTokens: Int
  var supportsReasoning: Bool
  var isHidden: Bool
  var supportsImageInput: Bool
  var supportsPDFInput: Bool
  var supportsAudioInput: Bool
  var supportsVideoInput: Bool
  var supportsImageOutput: Bool
  var supportsAudioOutput: Bool
  var upstreamDefaults: NovelTranslationModelDefaults?

  var id: String { identifier }
  var defaultContextWindow: Int { max(0, upstreamDefaults?.contextWindow ?? 0) }
  var defaultMaxOutputTokens: Int { max(0, upstreamDefaults?.maxOutputTokens ?? 0) }
  var effectiveContextWindow: Int {
    contextWindow > 0 ? contextWindow : defaultContextWindow
  }
  var effectiveMaxOutputTokens: Int {
    maxOutputTokens > 0 ? maxOutputTokens : defaultMaxOutputTokens
  }

  init(identifier: String = UUID().uuidString, modelID: String, displayName: String? = nil, providerName: String = "OpenAI", contextWindow: Int = 0, maxOutputTokens: Int = 0, supportsReasoning: Bool? = nil, isHidden: Bool = false, supportsImageInput: Bool = false, supportsPDFInput: Bool = false, supportsAudioInput: Bool = false, supportsVideoInput: Bool = false, supportsImageOutput: Bool = false, supportsAudioOutput: Bool = false, upstreamDefaults: NovelTranslationModelDefaults? = nil) {
    let normalizedIdentifier: String = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalizedModelID: String = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalizedDisplayName: String = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let normalizedProviderName: String = providerName.trimmingCharacters(in: .whitespacesAndNewlines)
    self.identifier = normalizedIdentifier.isEmpty ? UUID().uuidString : normalizedIdentifier
    self.modelID = normalizedModelID
    self.displayName = normalizedDisplayName.isEmpty ? normalizedModelID : normalizedDisplayName
    self.providerName = normalizedProviderName.isEmpty ? "OpenAI" : normalizedProviderName
    self.contextWindow = max(0, contextWindow)
    self.maxOutputTokens = max(0, maxOutputTokens)
    self.supportsReasoning = supportsReasoning ?? upstreamDefaults?.supportsReasoning ?? Self.infersReasoning(normalizedModelID)
    self.isHidden = isHidden
    self.supportsImageInput = supportsImageInput
    self.supportsPDFInput = supportsPDFInput
    self.supportsAudioInput = supportsAudioInput
    self.supportsVideoInput = supportsVideoInput
    self.supportsImageOutput = supportsImageOutput
    self.supportsAudioOutput = supportsAudioOutput
    self.upstreamDefaults = upstreamDefaults
  }

  private enum CodingKeys: String, CodingKey {
    case identifier, modelID, displayName, providerName, contextWindow, maxOutputTokens, supportsReasoning, isHidden
    case supportsImageInput, supportsPDFInput, supportsAudioInput, supportsVideoInput, supportsImageOutput, supportsAudioOutput, upstreamDefaults
  }

  init(from decoder: Decoder) throws {
    let container: KeyedDecodingContainer<CodingKeys> = try decoder.container(keyedBy: CodingKeys.self)
    let modelID: String = try container.decodeIfPresent(String.self, forKey: .modelID) ?? ""
    let upstreamDefaults: NovelTranslationModelDefaults? = try container.decodeIfPresent(NovelTranslationModelDefaults.self, forKey: .upstreamDefaults)
    self.init(
      identifier: try container.decodeIfPresent(String.self, forKey: .identifier) ?? UUID().uuidString,
      modelID: modelID,
      displayName: try container.decodeIfPresent(String.self, forKey: .displayName) ?? upstreamDefaults?.displayName,
      providerName: try container.decodeIfPresent(String.self, forKey: .providerName) ?? upstreamDefaults?.providerName ?? "OpenAI",
      contextWindow: try container.decodeIfPresent(Int.self, forKey: .contextWindow) ?? 0,
      maxOutputTokens: try container.decodeIfPresent(Int.self, forKey: .maxOutputTokens) ?? 0,
      supportsReasoning: try container.decodeIfPresent(Bool.self, forKey: .supportsReasoning),
      isHidden: try container.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false,
      supportsImageInput: try container.decodeIfPresent(Bool.self, forKey: .supportsImageInput) ?? upstreamDefaults?.supportsImageInput ?? false,
      supportsPDFInput: try container.decodeIfPresent(Bool.self, forKey: .supportsPDFInput) ?? upstreamDefaults?.supportsPDFInput ?? false,
      supportsAudioInput: try container.decodeIfPresent(Bool.self, forKey: .supportsAudioInput) ?? upstreamDefaults?.supportsAudioInput ?? false,
      supportsVideoInput: try container.decodeIfPresent(Bool.self, forKey: .supportsVideoInput) ?? upstreamDefaults?.supportsVideoInput ?? false,
      supportsImageOutput: try container.decodeIfPresent(Bool.self, forKey: .supportsImageOutput) ?? upstreamDefaults?.supportsImageOutput ?? false,
      supportsAudioOutput: try container.decodeIfPresent(Bool.self, forKey: .supportsAudioOutput) ?? upstreamDefaults?.supportsAudioOutput ?? false,
      upstreamDefaults: upstreamDefaults
    )
  }

  func restoredDefaults() -> NovelTranslationModelProfile {
    let defaults: NovelTranslationModelDefaults = upstreamDefaults ?? NovelTranslationModelDefaults(modelID: modelID, providerName: providerName)
    return NovelTranslationModelProfile(
      identifier: identifier,
      modelID: modelID,
      displayName: defaults.displayName,
      providerName: defaults.providerName,
      supportsReasoning: defaults.supportsReasoning,
      supportsImageInput: defaults.supportsImageInput,
      supportsPDFInput: defaults.supportsPDFInput,
      supportsAudioInput: defaults.supportsAudioInput,
      supportsVideoInput: defaults.supportsVideoInput,
      supportsImageOutput: defaults.supportsImageOutput,
      supportsAudioOutput: defaults.supportsAudioOutput,
      upstreamDefaults: upstreamDefaults
    )
  }

  static func infersReasoning(_ modelID: String) -> Bool {
    let value: String = modelID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return value.hasPrefix("o1") || value.hasPrefix("o3") || value.hasPrefix("o4") || value.hasPrefix("gpt-5") || value.contains("reasoner") || value.contains("claude-3-7") || value.contains("claude-4") || value.contains("gemini-2.5")
  }
}

struct NovelTranslationModelDefaults: Codable, Equatable {
  let displayName: String
  let providerName: String
  let contextWindow: Int
  let maxOutputTokens: Int
  let supportsReasoning: Bool
  let supportsImageInput: Bool
  let supportsPDFInput: Bool
  let supportsAudioInput: Bool
  let supportsVideoInput: Bool
  let supportsImageOutput: Bool
  let supportsAudioOutput: Bool

  init(modelID: String, displayName: String? = nil, providerName: String = "OpenAI", contextWindow: Int = 0, maxOutputTokens: Int = 0, supportsReasoning: Bool? = nil, supportsImageInput: Bool = false, supportsPDFInput: Bool = false, supportsAudioInput: Bool = false, supportsVideoInput: Bool = false, supportsImageOutput: Bool = false, supportsAudioOutput: Bool = false) {
    let normalizedDisplayName: String = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let normalizedProviderName: String = providerName.trimmingCharacters(in: .whitespacesAndNewlines)
    self.displayName = normalizedDisplayName.isEmpty ? modelID.trimmingCharacters(in: .whitespacesAndNewlines) : normalizedDisplayName
    self.providerName = normalizedProviderName.isEmpty ? "OpenAI" : normalizedProviderName
    self.contextWindow = max(0, contextWindow)
    self.maxOutputTokens = max(0, maxOutputTokens)
    self.supportsReasoning = supportsReasoning ?? NovelTranslationModelProfile.infersReasoning(modelID)
    self.supportsImageInput = supportsImageInput
    self.supportsPDFInput = supportsPDFInput
    self.supportsAudioInput = supportsAudioInput
    self.supportsVideoInput = supportsVideoInput
    self.supportsImageOutput = supportsImageOutput
    self.supportsAudioOutput = supportsAudioOutput
  }
}

struct NovelTranslationModelCatalogEntry: Equatable, Identifiable {
  let modelID: String
  let displayName: String
  let contextWindow: Int
  let maxOutputTokens: Int
  let supportsReasoning: Bool?
  let supportsImageInput: Bool
  let supportsPDFInput: Bool
  let supportsAudioInput: Bool
  let supportsVideoInput: Bool
  let supportsImageOutput: Bool
  let supportsAudioOutput: Bool
  var id: String { modelID }

  init(modelID: String, displayName: String, contextWindow: Int = 0, maxOutputTokens: Int = 0, supportsReasoning: Bool? = nil, supportsImageInput: Bool = false, supportsPDFInput: Bool = false, supportsAudioInput: Bool = false, supportsVideoInput: Bool = false, supportsImageOutput: Bool = false, supportsAudioOutput: Bool = false) {
    self.modelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalizedDisplayName: String = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    self.displayName = normalizedDisplayName.isEmpty ? self.modelID : normalizedDisplayName
    self.contextWindow = max(0, contextWindow)
    self.maxOutputTokens = max(0, maxOutputTokens)
    self.supportsReasoning = supportsReasoning
    self.supportsImageInput = supportsImageInput
    self.supportsPDFInput = supportsPDFInput
    self.supportsAudioInput = supportsAudioInput
    self.supportsVideoInput = supportsVideoInput
    self.supportsImageOutput = supportsImageOutput
    self.supportsAudioOutput = supportsAudioOutput
  }

  func makeProfile(providerName: String) -> NovelTranslationModelProfile {
    let defaults: NovelTranslationModelDefaults = NovelTranslationModelDefaults(
      modelID: modelID,
      displayName: displayName,
      providerName: providerName,
      contextWindow: contextWindow,
      maxOutputTokens: maxOutputTokens,
      supportsReasoning: supportsReasoning,
      supportsImageInput: supportsImageInput,
      supportsPDFInput: supportsPDFInput,
      supportsAudioInput: supportsAudioInput,
      supportsVideoInput: supportsVideoInput,
      supportsImageOutput: supportsImageOutput,
      supportsAudioOutput: supportsAudioOutput
    )
    return NovelTranslationModelProfile(
      modelID: modelID,
      displayName: displayName,
      providerName: providerName,
      contextWindow: 0,
      maxOutputTokens: 0,
      supportsReasoning: defaults.supportsReasoning,
      supportsImageInput: defaults.supportsImageInput,
      supportsPDFInput: defaults.supportsPDFInput,
      supportsAudioInput: defaults.supportsAudioInput,
      supportsVideoInput: defaults.supportsVideoInput,
      supportsImageOutput: defaults.supportsImageOutput,
      supportsAudioOutput: defaults.supportsAudioOutput,
      upstreamDefaults: defaults
    )
  }
}

struct NovelTranslationConfiguration: Codable, Equatable {
  var providerName: String
  var endpoint: String
  var model: String
  var apiFormat: String
  var openAIRequestFormat: String
  var models: [NovelTranslationModelProfile]
  var preset: String
  var prompt: String
  var source: String
  var target: String
  var prefetchCount: Int
  var userAgent: String
  var thinkingLevel: String

  init(providerName: String = "OpenAI", endpoint: String = "https://api.openai.com/v1", model: String = "gpt-4o-mini", apiFormat: String = "openai", openAIRequestFormat: String = "completions", models: [NovelTranslationModelProfile]? = nil, preset: String = "保留人物语气和情绪，译文读起来像自然的中文小说。", prompt: String = "", source: String = "自动识别", target: String = "简体中文", prefetchCount: Int = 3, userAgent: String = "Mozilla/5.0", thinkingLevel: String = "auto") {
    let normalizedProviderName: String = providerName.trimmingCharacters(in: .whitespacesAndNewlines)
    self.providerName = normalizedProviderName.isEmpty ? "OpenAI" : normalizedProviderName
    self.endpoint = endpoint
    self.model = model
    self.apiFormat = apiFormat
    self.openAIRequestFormat = openAIRequestFormat
    self.models = models ?? [NovelTranslationModelProfile(modelID: model, providerName: self.providerName)]
    self.preset = preset
    self.prompt = prompt
    self.source = source
    self.target = target
    self.prefetchCount = min(3, max(0, prefetchCount))
    self.userAgent = userAgent
    self.thinkingLevel = thinkingLevel
    normalizeModels()
  }

  private enum CodingKeys: String, CodingKey {
    case providerName, endpoint, model, apiFormat, openAIRequestFormat, models, preset, prompt, source, target, prefetchCount, userAgent, thinkingLevel
  }

  init(from decoder: Decoder) throws {
    let container: KeyedDecodingContainer<CodingKeys> = try decoder.container(keyedBy: CodingKeys.self)
    let providerName: String = try container.decodeIfPresent(String.self, forKey: .providerName) ?? "OpenAI"
    let model: String = try container.decodeIfPresent(String.self, forKey: .model) ?? "gpt-4o-mini"
    let models: [NovelTranslationModelProfile]? = try container.decodeIfPresent([NovelTranslationModelProfile].self, forKey: .models)
    self.init(
      providerName: providerName,
      endpoint: try container.decodeIfPresent(String.self, forKey: .endpoint) ?? "https://api.openai.com/v1",
      model: model,
      apiFormat: try container.decodeIfPresent(String.self, forKey: .apiFormat) ?? "openai",
      openAIRequestFormat: try container.decodeIfPresent(String.self, forKey: .openAIRequestFormat) ?? "completions",
      models: models,
      preset: try container.decodeIfPresent(String.self, forKey: .preset) ?? "保留人物语气和情绪，译文读起来像自然的中文小说。",
      prompt: try container.decodeIfPresent(String.self, forKey: .prompt) ?? "",
      source: try container.decodeIfPresent(String.self, forKey: .source) ?? "自动识别",
      target: try container.decodeIfPresent(String.self, forKey: .target) ?? "简体中文",
      prefetchCount: try container.decodeIfPresent(Int.self, forKey: .prefetchCount) ?? 3,
      userAgent: try container.decodeIfPresent(String.self, forKey: .userAgent) ?? "Mozilla/5.0",
      thinkingLevel: try container.decodeIfPresent(String.self, forKey: .thinkingLevel) ?? "auto"
    )
  }

  var normalizedFormat: NovelTranslationAPIFormat {
    NovelTranslationAPIFormat(rawValue: apiFormat.lowercased()) ?? .openai
  }

  var normalizedOpenAIRequestFormat: NovelTranslationOpenAIRequestFormat {
    NovelTranslationOpenAIRequestFormat(rawValue: openAIRequestFormat.lowercased()) ?? .completions
  }

  var selectableModels: [NovelTranslationModelProfile] {
    models.filter { (profile: NovelTranslationModelProfile) -> Bool in !profile.isHidden }
  }

  var activeModelProfile: NovelTranslationModelProfile? {
    models.first { (profile: NovelTranslationModelProfile) -> Bool in profile.modelID == model && !profile.isHidden }
  }

  mutating func setActiveModel(_ modelID: String) {
    let normalizedModelID: String = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
    guard models.contains(where: { $0.modelID == normalizedModelID && !$0.isHidden }) else { return }
    model = normalizedModelID
  }

  mutating func upsertModel(_ profile: NovelTranslationModelProfile) {
    var updatedProfile: NovelTranslationModelProfile = profile
    updatedProfile.modelID = profile.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
    updatedProfile.identifier = profile.identifier.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !updatedProfile.modelID.isEmpty else { return }
    let identifierIndex: Int? = models.firstIndex { (saved: NovelTranslationModelProfile) -> Bool in
      saved.identifier == updatedProfile.identifier
    }
    let modelIDIndex: Int? = models.firstIndex { (saved: NovelTranslationModelProfile) -> Bool in
      saved.modelID.trimmingCharacters(in: .whitespacesAndNewlines) == updatedProfile.modelID
    }
    if let identifierIndex: Int = identifierIndex, let modelIDIndex: Int = modelIDIndex, identifierIndex != modelIDIndex {
      return
    }
    if let index: Int = identifierIndex ?? modelIDIndex {
      let previousProfile: NovelTranslationModelProfile = models[index]
      updatedProfile.identifier = previousProfile.identifier
      updatedProfile.upstreamDefaults = updatedProfile.upstreamDefaults ?? previousProfile.upstreamDefaults
      models[index] = updatedProfile
      if model == previousProfile.modelID { model = updatedProfile.modelID }
    } else {
      models.append(updatedProfile)
    }
    normalizeModels()
  }

  mutating func addCatalogModels(entries: [NovelTranslationModelCatalogEntry], selectedIDs: Set<String>) {
    let normalizedSelectedIDs: Set<String> = Set(selectedIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
    for entry: NovelTranslationModelCatalogEntry in entries where normalizedSelectedIDs.contains(entry.modelID) {
      guard !models.contains(where: { $0.modelID == entry.modelID }) else { continue }
      upsertModel(entry.makeProfile(providerName: providerName))
    }
  }

  mutating func removeModel(_ identifier: String) {
    let removedModels: [NovelTranslationModelProfile] = models.filter { $0.identifier == identifier }
    models.removeAll { $0.identifier == identifier }
    if removedModels.contains(where: { $0.modelID == model }) {
      model = models.first(where: { !$0.isHidden })?.modelID ?? ""
    }
  }

  mutating func normalizeModels() {
    var normalizedModels: [NovelTranslationModelProfile] = []
    var seenIdentifiers: Set<String> = []
    var seenModelIDs: Set<String> = []
    for profile: NovelTranslationModelProfile in models {
      var normalizedProfile: NovelTranslationModelProfile = profile
      normalizedProfile.modelID = profile.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !normalizedProfile.modelID.isEmpty, seenModelIDs.insert(normalizedProfile.modelID).inserted else { continue }
      normalizedProfile.identifier = profile.identifier.trimmingCharacters(in: .whitespacesAndNewlines)
      if normalizedProfile.identifier.isEmpty || seenIdentifiers.contains(normalizedProfile.identifier) {
        repeat {
          normalizedProfile.identifier = UUID().uuidString
        } while seenIdentifiers.contains(normalizedProfile.identifier)
      }
      let normalizedDisplayName: String = profile.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
      let normalizedProviderName: String = profile.providerName.trimmingCharacters(in: .whitespacesAndNewlines)
      normalizedProfile.displayName = normalizedDisplayName.isEmpty ? normalizedProfile.modelID : normalizedDisplayName
      normalizedProfile.providerName = normalizedProviderName.isEmpty ? providerName : normalizedProviderName
      normalizedProfile.contextWindow = max(0, profile.contextWindow)
      normalizedProfile.maxOutputTokens = max(0, profile.maxOutputTokens)
      normalizedModels.append(normalizedProfile)
      seenIdentifiers.insert(normalizedProfile.identifier)
    }
    models = normalizedModels
    model = model.trimmingCharacters(in: .whitespacesAndNewlines)
    if !models.contains(where: { (profile: NovelTranslationModelProfile) -> Bool in
      profile.modelID == model && !profile.isHidden
    }) {
      model = selectableModels.first?.modelID ?? ""
    }
  }
}

enum NovelTranslationAPIFormat: String, Codable, CaseIterable {
  case openai
  case anthropic
  case gemini
}

enum NovelTranslationOpenAIRequestFormat: String, Codable, CaseIterable {
  case completions
  case responses
}

enum NovelTranslationStatus: Equatable {
  case disabled
  case ready
  case translating
  case prefetching(completed: Int, total: Int)
  case error(String)

  var text: String {
    switch self {
    case .disabled: return "尚未设置"
    case .ready: return "服务已连接"
    case .translating: return "翻译中"
    case let .prefetching(completed, total): return "预译后续章节（\(completed)/\(total)）"
    case let .error(message): return message
    }
  }
}

struct NovelTranslationCacheEvent: Equatable {
  let bookKey: String
  let chapter: Int
  let revision: Int
}

@MainActor
final class NovelTranslationStore: ObservableObject {
  static let shared = NovelTranslationStore()

  @Published var configuration: NovelTranslationConfiguration {
    didSet {
      saveConfiguration()
      let next: String = Self.fingerprint(configuration)
      if next != configurationFingerprint {
        configurationFingerprint = next
        cancelAllTranslations()
        status = isEnabled ? .ready : .disabled
      }
    }
  }
  @Published var readerEnabled: Bool {
    didSet {
      defaults.set(readerEnabled, forKey: Self.readerEnabledKey)
      if !readerEnabled { cancelAllTranslations() }
    }
  }
  @Published private(set) var status: NovelTranslationStatus = .disabled
  @Published private(set) var lastError: String?
  @Published private(set) var cacheRevision: Int = 0
  @Published private(set) var lastCacheEvent: NovelTranslationCacheEvent?
  @Published private(set) var activePrefetchCount: Int = 0

  private let inMemoryCache: NSCache<NSString, NSString> = NSCache()
  private let defaults: UserDefaults
  private let fileManager: FileManager
  private var configurationFingerprint: String
  private var workRevision = UUID()
  private var runningPrefetch: [String: (UUID, Task<Void, Never>)] = [:]
  private var inFlight: [String: (UUID, Task<String, Never>, String, Int, Bool)] = [:]

  private static let configurationKey = "stv.novel.translation.configuration"
  private static let readerEnabledKey = "stv.novel.translation.readerEnabled"
  private static let keychainAccount = "stv.novel.translation.apiKey"
  private static let authHeaderKeychainAccount = "stv.novel.translation.authHeader"
  private static let keychainService = "com.local.STV.novel.translation"
  private static let cacheDirectoryName = "translation"

  private init(defaults: UserDefaults = .standard, fileManager: FileManager = .default) {
    self.defaults = defaults
    self.fileManager = fileManager
    let initialConfiguration: NovelTranslationConfiguration
    if let data = defaults.data(forKey: Self.configurationKey), let value = try? JSONDecoder().decode(NovelTranslationConfiguration.self, from: data) {
      initialConfiguration = value
    } else {
      initialConfiguration = NovelTranslationConfiguration()
    }
    configuration = initialConfiguration
    readerEnabled = defaults.bool(forKey: Self.readerEnabledKey)
    configurationFingerprint = Self.fingerprint(initialConfiguration)
    status = Self.keychainValue(account: Self.keychainAccount) == nil && Self.keychainValue(account: Self.authHeaderKeychainAccount) == nil ? .disabled : .ready
  }

  var configurationRevision: String { configurationFingerprint + "-" + workRevision.uuidString }
  var isEnabled: Bool {
    !configuration.endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !configuration.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (!apiKey.isEmpty || !authorizationHeader.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
  }
  var statusText: String { status.text }

  var apiKey: String {
    get { Self.keychainValue(account: Self.keychainAccount) ?? "" }
    set {
      let value: String = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
      if value.isEmpty { KeychainStore.delete(account: Self.keychainAccount) }
      else { KeychainStore.set(value, account: Self.keychainAccount) }
      cancelAllTranslations()
      status = isEnabled ? .ready : .disabled
    }
  }

  func setAPIKey(_ value: String) { apiKey = value }
  func clearAPIKey() { apiKey = "" }

  var authorizationHeader: String {
    get { Self.keychainValue(account: Self.authHeaderKeychainAccount) ?? "" }
    set {
      let value: String = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
      if value.isEmpty { KeychainStore.delete(account: Self.authHeaderKeychainAccount) }
      else { KeychainStore.set(value, account: Self.authHeaderKeychainAccount) }
      workRevision = UUID()
    }
  }

  func setAuthorizationHeader(_ value: String) {
    authorizationHeader = value
    status = isEnabled ? .ready : .disabled
  }

  func clearAuthorizationHeader() { setAuthorizationHeader("") }

  func update(_ value: NovelTranslationConfiguration) {
    let previousOrigin: String? = Self.origin(configuration.endpoint)
    let nextOrigin: String? = Self.origin(value.endpoint)
    if previousOrigin != nextOrigin {
      clearAPIKey()
      clearAuthorizationHeader()
    }
    var normalized: NovelTranslationConfiguration = value
    normalized.prefetchCount = min(3, max(0, value.prefetchCount))
    normalized.normalizeModels()
    configuration = normalized
  }

  func storedText(book: NovelBook, chapter: Int, original: String) -> String? {
    guard !original.isEmpty else { return nil }
    let key: String = cacheKey(book: book, chapter: chapter, original: original)
    return inMemoryCache.object(forKey: key as NSString) as String?
  }

  func cachedText(book: NovelBook, chapter: Int, original: String) -> String? {
    guard readerEnabled else { return nil }
    return storedText(book: book, chapter: chapter, original: original)
  }

  private func loadStoredText(book: NovelBook, chapter: Int, original: String, revision: String) async -> String? {
    guard !original.isEmpty else { return nil }
    let key = cacheKey(book: book, chapter: chapter, original: original)
    if let value = inMemoryCache.object(forKey: key as NSString) { return value as String }
    let url = cacheDirectory.appendingPathComponent(key)
    let value = await Task.detached(priority: .utility) { Self.readCacheFile(url) }.value
    guard configurationRevision == revision, let value, !value.isEmpty else { return nil }
    inMemoryCache.setObject(value as NSString, forKey: key as NSString)
    return value
  }

  func displayOffset(book: NovelBook, chapter: Int, original: String, sourceOffset: Int) -> Int {
    guard readerEnabled, let translated = storedText(book: book, chapter: chapter, original: original) else { return sourceOffset }
    return NovelTranslationText.Positions(original).map(sourceOffset, into: NovelTranslationText.Positions(translated))
  }

  func originalOffset(book: NovelBook, chapter: Int, original: String, displayOffset: Int) -> Int {
    guard let translated = storedText(book: book, chapter: chapter, original: original) else { return displayOffset }
    return NovelTranslationText.Positions(translated).map(displayOffset, into: NovelTranslationText.Positions(original))
  }

  func translateAndCache(book: NovelBook, chapter: Int, original: String, isPrefetch: Bool = false) async -> String {
    guard !original.isEmpty else { return original }
    let revision = configurationRevision
    if readerEnabled, let value = await loadStoredText(book: book, chapter: chapter, original: original, revision: revision) {
      guard revision == configurationRevision, !Task.isCancelled else { return original }
      publishCacheEvent(book: book, chapter: chapter)
      return value
    }
    guard isEnabled, readerEnabled, !Task.isCancelled else { return original }
    let cache = cacheKey(book: book, chapter: chapter, original: original)
    let bookKey = NovelStore.canonicalKey(for: book)
    if let current = inFlight[cache] {
      if current.4 && !isPrefetch {
        current.1.cancel()
        inFlight[cache] = nil
      } else {
        let value = await current.1.value
        return revision == configurationRevision && readerEnabled && !Task.isCancelled ? value : original
      }
    }
    let key = apiKey
    let auth = authorizationHeader
    let config = configuration
    let ticket = UUID()
    status = isPrefetch ? status : .translating
    lastError = nil
    let task = Task.detached(priority: isPrefetch ? .utility : .userInitiated) { [weak self] in
      do {
        try Task.checkCancellation()
        let translated = try await NovelTranslationClient(config: config, key: key, authorizationHeader: auth).chapter(original, title: book.chapters.indices.contains(chapter) ? book.chapters[chapter].title : "")
        try Task.checkCancellation()
        await self?.storeTranslation(translated, book: book, chapter: chapter, original: original, cache: cache, revision: revision, key: key, ticket: ticket)
        return translated
      } catch is CancellationError {
        return original
      } catch {
        await self?.recordTranslationFailure(error, revision: revision, ticket: ticket, cache: cache)
        return original
      }
    }
    inFlight[cache] = (ticket, task, bookKey, chapter, isPrefetch)
    let translated = await task.value
    if inFlight[cache]?.0 == ticket { inFlight[cache] = nil }
    return revision == configurationRevision && readerEnabled && !Task.isCancelled ? translated : original
  }

  private func storeTranslation(_ translated: String, book: NovelBook, chapter: Int, original: String, cache: String, revision: String, key: String, ticket: UUID) async {
    guard revision == configurationRevision, key == apiKey, readerEnabled, inFlight[cache]?.0 == ticket else { return }
    guard !translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, translated != original else {
      recordTranslationFailure(NovelTranslationError.invalidParagraphs, revision: revision, ticket: ticket, cache: cache)
      return
    }
    inMemoryCache.setObject(translated as NSString, forKey: cache as NSString)
    publishCacheEvent(book: book, chapter: chapter)
    let url = cacheDirectory.appendingPathComponent(cache)
    await Task.detached(priority: .utility) { Self.writeCacheFile(translated, to: url) }.value
  }

  private func publishCacheEvent(book: NovelBook, chapter: Int) {
    cacheRevision += 1
    lastCacheEvent = NovelTranslationCacheEvent(bookKey: NovelStore.canonicalKey(for: book), chapter: chapter, revision: cacheRevision)
    if activePrefetchCount == 0 { status = .ready }
  }

  private func recordTranslationFailure(_ error: Error, revision: String, ticket: UUID, cache: String) {
    guard configurationRevision == revision, inFlight[cache]?.0 == ticket else { return }
    lastError = error.localizedDescription
    status = .error(error.localizedDescription)
  }

  private func cancelAllTranslations() {
    cancelAllPrefetch()
    let entries = Array(inFlight.values)
    inFlight.removeAll()
    for entry in entries { entry.1.cancel() }
    workRevision = UUID()
  }

  func translateRows(_ lines: [String]) async throws -> [String] {
    guard isEnabled else { throw NovelTranslationError.notConfigured }
    let output: [String] = try await NovelTranslationClient(config: configuration, key: apiKey, authorizationHeader: authorizationHeader).translateRows(lines)
    guard output.count == lines.count else { throw NovelTranslationError.invalidParagraphs }
    return output
  }

  func translateSnippet(_ text: String) async throws -> String {
    guard isEnabled else { throw NovelTranslationError.notConfigured }
    let original: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !original.isEmpty else { return "" }
    status = .translating
    lastError = nil
    do {
      let output: String = try await NovelTranslationClient(config: configuration, key: apiKey, authorizationHeader: authorizationHeader).snippet(original)
      guard configurationFingerprint == Self.fingerprint(configuration) else { throw CancellationError() }
      status = .ready
      return output
    } catch {
      if error is CancellationError { status = isEnabled ? .ready : .disabled }
      else {
        lastError = error.localizedDescription
        status = .error(error.localizedDescription)
      }
      throw error
    }
  }

  func prefetch(book: NovelBook, around chapter: Int) {
    guard readerEnabled, isEnabled, configuration.prefetchCount > 0 else {
      cancelPrefetch(book: book)
      return
    }
    let indices: [Int] = NovelTranslationText.upcoming(after: chapter, total: book.chapters.count, count: configuration.prefetchCount)
    let bookKey: String = NovelStore.canonicalKey(for: book)
    runningPrefetch[bookKey]?.1.cancel()
    cancelInFlightPrefetch(bookKey: bookKey, indices: indices)
    guard !indices.isEmpty else { runningPrefetch[bookKey] = nil; activePrefetchCount = 0; return }
    let token: UUID = UUID()
    let task: Task<Void, Never> = Task { [weak self] in
      guard let self else { return }
      await self.runPrefetch(book: book, indices: indices, bookKey: bookKey, token: token)
    }
    runningPrefetch[bookKey] = (token, task)
    activePrefetchCount = indices.count
  }

  func cancelPrefetch(book: NovelBook) {
    let key: String = NovelStore.canonicalKey(for: book)
    runningPrefetch[key]?.1.cancel()
    runningPrefetch[key] = nil
    cancelInFlightPrefetch(bookKey: key)
    activePrefetchCount = 0
  }

  private func cancelInFlightPrefetch(bookKey: String, indices: [Int]? = nil) {
    let entries: [(String, (UUID, Task<String, Never>, String, Int, Bool))] = inFlight.filter { _, job in
      job.2 == bookKey && job.4 && (indices == nil || !indices!.contains(job.3))
    }.map { ($0.key, $0.value) }
    for (key, entry) in entries {
      entry.1.cancel()
      inFlight[key] = nil
    }
  }

  private func cancelAllPrefetch() {
    for entry in runningPrefetch.values { entry.1.cancel() }
    runningPrefetch.removeAll()
    let bookKeys: Set<String> = Set(inFlight.values.filter { $0.4 }.map { $0.2 })
    for bookKey in bookKeys { cancelInFlightPrefetch(bookKey: bookKey) }
    activePrefetchCount = 0
  }

  private func runPrefetch(book: NovelBook, indices: [Int], bookKey: String, token: UUID) async {
    var failed: Bool = false
    var completed: Int = 0
    for chapter in indices {
      guard !Task.isCancelled, runningPrefetch[bookKey]?.0 == token else { return }
      if book.isWeb, !NovelStore.shared.isCached(book, chapter) {
        do { try await NovelWebLoader.shared.load(book, chapter, speculativeOnly: true) }
        catch {
          if Task.isCancelled { break }
          failed = true
          completed += 1
          status = .prefetching(completed: completed, total: indices.count)
          continue
        }
      }
      let original: String = NovelStore.shared.chapterText(book, chapter)
      if !original.isEmpty, cachedText(book: book, chapter: chapter, original: original) == nil {
        _ = await translateAndCache(book: book, chapter: chapter, original: original, isPrefetch: true)
        if case .error = status { failed = true }
      }
      completed += 1
      if !failed { status = .prefetching(completed: completed, total: indices.count) }
    }
    guard runningPrefetch[bookKey]?.0 == token else { return }
    runningPrefetch[bookKey] = nil
    activePrefetchCount = 0
    if !failed { status = isEnabled ? .ready : .disabled }
  }

  func invalidate(book: NovelBook) {
    let keyPrefix: String = cachePrefix(book: book)
    runningPrefetch[NovelStore.canonicalKey(for: book)]?.1.cancel()
    runningPrefetch[NovelStore.canonicalKey(for: book)] = nil
    inMemoryCache.removeAllObjects()
    guard let files = try? fileManager.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return }
    for file in files where file.lastPathComponent.hasPrefix(keyPrefix) { try? fileManager.removeItem(at: file) }
  }

  func invalidateAll() {
    cancelAllPrefetch()
    inMemoryCache.removeAllObjects()
    try? fileManager.removeItem(at: cacheDirectory)
    try? fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
  }

  private var cacheDirectory: URL {
    NovelStore.root.appendingPathComponent(Self.cacheDirectoryName, isDirectory: true)
  }

  private func cachePrefix(book: NovelBook) -> String { Self.sha256(NovelStore.canonicalKey(for: book)) + "-" }

  private func cacheKey(book: NovelBook, chapter: Int, original: String) -> String {
    cachePrefix(book: book) + "\(chapter)-" + Self.sha256(original) + "-" + configurationFingerprint + ".txt"
  }

  private nonisolated static func readCacheFile(_ url: URL) -> String? {
    guard let value = try? String(contentsOf: url, encoding: .utf8), !value.isEmpty else { return nil }
    return value
  }

  private nonisolated static func writeCacheFile(_ value: String, to url: URL) {
    do {
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data(value.utf8).write(to: url, options: .atomic)
    } catch { }
  }

  private func saveConfiguration() {
    if let data = try? JSONEncoder().encode(configuration) { defaults.set(data, forKey: Self.configurationKey) }
  }

  private static func origin(_ endpoint: String) -> String? {
    guard let parts = URLComponents(string: endpoint), let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased() else { return nil }
    return "\(scheme)://\(host):\(parts.port ?? (scheme == "https" ? 443 : 80))"
  }

  private static func fingerprint(_ configuration: NovelTranslationConfiguration) -> String {
    let profileFields = configuration.models.sorted { $0.modelID < $1.modelID }.flatMap { profile in
      [profile.identifier, profile.modelID, profile.displayName, profile.providerName, profile.contextWindow.description, profile.maxOutputTokens.description, profile.defaultContextWindow.description, profile.defaultMaxOutputTokens.description, profile.supportsReasoning.description, profile.isHidden.description, profile.supportsImageInput.description, profile.supportsPDFInput.description, profile.supportsAudioInput.description, profile.supportsVideoInput.description, profile.supportsImageOutput.description, profile.supportsAudioOutput.description]
    }
    let fields: [String] = [configuration.providerName, configuration.endpoint, configuration.model, configuration.apiFormat.lowercased(), configuration.normalizedOpenAIRequestFormat.rawValue, configuration.preset, configuration.prompt, configuration.source, configuration.target, configuration.userAgent, configuration.thinkingLevel] + profileFields
    return sha256(fields.joined(separator: "\u{1F}"))
  }

  private static func sha256(_ value: String) -> String {
    SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  private static func keychainValue(account: String) -> String? { KeychainStore.value(for: account) }
}

enum NovelTranslationError: LocalizedError {
  case invalidEndpoint
  case invalidResponse
  case invalidParagraphs
  case notConfigured
  case modelCatalogUnsupported
  case http(Int)

  var errorDescription: String? {
    switch self {
    case .invalidEndpoint: return "服务地址无效。请使用 HTTPS 兼容接口。"
    case .invalidResponse: return "接口返回为空或未完成，尚未替换原文。"
    case .invalidParagraphs: return "接口未逐段完整返回译文，已保留原文并避免错位。"
    case .notConfigured: return "请先在翻译设置中配置服务地址、模型和 API Key。"
    case .modelCatalogUnsupported: return "模型列表仅支持 OpenAI 兼容接口。"
    case let .http(status): return "翻译服务请求失败（HTTP \(status)），原文未替换。"
    }
  }
}

private enum KeychainStore {
  static func value(for account: String) -> String? {
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.local.STV.novel.translation", kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
    var result: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
    return String(data: data, encoding: .utf8)
  }

  static func set(_ value: String, account: String) {
    let data: Data = Data(value.utf8)
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.local.STV.novel.translation", kSecAttrAccount as String: account]
    let attributes: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
    let status: OSStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    if status == errSecItemNotFound {
      var item: [String: Any] = query
      attributes.forEach { item[$0.key] = $0.value }
      SecItemAdd(item as CFDictionary, nil)
    }
  }

  static func delete(account: String) {
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.local.STV.novel.translation", kSecAttrAccount as String: account]
    SecItemDelete(query as CFDictionary)
  }
}
