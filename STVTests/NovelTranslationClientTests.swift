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
