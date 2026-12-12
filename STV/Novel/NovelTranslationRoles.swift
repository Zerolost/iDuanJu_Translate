import Foundation

enum NovelTranslationModelRole: String, CaseIterable {
  case text
  case vision
  case speech
}

enum NovelMangaTranslationMode: String, CaseIterable {
  case localOCR
  case visionTranslate
  case visionThenText
}

extension NovelTranslationConfiguration {
  var normalizedMangaVisionMode: NovelMangaTranslationMode {
    NovelMangaTranslationMode(rawValue: mangaVisionMode) ?? .localOCR
  }

  var visionModels: [NovelTranslationModelProfile] {
    selectableModels.filter { (profile: NovelTranslationModelProfile) -> Bool in profile.supportsImageInput }
  }

  var speechModels: [NovelTranslationModelProfile] {
    selectableModels.filter { (profile: NovelTranslationModelProfile) -> Bool in profile.supportsAudioOutput }
  }

  func configuration(for role: NovelTranslationModelRole) -> NovelTranslationConfiguration? {
    let selectedID: String
    switch role {
    case .text:
      return activeModelProfile == nil ? nil : self
    case .vision:
      selectedID = visionModelID
    case .speech:
      selectedID = speechModelID
    }
    guard let profile: NovelTranslationModelProfile = models.first(where: { (profile: NovelTranslationModelProfile) -> Bool in
      profile.modelID == selectedID && !profile.isHidden
    }) else { return nil }
    if role == .vision && !profile.supportsImageInput { return nil }
    if role == .speech && !profile.supportsAudioOutput { return nil }
    var selected: NovelTranslationConfiguration = self
    selected.model = profile.modelID
    return selected
  }
}
