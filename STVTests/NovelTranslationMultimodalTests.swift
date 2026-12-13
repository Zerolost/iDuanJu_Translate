import XCTest
@testable import STV
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

func translationFixtureBody(_ request: URLRequest) -> Data? {
  if let body: Data = request.httpBody { return body }
  guard let stream: InputStream = request.httpBodyStream else { return nil }
  stream.open()
  defer { stream.close() }
  var body: Data = Data()
  var buffer: [UInt8] = Array(repeating: 0, count: 8192)
  while true {
    let count: Int = stream.read(&buffer, maxLength: 8192)
    if count == 0 { return body }
    guard count > 0 else { return nil }
    body.append(buffer, count: count)
  }
}

final class NovelTranslationMultimodalTests: XCTestCase {
  private func assertRect(_ actual: NovelTranslationNormalizedRect, _ expected: NovelTranslationNormalizedRect, file: StaticString = #filePath, line: UInt = #line) {
    for (value, target) in zip(actual.array, expected.array) {
      XCTAssertEqual(value, target, accuracy: Double.ulpOfOne, file: file, line: line)
    }
  }
  private let imageData: Data = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
  private final class ProgressCapture: @unchecked Sendable {
    private let lock: NSLock = NSLock()
    private var captured: [String] = []

    var values: [String] {
      lock.lock()
      defer { lock.unlock() }
      return captured
    }

    func append(_ completed: Int, _ total: Int) {
      lock.lock()
      captured.append("\(completed)/\(total)")
      lock.unlock()
    }
  }

  func testImageTranslationUsesAllFourProtocolEncodersAndSSEDecoders() async throws {
    let cases: [(String, String)] = [
      ("openai", "completions"),
      ("openai", "responses"),
      ("anthropic", "completions"),
      ("gemini", "completions")
    ]
    let expectedJSON: String = try jsonString(["rows": [["id": "bubble-1", "source": "Hello!", "text": "你好！", "rect": [0.1, 0.2, 0.3, 0.08]]]])
    for (format, openAIFormat): (String, String) in cases {
      VisionFixtureURLProtocol.reset()
      VisionFixtureURLProtocol.reply = { request in
        let stream: String = Self.sseResponse(expectedJSON, apiFormat: format, requestFormat: openAIFormat)
        return VisionFixtureReply(status: 200, contentType: "text/event-stream", body: Data(stream.utf8))
      }
      let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(
        endpoint: "https://vision.fixture/v1",
        model: "vision-unit-test",
        apiFormat: format,
        openAIRequestFormat: openAIFormat,
        streamResponses: true
      )
      let client: NovelTranslationClient = NovelTranslationClient(config: configuration, key: "fixture-key", session: VisionFixtureURLProtocol.makeSession())
      let result: NovelTranslationVisionResult = try await client.translateMangaPage(
        imageData: imageData,
        mimeType: "image/png",
        sourceLanguage: "English",
        targetLanguage: "zh-Hans",
        mode: .translate,
        prompt: "Keep speech-bubble translations concise."
      )
      XCTAssertEqual(result.rows.count, 1, "\(format)/\(openAIFormat)")
      XCTAssertEqual(result.rows[0].source, "Hello!")
      XCTAssertEqual(result.rows[0].text, "你好！")
      assertRect(result.rows[0].rect, NovelTranslationNormalizedRect(x: 0.1, y: 0.2, width: 0.3, height: 0.08))
      let request: URLRequest = try XCTUnwrap(VisionFixtureURLProtocol.lastRequest)
      XCTAssertEqual(VisionFixtureURLProtocol.requestsSnapshot.count, 1)
      XCTAssertEqual(request.httpMethod, "POST")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "text/event-stream")
      let requestBody: Data = try XCTUnwrap(request.httpBody)
      XCTAssertGreaterThan(requestBody.count, imageData.count)
      let body: [String: Any] = try XCTUnwrap(JSONSerialization.jsonObject(with: requestBody) as? [String: Any])
      switch format {
      case "openai" where openAIFormat == "completions":
        let messages: [[String: Any]] = try XCTUnwrap(body["messages"] as? [[String: Any]])
        let parts: [[String: Any]] = try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
        XCTAssertEqual(parts.first?["text"] as? String, "Identify text regions in this page and return the requested JSON rows.")
        XCTAssertTrue((parts.last?["image_url"] as? [String: Any])?["url"] as? String == "data:image/png;base64,\(imageData.base64EncodedString())")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-key")
      case "openai":
        let input: [[String: Any]] = try XCTUnwrap(body["input"] as? [[String: Any]])
        let parts: [[String: Any]] = try XCTUnwrap(input.first?["content"] as? [[String: Any]])
        XCTAssertEqual(parts.last?["type"] as? String, "input_image")
        XCTAssertEqual(parts.last?["image_url"] as? String, "data:image/png;base64,\(imageData.base64EncodedString())")
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-key")
      case "anthropic":
        let messages: [[String: Any]] = try XCTUnwrap(body["messages"] as? [[String: Any]])
        let parts: [[String: Any]] = try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
        let source: [String: Any] = try XCTUnwrap(parts.last?["source"] as? [String: Any])
        XCTAssertEqual(parts.last?["type"] as? String, "image")
        XCTAssertEqual(source["media_type"] as? String, "image/png")
        XCTAssertEqual(source["data"] as? String, imageData.base64EncodedString())
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "fixture-key")
      default:
        let contents: [[String: Any]] = try XCTUnwrap(body["contents"] as? [[String: Any]])
        let parts: [[String: Any]] = try XCTUnwrap(contents.first?["parts"] as? [[String: Any]])
        let inline: [String: Any] = try XCTUnwrap(parts.last?["inline_data"] as? [String: Any])
        XCTAssertEqual(inline["mime_type"] as? String, "image/png")
        XCTAssertEqual(inline["data"] as? String, imageData.base64EncodedString())
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "fixture-key")
      }
    }
  }

  func testCollaborativePipelineMapsSourceIDsAndRectsThroughTextTranslation() async throws {
    VisionFixtureURLProtocol.reset()
    let visionJSON: String = try jsonString(["rows": [
      ["id": "row-a", "source": "Hello!", "text": "unused", "rect": [0.1, 0.2, 0.2, 0.05]],
      ["id": "row-b", "source": "Goodbye!", "text": "unused", "rect": [0.55, 0.6, 0.2, 0.05]]
    ]])
    let translationJSON: String = try jsonString(["你好！", "再见！"])
    VisionFixtureURLProtocol.reply = { request in
      let format: String = request.url?.host == "vision.fixture" ? "vision" : "translation"
      let payload: String = format == "vision" ? Self.sseResponse(visionJSON, apiFormat: "openai", requestFormat: "completions") : Self.sseResponse(translationJSON, apiFormat: "openai", requestFormat: "completions")
      return VisionFixtureReply(status: 200, contentType: "text/event-stream", body: Data(payload.utf8))
    }
    let visionConfiguration: NovelTranslationConfiguration = NovelTranslationConfiguration(
      endpoint: "https://vision.fixture/v1",
      model: "vision-unit-test",
      apiFormat: "openai",
      streamResponses: true
    )
    let translationConfiguration: NovelTranslationConfiguration = NovelTranslationConfiguration(
      endpoint: "https://translation.fixture/v1",
      model: "text-unit-test",
      apiFormat: "openai",
      streamResponses: true
    )
    let session: URLSession = VisionFixtureURLProtocol.makeSession()
    let visionClient: NovelTranslationClient = NovelTranslationClient(config: visionConfiguration, key: "vision-fixture-key", session: session)
    let translator: NovelTranslationClient = NovelTranslationClient(config: translationConfiguration, key: "text-fixture-key", session: session)
    let progress: ProgressCapture = ProgressCapture()
    let result: NovelTranslationVisionResult = try await visionClient.translateMangaPageCollaboratively(
      imageData: imageData,
      mimeType: "image/png",
      sourceLanguage: "English",
      targetLanguage: "zh-Hans",
      prompt: "Keep names unchanged.",
      context: "A quiet farewell scene.",
      translator: translator,
      progress: { (completed: Int, total: Int) in progress.append(completed, total) }
    )
    XCTAssertEqual(result.rows.map(\.id), ["row-a", "row-b"])
    XCTAssertEqual(result.rows.map(\.source), ["Hello!", "Goodbye!"])
    XCTAssertEqual(result.rows.map(\.text), ["你好！", "再见！"])
    assertRect(result.rows[0].rect, NovelTranslationNormalizedRect(x: 0.1, y: 0.2, width: 0.2, height: 0.05))
    assertRect(result.rows[1].rect, NovelTranslationNormalizedRect(x: 0.55, y: 0.6, width: 0.2, height: 0.05))
    XCTAssertEqual(VisionFixtureURLProtocol.requestsSnapshot.count, 2)
    let requests: [URLRequest] = VisionFixtureURLProtocol.requestsSnapshot
    XCTAssertEqual(requests.filter { $0.url?.host == "vision.fixture" }.count, 1)
    XCTAssertEqual(requests.filter { $0.url?.host == "translation.fixture" }.count, 1)
    let translatedBody: [String: Any] = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(requests.first { $0.url?.host == "translation.fixture" }?.httpBody)) as? [String: Any])
    let translationMessages: [[String: Any]] = try XCTUnwrap(translatedBody["messages"] as? [[String: Any]])
    XCTAssertTrue((translationMessages.first?["content"] as? String)?.contains("A quiet farewell scene.") == true)
    XCTAssertEqual(progress.values, ["0/2", "2/2"])
  }

  func testRecognitionRejectsDuplicateIdentifiers() throws {
    let payload: [String: Any] = ["rows": [
      ["id": "same", "source": "first", "text": "first", "rect": [0.1, 0.1, 0.1, 0.03]],
      ["id": "same", "source": "second", "text": "second", "rect": [0.4, 0.4, 0.1, 0.03]]
    ]]
    let result: NovelTranslationVisionResult = try NovelTranslationVisionResponse.decode(jsonString(payload), mode: .recognize)
    XCTAssertEqual(result.rows.map(\.id), ["same"])
    XCTAssertEqual(result.rows.map(\.source), ["first"])
    XCTAssertEqual(result.quarantinedRowCount, 1)
  }

  func testRecognitionModeReturnsSourceAsTextAndQuarantinesUnsafeRows() throws {
    let payload: [String: Any] = ["rows": [
      ["id": "valid", "source": "OCR text", "text": "ignored translation", "rect": [-0.05, 0.2, 0.2, 0.05]],
      ["id": "overlap", "source": "overlap", "text": "overlap", "rect": [0.1, 0.21, 0.1, 0.03]],
      ["id": "outside", "source": "bad", "text": "bad", "rect": [4.0, 0.2, 0.1, 0.03]],
      ["id": "invalid", "source": "bad", "text": "bad", "rect": [0.2, 0.2, "NaN", 0.03]],
      ["id": "huge", "source": String(repeating: "x", count: NovelTranslationImagePolicy.maximumRowCharacters + 1), "text": "bad", "rect": [0.5, 0.5, 0.1, 0.03]]
    ]]
    let text: String = try jsonString(payload)
    let result: NovelTranslationVisionResult = try NovelTranslationVisionResponse.decode(text, mode: .recognize)
    XCTAssertEqual(result.rows.map(\.source), ["OCR text"])
    XCTAssertEqual(result.rows.map(\.text), ["OCR text"])
    assertRect(result.rows[0].rect, NovelTranslationNormalizedRect(x: 0, y: 0.2, width: 0.15, height: 0.05))
    XCTAssertEqual(result.quarantinedRowCount, 4)
  }

  func testMalformedVisionOutputAndImageInputsFailClosed() throws {
    XCTAssertThrowsError(try NovelTranslationVisionResponse.decode("not json", mode: .translate))
    XCTAssertThrowsError(try NovelTranslationImagePolicy.validatedMIMEType("image/png", data: Data("not an image".utf8)))
    let oversized: Data = Data(repeating: 0, count: NovelTranslationImagePolicy.maximumImageBytes + 1)
    XCTAssertThrowsError(try NovelTranslationImagePolicy.validatedMIMEType("image/png", data: oversized)) { error in
      XCTAssertEqual(error as? NovelTranslationVisionError, .imageTooLarge)
    }
  }

  func testVisionResponseEnforcesRowCountAndAggregateTextLimits() throws {
    let excessiveRows: [[String: Any]] = Array(repeating: ["id": "x", "source": "a", "text": "b", "rect": [0.1, 0.1, 0.1, 0.03]], count: NovelTranslationImagePolicy.maximumRows + 1)
    XCTAssertThrowsError(try NovelTranslationVisionResponse.decode(jsonString(["rows": excessiveRows]), mode: .translate))

    let largeText: String = String(repeating: "x", count: NovelTranslationImagePolicy.maximumRowCharacters)
    let rows: [[String: Any]] = (0..<20).map { index in
      ["id": "row-\(index)", "source": largeText, "text": largeText, "rect": [Double(index % 4) * 0.2, Double(index / 4) * 0.08, 0.1, 0.03]]
    }
    let decoded: NovelTranslationVisionResult = try NovelTranslationVisionResponse.decode(jsonString(["rows": rows]), mode: .translate)
    XCTAssertEqual(decoded.rows.count, 13)
    XCTAssertEqual(decoded.quarantinedRowCount, 7)
    XCTAssertLessThanOrEqual(decoded.rows.reduce(0) { $0 + $1.source.count + $1.text.count }, NovelTranslationImagePolicy.maximumTotalTextCharacters)
  }

  private func jsonString(_ value: Any) throws -> String {
    let data: Data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
    return try XCTUnwrap(String(data: data, encoding: .utf8))
  }

  private static func sseResponse(_ text: String, apiFormat: String, requestFormat: String) -> String {
    switch apiFormat {
    case "openai" where requestFormat == "completions":
      return "data: \(json(["choices": [["index": 0, "delta": ["content": text]]]]))\n\ndata: \(json(["choices": [["index": 0, "delta": [:], "finish_reason": "stop"]]]))\n\ndata: [DONE]\n\n"
    case "openai":
      return "event: response.output_text.delta\ndata: \(json(["type": "response.output_text.delta", "delta": text, "output_index": 0, "content_index": 0]))\n\nevent: response.completed\ndata: \(json(["type": "response.completed", "response": ["status": "completed", "output_text": text]]))\n\n"
    case "anthropic":
      return "event: message_start\ndata: \(json(["type": "message_start", "message": ["id": "fixture", "type": "message", "role": "assistant", "content": [], "model": "unit", "stop_reason": NSNull(), "stop_sequence": NSNull()]]))\n\nevent: content_block_start\ndata: \(json(["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]]))\n\nevent: content_block_delta\ndata: \(json(["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": text]]))\n\nevent: message_delta\ndata: \(json(["type": "message_delta", "delta": ["stop_reason": "end_turn", "stop_sequence": NSNull()]]))\n\nevent: message_stop\ndata: \(json(["type": "message_stop"]))\n\n"
    default:
      return "data: \(json(["candidates": [["index": 0, "content": ["parts": [["text": text]]], "finishReason": "STOP"]]]))\n\n"
    }
  }

  private static func json(_ value: Any) -> String {
    let data: Data = (try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])) ?? Data()
    return String(data: data, encoding: .utf8) ?? "{}"
  }
}

private struct VisionFixtureReply {
  let status: Int
  let contentType: String
  let body: Data
}

private final class VisionFixtureURLProtocol: URLProtocol, @unchecked Sendable {
  private static let lock: NSLock = NSLock()
  private static var handler: ((URLRequest) -> VisionFixtureReply)?
  private static var requestValue: URLRequest?
  private static var requestValues: [URLRequest] = []
  private let stateLock: NSLock = NSLock()
  private var stopped: Bool = false

  static func reset() {
    lock.lock()
    handler = nil
    requestValue = nil
    requestValues = []
    lock.unlock()
  }

  static var reply: ((URLRequest) -> VisionFixtureReply)? {
    get { lock.lock(); defer { lock.unlock() }; return handler }
    set { lock.lock(); handler = newValue; lock.unlock() }
  }

  static var lastRequest: URLRequest? {
    lock.lock()
    defer { lock.unlock() }
    return requestValue
  }

  static var requestsSnapshot: [URLRequest] {
    lock.lock()
    defer { lock.unlock() }
    return requestValues
  }

  static func makeSession() -> URLSession {
    let configuration: URLSessionConfiguration = .ephemeral
    configuration.protocolClasses = [VisionFixtureURLProtocol.self]
    return URLSession(configuration: configuration)
  }

  override class func canInit(with request: URLRequest) -> Bool {
    ["vision.fixture", "translation.fixture"].contains(request.url?.host ?? "")
  }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let url: URL = request.url else { client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return }
    var captured: URLRequest = request
    captured.httpBody = translationFixtureBody(request)
    Self.lock.lock()
    Self.requestValue = captured
    Self.requestValues.append(captured)
    let callback: ((URLRequest) -> VisionFixtureReply)? = Self.handler
    Self.lock.unlock()
    guard let result: VisionFixtureReply = callback?(captured),
          let response: HTTPURLResponse = HTTPURLResponse(url: url, statusCode: result.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": result.contentType]) else {
      client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
      return
    }
    DispatchQueue.global().async { [self] in
      stateLock.lock()
      let cancelled: Bool = stopped
      stateLock.unlock()
      guard !cancelled else { return }
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: result.body)
      client?.urlProtocolDidFinishLoading(self)
    }
  }

  override func stopLoading() {
    stateLock.lock()
    stopped = true
    stateLock.unlock()
  }
}
