import XCTest
@testable import STV
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class NovelTranslationSpeechClientTests: XCTestCase {
  private let mp3: Data = Data(Array("ID3".utf8) + Array(repeating: 0x00, count: 12))
  private let wav: Data = Data(Array("RIFF0000WAVE".utf8) + Array(repeating: 0x00, count: 8))

  func testOpenAICompatibleSpeechRequestAndMP3Response() async throws {
    let fixture: SpeechFixture = SpeechFixture(status: 200, contentType: "audio/mpeg; charset=binary", body: mp3)
    defer { fixture.invalidate() }
    let client: NovelTranslationSpeechClient = fixture.makeClient(path: "/v1/chat/completions")
    let audio: NovelTranslationSpeechAudio = try await client.synthesize(text: "Hello world.", voice: "alloy", format: .mp3)
    XCTAssertEqual(audio.data, mp3)
    XCTAssertEqual(audio.mimeType, "audio/mpeg")
    XCTAssertEqual(audio.format, .mp3)
    let recorded: SpeechFixture.RecordedRequest = try XCTUnwrap(fixture.lastRequest)
    let request: URLRequest = recorded.request
    XCTAssertEqual(request.url?.path, "/v1/audio/speech")
    XCTAssertEqual(request.httpMethod, "POST")
    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-key")
    XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
    let data: Data = try XCTUnwrap(recorded.body)
    let body: [String: Any] = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    XCTAssertEqual(body["model"] as? String, "tts-unit-test")
    XCTAssertEqual(body["input"] as? String, "Hello world.")
    XCTAssertEqual(body["voice"] as? String, "alloy")
    XCTAssertEqual(body["response_format"] as? String, "mp3")
  }

  func testWAVResponseAndCustomAuthorization() async throws {
    let fixture: SpeechFixture = SpeechFixture(status: 200, contentType: "audio/x-wav", body: wav)
    defer { fixture.invalidate() }
    let client: NovelTranslationSpeechClient = fixture.makeClient(path: "/custom/v1/responses", model: "tts-wav", key: "unused-key", authorizationHeader: "Token fixture-auth")
    let audio: NovelTranslationSpeechAudio = try await client.synthesize(text: "你好。", format: .wav)
    XCTAssertEqual(audio.data, wav)
    XCTAssertEqual(audio.mimeType, "audio/wav")
    XCTAssertEqual(audio.format, .wav)
    let request: URLRequest = try XCTUnwrap(fixture.lastRequest).request
    XCTAssertEqual(request.url?.path, "/custom/v1/audio/speech")
    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Token fixture-auth")
  }

  func testAnthropicAndGeminiAreExplicitlyUnsupported() throws {
    for format: String in ["anthropic", "gemini"] {
      let fixture: SpeechFixture = SpeechFixture(status: 200, contentType: "audio/mpeg", body: mp3)
      defer { fixture.invalidate() }
      let client: NovelTranslationSpeechClient = fixture.makeClient(model: "speech-unit", apiFormat: format)
      XCTAssertThrowsError(try client.makeRequest(text: "Read this.")) { error in
        XCTAssertEqual(error as? NovelTranslationSpeechError, .unsupportedFormat)
      }
      XCTAssertNil(fixture.lastRequest)
    }
  }

  func testRejectsInvalidMIMEAudioBytesAndHTTPFailures() async throws {
    let mimeFixture: SpeechFixture = SpeechFixture(status: 200, contentType: "application/json", body: mp3)
    defer { mimeFixture.invalidate() }
    let invalidMIME: NovelTranslationSpeechClient = mimeFixture.makeClient()
    do {
      _ = try await invalidMIME.synthesize(text: "Hello")
      XCTFail("expected MIME rejection")
    } catch {
      XCTAssertEqual(error as? NovelTranslationSpeechError, .invalidResponse)
    }
    XCTAssertNotNil(mimeFixture.lastRequest)

    let bytesFixture: SpeechFixture = SpeechFixture(status: 200, contentType: "audio/mpeg", body: Data("not audio data".utf8))
    defer { bytesFixture.invalidate() }
    let invalidBytes: NovelTranslationSpeechClient = bytesFixture.makeClient()
    do {
      _ = try await invalidBytes.synthesize(text: "Hello")
      XCTFail("expected audio header rejection")
    } catch {
      XCTAssertEqual(error as? NovelTranslationSpeechError, .invalidResponse)
    }
    XCTAssertNotNil(bytesFixture.lastRequest)

    let httpFixture: SpeechFixture = SpeechFixture(status: 429, contentType: "application/json", body: Data("secret server body is not exposed".utf8))
    defer { httpFixture.invalidate() }
    let failed: NovelTranslationSpeechClient = httpFixture.makeClient()
    do {
      _ = try await failed.synthesize(text: "Hello")
      XCTFail("expected HTTP rejection")
    } catch {
      XCTAssertEqual(error as? NovelTranslationSpeechError, .http(429))
      XCTAssertFalse(error.localizedDescription.contains("secret server body"))
    }
    XCTAssertNotNil(httpFixture.lastRequest)
  }

  func testResponseLimitInputLimitAndPreCancelledCalls() async throws {
    let oversizedBody: Data = Data(repeating: 0x00, count: NovelTranslationSpeechClient.maximumResponseBytes + 1)
    let oversizedFixture: SpeechFixture = SpeechFixture(status: 200, contentType: "audio/mpeg", body: oversizedBody)
    defer { oversizedFixture.invalidate() }
    let client: NovelTranslationSpeechClient = oversizedFixture.makeClient()
    XCTAssertThrowsError(try client.makeRequest(text: String(repeating: "x", count: NovelTranslationSpeechClient.maximumInputCharacters + 1))) { error in
      XCTAssertEqual(error as? NovelTranslationSpeechError, .inputTooLarge)
    }
    XCTAssertThrowsError(try client.makeRequest(text: "Hello", voice: "bad voice")) { error in
      XCTAssertEqual(error as? NovelTranslationSpeechError, .invalidVoice)
    }
    XCTAssertNil(oversizedFixture.lastRequest)

    do {
      _ = try await client.synthesize(text: "Hello")
      XCTFail("expected size rejection")
    } catch {
      XCTAssertEqual(error as? NovelTranslationSpeechError, .responseTooLarge)
    }
    XCTAssertNotNil(oversizedFixture.lastRequest)

    let cancelledFixture: SpeechFixture = SpeechFixture(status: 200, contentType: "audio/mpeg", body: mp3)
    defer { cancelledFixture.invalidate() }
    let cancelledClient: NovelTranslationSpeechClient = cancelledFixture.makeClient()
    let cancelled: Task<NovelTranslationSpeechAudio, Error> = Task {
      try withUnsafeCurrentTask { (task: UnsafeCurrentTask?) -> Void in
        try XCTUnwrap(task).cancel()
      }
      return try await cancelledClient.synthesize(text: "Hello")
    }
    do {
      _ = try await cancelled.value
      XCTFail("expected cancellation")
    } catch is CancellationError {
    }
    XCTAssertNil(cancelledFixture.lastRequest)
  }
}

private final class SpeechFixture: @unchecked Sendable {
  struct RecordedRequest {
    let request: URLRequest
    let body: Data?
  }

  private static let lock: NSLock = NSLock()
  private static var fixtures: [String: SpeechFixture] = [:]
  private let host: String = UUID().uuidString.lowercased() + ".speech.invalid"
  private var recorded: RecordedRequest?
  let status: Int
  let contentType: String
  let body: Data

  init(status: Int, contentType: String, body: Data) {
    self.status = status
    self.contentType = contentType
    self.body = body
    Self.lock.lock()
    Self.fixtures[host] = self
    Self.lock.unlock()
  }

  var lastRequest: RecordedRequest? {
    Self.lock.lock()
    defer { Self.lock.unlock() }
    return recorded
  }

  func makeClient(path: String = "/v1", model: String = "tts-unit-test", apiFormat: String = "openai", key: String = "fixture-key", authorizationHeader: String = "") -> NovelTranslationSpeechClient {
    let config: NovelTranslationConfiguration = NovelTranslationConfiguration(endpoint: "https://" + host + path, model: model, apiFormat: apiFormat)
    let settings: URLSessionConfiguration = .ephemeral
    settings.protocolClasses = [SpeechFixtureURLProtocol.self]
    return NovelTranslationSpeechClient(config: config, key: key, authorizationHeader: authorizationHeader, session: URLSession(configuration: settings))
  }

  static func capture(_ request: URLRequest) -> SpeechFixture? {
    guard let host: String = request.url?.host?.lowercased() else { return nil }
    let body: Data? = translationFixtureBody(request)
    lock.lock()
    defer { lock.unlock() }
    guard let fixture: SpeechFixture = fixtures[host] else { return nil }
    fixture.recorded = RecordedRequest(request: request, body: body)
    return fixture
  }

  func invalidate() {
    Self.lock.lock()
    Self.fixtures[host] = nil
    Self.lock.unlock()
  }
}

private final class SpeechFixtureURLProtocol: URLProtocol, @unchecked Sendable {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let url: URL = request.url, let fixture: SpeechFixture = SpeechFixture.capture(request) else {
      client?.urlProtocol(self, didFailWithError: URLError(.badURL))
      return
    }
    let data: Data = fixture.body
    let fields: [String: String] = ["Content-Type": fixture.contentType, "Content-Length": String(data.count)]
    guard let response: HTTPURLResponse = HTTPURLResponse(url: url, statusCode: fixture.status, httpVersion: "HTTP/1.1", headerFields: fields) else {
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
