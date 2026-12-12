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
  var hasModifiedUpstreamDefaults: Bool {
    guard let defaults: NovelTranslationModelDefaults = upstreamDefaults else { return false }
    return displayName != defaults.displayName || providerName != defaults.providerName
      || effectiveContextWindow != defaults.contextWindow || effectiveMaxOutputTokens != defaults.maxOutputTokens
      || supportsReasoning != defaults.supportsReasoning || isHidden
      || supportsImageInput != defaults.supportsImageInput || supportsPDFInput != defaults.supportsPDFInput
      || supportsAudioInput != defaults.supportsAudioInput || supportsVideoInput != defaults.supportsVideoInput
      || supportsImageOutput != defaults.supportsImageOutput || supportsAudioOutput != defaults.supportsAudioOutput
  }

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
    self.contextWindow = contextWindow > 0 ? contextWindow : max(0, upstreamDefaults?.contextWindow ?? 0)
    self.maxOutputTokens = maxOutputTokens > 0 ? maxOutputTokens : max(0, upstreamDefaults?.maxOutputTokens ?? 0)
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
    guard let defaults: NovelTranslationModelDefaults = upstreamDefaults else { return self }
    return NovelTranslationModelProfile(
      identifier: identifier,
      modelID: modelID,
      displayName: defaults.displayName,
      providerName: defaults.providerName,
      contextWindow: defaults.contextWindow,
      maxOutputTokens: defaults.maxOutputTokens,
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
      contextWindow: defaults.contextWindow,
      maxOutputTokens: defaults.maxOutputTokens,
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
  var mangaTranslateAllPages: Bool
  var streamResponses: Bool
  var visionModelID: String
  var speechModelID: String
  var mangaVisionMode: String
  var visionPrompt: String
  var speechVoice: String

  init(providerName: String = "OpenAI", endpoint: String = "https://api.openai.com/v1", model: String = "gpt-4o-mini", apiFormat: String = "openai", openAIRequestFormat: String = "completions", models: [NovelTranslationModelProfile]? = nil, preset: String = "保留人物语气和情绪，译文读起来像自然的中文小说。", prompt: String = "", source: String = "自动识别", target: String = "简体中文", prefetchCount: Int = 1, userAgent: String = "Mozilla/5.0", thinkingLevel: String = "off", mangaTranslateAllPages: Bool = false, streamResponses: Bool = true, visionModelID: String = "", speechModelID: String = "", mangaVisionMode: String = "localOCR", visionPrompt: String = "", speechVoice: String = "alloy") {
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
    self.mangaTranslateAllPages = mangaTranslateAllPages
    self.streamResponses = streamResponses
    self.visionModelID = visionModelID.trimmingCharacters(in: .whitespacesAndNewlines)
    self.speechModelID = speechModelID.trimmingCharacters(in: .whitespacesAndNewlines)
    self.mangaVisionMode = ["localOCR", "visionTranslate", "visionThenText"].contains(mangaVisionMode) ? mangaVisionMode : "localOCR"
    self.visionPrompt = visionPrompt
    self.speechVoice = speechVoice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "alloy" : speechVoice.trimmingCharacters(in: .whitespacesAndNewlines)
    normalizeModels()
  }

  private enum CodingKeys: String, CodingKey {
    case providerName, endpoint, model, apiFormat, openAIRequestFormat, models, preset, prompt, source, target, prefetchCount, userAgent, thinkingLevel, mangaTranslateAllPages, streamResponses, visionModelID, speechModelID, mangaVisionMode, visionPrompt, speechVoice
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
      prefetchCount: try container.decodeIfPresent(Int.self, forKey: .prefetchCount) ?? 1,
      userAgent: try container.decodeIfPresent(String.self, forKey: .userAgent) ?? "Mozilla/5.0",
      thinkingLevel: try container.decodeIfPresent(String.self, forKey: .thinkingLevel) ?? "off",
      mangaTranslateAllPages: try container.decodeIfPresent(Bool.self, forKey: .mangaTranslateAllPages) ?? false,
      streamResponses: try container.decodeIfPresent(Bool.self, forKey: .streamResponses) ?? true,
      visionModelID: try container.decodeIfPresent(String.self, forKey: .visionModelID) ?? "",
      speechModelID: try container.decodeIfPresent(String.self, forKey: .speechModelID) ?? "",
      mangaVisionMode: try container.decodeIfPresent(String.self, forKey: .mangaVisionMode) ?? "localOCR",
      visionPrompt: try container.decodeIfPresent(String.self, forKey: .visionPrompt) ?? "",
      speechVoice: try container.decodeIfPresent(String.self, forKey: .speechVoice) ?? "alloy"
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
    if removedModels.contains(where: { (profile: NovelTranslationModelProfile) -> Bool in profile.modelID == visionModelID }) { visionModelID = "" }
    if removedModels.contains(where: { (profile: NovelTranslationModelProfile) -> Bool in profile.modelID == speechModelID }) { speechModelID = "" }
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
    if !visionModels.contains(where: { (profile: NovelTranslationModelProfile) -> Bool in profile.modelID == visionModelID }) { visionModelID = "" }
    if !speechModels.contains(where: { (profile: NovelTranslationModelProfile) -> Bool in profile.modelID == speechModelID }) { speechModelID = "" }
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
      } else if oldValue.prefetchCount != configuration.prefetchCount {
        replanPrefetch()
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
  @Published private(set) var currentProgress: Double?
  @Published private(set) var readerQueueProgress: Double?
  @Published private(set) var readerHasPendingWork: Bool = false

  typealias ChapterLoader = @MainActor (NovelBook, Int) async throws -> String
  typealias ChapterTranslator = @Sendable (NovelTranslationConfiguration, String, String, String, String, NovelTranslationProgress?) async throws -> String
  typealias CredentialReader = @MainActor (String) -> String?
  typealias CredentialWriter = @MainActor (String, String) -> Void
  typealias CredentialDeleter = @MainActor (String) -> Void

  private struct TranslationWork {
    let ticket: UUID
    let task: Task<String, Never>
    let bookKey: String
    let chapter: Int
    var progress: Double
  }

  private struct ReaderWork {
    let ticket: UUID
    let task: Task<Void, Never>
  }

  private let inMemoryCache: NSCache<NSString, NSString> = NSCache()
  private let defaults: UserDefaults
  private let fileManager: FileManager
  private let chapterLoader: ChapterLoader
  private let chapterTranslator: ChapterTranslator
  private let keychainScope: String
  private let credentialReader: CredentialReader
  private let credentialWriter: CredentialWriter
  private let credentialDeleter: CredentialDeleter
  private var configurationFingerprint: String
  private var workRevision: UUID = UUID()
  private var inFlight: [String: TranslationWork] = [:]
  private var readerBook: NovelBook?
  private var readerChapter: Int?
  private var readerJobs: [Int: ReaderWork] = [:]
  private var readerCompleted: Set<Int> = []
  private var readerFailed: Set<Int> = []
  private var foregroundCache: String?
  private var visibleUnit: UUID?

  private static let configurationKey = "stv.novel.translation.configuration"
  private static let readerEnabledKey = "stv.novel.translation.readerEnabled"
  private static let keychainAccount = "stv.novel.translation.apiKey"
  private static let authHeaderKeychainAccount = "stv.novel.translation.authHeader"
  private static let keychainService = "com.local.STV.novel.translation"
  private static let cacheDirectoryName = "translation"

  init(defaults: UserDefaults = .standard, fileManager: FileManager = .default, chapterLoader: ChapterLoader? = nil, chapterTranslator: ChapterTranslator? = nil, keychainScope: String = "", credentialReader: CredentialReader? = nil, credentialWriter: CredentialWriter? = nil, credentialDeleter: CredentialDeleter? = nil) {
    let resolvedDefaults: UserDefaults
    let resolvedKeychainScope: String
#if DEBUG
    let testScope: String = ProcessInfo.processInfo.environment["STV_TRANSLATION_TEST_SCOPE"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !testScope.isEmpty && keychainScope.isEmpty {
      resolvedDefaults = UserDefaults(suiteName: "com.local.STV.translation-ui-tests." + testScope) ?? defaults
      resolvedKeychainScope = ".ui-test." + testScope
    } else {
      resolvedDefaults = defaults
      resolvedKeychainScope = keychainScope
    }
#else
    resolvedDefaults = defaults
    resolvedKeychainScope = keychainScope
#endif
    let resolvedCredentialReader: CredentialReader = credentialReader ?? { (account: String) -> String? in Self.keychainValue(account: account) }
    let resolvedCredentialWriter: CredentialWriter = credentialWriter ?? { (account: String, value: String) -> Void in KeychainStore.set(value, account: account) }
    let resolvedCredentialDeleter: CredentialDeleter = credentialDeleter ?? { (account: String) -> Void in KeychainStore.delete(account: account) }
#if DEBUG
    let testAPIKey: String = ProcessInfo.processInfo.environment["STV_TRANSLATION_TEST_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !testScope.isEmpty, !testAPIKey.isEmpty {
      resolvedCredentialWriter(Self.keychainAccount + resolvedKeychainScope, testAPIKey)
    }
#endif
    self.defaults = resolvedDefaults
    self.fileManager = fileManager
    self.keychainScope = resolvedKeychainScope
    self.credentialReader = resolvedCredentialReader
    self.credentialWriter = resolvedCredentialWriter
    self.credentialDeleter = resolvedCredentialDeleter
    self.chapterLoader = chapterLoader ?? { (book: NovelBook, chapter: Int) -> String in
      if book.isWeb, !NovelStore.shared.isCached(book, chapter) {
        try await NovelWebLoader.shared.load(book, chapter)
      }
      try Task.checkCancellation()
      return NovelStore.shared.chapterText(book, chapter)
    }
    self.chapterTranslator = chapterTranslator ?? { (config: NovelTranslationConfiguration, key: String, auth: String, original: String, title: String, progress: NovelTranslationProgress?) -> String in
      try await NovelTranslationClient(config: config, key: key, authorizationHeader: auth).chapter(original, title: title, progress: progress)
    }
    let initialConfiguration: NovelTranslationConfiguration
    if let data = resolvedDefaults.data(forKey: Self.configurationKey), let value = try? JSONDecoder().decode(NovelTranslationConfiguration.self, from: data) {
      initialConfiguration = value
    } else {
      initialConfiguration = NovelTranslationConfiguration()
    }
    configuration = initialConfiguration
    readerEnabled = resolvedDefaults.bool(forKey: Self.readerEnabledKey)
    configurationFingerprint = Self.fingerprint(initialConfiguration)
    status = self.credentialReader(apiKeyAccount) == nil && self.credentialReader(authHeaderAccount) == nil ? .disabled : .ready
  }

  private var apiKeyAccount: String { Self.keychainAccount + keychainScope }
  private var authHeaderAccount: String { Self.authHeaderKeychainAccount + keychainScope }

  var configurationRevision: String { configurationFingerprint + "-" + workRevision.uuidString }
  var isEnabled: Bool {
    !configuration.endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !configuration.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (!apiKey.isEmpty || !authorizationHeader.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
  }
  var statusText: String { status.text }

  var apiKey: String {
    get { credentialReader(apiKeyAccount) ?? "" }
    set {
      let value: String = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
      guard value != apiKey else { return }
      if value.isEmpty { credentialDeleter(apiKeyAccount) }
      else { credentialWriter(apiKeyAccount, value) }
      cancelAllTranslations()
      status = isEnabled ? .ready : .disabled
    }
  }

  func setAPIKey(_ value: String) { apiKey = value }
  func clearAPIKey() { apiKey = "" }

  var authorizationHeader: String {
    get { credentialReader(authHeaderAccount) ?? "" }
    set {
      let value: String = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
      guard value != authorizationHeader else { return }
      if value.isEmpty { credentialDeleter(authHeaderAccount) }
      else { credentialWriter(authHeaderAccount, value) }
      cancelAllTranslations()
      status = isEnabled ? .ready : .disabled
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
    guard !original.isEmpty, readerEnabled, !Task.isCancelled else { return original }
    let revision: String = configurationRevision
    if let value: String = await loadStoredText(book: book, chapter: chapter, original: original, revision: revision) {
      guard revision == configurationRevision, readerEnabled, !Task.isCancelled else { return original }
      publishCacheEvent(book: book, chapter: chapter)
      return value
    }
    guard revision == configurationRevision, isEnabled, readerEnabled, !Task.isCancelled else { return original }
    let cache: String = cacheKey(book: book, chapter: chapter, original: original)
    let bookKey: String = NovelStore.canonicalKey(for: book)
    if let current: TranslationWork = inFlight[cache] {
      if !isPrefetch { showForeground(cache: cache, progress: current.progress) }
      let value: String = await current.task.value
      return revision == configurationRevision && readerEnabled && !Task.isCancelled ? value : original
    }
    let key: String = apiKey
    let auth: String = authorizationHeader
    let config: NovelTranslationConfiguration = configuration
    let ticket: UUID = UUID()
    let translator: ChapterTranslator = chapterTranslator
    if !isPrefetch { showForeground(cache: cache, progress: 0) }
    let progress: NovelTranslationProgress = { [weak self] (completed: Int, total: Int) -> Void in
      Task { @MainActor [weak self] in
        self?.recordProgress(completed: completed, total: total, revision: revision, ticket: ticket, cache: cache)
      }
    }
    let task: Task<String, Never> = Task.detached(priority: isPrefetch ? .utility : .userInitiated) { [weak self] () -> String in
      var result: String = original
      do {
        try Task.checkCancellation()
        let translated: String = try await translator(config, key, auth, original, book.chapters.indices.contains(chapter) ? book.chapters[chapter].title : "", progress)
        try Task.checkCancellation()
        await self?.storeTranslation(translated, book: book, chapter: chapter, original: original, cache: cache, revision: revision, key: key, auth: auth, ticket: ticket)
        result = translated
      } catch is CancellationError {
      } catch {
        await self?.recordTranslationFailure(error, revision: revision, ticket: ticket, cache: cache)
      }
      await self?.finishTranslation(cache: cache, ticket: ticket)
      return result
    }
    inFlight[cache] = TranslationWork(ticket: ticket, task: task, bookKey: bookKey, chapter: chapter, progress: 0)
    let translated: String = await task.value
    return revision == configurationRevision && readerEnabled && !Task.isCancelled ? translated : original
  }

  private func showForeground(cache: String, progress: Double) {
    foregroundCache = cache
    visibleUnit = nil
    currentProgress = progress
    status = .translating
    lastError = nil
  }

  private func recordProgress(completed: Int, total: Int, revision: String, ticket: UUID, cache: String) {
    guard configurationRevision == revision, readerEnabled, total > 0, var work: TranslationWork = inFlight[cache], work.ticket == ticket else { return }
    let fraction: Double = min(1, max(0, Double(completed) / Double(total)))
    work.progress = max(work.progress, fraction)
    inFlight[cache] = work
    if foregroundCache == cache {
      currentProgress = work.progress
    } else {
      refreshReaderProgress()
    }
  }

  private func refreshReaderProgress() {
    guard readerEnabled, isEnabled, let book: NovelBook = readerBook, let currentChapter: Int = readerChapter else {
      readerQueueProgress = nil
      readerHasPendingWork = false
      return
    }
    let bookKey: String = NovelStore.canonicalKey(for: book)
    let indices: [Int] = NovelTranslationText.upcoming(after: currentChapter, total: book.chapters.count, count: configuration.prefetchCount)
    let pendingBackground: [Int] = indices.filter { readerJobs[$0] != nil }
    readerHasPendingWork = !pendingBackground.isEmpty
    guard !indices.isEmpty, !pendingBackground.isEmpty else {
      readerQueueProgress = nil
      return
    }
    var completed: Double = Double(indices.filter { readerCompleted.contains($0) }.count)
    for chapter in indices where !readerCompleted.contains(chapter) {
      if let work: TranslationWork = inFlight.values.first(where: { $0.bookKey == bookKey && $0.chapter == chapter }) {
        completed += work.progress
      }
    }
    readerQueueProgress = completed > 0 ? min(1, completed / Double(indices.count)) : nil
  }

  private func finishTranslation(cache: String, ticket: UUID) {
    guard inFlight[cache]?.ticket == ticket else { return }
    inFlight[cache] = nil
    if foregroundCache == cache {
      foregroundCache = nil
      currentProgress = nil
      if case .translating = status { status = isEnabled ? .ready : .disabled }
    }
    refreshReaderProgress()
  }

  private func storeTranslation(_ translated: String, book: NovelBook, chapter: Int, original: String, cache: String, revision: String, key: String, auth: String, ticket: UUID) {
    guard revision == configurationRevision, key == apiKey, auth == authorizationHeader, readerEnabled, inFlight[cache]?.ticket == ticket else { return }
    guard !translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, translated != original else {
      recordTranslationFailure(NovelTranslationError.invalidParagraphs, revision: revision, ticket: ticket, cache: cache)
      return
    }
    inMemoryCache.setObject(translated as NSString, forKey: cache as NSString)
    publishCacheEvent(book: book, chapter: chapter)
    let url: URL = cacheDirectory.appendingPathComponent(cache)
    Task.detached(priority: .utility) { Self.writeCacheFile(translated, to: url) }
  }

  private func publishCacheEvent(book: NovelBook, chapter: Int) {
    cacheRevision += 1
    lastCacheEvent = NovelTranslationCacheEvent(bookKey: NovelStore.canonicalKey(for: book), chapter: chapter, revision: cacheRevision)
  }

  private func recordTranslationFailure(_ error: Error, revision: String, ticket: UUID, cache: String) {
    guard configurationRevision == revision, inFlight[cache]?.ticket == ticket else { return }
    if foregroundCache == cache {
      lastError = error.localizedDescription
      status = .error(error.localizedDescription)
    }
  }

  private func cancelAllTranslations() {
    cancelAllPrefetch()
    let entries: [TranslationWork] = Array(inFlight.values)
    inFlight.removeAll()
    for entry: TranslationWork in entries { entry.task.cancel() }
    foregroundCache = nil
    visibleUnit = nil
    currentProgress = nil
    workRevision = UUID()
  }

  func translateRows(_ lines: [String], progress: NovelTranslationProgress? = nil) async throws -> [String] {
    guard isEnabled else { throw NovelTranslationError.notConfigured }
    guard !lines.isEmpty else { return [] }
    let revision: String = configurationRevision
    let ticket: UUID = beginVisibleUnit()
    defer { finishVisibleUnit(ticket: ticket) }
    let reportProgress: NovelTranslationProgress = { [weak self] (completed: Int, total: Int) -> Void in
      Task { @MainActor [weak self] in
        guard let self, self.configurationRevision == revision, self.visibleUnit == ticket, total > 0 else { return }
        let boundedCompleted: Int = min(max(completed, 0), total)
        self.currentProgress = max(self.currentProgress ?? 0, Double(boundedCompleted) / Double(total))
        progress?(boundedCompleted, total)
      }
    }
    do {
      let output: [String] = try await NovelTranslationClient(config: configuration, key: apiKey, authorizationHeader: authorizationHeader).translateRows(lines, progress: reportProgress)
      try Task.checkCancellation()
      guard configurationRevision == revision else { throw CancellationError() }
      guard output.count == lines.count else { throw NovelTranslationError.invalidParagraphs }
      return output
    } catch {
      recordVisibleFailure(error, ticket: ticket, revision: revision)
      throw error
    }
  }

  func translateSnippet(_ text: String) async throws -> String {
    guard isEnabled else { throw NovelTranslationError.notConfigured }
    let original: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !original.isEmpty else { return "" }
    let revision: String = configurationRevision
    let ticket: UUID = beginVisibleUnit()
    defer { finishVisibleUnit(ticket: ticket) }
    do {
      let output: String = try await NovelTranslationClient(config: configuration, key: apiKey, authorizationHeader: authorizationHeader).snippet(original)
      try Task.checkCancellation()
      guard configurationRevision == revision else { throw CancellationError() }
      currentProgress = visibleUnit == ticket ? 1 : currentProgress
      return output
    } catch {
      recordVisibleFailure(error, ticket: ticket, revision: revision)
      throw error
    }
  }

  private func beginVisibleUnit() -> UUID {
    let ticket: UUID = UUID()
    visibleUnit = ticket
    foregroundCache = nil
    currentProgress = 0
    status = .translating
    lastError = nil
    return ticket
  }

  private func finishVisibleUnit(ticket: UUID) {
    guard visibleUnit == ticket else { return }
    visibleUnit = nil
    currentProgress = nil
    if case .translating = status { status = isEnabled ? .ready : .disabled }
  }

  private func recordVisibleFailure(_ error: Error, ticket: UUID, revision: String) {
    guard visibleUnit == ticket, configurationRevision == revision, !(error is CancellationError) else { return }
    lastError = error.localizedDescription
    status = .error(error.localizedDescription)
  }

  func prefetch(book: NovelBook, around chapter: Int) {
    guard readerEnabled, isEnabled, book.chapters.indices.contains(chapter) else {
      cancelPrefetch(book: book)
      return
    }
    let bookKey: String = NovelStore.canonicalKey(for: book)
    if let previous: NovelBook = readerBook, NovelStore.canonicalKey(for: previous) != bookKey {
      cancelPrefetch(book: previous)
    }
    let changed: Bool = readerBook == nil || readerChapter != chapter
    readerBook = book
    readerChapter = chapter
    retainReaderJobs(bookKey: bookKey, chapter: chapter)
    if changed {
      readerFailed.remove(chapter)
      foregroundCache = nil
      visibleUnit = nil
      currentProgress = nil
      lastError = nil
      if readerCompleted.contains(chapter) {
        status = .ready
      } else if let current: (key: String, value: TranslationWork) = inFlight.first(where: { (entry: Dictionary<String, TranslationWork>.Element) -> Bool in entry.value.bookKey == bookKey && entry.value.chapter == chapter }) {
        showForeground(cache: current.key, progress: current.value.progress)
      } else {
        currentProgress = 0
        status = .translating
      }
    }
    refillReaderJobs()
  }

  func retryCurrentChapter(book: NovelBook, chapter: Int) {
    guard readerEnabled, isEnabled, let active: NovelBook = readerBook, NovelStore.canonicalKey(for: active) == NovelStore.canonicalKey(for: book), readerChapter == chapter, readerJobs[chapter] == nil, readerFailed.contains(chapter) else { return }
    readerFailed.remove(chapter)
    refillReaderJobs()
  }

  private func replanPrefetch() {
    guard readerEnabled, isEnabled, let book: NovelBook = readerBook, let chapter: Int = readerChapter else {
      cancelAllPrefetch()
      return
    }
    retainReaderJobs(bookKey: NovelStore.canonicalKey(for: book), chapter: chapter)
    refillReaderJobs()
  }

  private func retainReaderJobs(bookKey: String, chapter: Int) {
    let indices: [Int] = NovelTranslationText.upcoming(after: chapter, total: readerBook?.chapters.count ?? 0, count: configuration.prefetchCount)
    let retained: Set<Int> = Set([chapter] + indices)
    for index in Array(readerJobs.keys) where !retained.contains(index) { cancelReaderJob(bookKey: bookKey, chapter: index) }
    readerCompleted.formIntersection(retained)
    readerFailed.formIntersection(retained)
  }

  private func refillReaderJobs() {
    guard readerEnabled, isEnabled, let book: NovelBook = readerBook, let chapter: Int = readerChapter else {
      refreshReaderProgress()
      activePrefetchCount = 0
      return
    }
    let bookKey: String = NovelStore.canonicalKey(for: book)
    let indices: [Int] = NovelTranslationText.upcoming(after: chapter, total: book.chapters.count, count: configuration.prefetchCount)
    let background: [Int] = readerJobs.keys.filter { (index: Int) -> Bool in index != chapter }.sorted()
    for index in background.dropFirst(2) { cancelReaderJob(bookKey: bookKey, chapter: index) }
    if readerJobs[chapter] == nil, !readerCompleted.contains(chapter), !readerFailed.contains(chapter) { startReaderJob(book: book, chapter: chapter, isPrefetch: false) }
    for index in indices {
      if readerJobs.keys.filter({ (value: Int) -> Bool in value != chapter }).count >= 2 { break }
      if readerJobs[index] == nil, !readerCompleted.contains(index), !readerFailed.contains(index) { startReaderJob(book: book, chapter: index, isPrefetch: true) }
    }
    activePrefetchCount = indices.filter { (index: Int) -> Bool in !readerCompleted.contains(index) && !readerFailed.contains(index) }.count
    let completedCount: Int = indices.filter { readerCompleted.contains($0) }.count
    refreshReaderProgress()
    if foregroundCache == nil, visibleUnit == nil {
      if readerJobs[chapter] != nil {
        status = .translating
      } else if readerFailed.contains(chapter), case .error = status {
        return
      } else if readerHasPendingWork {
        status = .prefetching(completed: completedCount, total: indices.count)
      } else {
        status = .ready
      }
    }
  }

  private func startReaderJob(book: NovelBook, chapter: Int, isPrefetch: Bool) {
    let ticket: UUID = UUID()
    let revision: String = configurationRevision
    if !isPrefetch {
      currentProgress = 0
      status = .translating
      lastError = nil
    }
    let task: Task<Void, Never> = Task(priority: isPrefetch ? .utility : .userInitiated) { [weak self] in
      guard let self else { return }
      var succeeded: Bool = false
      do {
        let original: String = try await self.chapterLoader(book, chapter)
        try Task.checkCancellation()
        guard self.configurationRevision == revision, self.readerJobs[chapter]?.ticket == ticket else { return }
        let foreground: Bool = self.readerChapter == chapter
        _ = await self.translateAndCache(book: book, chapter: chapter, original: original, isPrefetch: !foreground)
        succeeded = self.storedText(book: book, chapter: chapter, original: original) != nil
      } catch {
        if !(error is CancellationError), self.readerChapter == chapter, self.readerJobs[chapter]?.ticket == ticket {
          self.lastError = error.localizedDescription
          self.status = .error(error.localizedDescription)
        }
      }
      guard self.configurationRevision == revision, self.readerJobs[chapter]?.ticket == ticket else { return }
      self.readerJobs[chapter] = nil
      if succeeded {
        self.readerCompleted.insert(chapter)
        self.readerFailed.remove(chapter)
      } else {
        self.readerCompleted.remove(chapter)
        self.readerFailed.insert(chapter)
        if self.readerChapter == chapter, self.foregroundCache == nil, self.visibleUnit == nil {
          let message: String = self.lastError ?? "本章翻译失败；重新进入本章可重试"
          self.lastError = message
          self.status = .error(message)
        }
      }
      if self.readerChapter == chapter, self.foregroundCache == nil, self.visibleUnit == nil {
        self.currentProgress = nil
        if succeeded, case .translating = self.status { self.status = .ready }
      }
      self.refillReaderJobs()
    }
    readerJobs[chapter] = ReaderWork(ticket: ticket, task: task)
  }

  private func cancelReaderJob(bookKey: String, chapter: Int) {
    readerJobs[chapter]?.task.cancel()
    readerJobs[chapter] = nil
    let entries: [(key: String, value: TranslationWork)] = inFlight.filter { (entry: Dictionary<String, TranslationWork>.Element) -> Bool in entry.value.bookKey == bookKey && entry.value.chapter == chapter }.map { (entry: Dictionary<String, TranslationWork>.Element) in (entry.key, entry.value) }
    for entry in entries {
      entry.value.task.cancel()
      inFlight[entry.key] = nil
      if foregroundCache == entry.key { foregroundCache = nil; currentProgress = nil }
    }
  }

  func cancelPrefetch(book: NovelBook) {
    let bookKey: String = NovelStore.canonicalKey(for: book)
    if let active: NovelBook = readerBook, NovelStore.canonicalKey(for: active) == bookKey {
      cancelAllPrefetch()
    }
    let entries: [(key: String, value: TranslationWork)] = inFlight.filter { (entry: Dictionary<String, TranslationWork>.Element) -> Bool in entry.value.bookKey == bookKey }.map { (entry: Dictionary<String, TranslationWork>.Element) in (entry.key, entry.value) }
    for entry in entries {
      entry.value.task.cancel()
      inFlight[entry.key] = nil
      if foregroundCache == entry.key { foregroundCache = nil; currentProgress = nil }
    }
  }

  private func cancelAllPrefetch() {
    for entry in readerJobs.values { entry.task.cancel() }
    readerJobs.removeAll()
    readerCompleted.removeAll()
    readerFailed.removeAll()
    readerBook = nil
    readerChapter = nil
    activePrefetchCount = 0
    readerQueueProgress = nil
    readerHasPendingWork = false
    if visibleUnit == nil { foregroundCache = nil; currentProgress = nil }
    if case .translating = status { status = isEnabled ? .ready : .disabled }
    if case .prefetching = status { status = isEnabled ? .ready : .disabled }
  }

  func invalidate(book: NovelBook) {
    let keyPrefix: String = cachePrefix(book: book)
    cancelPrefetch(book: book)
    inMemoryCache.removeAllObjects()
    guard let files = try? fileManager.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return }
    for file in files where file.lastPathComponent.hasPrefix(keyPrefix) { try? fileManager.removeItem(at: file) }
  }

  func invalidateAll() {
    cancelAllTranslations()
    inMemoryCache.removeAllObjects()
    try? fileManager.removeItem(at: cacheDirectory)
    try? fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
  }

  private var cacheDirectory: URL {
    NovelStore.root.appendingPathComponent(Self.cacheDirectoryName + (keychainScope.hasPrefix(".ui-test.") ? "-" + keychainScope.replacingOccurrences(of: ".ui-test.", with: "") : ""), isDirectory: true)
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
    let fields: [String] = [configuration.providerName, configuration.endpoint, configuration.model, configuration.apiFormat.lowercased(), configuration.normalizedOpenAIRequestFormat.rawValue, configuration.preset, configuration.prompt, configuration.source, configuration.target, configuration.userAgent, configuration.thinkingLevel, configuration.visionModelID, configuration.speechModelID, configuration.mangaVisionMode, configuration.visionPrompt, configuration.speechVoice] + profileFields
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
    case .invalidEndpoint: return "服务地址无效。请使用 HTTP 或 HTTPS 兼容接口。"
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
