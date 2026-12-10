import XCTest
@testable import STV

final class NovelTranslationClientTests: XCTestCase {
  func testLegacyConfigurationDecodesAsCompletionsAndCreatesModelProfile() throws {
    let data = Data(#"{"providerName":"OpenAI","endpoint":"https://example.com/v1","model":"gpt-4o-mini","apiFormat":"openai"}"#.utf8)
    let configuration = try JSONDecoder().decode(NovelTranslationConfiguration.self, from: data)
    XCTAssertEqual(configuration.normalizedOpenAIRequestFormat, .completions)
    XCTAssertEqual(configuration.models.map(\.modelID), ["gpt-4o-mini"])
    XCTAssertEqual(configuration.activeModelProfile?.displayName, "gpt-4o-mini")
  }

  func testCompletionsRequestUsesMessagesAndActiveModelLimits() throws {
    let profile = NovelTranslationModelProfile(modelID: "gpt-6-test", contextWindow: 64000, maxOutputTokens: 1800, supportsReasoning: true)
    let configuration = NovelTranslationConfiguration(model: profile.modelID, apiFormat: "openai", openAIRequestFormat: "completions", models: [profile], thinkingLevel: "high")
    let request = try NovelTranslationClient(config: configuration, key: "test-key").makeRequest(prompt: "system", input: "chapter")
    XCTAssertEqual(request.url?.path, "/v1/chat/completions")
    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
    let body = try XCTUnwrap(request.httpBody)
    let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    XCTAssertEqual(payload["model"] as? String, "gpt-6-test")
    XCTAssertEqual(payload["max_completion_tokens"] as? Int, 1800)
    XCTAssertEqual(payload["reasoning_effort"] as? String, "high")
    XCTAssertEqual((payload["messages"] as? [[String: Any]])?.count, 2)
  }

  func testResponsesRequestAndOutputParsing() throws {
    let profile = NovelTranslationModelProfile(modelID: "gpt-6-test", maxOutputTokens: 2400, supportsReasoning: true)
    let configuration = NovelTranslationConfiguration(model: profile.modelID, apiFormat: "openai", openAIRequestFormat: "responses", models: [profile], thinkingLevel: "medium")
    let client = NovelTranslationClient(config: configuration, key: "test-key")
    let request = try client.makeRequest(prompt: "system", input: "chapter")
    XCTAssertEqual(request.url?.path, "/v1/responses")
    let body = try XCTUnwrap(request.httpBody)
    let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    XCTAssertEqual(payload["instructions"] as? String, "system")
    XCTAssertEqual(payload["input"] as? String, "chapter")
    XCTAssertEqual(payload["max_output_tokens"] as? Int, 2400)
    XCTAssertEqual((payload["reasoning"] as? [String: Any])?["effort"] as? String, "medium")
    XCTAssertEqual(payload["store"] as? Bool, false)
    XCTAssertNil(payload["previous_response_id"])
    XCTAssertNil(payload["conversation"])
    let response = Data(#"{"status":"completed","output_text":"译文"}"#.utf8)
    XCTAssertEqual(try client.responseText(response), "译文")
  }

  func testResponsesNestedOutputAndTruncation() throws {
    let configuration = NovelTranslationConfiguration(apiFormat: "openai", openAIRequestFormat: "responses")
    let client = NovelTranslationClient(config: configuration, key: "test-key")
    let response = Data(#"{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"第一段"},{"type":"output_text","text":"第二段"}]}]}"#.utf8)
    XCTAssertEqual(try client.responseText(response), "第一段第二段")
    let truncated = Data(#"{"status":"incomplete","incomplete_details":{"reason":"max_output_tokens"},"output_text":"部分译文"}"#.utf8)
    XCTAssertThrowsError(try client.responseText(truncated))
  }

  func testModelCatalogRequestAndSelectionParsing() throws {
    let configuration = NovelTranslationConfiguration(endpoint: "https://example.com/openai/v1", apiFormat: "openai")
    let request = try NovelTranslationClient(config: configuration, key: "test-key").makeModelCatalogRequest()
    XCTAssertEqual(request.httpMethod, "GET")
    XCTAssertEqual(request.url?.path, "/openai/v1/models")
    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
    let data = Data(#"{"data":[{"id":"z-model"},{"id":"a-model","name":"Alpha"},{"id":"a-model"},{"id":""}]}"#.utf8)
    let entries = try NovelTranslationClient.decodeModelCatalog(data)
    XCTAssertEqual(entries.map(\.modelID), ["a-model", "z-model"])
    XCTAssertEqual(entries.first?.displayName, "Alpha")
  }

  func testEachBookRequestHasOnlyItsOwnInputAndNoConversationHistory() throws {
    let configuration = NovelTranslationConfiguration(apiFormat: "openai", openAIRequestFormat: "responses")
    let client = NovelTranslationClient(config: configuration, key: "test-key")
    let first = try client.makeRequest(prompt: "book one", input: "novel one chapter")
    let second = try client.makeRequest(prompt: "book two", input: "novel two chapter")
    for request in [first, second] {
      let body = try XCTUnwrap(request.httpBody)
      let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
      XCTAssertNil(payload["previous_response_id"])
      XCTAssertNil(payload["conversation"])
    }
    let firstBody = try XCTUnwrap(first.httpBody)
    let secondBody = try XCTUnwrap(second.httpBody)
    XCTAssertEqual((try JSONSerialization.jsonObject(with: firstBody) as? [String: Any])?["input"] as? String, "novel one chapter")
    XCTAssertEqual((try JSONSerialization.jsonObject(with: secondBody) as? [String: Any])?["input"] as? String, "novel two chapter")
  }

  func testContextWindowAdjustsChapterBatchSize() {
    let lines = [String(repeating: "字", count: 2400)]
    let defaultBatches = NovelTranslationText.batches(lines, keepingTitle: nil)
    let widerBatches = NovelTranslationText.batches(lines, keepingTitle: nil, characterLimit: 3000)
    XCTAssertEqual(defaultBatches.count, 2)
    XCTAssertEqual(widerBatches.count, 1)
  }

  func testResponsesNullErrorAndFailureStatuses() throws {
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(openAIRequestFormat: "responses")
    let client: NovelTranslationClient = NovelTranslationClient(config: configuration, key: "test-key")
    let completed: Data = Data(#"{"status":"completed","error":null,"incomplete_details":null,"output_text":"完整译文"}"#.utf8)
    XCTAssertEqual(try client.responseText(completed), "完整译文")
    for status: String in ["failed", "cancelled", "queued", "in_progress", "incomplete"] {
      let payload: Data = try JSONSerialization.data(withJSONObject: ["status": status, "output_text": "部分译文"])
      XCTAssertThrowsError(try client.responseText(payload))
    }
  }

  func testAnthropicAndGeminiCatalogRequestsAndDefaults() throws {
    let anthropic: NovelTranslationConfiguration = NovelTranslationConfiguration(endpoint: "https://example.com/v1/messages", apiFormat: "anthropic")
    let anthropicRequest: URLRequest = try NovelTranslationClient(config: anthropic, key: "test-anthropic").makeModelCatalogRequest()
    XCTAssertEqual(anthropicRequest.url?.path, "/v1/models")
    XCTAssertEqual(anthropicRequest.value(forHTTPHeaderField: "x-api-key"), "test-anthropic")
    XCTAssertEqual(anthropicRequest.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
    let gemini: NovelTranslationConfiguration = NovelTranslationConfiguration(endpoint: "https://example.com/v1beta", apiFormat: "gemini")
    let geminiRequest: URLRequest = try NovelTranslationClient(config: gemini, key: "test-gemini").makeModelCatalogRequest()
    XCTAssertEqual(geminiRequest.url?.path, "/v1beta/models")
    XCTAssertEqual(geminiRequest.value(forHTTPHeaderField: "x-goog-api-key"), "test-gemini")
    let data: Data = Data(#"{"models":[{"name":"models/gemini-test","displayName":"Gemini Test","inputTokenLimit":32000,"outputTokenLimit":4000}]}"#.utf8)
    let model: NovelTranslationModelCatalogEntry = try XCTUnwrap(NovelTranslationClient.decodeModelCatalog(data).first)
    XCTAssertEqual(model.modelID, "gemini-test")
    XCTAssertEqual(model.displayName, "Gemini Test")
    XCTAssertEqual(model.contextWindow, 32000)
    XCTAssertEqual(model.maxOutputTokens, 4000)
  }

  func testReasoningAutoOmitsEmptyEffort() throws {
    let profile: NovelTranslationModelProfile = NovelTranslationModelProfile(modelID: "reasoner-test", supportsReasoning: true)
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: profile.modelID, openAIRequestFormat: "responses", models: [profile])
    let request: URLRequest = try NovelTranslationClient(config: configuration, key: "test-key").makeRequest(prompt: "translate", input: "sample")
    let body: Data = try XCTUnwrap(request.httpBody)
    let payload: [String: Any] = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    XCTAssertNil(payload["reasoning"])
    XCTAssertNil(payload["reasoning_effort"])
  }

}

final class MockReply {
  let status: Int
  let body: Data
  let delay: TimeInterval

  init(_ status: Int, _ body: Data, _ delay: TimeInterval = 0) {
    self.status = status
    self.body = body
    self.delay = delay
  }
}

final class MockURLProtocol: URLProtocol {
  static let lock: NSLock = NSLock()
  static var responder: ((String) -> MockReply)?
  static var bodies: [String] = []
  static var inFlight: Int = 0
  static var maxInFlight: Int = 0

  static func reset() {
    lock.lock()
    responder = nil
    bodies = []
    inFlight = 0
    maxInFlight = 0
    lock.unlock()
  }

  static func makeSession() -> URLSession {
    let configuration: URLSessionConfiguration = .ephemeral
    configuration.protocolClasses = [MockURLProtocol.self]
    configuration.httpMaximumConnectionsPerHost = 6
    return URLSession(configuration: configuration)
  }

  static func snapshotBodies() -> [String] {
    lock.lock()
    let copy: [String] = bodies
    lock.unlock()
    return copy
  }

  static func snapshotMaxInFlight() -> Int {
    lock.lock()
    let value: Int = maxInFlight
    lock.unlock()
    return value
  }

  static func newsCount() -> Int {
    lock.lock()
    let value: Int = bodies.count
    lock.unlock()
    return value
  }

  private let stopLock: NSLock = NSLock()
  private var stopped: Bool = false

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    let text: String = MockURLProtocol.bodyText(request)
    MockURLProtocol.lock.lock()
    MockURLProtocol.bodies.append(text)
    MockURLProtocol.inFlight += 1
    MockURLProtocol.maxInFlight = max(MockURLProtocol.maxInFlight, MockURLProtocol.inFlight)
    let responder: ((String) -> MockReply)? = MockURLProtocol.responder
    MockURLProtocol.lock.unlock()
    let reply: MockReply = responder?(text) ?? MockReply(500, Data())
    let url: URL = request.url ?? URL(string: "http://127.0.0.1/")!
    DispatchQueue.global().asyncAfter(deadline: .now() + reply.delay) {
      MockURLProtocol.lock.lock()
      MockURLProtocol.inFlight -= 1
      MockURLProtocol.lock.unlock()
      self.stopLock.lock()
      let cancelled: Bool = self.stopped
      self.stopLock.unlock()
      guard !cancelled else { return }
      let response: HTTPURLResponse = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
      self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      self.client?.urlProtocol(self, didLoad: reply.body)
      self.client?.urlProtocolDidFinishLoading(self)
    }
  }

  override func stopLoading() {
    stopLock.lock()
    stopped = true
    stopLock.unlock()
  }

  private static func bodyText(_ request: URLRequest) -> String {
    if let body: Data = request.httpBody, let text: String = String(data: body, encoding: .utf8) { return text }
    guard let stream: InputStream = request.httpBodyStream else { return "" }
    stream.open()
    var data: Data = Data()
    var buffer: [UInt8] = Array(repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
      let read: Int = stream.read(&buffer, maxLength: buffer.count)
      if read <= 0 { break }
      data.append(buffer, count: read)
    }
    stream.close()
    return String(data: data, encoding: .utf8) ?? ""
  }
}

extension NovelTranslationClientTests {
  private func mockClient(_ configuration: NovelTranslationConfiguration) -> NovelTranslationClient {
    NovelTranslationClient(config: configuration, key: "test-key", session: MockURLProtocol.makeSession())
  }

  private func chatBody(_ content: String) -> Data {
    let payload: [String: Any] = ["choices": [["message": ["content": content], "finish_reason": "stop"]]]
    return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
  }

  private func responsesBody(_ content: String) -> Data {
    let payload: [String: Any] = ["status": "completed", "output_text": content]
    return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
  }

  private func geminiTextBody(_ content: String) -> Data {
    let payload: [String: Any] = ["candidates": [["content": ["parts": [["text": content]]], "finishReason": "STOP"]]]
    return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
  }

  private func arrayReply(_ rows: [String]) -> String {
    guard let data: Data = try? JSONEncoder().encode(rows), let text: String = String(data: data, encoding: .utf8) else { return "[]" }
    return text
  }

  private func requestInputRows(_ bodyText: String) -> [String] {
    guard let root: [String: Any] = (try? JSONSerialization.jsonObject(with: Data(bodyText.utf8))) as? [String: Any] else { return [] }
    if let input: String = root["input"] as? String, let rows: [String] = try? JSONDecoder().decode([String].self, from: Data(input.utf8)) {
      return rows
    }
    if let messages: [[String: Any]] = root["messages"] as? [[String: Any]], let content: String = messages.last?["content"] as? String, let rows: [String] = try? JSONDecoder().decode([String].self, from: Data(content.utf8)) {
      return rows
    }
    return []
  }

  private func quickCheck(_ result: NovelTranslationQuickTestResult, _ id: String) -> NovelTranslationQuickTestCheck {
    result.checks.first { (check: NovelTranslationQuickTestCheck) -> Bool in check.id == id } ?? NovelTranslationQuickTestCheck(id: "missing", title: "missing", status: .failed, detail: "missing")
  }

  func testHTTPEndpointIsAcceptedAndTokenHeaderUnchanged() throws {
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(endpoint: "http://example.com/openai/v1", apiFormat: "openai")
    let request: URLRequest = try NovelTranslationClient(config: configuration, key: "plain-key").makeRequest(prompt: "system", input: "sample")
    XCTAssertEqual(request.url?.absoluteString, "http://example.com/openai/v1/chat/completions")
    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer plain-key")
    let custom: URLRequest = try NovelTranslationClient(config: configuration, key: "plain-key", authorizationHeader: "Token abc").makeRequest(prompt: "system", input: "sample")
    XCTAssertEqual(custom.value(forHTTPHeaderField: "Authorization"), "Token abc")
    let catalog: URLRequest = try NovelTranslationClient(config: configuration, key: "plain-key").makeModelCatalogRequest()
    XCTAssertEqual(catalog.url?.absoluteString, "http://example.com/openai/v1/models")
  }

  func testEndpointRejectsCredentialsQueryFragmentAndForeignSchemes() throws {
    let client: NovelTranslationClient = NovelTranslationClient(config: NovelTranslationConfiguration(), key: "test-key")
    let rejected: [String] = [
      "https://user:pass@example.com/v1",
      "https://example.com/v1?key=1",
      "https://example.com/v1#frag",
      "ftp://example.com/v1",
      "https:///v1"
    ]
    for endpoint: String in rejected {
      var configuration: NovelTranslationConfiguration = client.config
      configuration.endpoint = endpoint
      XCTAssertThrowsError(try NovelTranslationClient(config: configuration, key: "test-key").makeRequest(prompt: "system", input: "sample"))
      XCTAssertThrowsError(try NovelTranslationClient(config: configuration, key: "test-key").makeModelCatalogRequest())
    }
    var empty: NovelTranslationConfiguration = client.config
    empty.model = "  "
    XCTAssertThrowsError(try NovelTranslationClient(config: empty, key: "test-key").makeRequest(prompt: "system", input: "sample"))
  }

  func testQuickTestPassesRequiredChecksAndLeavesLimitsUntested() async throws {
    MockURLProtocol.reset()
    MockURLProtocol.responder = { (body: String) -> MockReply in
      if body.contains("red cat") { return MockReply(200, self.chatBody(self.arrayReply(["红猫在睡觉。", "谢谢您，老师。"]))) }
      if body.contains("BANANA") { return MockReply(200, self.chatBody(self.arrayReply(["IDJ_7B_OK"]))) }
      return MockReply(200, self.chatBody(self.arrayReply(["未预期"])))
    }
    let profile: NovelTranslationModelProfile = NovelTranslationModelProfile(modelID: "gpt-6-test")
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: profile.modelID, models: [profile])
    let result: NovelTranslationQuickTestResult = try await mockClient(configuration).quickTest()
    XCTAssertTrue(result.passed)
    XCTAssertEqual(quickCheck(result, "endpoint").status, NovelTranslationQuickTestStatus.passed)
    XCTAssertEqual(quickCheck(result, "protocol").status, NovelTranslationQuickTestStatus.passed)
    XCTAssertEqual(quickCheck(result, "translation").status, NovelTranslationQuickTestStatus.passed)
    XCTAssertEqual(quickCheck(result, "instructions").status, NovelTranslationQuickTestStatus.passed)
    XCTAssertEqual(quickCheck(result, "contextLimit").status, NovelTranslationQuickTestStatus.notTested)
    XCTAssertEqual(quickCheck(result, "outputLimit").status, NovelTranslationQuickTestStatus.notTested)
    XCTAssertEqual(quickCheck(result, "imageInput").status, NovelTranslationQuickTestStatus.unsupported)
    XCTAssertEqual(MockURLProtocol.newsCount(), 2)
  }

  func testQuickTestReportsProtocolFailureWithoutClaimingTranslation() async throws {
    MockURLProtocol.reset()
    MockURLProtocol.responder = { (_: String) -> MockReply in MockReply(200, self.chatBody("Sure, here is your text.")) }
    let profile: NovelTranslationModelProfile = NovelTranslationModelProfile(modelID: "gpt-6-test")
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: profile.modelID, models: [profile])
    let result: NovelTranslationQuickTestResult = try await mockClient(configuration).quickTest()
    XCTAssertFalse(result.passed)
    XCTAssertEqual(quickCheck(result, "endpoint").status, NovelTranslationQuickTestStatus.passed)
    XCTAssertEqual(quickCheck(result, "protocol").status, NovelTranslationQuickTestStatus.failed)
    XCTAssertEqual(quickCheck(result, "translation").status, NovelTranslationQuickTestStatus.notTested)
  }

  func testQuickTestEndpointFailureSkipsFurtherRequests() async throws {
    MockURLProtocol.reset()
    MockURLProtocol.responder = { (_: String) -> MockReply in MockReply(401, self.chatBody("unauthorized")) }
    let profile: NovelTranslationModelProfile = NovelTranslationModelProfile(modelID: "gpt-6-test", supportsImageInput: true)
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: profile.modelID, models: [profile])
    let result: NovelTranslationQuickTestResult = try await mockClient(configuration).quickTest()
    XCTAssertFalse(result.passed)
    XCTAssertEqual(quickCheck(result, "endpoint").status, NovelTranslationQuickTestStatus.failed)
    XCTAssertTrue(quickCheck(result, "endpoint").detail.contains("401"))
    XCTAssertEqual(quickCheck(result, "protocol").status, NovelTranslationQuickTestStatus.notTested)
    XCTAssertEqual(quickCheck(result, "translation").status, NovelTranslationQuickTestStatus.notTested)
    XCTAssertEqual(quickCheck(result, "instructions").status, NovelTranslationQuickTestStatus.notTested)
    XCTAssertEqual(quickCheck(result, "imageInput").status, NovelTranslationQuickTestStatus.notTested)
    XCTAssertEqual(MockURLProtocol.newsCount(), 1)
  }

  func testQuickTestImageInputCarriesRealFixtureBytesAndVerifiesColor() async throws {
    MockURLProtocol.reset()
    MockURLProtocol.responder = { (body: String) -> MockReply in
      if body.contains("red cat") { return MockReply(200, self.chatBody(self.arrayReply(["红猫在睡觉。", "谢谢您，老师。"]))) }
      if body.contains("BANANA") { return MockReply(200, self.chatBody(self.arrayReply(["IDJ_7B_OK"]))) }
      if body.contains("solid color square") { return MockReply(200, self.chatBody("RED")) }
      return MockReply(200, self.chatBody(self.arrayReply(["未预期"])))
    }
    let profile: NovelTranslationModelProfile = NovelTranslationModelProfile(modelID: "gpt-6-test", supportsImageInput: true)
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: profile.modelID, models: [profile])
    let result: NovelTranslationQuickTestResult = try await mockClient(configuration).quickTest()
    XCTAssertEqual(quickCheck(result, "imageInput").status, NovelTranslationQuickTestStatus.passed)
    let bodies: [String] = MockURLProtocol.snapshotBodies()
    XCTAssertTrue(bodies.contains { (body: String) -> Bool in body.contains("iVBORw0KGgo") && body.contains("image_url") })
  }

  func testQuickTestPDFInputOnlyWhereWireProtocolCarriesIt() async throws {
    MockURLProtocol.reset()
    MockURLProtocol.responder = { (body: String) -> MockReply in
      if body.contains("red cat") { return MockReply(200, self.chatBody(self.arrayReply(["红猫在睡觉。", "谢谢您，老师。"]))) }
      if body.contains("BANANA") { return MockReply(200, self.chatBody(self.arrayReply(["IDJ_7B_OK"]))) }
      if body.contains("marker word") { return MockReply(200, self.chatBody("IDJ_PDF_7B")) }
      return MockReply(200, self.chatBody(self.arrayReply(["未预期"])))
    }
    let profile: NovelTranslationModelProfile = NovelTranslationModelProfile(modelID: "gpt-6-test", supportsPDFInput: true)
    let completions: NovelTranslationConfiguration = NovelTranslationConfiguration(model: profile.modelID, models: [profile])
    let completionsResult: NovelTranslationQuickTestResult = try await mockClient(completions).quickTest()
    XCTAssertEqual(quickCheck(completionsResult, "pdfInput").status, NovelTranslationQuickTestStatus.unsupported)
    XCTAssertTrue(completionsResult.passed)
    XCTAssertFalse(MockURLProtocol.snapshotBodies().contains { (body: String) -> Bool in body.contains("JVBERi0") })

    MockURLProtocol.reset()
    MockURLProtocol.responder = { (body: String) -> MockReply in
      if body.contains("red cat") { return MockReply(200, self.responsesBody(self.arrayReply(["红猫在睡觉。", "谢谢您，老师。"]))) }
      if body.contains("BANANA") { return MockReply(200, self.responsesBody(self.arrayReply(["IDJ_7B_OK"]))) }
      if body.contains("marker word") { return MockReply(200, self.responsesBody("IDJ_PDF_7B")) }
      return MockReply(200, self.responsesBody(self.arrayReply(["未预期"])))
    }
    let responses: NovelTranslationConfiguration = NovelTranslationConfiguration(model: profile.modelID, openAIRequestFormat: "responses", models: [profile])
    let responsesResult: NovelTranslationQuickTestResult = try await mockClient(responses).quickTest()
    XCTAssertEqual(quickCheck(responsesResult, "pdfInput").status, NovelTranslationQuickTestStatus.passed)
    XCTAssertTrue(MockURLProtocol.snapshotBodies().contains { (body: String) -> Bool in body.contains("input_file") && body.contains("JVBERi0") })
  }

  func testQuickTestImageOutputRequiresRealImageBytes() async throws {
    MockURLProtocol.reset()
    let png: String = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
    MockURLProtocol.responder = { (body: String) -> MockReply in
      if body.contains("red cat") { return MockReply(200, self.geminiTextBody(self.arrayReply(["红猫在睡觉。", "谢谢您，老师。"]))) }
      if body.contains("BANANA") { return MockReply(200, self.geminiTextBody(self.arrayReply(["IDJ_7B_OK"]))) }
      if body.contains("solid red square image") {
        let payload: [String: Any] = ["candidates": [["content": ["parts": [["inlineData": ["mimeType": "image/png", "data": png]]]]]]]
        return MockReply(200, (try? JSONSerialization.data(withJSONObject: payload)) ?? Data())
      }
      return MockReply(200, self.geminiTextBody("抱歉"))
    }
    let profile: NovelTranslationModelProfile = NovelTranslationModelProfile(modelID: "gemini-image-test", supportsImageOutput: true)
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: profile.modelID, apiFormat: "gemini", models: [profile])
    let passed: NovelTranslationQuickTestResult = try await mockClient(configuration).quickTest()
    XCTAssertEqual(quickCheck(passed, "imageOutput").status, NovelTranslationQuickTestStatus.passed)
    XCTAssertEqual(passed.checks.filter { (check: NovelTranslationQuickTestCheck) -> Bool in check.status == .passed }.count, 5)

    MockURLProtocol.reset()
    MockURLProtocol.responder = { (body: String) -> MockReply in
      if body.contains("red cat") { return MockReply(200, self.geminiTextBody(self.arrayReply(["红猫在睡觉。", "谢谢您，老师。"]))) }
      if body.contains("BANANA") { return MockReply(200, self.geminiTextBody(self.arrayReply(["IDJ_7B_OK"]))) }
      if body.contains("solid red square image") { return MockReply(200, self.geminiTextBody("RED")) }
      return MockReply(200, self.geminiTextBody("抱歉"))
    }
    let textOnly: NovelTranslationQuickTestResult = try await mockClient(configuration).quickTest()
    XCTAssertEqual(quickCheck(textOnly, "imageOutput").status, NovelTranslationQuickTestStatus.failed)
  }

  func testQuickTestNeverPassesAudioVideoOrUnsupportedOutput() async throws {
    MockURLProtocol.reset()
    MockURLProtocol.responder = { (body: String) -> MockReply in
      if body.contains("red cat") { return MockReply(200, self.chatBody(self.arrayReply(["红猫在睡觉。", "谢谢您，老师。"]))) }
      if body.contains("BANANA") { return MockReply(200, self.chatBody(self.arrayReply(["IDJ_7B_OK"]))) }
      return MockReply(200, self.chatBody(self.arrayReply(["未预期"])))
    }
    let profile: NovelTranslationModelProfile = NovelTranslationModelProfile(modelID: "gpt-6-test", supportsAudioInput: true, supportsVideoInput: true, supportsImageOutput: true, supportsAudioOutput: true)
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: profile.modelID, models: [profile])
    let result: NovelTranslationQuickTestResult = try await mockClient(configuration).quickTest()
    for id: String in ["audioInput", "videoInput", "audioOutput"] {
      XCTAssertEqual(quickCheck(result, id).status, NovelTranslationQuickTestStatus.notTested)
    }
    XCTAssertEqual(quickCheck(result, "imageOutput").status, NovelTranslationQuickTestStatus.unsupported)
    XCTAssertEqual(result.checks.filter { (check: NovelTranslationQuickTestCheck) -> Bool in check.status == .passed }.count, 4)
  }

  func testChapterProgressIsMonotonicAndRowsKeepSourceOrder() async throws {
    MockURLProtocol.reset()
    MockURLProtocol.responder = { (body: String) -> MockReply in
      let rows: [String] = self.requestInputRows(body)
      let translated: [String] = rows.map { (row: String) -> String in "译:" + row }
      return MockReply(200, self.chatBody(self.arrayReply(translated)))
    }
    let profile: NovelTranslationModelProfile = NovelTranslationModelProfile(modelID: "gpt-6-test", contextWindow: 3000, maxOutputTokens: 1500)
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: profile.modelID, models: [profile])
    let client: NovelTranslationClient = mockClient(configuration)
    let lines: [String] = (0..<5).map { (index: Int) -> String in "第\(index)段" + String(repeating: "文", count: 210) }
    let source: String = lines.joined(separator: "\n")
    let lock: NSLock = NSLock()
    var samples: [(Int, Int)] = []
    var offMain: Bool = false
    let translated: String = try await client.chapter(source, title: "", progress: { (completed: Int, total: Int) -> Void in
      lock.lock()
      samples.append((completed, total))
      offMain = offMain || !Thread.isMainThread
      lock.unlock()
    })
    let rows: [String] = translated.components(separatedBy: "\n")
    XCTAssertEqual(rows.count, lines.count)
    XCTAssertEqual(rows, lines.map { (line: String) -> String in "译:" + line })
    XCTAssertTrue(offMain)
    lock.lock()
    let captured: [(Int, Int)] = samples
    lock.unlock()
    XCTAssertEqual(captured.first?.0, 0)
    XCTAssertEqual(captured.first?.1, 5)
    XCTAssertEqual(captured.last?.0, 5)
    XCTAssertEqual(captured.last?.1, 5)
    var previous: Int = -1
    for (completed, total): (Int, Int) in captured {
      XCTAssertEqual(total, 5)
      XCTAssertTrue(completed >= previous)
      previous = completed
    }
  }

  func testTranslateRowsEmptyInputIssuesNoRequestAndReportsZero() async throws {
    MockURLProtocol.reset()
    MockURLProtocol.responder = { (_: String) -> MockReply in MockReply(200, self.chatBody(self.arrayReply(["x"]))) }
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: "gpt-6-test")
    let client: NovelTranslationClient = mockClient(configuration)
    let lock: NSLock = NSLock()
    var samples: [(Int, Int)] = []
    let rows: [String] = try await client.translateRows(["", "  \n"], context: "", progress: { (completed: Int, total: Int) -> Void in
      lock.lock()
      samples.append((completed, total))
      lock.unlock()
    })
    XCTAssertEqual(rows, ["", "  \n"])
    XCTAssertEqual(MockURLProtocol.newsCount(), 0)
    lock.lock()
    let captured: [(Int, Int)] = samples
    lock.unlock()
    XCTAssertEqual(captured.count, 1)
    XCTAssertEqual(captured.first?.0, 0)
    XCTAssertEqual(captured.first?.1, 0)
  }

  func testChapterBoundsInFlightRequestsToThree() async throws {
    MockURLProtocol.reset()
    MockURLProtocol.responder = { (body: String) -> MockReply in
      let rows: [String] = self.requestInputRows(body)
      let translated: [String] = rows.map { (row: String) -> String in "译:" + row }
      return MockReply(200, self.chatBody(self.arrayReply(translated)), 0.2)
    }
    let profile: NovelTranslationModelProfile = NovelTranslationModelProfile(modelID: "gpt-6-test", contextWindow: 3000, maxOutputTokens: 1500)
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: profile.modelID, models: [profile])
    let client: NovelTranslationClient = mockClient(configuration)
    let lines: [String] = (0..<10).map { (index: Int) -> String in "第\(index)段" + String(repeating: "文", count: 240) }
    _ = try await client.chapter(lines.joined(separator: "\n"), title: "")
    let peak: Int = MockURLProtocol.snapshotMaxInFlight()
    XCTAssertTrue(peak <= 3)
    XCTAssertTrue(peak >= 2)
  }

  func testChapterCancellationThrowsCancellationError() async throws {
    MockURLProtocol.reset()
    MockURLProtocol.responder = { (body: String) -> MockReply in
      let rows: [String] = self.requestInputRows(body)
      let translated: [String] = rows.map { (row: String) -> String in "译:" + row }
      return MockReply(200, self.chatBody(self.arrayReply(translated)), 0.4)
    }
    let profile: NovelTranslationModelProfile = NovelTranslationModelProfile(modelID: "gpt-6-test", contextWindow: 3000, maxOutputTokens: 1500)
    let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(model: profile.modelID, models: [profile])
    let client: NovelTranslationClient = mockClient(configuration)
    let lines: [String] = (0..<8).map { (index: Int) -> String in "第\(index)段" + String(repeating: "文", count: 240) }
    let task: Task<String, Error> = Task { try await client.chapter(lines.joined(separator: "\n"), title: "") }
    try await Task.sleep(nanoseconds: 120_000_000)
    task.cancel()
    do {
      _ = try await task.value
      XCTAssertTrue(false)
    } catch {
      let cancellation: Bool = error is CancellationError || (error as? URLError)?.code == URLError.cancelled
      XCTAssertTrue(cancellation)
    }
  }
}
