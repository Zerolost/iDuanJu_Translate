import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif


enum NovelTranslationSpeechFormat: String, Equatable, Sendable {
  case mp3
  case wav

  var mimeType: String {
    switch self {
    case .mp3: return "audio/mpeg"
    case .wav: return "audio/wav"
    }
  }
}

struct NovelTranslationSpeechAudio: Equatable, Sendable {
  let data: Data
  let mimeType: String
  let format: NovelTranslationSpeechFormat
}

enum NovelTranslationSpeechError: LocalizedError, Equatable {
  case unsupportedFormat
  case invalidEndpoint
  case notConfigured
  case invalidVoice
  case inputTooLarge
  case invalidResponse
  case responseTooLarge
  case http(Int)

  var errorDescription: String? {
    switch self {
    case .unsupportedFormat: return "语音合成目前只支持 OpenAI 兼容的 audio/speech 接口。"
    case .invalidEndpoint: return "语音服务地址无效。"
    case .notConfigured: return "请先配置语音模型和凭据。"
    case .invalidVoice: return "语音名称无效。"
    case .inputTooLarge: return "语音合成文本超过单次请求上限，请分段处理。"
    case .invalidResponse: return "语音服务未返回有效的 MP3 或 WAV 音频。"
    case .responseTooLarge: return "语音服务返回内容超过大小上限。"
    case let .http(status): return "语音服务请求失败（HTTP \(status)）。"
    }
  }
}

private final class NovelTranslationSpeechRedirects: NSObject, URLSessionTaskDelegate {
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
    completionHandler(nil)
  }
}

struct NovelTranslationSpeechClient {
  static let maximumResponseBytes: Int = 16 * 1024 * 1024
  static let maximumInputCharacters: Int = 20000
  static let defaultVoice: String = "alloy"

  let config: NovelTranslationConfiguration
  let key: String
  let authorizationHeader: String
  let session: URLSession

  init(config: NovelTranslationConfiguration, key: String, authorizationHeader: String = "", session: URLSession? = nil) {
    self.config = config
    self.key = key
    self.authorizationHeader = authorizationHeader
    if let session {
      self.session = session
    } else {
      let settings: URLSessionConfiguration = .ephemeral
      settings.httpShouldSetCookies = false
      settings.httpCookieStorage = nil
      settings.urlCache = nil
      settings.requestCachePolicy = .reloadIgnoringLocalCacheData
      settings.timeoutIntervalForRequest = 45
      settings.timeoutIntervalForResource = 90
      self.session = URLSession(configuration: settings)
    }
  }

  func makeRequest(text: String, voice: String = Self.defaultVoice, format: NovelTranslationSpeechFormat = .mp3) throws -> URLRequest {
    guard config.normalizedFormat == .openai else { throw NovelTranslationSpeechError.unsupportedFormat }
    let modelID: String = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalizedVoice: String = voice.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !modelID.isEmpty, !key.isEmpty || !authorizationHeader.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw NovelTranslationSpeechError.notConfigured }
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw NovelTranslationSpeechError.invalidResponse }
    guard text.count <= Self.maximumInputCharacters else { throw NovelTranslationSpeechError.inputTooLarge }
    guard !normalizedVoice.isEmpty, normalizedVoice.count <= 64,
          normalizedVoice.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.")).contains($0) }) else { throw NovelTranslationSpeechError.invalidVoice }
    var request: URLRequest = URLRequest(url: try speechURL())
    request.httpMethod = "POST"
    request.timeoutInterval = 45
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue(format.mimeType, forHTTPHeaderField: "Accept")
    request.setValue(config.userAgent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Mozilla/5.0" : config.userAgent, forHTTPHeaderField: "User-Agent")
    let customAuthorization: String = authorizationHeader.trimmingCharacters(in: .whitespacesAndNewlines)
    request.setValue(customAuthorization.isEmpty ? "Bearer \(key)" : customAuthorization, forHTTPHeaderField: "Authorization")
    let body: [String: Any] = ["model": modelID, "input": text, "voice": normalizedVoice, "response_format": format.rawValue]
    request.httpBody = try JSONSerialization.data(withJSONObject: body)
    return request
  }

  func synthesize(text: String, voice: String = Self.defaultVoice, format: NovelTranslationSpeechFormat = .mp3) async throws -> NovelTranslationSpeechAudio {
    try Task.checkCancellation()
    let request: URLRequest = try makeRequest(text: text, voice: voice, format: format)
    #if !canImport(FoundationNetworking)
    let (bytes, response): (URLSession.AsyncBytes, URLResponse) = try await session.bytes(for: request, delegate: NovelTranslationSpeechRedirects())
    defer { bytes.task.cancel() }
    #else
    let (data, response): (Data, URLResponse) = try await session.data(for: request)
    #endif
    try Task.checkCancellation()
    guard let http: HTTPURLResponse = response as? HTTPURLResponse else { throw NovelTranslationSpeechError.invalidResponse }
    guard (200..<300).contains(http.statusCode) else { throw NovelTranslationSpeechError.http(http.statusCode) }
    let mime: String = http.value(forHTTPHeaderField: "Content-Type")?.components(separatedBy: ";").first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    guard Self.accepts(mime, format: format) else { throw NovelTranslationSpeechError.invalidResponse }
    if http.expectedContentLength > Int64(Self.maximumResponseBytes) { throw NovelTranslationSpeechError.responseTooLarge }
    #if !canImport(FoundationNetworking)
    return try await withTaskCancellationHandler {
      var data: Data = Data()
      if http.expectedContentLength > 0 { data.reserveCapacity(Int(http.expectedContentLength)) }
      for try await byte: UInt8 in bytes {
        if data.count >= Self.maximumResponseBytes { throw NovelTranslationSpeechError.responseTooLarge }
        data.append(byte)
        if data.count.isMultiple(of: 65536) { try Task.checkCancellation() }
      }
      try Task.checkCancellation()
      guard Self.hasValidAudioHeader(data, format: format) else { throw NovelTranslationSpeechError.invalidResponse }
      return NovelTranslationSpeechAudio(data: data, mimeType: format.mimeType, format: format)
    } onCancel: {
      bytes.task.cancel()
    }
    #else
    guard data.count <= Self.maximumResponseBytes else { throw NovelTranslationSpeechError.responseTooLarge }
    guard Self.hasValidAudioHeader(data, format: format) else { throw NovelTranslationSpeechError.invalidResponse }
    try Task.checkCancellation()
    return NovelTranslationSpeechAudio(data: data, mimeType: format.mimeType, format: format)
    #endif
  }

  private func speechURL() throws -> URL {
    guard var parts: URLComponents = URLComponents(string: config.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)),
          ["https", "http"].contains(parts.scheme?.lowercased() ?? ""),
          let host: String = parts.host, !host.isEmpty,
          parts.user == nil, parts.password == nil, parts.fragment == nil, parts.query == nil else { throw NovelTranslationSpeechError.invalidEndpoint }
    var path: String = parts.path
    while path.hasSuffix("/") { path.removeLast() }
    for suffix: String in ["/audio/speech", "/chat/completions", "/responses", "/messages"] where path.hasSuffix(suffix) {
      path = String(path.dropLast(suffix.count))
      break
    }
    if path.isEmpty { path = "/v1" }
    path += "/audio/speech"
    parts.path = path
    guard let url: URL = parts.url else { throw NovelTranslationSpeechError.invalidEndpoint }
    return url
  }

  private static func accepts(_ mimeType: String, format: NovelTranslationSpeechFormat) -> Bool {
    switch format {
    case .mp3: return ["audio/mpeg", "audio/mp3"].contains(mimeType)
    case .wav: return ["audio/wav", "audio/x-wav", "audio/wave"].contains(mimeType)
    }
  }

  private static func hasValidAudioHeader(_ data: Data, format: NovelTranslationSpeechFormat) -> Bool {
    guard data.count >= 12 else { return false }
    let bytes: [UInt8] = Array(data.prefix(12))
    switch format {
    case .mp3:
      return Array(bytes.prefix(3)) == Array("ID3".utf8) || (bytes[0] == 0xFF && bytes[1] & 0xE0 == 0xE0)
    case .wav:
      return Array(bytes.prefix(4)) == Array("RIFF".utf8) && Array(bytes[8..<12]) == Array("WAVE".utf8)
    }
  }
}
