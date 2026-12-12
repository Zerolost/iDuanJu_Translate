import XCTest
@testable import STV
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class NovelTranslationSpeechClientTests: XCTestCase {
  private let mp3: Data = Data(Array("ID3".utf8) + Array(repeating: 0x00, count: 12))
  private let wav: Data = Data(Array("RIFF0000WAVE".utf8) + Array(repeating: 0x00, count: 8))

  func testOpenAICompatibleSpeechRequestAndMP3Response() async throws {
    SpeechFixtureURLProtocol.reset()
    SpeechFixtureURLProtocol.status = 200
    SpeechFixtureURLProtocol.contentType = "audio/mpeg; charset=binary"
    SpeechFixtureURLProtocol.body = mp3
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(
      endpoint: "https://speech.fixture/v1/chat/completions",
      model: "tts-unit-test",
      apiFormat: "openai"
    )
    let client: NovelTranslationSpeechClient = NovelTranslationSpeechClient(config: configuration, key: "fixture-key", session: SpeechFixtureURLProtocol.makeSession())
    let audio: NovelTranslationSpeechAudio = try await client.synthesize(text: "Hello world.", voice: "alloy", format: .mp3)
    XCTAssertEqual(audio.data, mp3)
    XCTAssertEqual(audio.mimeType, "audio/mpeg")
    XCTAssertEqual(audio.format, .mp3)
    let request: URLRequest = try XCTUnwrap(SpeechFixtureURLProtocol.lastRequest)
    XCTAssertEqual(request.url?.path, "/v1/audio/speech")
    XCTAssertEqual(request.httpMethod, "POST")
    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-key")
    XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
    let body: [String: Any] = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    XCTAssertEqual(body["model"] as? String, "tts-unit-test")
    XCTAssertEqual(body["input"] as? String, "Hello world.")
    XCTAssertEqual(body["voice"] as? String, "alloy")
    XCTAssertEqual(body["response_format"] as? String, "mp3")
  }

  func testWAVResponseAndCustomAuthorization() async throws {
    SpeechFixtureURLProtocol.reset()
    SpeechFixtureURLProtocol.status = 200
    SpeechFixtureURLProtocol.contentType = "audio/x-wav"
    SpeechFixtureURLProtocol.body = wav
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(
      endpoint: "https://speech.fixture/custom/v1/responses",
      model: "tts-wav",
      apiFormat: "openai"
    )
    let client: NovelTranslationSpeechClient = NovelTranslationSpeechClient(config: configuration, key: "unused-key", authorizationHeader: "Token fixture-auth", session: SpeechFixtureURLProtocol.makeSession())
    let audio: NovelTranslationSpeechAudio = try await client.synthesize(text: "你好。", format: .wav)
    XCTAssertEqual(audio.data, wav)
    XCTAssertEqual(audio.format, .wav)
    let request: URLRequest = try XCTUnwrap(SpeechFixtureURLProtocol.lastRequest)
    XCTAssertEqual(request.url?.path, "/custom/v1/audio/speech")
    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Token fixture-auth")
  }

  func testAnthropicAndGeminiAreExplicitlyUnsupported() throws {
    for format: String in ["anthropic", "gemini"] {
      SpeechFixtureURLProtocol.reset()
      let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: "speech-unit", apiFormat: format)
      let client: NovelTranslationSpeechClient = NovelTranslationSpeechClient(config: configuration, key: "fixture-key", session: SpeechFixtureURLProtocol.makeSession())
      XCTAssertThrowsError(try client.makeRequest(text: "Read this.")) { error in
        XCTAssertEqual(error as? NovelTranslationSpeechError, .unsupportedFormat)
      }
      XCTAssertNil(SpeechFixtureURLProtocol.lastRequest)
    }
  }

  func testRejectsInvalidMIMEAudioBytesAndHTTPFailures() async throws {
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: "tts-unit-test")
    SpeechFixtureURLProtocol.reset()
    SpeechFixtureURLProtocol.status = 200
    SpeechFixtureURLProtocol.contentType = "application/json"
    SpeechFixtureURLProtocol.body = mp3
    let invalidMIME: NovelTranslationSpeechClient = NovelTranslationSpeechClient(config: configuration, key: "fixture-key", session: SpeechFixtureURLProtocol.makeSession())
    do {
      _ = try await invalidMIME.synthesize(text: "Hello")
      XCTFail("expected MIME rejection")
    } catch {
      XCTAssertEqual(error as? NovelTranslationSpeechError, .invalidResponse)
    }

    SpeechFixtureURLProtocol.reset()
    SpeechFixtureURLProtocol.status = 200
    SpeechFixtureURLProtocol.contentType = "audio/mpeg"
    SpeechFixtureURLProtocol.body = Data("not audio data".utf8)
    let invalidBytes: NovelTranslationSpeechClient = NovelTranslationSpeechClient(config: configuration, key: "fixture-key", session: SpeechFixtureURLProtocol.makeSession())
    do {
      _ = try await invalidBytes.synthesize(text: "Hello")
      XCTFail("expected audio header rejection")
    } catch {
      XCTAssertEqual(error as? NovelTranslationSpeechError, .invalidResponse)
    }

    SpeechFixtureURLProtocol.reset()
    SpeechFixtureURLProtocol.status = 429
    SpeechFixtureURLProtocol.contentType = "application/json"
    SpeechFixtureURLProtocol.body = Data("secret server body is not exposed".utf8)
    let failed: NovelTranslationSpeechClient = NovelTranslationSpeechClient(config: configuration, key: "fixture-key", session: SpeechFixtureURLProtocol.makeSession())
    do {
      _ = try await failed.synthesize(text: "Hello")
      XCTFail("expected HTTP rejection")
    } catch {
      XCTAssertEqual(error as? NovelTranslationSpeechError, .http(429))
      XCTAssertFalse(error.localizedDescription.contains("secret server body"))
    }
  }

  func testResponseLimitInputLimitAndPreCancelledCalls() async throws {
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: "tts-unit-test")
    let client: NovelTranslationSpeechClient = NovelTranslationSpeechClient(config: configuration, key: "fixture-key", session: SpeechFixtureURLProtocol.makeSession())
    XCTAssertThrowsError(try client.makeRequest(text: String(repeating: "x", count: NovelTranslationSpeechClient.maximumInputCharacters + 1))) { error in
      XCTAssertEqual(error as? NovelTranslationSpeechError, .inputTooLarge)
    }
    XCTAssertThrowsError(try client.makeRequest(text: "Hello", voice: "bad voice")) { error in
      XCTAssertEqual(error as? NovelTranslationSpeechError, .invalidVoice)
    }

    SpeechFixtureURLProtocol.reset()
    SpeechFixtureURLProtocol.status = 200
    SpeechFixtureURLProtocol.contentType = "audio/mpeg"
    SpeechFixtureURLProtocol.body = Data(repeating: 0x00, count: NovelTranslationSpeechClient.maximumResponseBytes + 1)
    do {
      _ = try await client.synthesize(text: "Hello")
      XCTFail("expected size rejection")
    } catch {
      XCTAssertEqual(error as? NovelTranslationSpeechError, .responseTooLarge)
    }

    SpeechFixtureURLProtocol.reset()
    let cancelled: Task<NovelTranslationSpeechAudio, Error> = Task {
      try await client.synthesize(text: "Hello")
    }
    cancelled.cancel()
    do {
      _ = try await cancelled.value
      XCTFail("expected cancellation")
    } catch is CancellationError {
    }
    XCTAssertNil(SpeechFixtureURLProtocol.lastRequest)
  }
}

private final class SpeechFixtureURLProtocol: URLProtocol, @unchecked Sendable {
  private static let lock: NSLock = NSLock()
  private static var requestValue: URLRequest?
  static var status: Int = 200
  static var contentType: String = "audio/mpeg"
  static var body: Data = Data()

  static func reset() {
    lock.lock()
    requestValue = nil
    status = 200
    contentType = "audio/mpeg"
    body = Data()
    lock.unlock()
  }

  static var lastRequest: URLRequest? {
    lock.lock()
    defer { lock.unlock() }
    return requestValue
  }

  static func makeSession() -> URLSession {
    let configuration: URLSessionConfiguration = .ephemeral
    configuration.protocolClasses = [SpeechFixtureURLProtocol.self]
    return URLSession(configuration: configuration)
  }

  override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "speech.fixture" }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let url: URL = request.url else { client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return }
    Self.lock.lock()
    Self.requestValue = request
    let code: Int = Self.status
    let mime: String = Self.contentType
    let data: Data = Self.body
    Self.lock.unlock()
    guard let response: HTTPURLResponse = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": mime]) else {
      client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
      return
    }
    DispatchQueue.global().async {
      self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      self.client?.urlProtocol(self, didLoad: data)
      self.client?.urlProtocolDidFinishLoading(self)
    }
  }

  override func stopLoading() {}
}
