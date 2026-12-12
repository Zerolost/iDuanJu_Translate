import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import STV

final class NovelTranslationStreamingTests: XCTestCase {
  func testStreamingDefaultAndLegacyCodableRoundTrip() throws {
    XCTAssertTrue(NovelTranslationConfiguration().streamResponses)
    let legacy: Data = Data(#"{"model":"legacy","apiFormat":"openai"}"#.utf8)
    let migrated: NovelTranslationConfiguration = try JSONDecoder().decode(NovelTranslationConfiguration.self, from: legacy)
    XCTAssertTrue(migrated.streamResponses)
    for enabled: Bool in [true, false] {
      let configuration: NovelTranslationConfiguration = NovelTranslationConfiguration(streamResponses: enabled)
      let encoded: Data = try JSONEncoder().encode(configuration)
      let root: [String: Any] = try object(encoded)
      XCTAssertEqual(root["streamResponses"] as? Bool, enabled)
      XCTAssertEqual(try JSONDecoder().decode(NovelTranslationConfiguration.self, from: encoded), configuration)
      let explicit: Data = Data("{\"streamResponses\":\(enabled)}".utf8)
      XCTAssertEqual(try JSONDecoder().decode(NovelTranslationConfiguration.self, from: explicit).streamResponses, enabled)
    }
  }

  func testStreamingRequestsForEveryProtocolAndSwitchPreserveCredentialHeaders() throws {
    for configuration: NovelTranslationConfiguration in configurations() {
      for enabled: Bool in [true, false] {
        var config: NovelTranslationConfiguration = configuration
        config.streamResponses = enabled
        let client: NovelTranslationClient = NovelTranslationClient(config: config, key: "fixture-key", authorizationHeader: "Bearer fixture-override")
        let request: URLRequest = try client.makeRequest(prompt: "instruction", input: "source")
        let payload: [String: Any] = try object(XCTUnwrap(request.httpBody))
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-override")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept")?.contains("text/event-stream") == true, enabled)
        XCTAssertFalse(request.url?.absoluteString.contains("fixture-key") == true)
        XCTAssertFalse(request.url?.absoluteString.contains("fixture-override") == true)
        if config.normalizedFormat == .gemini {
          XCTAssertNil(payload["stream"])
          XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "fixture-key")
          XCTAssertEqual(request.url?.path, "/v1beta/models/unit-test:" + (enabled ? "streamGenerateContent" : "generateContent"))
          let query: [URLQueryItem] = URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
          XCTAssertEqual(query, enabled ? [URLQueryItem(name: "alt", value: "sse")] : [])
        } else {
          XCTAssertEqual(payload["stream"] as? Bool, enabled)
          XCTAssertNil(request.url?.query)
        }
        let ordinary: URLRequest = try NovelTranslationClient(config: config, key: "fixture-key").makeRequest(prompt: "instruction", input: "source")
        if config.normalizedFormat == .anthropic {
          XCTAssertEqual(ordinary.value(forHTTPHeaderField: "x-api-key"), "fixture-key")
          XCTAssertEqual(ordinary.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
        } else if config.normalizedFormat == .openai {
          XCTAssertEqual(ordinary.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-key")
        }
      }
    }
    for suffix: String in [":generateContent", ":streamGenerateContent"] {
      for enabled: Bool in [true, false] {
        let config: NovelTranslationConfiguration = NovelTranslationConfiguration(endpoint: "https://streaming.invalid/v1beta/models/unit-test" + suffix, model: "unit-test", apiFormat: "gemini", streamResponses: enabled)
        let request: URLRequest = try NovelTranslationClient(config: config, key: "").makeRequest(prompt: "p", input: "i")
        XCTAssertEqual(request.url?.path, "/v1beta/models/unit-test:" + (enabled ? "streamGenerateContent" : "generateContent"))
        XCTAssertEqual(request.url?.query, enabled ? "alt=sse" : nil)
      }
    }
  }

  func testModelCatalogNeverCarriesStreamingPayloadOrNegotiation() throws {
    for configuration: NovelTranslationConfiguration in configurations() {
      for enabled: Bool in [true, false] {
        var config: NovelTranslationConfiguration = configuration
        config.streamResponses = enabled
        let request: URLRequest = try NovelTranslationClient(config: config, key: "fixture-key").makeModelCatalogRequest()
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.lastPathComponent, "models")
        XCTAssertNil(request.httpBody)
        XCTAssertNil(request.httpBodyStream)
        XCTAssertNil(request.url?.query)
        XCTAssertFalse(request.value(forHTTPHeaderField: "Accept")?.contains("text/event-stream") == true)
        XCTAssertFalse(request.url?.absoluteString.contains("fixture-key") == true)
        let header: String = config.normalizedFormat == .gemini ? "x-goog-api-key" : config.normalizedFormat == .anthropic ? "x-api-key" : "Authorization"
        XCTAssertEqual(request.value(forHTTPHeaderField: header), config.normalizedFormat == .openai ? "Bearer fixture-key" : "fixture-key")
      }
    }
  }

  func testResponsesDeltasProduceOrdinaryCompletedJSON() throws {
    let config: NovelTranslationConfiguration = configurations()[1]
    let data: Data = try joined([
      frame(["type": "response.created", "response": ["status": "in_progress", "error": NSNull()]]),
      responseDelta("第一"), responseDelta("段。"), terminal(config)
    ])
    XCTAssertEqual(try decode(data, configuration: config), "第一段。")
  }

  func testResponsesCompletedSnapshotWorksWithoutDeltas() throws {
    let config: NovelTranslationConfiguration = configurations()[1]
    let snapshots: [[String: Any]] = [
      ["status": "completed", "error": NSNull(), "incomplete_details": NSNull(), "output_text": "完整译文"],
      ["status": "completed", "output": [["type": "reasoning", "summary": [["type": "summary_text", "text": "不可输出"]]], ["type": "message", "status": "completed", "content": [["type": "output_text", "text": "完整"], ["type": "output_text", "text": "译文"]]]]]
    ]
    for snapshot: [String: Any] in snapshots {
      let data: Data = try frame(["type": "response.completed", "response": snapshot])
      XCTAssertEqual(try decode(data, configuration: config), "完整译文")
    }
  }

  func testResponsesOutputIndexesAndDoneSnapshotsDoNotDuplicateText() throws {
    let config: NovelTranslationConfiguration = configurations()[1]
    let parts: [Data] = try [
      responseDelta("乙", output: 1), responseDelta("甲", output: 0),
      frame(["type": "response.output_text.done", "output_index": 0, "content_index": 0, "text": "甲"]),
      frame(["type": "response.output_text.done", "output_index": 1, "content_index": 0, "text": "乙"]),
      frame(["type": "response.output_item.done", "output_index": 0, "item": ["type": "message", "content": [["type": "output_text", "text": "甲"]]]])
    ]
    XCTAssertEqual(try decode(joined(parts + [terminal(config)]), configuration: config), "甲乙")
    let completed: Data = try frame(["type": "response.completed", "response": ["status": "completed", "output": [["type": "message", "content": [["type": "output_text", "text": "甲"]]], ["type": "message", "content": [["type": "output_text", "text": "乙"]]]]]])
    XCTAssertEqual(try decode(joined(parts + [completed]), configuration: config), "甲乙")
  }

  func testUnicodeSurvivesEveryUTF8SplitAndSingleByteChunks() throws {
    let expected: String = "译🌙文e\u{301}𝄞"
    for config: NovelTranslationConfiguration in configurations() {
      let data: Data = try successfulStream(config, text: expected)
      for split: Int in 0...data.count {
        XCTAssertEqual(try decode([Data(data.prefix(split)), Data(data.dropFirst(split))], configuration: config), expected, "split \(split), \(config.apiFormat), \(config.openAIRequestFormat)")
      }
      let bytes: [Data] = data.map { (byte: UInt8) -> Data in Data([byte]) }
      XCTAssertEqual(try decode(bytes, configuration: config), expected)
    }
    let escaped: Data = Data(#"data: {"type":"response.output_text.delta","delta":"\u4f60\u597d\ud83c\udf19"}"#.utf8) + Data("\n\n".utf8)
    let config: NovelTranslationConfiguration = configurations()[1]
    XCTAssertEqual(try decode(joined([escaped, terminal(config)]), configuration: config), "你好🌙")
  }

  func testSSEBOMCRLFHeartbeatsAndMultipleDataLines() throws {
    let config: NovelTranslationConfiguration = configurations()[1]
    let wire: String = "\u{FEFF}: heartbeat\r\n\r\nretry: 2000\r\nid: fixture\r\nevent: response.output_text.delta\r\ndata: {\"type\":\"response.output_text.delta\",\r\ndata: \"delta\":\"译文\"}\r\n\r\n: keepalive\r\n\r\nevent: response.completed\r\ndata: {\"type\":\"response.completed\",\"response\":{\"status\":\"completed\"}}\r\n\r\n"
    let chunks: [Data] = Data(wire.utf8).map { (byte: UInt8) -> Data in Data([byte]) }
    XCTAssertEqual(try decode(chunks, configuration: config), "译文")
  }

  func testEveryProtocolRejectsEOFWithoutItsOwnTerminalEvent() throws {
    for config: NovelTranslationConfiguration in configurations() {
      let partial: Data = try partialStream(config, text: "部分译文")
      assertRejected(partial, configuration: config)
      assertRejected(partial + Data("data: [DONE]\n\n".utf8), configuration: config)
      assertRejected(Data(), configuration: config)
    }
  }

  func testResponsesRejectFailedIncompleteErrorAndRefusal() throws {
    let config: NovelTranslationConfiguration = configurations()[1]
    var failures: [[String: Any]] = [
      ["type": "response.failed", "response": ["status": "failed", "error": ["message": "fixture"]]],
      ["type": "response.incomplete", "response": ["status": "incomplete", "incomplete_details": ["reason": "max_output_tokens"]]],
      ["type": "error", "message": "fixture"],
      ["type": "response.refusal.delta", "delta": "不能翻译"],
      ["type": "response.refusal.done", "refusal": "不能翻译"],
      ["type": "response.content_part.done", "part": ["type": "refusal", "refusal": "不能翻译"]],
      ["type": "response.output_item.done", "item": ["type": "message", "content": [["type": "refusal", "refusal": "不能翻译"]]]]
    ]
    for status: String in ["failed", "incomplete", "cancelled"] {
      failures.append(["type": "response.completed", "response": ["status": status, "output_text": "不能接受"]])
    }
    failures.append(["type": "response.completed", "response": ["status": "completed", "error": ["message": "fixture"], "output_text": "不能接受"]])
    failures.append(["type": "response.completed", "response": ["status": "completed", "incomplete_details": ["reason": "max_output_tokens"], "output_text": "不能接受"]])
    failures.append(["type": "response.completed", "response": ["status": "completed", "output": [["type": "message", "content": [["type": "refusal", "refusal": "不能接受"]]]]]])
    for failure: [String: Any] in failures {
      assertRejected(try joined([responseDelta("部分"), frame(failure), terminal(config)]), configuration: config)
    }
  }

  func testMalformedJSONInvalidUTF8AndTruncatedFramesAreRejected() throws {
    let config: NovelTranslationConfiguration = configurations()[1]
    let malformed: [Data] = [
      Data("data: {not-json}\n\n".utf8),
      Data("data: []\n\n".utf8),
      Data("data: {\"type\":\"response.output_text.delta\",\"delta\":\"cut".utf8),
      Data("event: response.completed\ndata: {\"type\":\"response.completed\",\"response\":{\"status\":\"completed\"}}".utf8),
      Data("data: {\"type\":\"response.output_text.delta\",\"delta\":\"".utf8) + Data([0xFF]) + Data("\"}\n\n".utf8)
    ]
    for data: Data in malformed {
      assertRejected(try responseDelta("不能提交") + data, configuration: config)
    }
    for data: Data in [malformed[0], malformed[1], malformed[4]] {
      assertRejected(try joined([responseDelta("不能提交"), data, terminal(config)]), configuration: config)
    }
    let complete: Data = try successfulStream(config, text: "译文")
    assertRejected(complete + Data("data: {\"type\":".utf8), configuration: config)
    assertRejected(complete + Data("event: error\ndata: {\"message\":\"late failure\"}\n\n".utf8), configuration: config)
  }

  func testChatUsesChoiceZeroIgnoresReasoningAndAcceptsFinishThenDONE() throws {
    let config: NovelTranslationConfiguration = configurations()[0]
    let wire: Data = try joined([
      frame(["choices": [["index": 1, "delta": ["content": "错误候选"], "finish_reason": "length"], ["index": 0, "delta": ["role": "assistant", "reasoning_content": "不可输出"], "finish_reason": NSNull()]]]),
      chatDelta("译"), chatDelta("文"), terminal(config),
      frame(["choices": [], "usage": ["completion_tokens": 2]]), Data("data: [DONE]\n\n".utf8)
    ])
    XCTAssertEqual(try decode(wire, configuration: config), "译文")
    XCTAssertEqual(try decode(successfulStream(config, text: "仅finish"), configuration: config), "仅finish")
  }

  func testChatRejectsLengthFilteringToolsRefusalAndErrorsEvenAfterFinish() throws {
    let config: NovelTranslationConfiguration = configurations()[0]
    for reason: String in ["length", "content_filter", "tool_calls", "function_call"] {
      let end: Data = try frame(["choices": [["index": 0, "delta": [:], "finish_reason": reason]]])
      assertRejected(try joined([chatDelta("部分"), end, Data("data: [DONE]\n\n".utf8)]), configuration: config)
    }
    assertRejected(try joined([chatDelta("部分"), frame(["choices": [["index": 0, "delta": ["refusal": "拒绝"]]]]), terminal(config)]), configuration: config)
    let error: Data = try frame(["error": ["message": "fixture failure"]])
    assertRejected(try joined([chatDelta("部分"), error, terminal(config)]), configuration: config)
    assertRejected(try joined([chatDelta("部分"), terminal(config), error]), configuration: config)
    assertRejected(try joined([chatDelta("部分"), terminal(config), chatDelta("续写")]), configuration: config)
  }

  func testAnthropicOnlyTextBlocksSurviveThinkingAndToolDeltas() throws {
    let config: NovelTranslationConfiguration = configurations()[2]
    let wire: Data = try joined([
      anthropicStart(),
      frame(["type": "content_block_start", "index": 0, "content_block": ["type": "thinking", "thinking": "秘密"]]),
      frame(["type": "content_block_delta", "index": 0, "delta": ["type": "thinking_delta", "thinking": "不要输出"]]),
      frame(["type": "content_block_stop", "index": 0]),
      frame(["type": "content_block_start", "index": 1, "content_block": ["type": "text", "text": "译"]]),
      frame(["type": "content_block_delta", "index": 1, "delta": ["type": "text_delta", "text": "文"]]),
      frame(["type": "content_block_stop", "index": 1]),
      frame(["type": "content_block_start", "index": 2, "content_block": ["type": "tool_use", "id": "tool-fixture", "name": "unused", "input": [:]]]),
      frame(["type": "content_block_delta", "index": 2, "delta": ["type": "input_json_delta", "partial_json": "{\"text\":\"不可输出\"}"]]),
      frame(["type": "content_block_stop", "index": 2]),
      frame(["type": "ping"]), terminal(config)
    ])
    XCTAssertEqual(try decode(wire, configuration: config), "译文")
  }

  func testAnthropicRequiresMessageStopAndRejectsFailureStopReasons() throws {
    let config: NovelTranslationConfiguration = configurations()[2]
    let prefix: Data = try partialStream(config, text: "部分")
    for reason: String in ["max_tokens", "tool_use", "pause_turn", "refusal"] {
      let delta: Data = try frame(["type": "message_delta", "delta": ["stop_reason": reason]])
      assertRejected(try joined([prefix, delta, frame(["type": "message_stop"])]), configuration: config)
    }
    let stopped: Data = try frame(["type": "message_delta", "delta": ["stop_reason": "end_turn"]])
    assertRejected(prefix + stopped, configuration: config)
    assertRejected(try joined([prefix, frame(["type": "message_stop"])]), configuration: config)
    assertRejected(try joined([prefix, frame(["type": "error", "error": ["type": "overloaded_error"]]), terminal(config)]), configuration: config)
    let sequence: Data = try joined([prefix, frame(["type": "message_delta", "delta": ["stop_reason": "stop_sequence"]]), frame(["type": "message_stop"])])
    XCTAssertEqual(try decode(sequence, configuration: config), "部分")
  }

  func testGeminiCombinesTextPartsAndCandidateZeroButNeverThoughtsOrTools() throws {
    let config: NovelTranslationConfiguration = configurations()[3]
    let wire: Data = try joined([
      frame(["candidates": [["index": 1, "content": ["parts": [["text": "错误候选"]]], "finishReason": "MAX_TOKENS"], ["index": 0, "content": ["parts": [["text": "隐私", "thought": true], ["text": "译"], ["functionCall": ["name": "unused", "args": [:]]], ["text": "文"]]]]]]),
      frame(["candidates": [["index": 0, "content": ["parts": [["text": "。"]]], "finishReason": "STOP"]], "usageMetadata": ["candidatesTokenCount": 3]])
    ])
    XCTAssertEqual(try decode(wire, configuration: config), "译文。")
  }

  func testGeminiRejectsMissingTerminalSafetyBlocksAndTokenTruncation() throws {
    let config: NovelTranslationConfiguration = configurations()[3]
    let prefix: Data = try partialStream(config, text: "部分")
    for reason: String in ["MAX_TOKENS", "SAFETY", "RECITATION", "OTHER", "BLOCKLIST", "PROHIBITED_CONTENT", "MALFORMED_FUNCTION_CALL"] {
      assertRejected(try joined([prefix, frame(["candidates": [["index": 0, "finishReason": reason]]])]), configuration: config)
    }
    for blocked: [String: Any] in [
      ["promptFeedback": ["blockReason": "SAFETY"]],
      ["candidates": [["index": 0, "safetyRatings": [["blocked": true]], "finishReason": "STOP"]]],
      ["error": ["code": 429, "message": "fixture"]]
    ] {
      assertRejected(try joined([prefix, frame(blocked), terminal(config)]), configuration: config)
    }
    assertRejected(prefix, configuration: config)
  }

  func testInterleavedDecoderInstancesNeverShareTextOrTerminalState() throws {
    for config: NovelTranslationConfiguration in configurations() {
      var first: NovelTranslationStreamDecoder = NovelTranslationStreamDecoder(configuration: config)
      var second: NovelTranslationStreamDecoder = NovelTranslationStreamDecoder(configuration: config)
      try first.append(partialStream(config, text: "甲"))
      try second.append(partialStream(config, text: "乙"))
      try second.append(terminal(config))
      let secondResult: Data = try second.finish()
      XCTAssertEqual(try NovelTranslationClient(config: config, key: "").responseText(secondResult), "乙")
      XCTAssertThrowsError(try first.finish())
      XCTAssertEqual(try decode(successfulStream(config, text: "丙"), configuration: config), "丙")
    }
  }

  func testClientConsumesFragmentedSSEForEveryProtocolAndIsolatesRequests() async throws {
    for config: NovelTranslationConfiguration in configurations() {
      let first: Data = try successfulStream(config, text: "甲🌙译文")
      let second: Data = try successfulStream(config, text: "乙译文")
      #if os(Linux)
      let fixture: StreamingFixture = StreamingFixture(replies: [StreamingReply(chunks: [first]), StreamingReply(chunks: [second])])
      #else
      let fixture: StreamingFixture = StreamingFixture(replies: [StreamingReply(chunks: networkChunks(first, size: 7)), StreamingReply(chunks: networkChunks(second, size: 5))])
      #endif
      let session: URLSession = fixture.makeSession()
      defer { session.invalidateAndCancel(); fixture.unregister() }
      var configuration: NovelTranslationConfiguration = config
      configuration.endpoint = fixture.endpoint
      let client: NovelTranslationClient = NovelTranslationClient(config: configuration, key: "fixture-key", session: session)
      let firstText: String = try await client.snippet("first source")
      let secondText: String = try await client.snippet("second source")
      XCTAssertEqual(firstText, "甲🌙译文")
      XCTAssertEqual(secondText, "乙译文")
      XCTAssertEqual(fixture.requestCount, 2)
      #if os(Linux)
      XCTAssertEqual(fixture.deliveredChunkCount, 2)
      #else
      XCTAssertGreaterThan(fixture.deliveredChunkCount, 4)
      #endif
      for request: URLRequest in fixture.requests {
        XCTAssertTrue(request.value(forHTTPHeaderField: "Accept")?.contains("text/event-stream") == true)
      }
    }
  }

  func testQuickTestValidatesStreamedTranslationAndInstructionText() async throws {
    for config: NovelTranslationConfiguration in configurations() {
      let translation: String = "[\"红猫在睡觉。\",\"谢谢老师。\"]"
      let marker: String = "[\"IDJ_7B_OK\"]"
      let fixture: StreamingFixture = StreamingFixture(replies: [StreamingReply(chunks: networkChunks(try successfulStream(config, text: translation), size: 11)), StreamingReply(chunks: networkChunks(try successfulStream(config, text: marker), size: 9))])
      let session: URLSession = fixture.makeSession()
      defer { session.invalidateAndCancel(); fixture.unregister() }
      var configuration: NovelTranslationConfiguration = config
      configuration.endpoint = fixture.endpoint
      let result: NovelTranslationQuickTestResult = try await NovelTranslationClient(config: configuration, key: "fixture-key", session: session).quickTest()
      XCTAssertTrue(result.passed)
      for identifier: String in ["endpoint", "protocol", "translation", "instructions"] {
        XCTAssertEqual(result.checks.first { (check: NovelTranslationQuickTestCheck) -> Bool in check.id == identifier }?.status, .passed)
      }
      XCTAssertEqual(fixture.requestCount, 2)
    }
  }

  func testJSONResponseCompatibilityForStreamingOnAndOffAcrossProtocols() async throws {
    for config: NovelTranslationConfiguration in configurations() {
      for enabled: Bool in [true, false] {
        let data: Data = try ordinaryResponse(config, text: "兼容JSON译文")
        let fixture: StreamingFixture = StreamingFixture(replies: [StreamingReply(chunks: networkChunks(data, size: 3), contentType: "application/json; charset=utf-8")])
        let session: URLSession = fixture.makeSession()
        defer { session.invalidateAndCancel(); fixture.unregister() }
        var configuration: NovelTranslationConfiguration = config
        configuration.endpoint = fixture.endpoint
        configuration.streamResponses = enabled
        let text: String = try await NovelTranslationClient(config: configuration, key: "fixture-key", session: session).snippet("source")
        XCTAssertEqual(text, "兼容JSON译文")
        XCTAssertEqual(fixture.requestCount, 1)
      }
    }
  }

  func testClientCancellationStopsAnOpenStreamWithoutReturningPartialText() async throws {
    let config: NovelTranslationConfiguration = configurations()[1]
    let delivered: XCTestExpectation = expectation(description: "partial chunk delivered")
    let stopped: XCTestExpectation = expectation(description: "URLProtocol stopped")
    let fixture: StreamingFixture = StreamingFixture(replies: [StreamingReply(chunks: [try partialStream(config, text: "不可提交")], holdsOpen: true)])
    fixture.onChunk = { delivered.fulfill() }
    fixture.onStop = { stopped.fulfill() }
    let session: URLSession = fixture.makeSession()
    defer { session.invalidateAndCancel(); fixture.unregister() }
    var configuration: NovelTranslationConfiguration = config
    configuration.endpoint = fixture.endpoint
    let client: NovelTranslationClient = NovelTranslationClient(config: configuration, key: "fixture-key", session: session)
    let task: Task<String, Error> = Task { () throws -> String in try await client.snippet("source") }
    defer { task.cancel() }
    await fulfillment(of: [delivered], timeout: 3)
    task.cancel()
    do {
      let text: String = try await task.value
      XCTFail("cancelled request returned \(text)")
    } catch {
      XCTAssertTrue(error is CancellationError || (error as? URLError)?.code == .cancelled)
    }
    await fulfillment(of: [stopped], timeout: 3)
    XCTAssertFalse(fixture.didFinish)
  }

  func testClientRejectsTruncatedEOFAndRetriesWithoutRememberingPartialText() async throws {
    let config: NovelTranslationConfiguration = configurations()[1]
    let fixture: StreamingFixture = StreamingFixture(replies: [StreamingReply(chunks: [try partialStream(config, text: "旧部分")]), StreamingReply(chunks: networkChunks(try successfulStream(config, text: "新完整译文"), size: 13))])
    let session: URLSession = fixture.makeSession()
    defer { session.invalidateAndCancel(); fixture.unregister() }
    var configuration: NovelTranslationConfiguration = config
    configuration.endpoint = fixture.endpoint
    let client: NovelTranslationClient = NovelTranslationClient(config: configuration, key: "fixture-key", session: session)
    do {
      _ = try await client.snippet("same source")
      XCTFail("truncated stream returned a translation")
    } catch {
      XCTAssertFalse(error is CancellationError)
    }
    let text: String = try await client.snippet("same source")
    XCTAssertEqual(text, "新完整译文")
    XCTAssertEqual(fixture.requestCount, 2)
  }

  #if !os(Linux)
  func testDarwinRejectsMalformedEventBeforeEOFUsingActualBytesConsumption() async throws {
    let rejected: XCTestExpectation = expectation(description: "invalid SSE rejected before EOF")
    let fixture: StreamingFixture = StreamingFixture(replies: [StreamingReply(chunks: [Data("data: {invalid-json}\n\n".utf8)], holdsOpen: true)])
    let session: URLSession = fixture.makeSession()
    defer { session.invalidateAndCancel(); fixture.unregister() }
    var config: NovelTranslationConfiguration = configurations()[1]
    config.endpoint = fixture.endpoint
    let client: NovelTranslationClient = NovelTranslationClient(config: config, key: "fixture-key", session: session)
    let task: Task<Void, Never> = Task { () -> Void in
      do {
        _ = try await client.snippet("source")
        XCTFail("malformed event produced text")
      } catch {
        if !(error is CancellationError), (error as? URLError)?.code != .cancelled { rejected.fulfill() }
      }
    }
    defer { task.cancel() }
    await fulfillment(of: [rejected], timeout: 3)
    XCTAssertEqual(fixture.deliveredChunkCount, 1)
    XCTAssertFalse(fixture.didFinish)
  }
  #endif

  #if canImport(Combine)
  @MainActor
  func testCancelledAndTruncatedStreamsNeverEnterChapterCache() async throws {
    for cancelled: Bool in [true, false] {
      let loaded: XCTestExpectation = expectation(description: "store received a partial stream \(cancelled)")
      let config: NovelTranslationConfiguration = configurations()[1]
      let fixture: StreamingFixture = StreamingFixture(replies: [StreamingReply(chunks: [try partialStream(config, text: "[\"不能缓存\"]")], holdsOpen: cancelled)])
      fixture.onChunk = { loaded.fulfill() }
      let session: URLSession = fixture.makeSession()
      let suite: String = "stv.streaming.\(UUID().uuidString)"
      let defaults: UserDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
      let credentials: StreamingCredentials = StreamingCredentials()
      let translator: NovelTranslationStore.ChapterTranslator = { (configuration: NovelTranslationConfiguration, key: String, authorization: String, original: String, title: String, progress: NovelTranslationProgress?) -> String in
        try await NovelTranslationClient(config: configuration, key: key, authorizationHeader: authorization, session: session).chapter(original, title: title, progress: progress)
      }
      let store: NovelTranslationStore = NovelTranslationStore(defaults: defaults, chapterTranslator: translator, keychainScope: "-" + suite, credentialReader: { (account: String) -> String? in credentials.values[account] }, credentialWriter: { (account: String, value: String) -> Void in credentials.values[account] = value }, credentialDeleter: { (account: String) -> Void in credentials.values[account] = nil })
      var configuration: NovelTranslationConfiguration = config
      configuration.endpoint = fixture.endpoint
      configuration.prefetchCount = 0
      store.update(configuration)
      store.setAPIKey("fixture-key")
      store.readerEnabled = true
      let book: NovelBook = NovelBook(id: UUID().uuidString, title: suite, author: "fixture", format: "txt", chapters: [], hasCover: false, addedAt: Date())
      let original: String = "source paragraph"
      let revision: Int = store.cacheRevision
      let task: Task<String, Never> = Task { @MainActor () -> String in
        await store.translateAndCache(book: book, chapter: 0, original: original)
      }
      defer {
        task.cancel()
        store.readerEnabled = false
        store.clearAPIKey()
        defaults.removePersistentDomain(forName: suite)
        session.invalidateAndCancel()
        fixture.unregister()
      }
      await fulfillment(of: [loaded], timeout: 3)
      XCTAssertNil(store.storedText(book: book, chapter: 0, original: original))
      if cancelled { store.readerEnabled = false }
      let text: String = await task.value
      XCTAssertEqual(text, original)
      XCTAssertNil(store.storedText(book: book, chapter: 0, original: original))
      XCTAssertEqual(store.cacheRevision, revision)
      XCTAssertNil(store.lastCacheEvent)
    }
  }
  #endif

  private func configurations() -> [NovelTranslationConfiguration] {
    [
      NovelTranslationConfiguration(endpoint: "https://streaming.invalid", model: "unit-test", apiFormat: "openai", openAIRequestFormat: "completions"),
      NovelTranslationConfiguration(endpoint: "https://streaming.invalid", model: "unit-test", apiFormat: "openai", openAIRequestFormat: "responses"),
      NovelTranslationConfiguration(endpoint: "https://streaming.invalid", model: "unit-test", apiFormat: "anthropic"),
      NovelTranslationConfiguration(endpoint: "https://streaming.invalid", model: "unit-test", apiFormat: "gemini")
    ]
  }

  private func object(_ data: Data) throws -> [String: Any] {
    try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  private func frame(_ root: [String: Any], event: String? = nil) throws -> Data {
    let json: Data = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys, .withoutEscapingSlashes])
    let prefix: String = event.map { (name: String) -> String in "event: \(name)\n" } ?? ""
    return Data((prefix + "data: ").utf8) + json + Data("\n\n".utf8)
  }

  private func joined(_ parts: [Data]) -> Data {
    parts.reduce(into: Data()) { (result: inout Data, data: Data) -> Void in result.append(data) }
  }

  private func responseDelta(_ text: String, output: Int = 0, content: Int = 0) throws -> Data {
    try frame(["type": "response.output_text.delta", "output_index": output, "content_index": content, "delta": text])
  }

  private func chatDelta(_ text: String) throws -> Data {
    try frame(["choices": [["index": 0, "delta": ["content": text], "finish_reason": NSNull()]]])
  }

  private func anthropicStart() throws -> Data {
    try frame(["type": "message_start", "message": ["type": "message", "role": "assistant", "content": [], "stop_reason": NSNull()]])
  }

  private func partialStream(_ config: NovelTranslationConfiguration, text: String) throws -> Data {
    switch config.normalizedFormat {
    case .openai:
      return try config.normalizedOpenAIRequestFormat == .responses ? responseDelta(text) : chatDelta(text)
    case .anthropic:
      return try joined([anthropicStart(), frame(["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]]), frame(["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": text]])])
    case .gemini:
      return try frame(["candidates": [["index": 0, "content": ["parts": [["text": text]]]]]])
    }
  }

  private func terminal(_ config: NovelTranslationConfiguration) throws -> Data {
    switch config.normalizedFormat {
    case .openai:
      if config.normalizedOpenAIRequestFormat == .responses {
        return try frame(["type": "response.completed", "response": ["status": "completed", "error": NSNull(), "incomplete_details": NSNull()]])
      }
      return try frame(["choices": [["index": 0, "delta": [:], "finish_reason": "stop"]]])
    case .anthropic:
      return try joined([frame(["type": "content_block_stop", "index": 0]), frame(["type": "message_delta", "delta": ["stop_reason": "end_turn"]]), frame(["type": "message_stop"])])
    case .gemini:
      return try frame(["candidates": [["index": 0, "finishReason": "STOP"]]])
    }
  }

  private func successfulStream(_ config: NovelTranslationConfiguration, text: String) throws -> Data {
    try joined([partialStream(config, text: text), terminal(config)])
  }

  private func ordinaryResponse(_ config: NovelTranslationConfiguration, text: String) throws -> Data {
    let root: [String: Any]
    switch config.normalizedFormat {
    case .openai:
      if config.normalizedOpenAIRequestFormat == .responses { root = ["status": "completed", "output_text": text] }
      else { root = ["choices": [["index": 0, "message": ["content": text], "finish_reason": "stop"]]] }
    case .anthropic:
      root = ["content": [["type": "text", "text": text]], "stop_reason": "end_turn"]
    case .gemini:
      root = ["candidates": [["index": 0, "content": ["parts": [["text": text]]], "finishReason": "STOP"]]]
    }
    return try JSONSerialization.data(withJSONObject: root)
  }

  private func chunks(_ data: Data, size: Int) -> [Data] {
    stride(from: 0, to: data.count, by: size).map { (index: Int) -> Data in
      Data(data.dropFirst(index).prefix(size))
    }
  }

  private func networkChunks(_ data: Data, size: Int) -> [Data] {
    #if os(Linux)
    [data]
    #else
    chunks(data, size: size)
    #endif
  }

  private func decode(_ data: Data, configuration: NovelTranslationConfiguration) throws -> String {
    try decode([data], configuration: configuration)
  }

  private func decode(_ chunks: [Data], configuration: NovelTranslationConfiguration) throws -> String {
    var decoder: NovelTranslationStreamDecoder = NovelTranslationStreamDecoder(configuration: configuration)
    for chunk: Data in chunks { try decoder.append(chunk) }
    let result: Data = try decoder.finish()
    _ = try object(result)
    return try NovelTranslationClient(config: configuration, key: "").responseText(result)
  }

  private func assertRejected(_ data: Data, configuration: NovelTranslationConfiguration, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertThrowsError(try decode(data, configuration: configuration), file: file, line: line)
  }
}

#if canImport(Combine)
@MainActor
private final class StreamingCredentials {
  var values: [String: String] = [:]
}
#endif

private struct StreamingReply {
  let chunks: [Data]
  let contentType: String
  let holdsOpen: Bool
  let status: Int

  init(chunks: [Data], contentType: String = "text/event-stream; charset=utf-8", holdsOpen: Bool = false, status: Int = 200) {
    self.chunks = chunks
    self.contentType = contentType
    self.holdsOpen = holdsOpen
    self.status = status
  }
}

private final class StreamingFixture: @unchecked Sendable {
  private static let registryLock: NSLock = NSLock()
  private static var registry: [String: StreamingFixture] = [:]
  private let lock: NSLock = NSLock()
  private let host: String
  private var replies: [StreamingReply]
  private var recordedRequests: [URLRequest] = []
  private var recordedChunks: Int = 0
  private var finished: Bool = false
  var onChunk: (@Sendable () -> Void)?
  var onStop: (@Sendable () -> Void)?

  init(replies: [StreamingReply]) {
    self.host = UUID().uuidString.lowercased() + ".streaming.invalid"
    self.replies = replies
    Self.registryLock.lock()
    Self.registry[host] = self
    Self.registryLock.unlock()
  }

  var endpoint: String { "https://" + host }

  var requests: [URLRequest] {
    lock.lock()
    defer { lock.unlock() }
    return recordedRequests
  }

  var requestCount: Int { requests.count }

  var deliveredChunkCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return recordedChunks
  }

  var didFinish: Bool {
    lock.lock()
    defer { lock.unlock() }
    return finished
  }

  func makeSession() -> URLSession {
    let configuration: URLSessionConfiguration = .ephemeral
    configuration.protocolClasses = [StreamingURLProtocol.self]
    configuration.urlCache = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.httpShouldSetCookies = false
    configuration.httpCookieStorage = nil
    configuration.timeoutIntervalForRequest = 5
    configuration.timeoutIntervalForResource = 8
    return URLSession(configuration: configuration)
  }

  func unregister() {
    Self.registryLock.lock()
    Self.registry[host] = nil
    Self.registryLock.unlock()
  }

  static func lookup(_ request: URLRequest) -> StreamingFixture? {
    registryLock.lock()
    defer { registryLock.unlock() }
    return registry[request.url?.host ?? ""]
  }

  func reply(for request: URLRequest) -> StreamingReply {
    lock.lock()
    defer { lock.unlock() }
    recordedRequests.append(request)
    guard !replies.isEmpty else { return StreamingReply(chunks: [], status: 599) }
    return replies.removeFirst()
  }

  func recordChunk() {
    lock.lock()
    recordedChunks += 1
    let callback: (@Sendable () -> Void)? = onChunk
    lock.unlock()
    callback?()
  }

  func recordFinish() {
    lock.lock()
    finished = true
    lock.unlock()
  }

  func recordStop() {
    lock.lock()
    let callback: (@Sendable () -> Void)? = onStop
    lock.unlock()
    callback?()
  }
}

private final class StreamingURLProtocol: URLProtocol, @unchecked Sendable {
  private let stateLock: NSLock = NSLock()
  private let queue: DispatchQueue = DispatchQueue(label: "stv.translation.streaming.fixture")
  private var stopped: Bool = false
  private var fixture: StreamingFixture?

  override class func canInit(with request: URLRequest) -> Bool {
    request.url?.host?.hasSuffix(".streaming.invalid") == true
  }

  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let fixture: StreamingFixture = StreamingFixture.lookup(request), let url: URL = request.url else {
      client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
      return
    }
    stateLock.lock()
    self.fixture = fixture
    stateLock.unlock()
    let reply: StreamingReply = fixture.reply(for: request)
    queue.async { [self] () -> Void in
      guard !isStopped else { return }
      guard let response: HTTPURLResponse = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": reply.contentType, "Cache-Control": "no-store"]) else {
        client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
        return
      }
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      deliver(reply, index: 0, fixture: fixture)
    }
  }

  override func stopLoading() {
    stateLock.lock()
    let wasStopped: Bool = stopped
    stopped = true
    let fixture: StreamingFixture? = self.fixture
    stateLock.unlock()
    if !wasStopped { fixture?.recordStop() }
  }

  private var isStopped: Bool {
    stateLock.lock()
    defer { stateLock.unlock() }
    return stopped
  }

  private func deliver(_ reply: StreamingReply, index: Int, fixture: StreamingFixture) {
    guard !isStopped else { return }
    guard index < reply.chunks.count else {
      if !reply.holdsOpen {
        fixture.recordFinish()
        client?.urlProtocolDidFinishLoading(self)
      }
      return
    }
    client?.urlProtocol(self, didLoad: reply.chunks[index])
    fixture.recordChunk()
    queue.asyncAfter(deadline: .now() + 0.001) { [self] () -> Void in
      deliver(reply, index: index + 1, fixture: fixture)
    }
  }
}
