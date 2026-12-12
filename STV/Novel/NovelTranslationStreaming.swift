import Foundation

private struct NovelTranslationStreamPosition: Hashable {
  let output: Int
  let content: Int
}

struct NovelTranslationStreamDecoder {
  static let maximumResponseBytes: Int = 32 * 1024 * 1024
  private static let maximumFrameBytes: Int = 8 * 1024 * 1024
  private static let maximumWireBytes: Int = 64 * 1024 * 1024
  private let format: NovelTranslationAPIFormat
  private let openAIFormat: NovelTranslationOpenAIRequestFormat
  private var line: Data = Data()
  private var eventData: Data = Data()
  private var eventName: String = ""
  private var hasEventData: Bool = false
  private var firstLine: Bool = true
  private var skipLineFeed: Bool = false
  private var wireBytes: Int = 0
  private var eventCount: Int = 0
  private var textBytes: Int = 0
  private var pieces: [NovelTranslationStreamPosition: Data] = [:]
  private var completed: Bool = false
  private var wireDone: Bool = false
  private var failed: Bool = false
  private var finished: Bool = false
  private var messageStarted: Bool = false
  private var stopReason: String?
  private var blockTypes: [Int: String] = [:]

  init(configuration: NovelTranslationConfiguration) {
    format = configuration.normalizedFormat
    openAIFormat = configuration.normalizedOpenAIRequestFormat
  }

  mutating func append(_ data: Data) throws {
    guard !failed, !finished else { throw NovelTranslationError.invalidResponse }
    do {
      guard data.count <= Self.maximumWireBytes - wireBytes else { throw NovelTranslationError.invalidResponse }
      wireBytes += data.count
      try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
        var start: Int = 0
        var index: Int = 0
        while index < bytes.count {
          let byte: UInt8 = bytes[index]
          if skipLineFeed {
            skipLineFeed = false
            if byte == 10 {
              index += 1
              start = index
              continue
            }
          }
          if byte == 10 || byte == 13 {
            try appendLine(bytes[start..<index])
            try consumeLine()
            skipLineFeed = byte == 13
            index += 1
            start = index
          } else {
            index += 1
          }
        }
        try appendLine(bytes[start..<bytes.count])
      }
    } catch {
      failed = true
      throw error
    }
  }

  mutating func finish() throws -> Data {
    guard !failed, !finished else { throw NovelTranslationError.invalidResponse }
    do {
      if !line.isEmpty { try consumeLine() }
      guard !hasEventData, completed, textBytes > 0 else { throw NovelTranslationError.invalidResponse }
      let text: String = String(decoding: joinedText(), as: UTF8.self)
      guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw NovelTranslationError.invalidResponse }
      let root: [String: Any]
      switch format {
      case .openai:
        switch openAIFormat {
        case .completions:
          root = ["choices": [["index": 0, "message": ["role": "assistant", "content": text], "finish_reason": "stop"]]]
        case .responses:
          root = ["status": "completed", "output_text": text]
        }
      case .anthropic:
        root = ["type": "message", "role": "assistant", "content": [["type": "text", "text": text]], "stop_reason": stopReason ?? "end_turn"]
      case .gemini:
        root = ["candidates": [["index": 0, "content": ["role": "model", "parts": [["text": text]]], "finishReason": "STOP"]]]
      }
      let result: Data = try JSONSerialization.data(withJSONObject: root)
      guard result.count <= Self.maximumResponseBytes else { throw NovelTranslationError.invalidResponse }
      finished = true
      return result
    } catch {
      failed = true
      throw error
    }
  }

  private mutating func appendLine(_ bytes: UnsafeRawBufferPointer.SubSequence) throws {
    guard bytes.count <= Self.maximumFrameBytes - line.count else { throw NovelTranslationError.invalidResponse }
    line.append(contentsOf: bytes)
  }

  private mutating func consumeLine() throws {
    guard var value: String = String(data: line, encoding: .utf8) else { throw NovelTranslationError.invalidResponse }
    line.removeAll(keepingCapacity: true)
    if firstLine {
      firstLine = false
      if value.hasPrefix("\u{FEFF}") { value.removeFirst() }
    }
    if value.isEmpty {
      try consumeEvent()
      eventName = ""
      eventData.removeAll(keepingCapacity: true)
      hasEventData = false
      return
    }
    if value.hasPrefix(":") { return }
    let separator: String.Index? = value.firstIndex(of: ":")
    let field: String = separator.map { String(value[..<$0]) } ?? value
    var content: Substring = separator.map { value[value.index(after: $0)...] } ?? ""
    if content.first == " " { content.removeFirst() }
    switch field {
    case "event":
      eventName = String(content)
    case "data":
      let bytes: Data = Data(content.utf8)
      let separatorBytes: Int = hasEventData ? 1 : 0
      guard bytes.count + separatorBytes <= Self.maximumFrameBytes - eventData.count else { throw NovelTranslationError.invalidResponse }
      if hasEventData { eventData.append(10) }
      eventData.append(bytes)
      hasEventData = true
    default:
      break
    }
  }

  private mutating func consumeEvent() throws {
    if eventName == "error" { throw NovelTranslationError.invalidResponse }
    guard hasEventData else { return }
    eventCount += 1
    guard eventCount <= 100000, let value: String = String(data: eventData, encoding: .utf8) else { throw NovelTranslationError.invalidResponse }
    let trimmed: String = value.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return }
    if trimmed == "[DONE]" {
      guard completed else { throw NovelTranslationError.invalidResponse }
      wireDone = true
      return
    }
    guard !wireDone, let root: [String: Any] = try? JSONSerialization.jsonObject(with: eventData) as? [String: Any] else { throw NovelTranslationError.invalidResponse }
    try validateError(root)
    switch format {
    case .openai:
      if openAIFormat == .responses { try consumeResponse(root) }
      else { try consumeCompletion(root) }
    case .anthropic:
      try consumeMessage(root)
    case .gemini:
      try consumeCandidate(root)
    }
  }

  private func validateError(_ root: [String: Any]) throws {
    if let error: Any = root["error"], !(error is NSNull) { throw NovelTranslationError.invalidResponse }
    if root["type"] as? String == "error" { throw NovelTranslationError.invalidResponse }
  }

  private mutating func addText(_ text: String, output: Int = 0, content: Int = 0, replacing: Bool = false) throws {
    guard output >= 0, content >= 0, output < 4096, content < 4096 else { throw NovelTranslationError.invalidResponse }
    let position: NovelTranslationStreamPosition = NovelTranslationStreamPosition(output: output, content: content)
    let data: Data = Data(text.utf8)
    let previous: Int = replacing ? pieces[position]?.count ?? 0 : 0
    guard data.count <= Self.maximumResponseBytes - (textBytes - previous), pieces[position] != nil || pieces.count < 4096 else { throw NovelTranslationError.invalidResponse }
    if replacing { pieces[position] = data }
    else { pieces[position, default: Data()].append(data) }
    textBytes += data.count - previous
  }

  private func joinedText() -> Data {
    let positions: [NovelTranslationStreamPosition] = pieces.keys.sorted {
      $0.output == $1.output ? $0.content < $1.content : $0.output < $1.output
    }
    var data: Data = Data()
    data.reserveCapacity(textBytes)
    for position: NovelTranslationStreamPosition in positions { data.append(pieces[position] ?? Data()) }
    return data
  }

  private mutating func consumeCompletion(_ root: [String: Any]) throws {
    guard let choices: [[String: Any]] = root["choices"] as? [[String: Any]] else { throw NovelTranslationError.invalidResponse }
    for choice: [String: Any] in choices {
      let index: Int = choice["index"] as? Int ?? 0
      guard index == 0 else { continue }
      let delta: [String: Any] = choice["delta"] as? [String: Any] ?? [:]
      if let content: Any = delta["content"], !(content is String), !(content is NSNull) { throw NovelTranslationError.invalidResponse }
      if let refusal: String = delta["refusal"] as? String, !refusal.isEmpty { throw NovelTranslationError.invalidResponse }
      if let text: String = delta["content"] as? String, !text.isEmpty {
        guard !completed else { throw NovelTranslationError.invalidResponse }
        try addText(text)
      }
      if let reason: String = choice["finish_reason"] as? String, !reason.isEmpty {
        guard reason == "stop", !completed else { throw NovelTranslationError.invalidResponse }
        completed = true
      }
    }
  }

  private mutating func consumeResponse(_ root: [String: Any]) throws {
    let type: String = root["type"] as? String ?? eventName
    guard !["error", "response.failed", "response.incomplete"].contains(type),
          !["response.failed", "response.incomplete"].contains(eventName),
          !type.hasPrefix("response.refusal."), !eventName.hasPrefix("response.refusal.") else { throw NovelTranslationError.invalidResponse }
    if let response: [String: Any] = root["response"] as? [String: Any] { try validateResponse(response) }
    switch type {
    case "response.output_text.delta":
      guard !completed, let text: String = root["delta"] as? String else { throw NovelTranslationError.invalidResponse }
      try addText(text, output: root["output_index"] as? Int ?? 0, content: root["content_index"] as? Int ?? 0)
    case "response.output_text.done":
      guard !completed, let text: String = root["text"] as? String else { throw NovelTranslationError.invalidResponse }
      try addText(text, output: root["output_index"] as? Int ?? 0, content: root["content_index"] as? Int ?? 0, replacing: true)
    case "response.content_part.added", "response.content_part.done":
      if let part: [String: Any] = root["part"] as? [String: Any], part["type"] as? String == "refusal" { throw NovelTranslationError.invalidResponse }
    case "response.output_item.added", "response.output_item.done":
      if let item: [String: Any] = root["item"] as? [String: Any] { try validateResponseItem(item) }
    case "response.completed":
      guard !completed else { throw NovelTranslationError.invalidResponse }
      let response: [String: Any] = root["response"] as? [String: Any] ?? [:]
      if let status: String = response["status"] as? String, status != "completed" { throw NovelTranslationError.invalidResponse }
      try validateResponse(response)
      if let text: String = response["output_text"] as? String {
        pieces.removeAll(keepingCapacity: true)
        textBytes = 0
        try addText(text)
      } else if let output: [[String: Any]] = response["output"] as? [[String: Any]] {
        pieces.removeAll(keepingCapacity: true)
        textBytes = 0
        for (index, item): (Int, [String: Any]) in output.enumerated() {
          try validateResponseItem(item)
          let content: [[String: Any]] = item["content"] as? [[String: Any]] ?? []
          for (partIndex, part): (Int, [String: Any]) in content.enumerated() where ["output_text", "text"].contains(part["type"] as? String ?? "") {
            guard let text: String = part["text"] as? String else { throw NovelTranslationError.invalidResponse }
            try addText(text, output: index, content: partIndex)
          }
        }
      }
      completed = true
    default:
      break
    }
  }

  private func validateResponse(_ response: [String: Any]) throws {
    try validateError(response)
    if let status: String = response["status"] as? String, ["failed", "incomplete", "cancelled"].contains(status) { throw NovelTranslationError.invalidResponse }
    if let incomplete: Any = response["incomplete_details"], !(incomplete is NSNull) { throw NovelTranslationError.invalidResponse }
    for item: [String: Any] in response["output"] as? [[String: Any]] ?? [] { try validateResponseItem(item) }
  }

  private func validateResponseItem(_ item: [String: Any]) throws {
    if let status: String = item["status"] as? String, ["failed", "incomplete", "cancelled"].contains(status) { throw NovelTranslationError.invalidResponse }
    for part: [String: Any] in item["content"] as? [[String: Any]] ?? [] {
      if part["type"] as? String == "refusal" { throw NovelTranslationError.invalidResponse }
    }
  }

  private mutating func consumeMessage(_ root: [String: Any]) throws {
    let type: String = root["type"] as? String ?? eventName
    switch type {
    case "message_start":
      guard !messageStarted, !completed, let message: [String: Any] = root["message"] as? [String: Any] else { throw NovelTranslationError.invalidResponse }
      try validateError(message)
      messageStarted = true
      if let reason: String = message["stop_reason"] as? String { try setMessageStopReason(reason) }
      let content: [[String: Any]] = message["content"] as? [[String: Any]] ?? []
      for (index, block): (Int, [String: Any]) in content.enumerated() {
        blockTypes[index] = block["type"] as? String ?? ""
        if block["type"] as? String == "text", let text: String = block["text"] as? String { try addText(text, content: index) }
      }
    case "content_block_start":
      guard messageStarted, !completed, let index: Int = root["index"] as? Int,
            index >= 0, index < 4096, blockTypes[index] == nil,
            let block: [String: Any] = root["content_block"] as? [String: Any] else { throw NovelTranslationError.invalidResponse }
      blockTypes[index] = block["type"] as? String ?? ""
      if block["type"] as? String == "text", let text: String = block["text"] as? String { try addText(text, content: index) }
    case "content_block_delta":
      guard messageStarted, !completed, let delta: [String: Any] = root["delta"] as? [String: Any] else { throw NovelTranslationError.invalidResponse }
      if delta["type"] as? String == "text_delta" {
        let index: Int = root["index"] as? Int ?? 0
        guard blockTypes[index] == nil || blockTypes[index] == "text", let text: String = delta["text"] as? String else { throw NovelTranslationError.invalidResponse }
        try addText(text, content: index)
      }
    case "message_delta":
      guard messageStarted, !completed, let delta: [String: Any] = root["delta"] as? [String: Any] else { throw NovelTranslationError.invalidResponse }
      if let reason: String = delta["stop_reason"] as? String { try setMessageStopReason(reason) }
    case "message_stop":
      guard messageStarted, !completed, stopReason != nil else { throw NovelTranslationError.invalidResponse }
      completed = true
    case "ping", "content_block_stop":
      break
    default:
      break
    }
  }

  private mutating func setMessageStopReason(_ reason: String) throws {
    guard ["end_turn", "stop_sequence"].contains(reason) else { throw NovelTranslationError.invalidResponse }
    stopReason = reason
  }

  private mutating func consumeCandidate(_ root: [String: Any]) throws {
    if let feedback: [String: Any] = root["promptFeedback"] as? [String: Any],
       let reason: String = feedback["blockReason"] as? String, !reason.isEmpty, reason != "BLOCK_REASON_UNSPECIFIED" { throw NovelTranslationError.invalidResponse }
    let candidates: [[String: Any]] = root["candidates"] as? [[String: Any]] ?? []
    for candidate: [String: Any] in candidates where candidate["index"] as? Int ?? 0 == 0 {
      let content: [String: Any] = candidate["content"] as? [String: Any] ?? [:]
      for part: [String: Any] in content["parts"] as? [[String: Any]] ?? [] where part["thought"] as? Bool != true {
        if let text: String = part["text"] as? String, !text.isEmpty {
          guard !completed else { throw NovelTranslationError.invalidResponse }
          try addText(text)
        }
      }
      if let ratings: [[String: Any]] = candidate["safetyRatings"] as? [[String: Any]], ratings.contains(where: { $0["blocked"] as? Bool == true }) { throw NovelTranslationError.invalidResponse }
      if let reason: String = candidate["finishReason"] as? String, !reason.isEmpty, reason != "FINISH_REASON_UNSPECIFIED" {
        guard reason == "STOP", !completed else { throw NovelTranslationError.invalidResponse }
        completed = true
      }
    }
  }
}

struct NovelTranslationResponseBody {
  private enum Encoding {
    case undecided
    case json
    case events
  }

  private var encoding: Encoding
  private var decoder: NovelTranslationStreamDecoder
  private var buffered: Data = Data()
  private var failed: Bool = false

  init(configuration: NovelTranslationConfiguration, contentType: String) {
    decoder = NovelTranslationStreamDecoder(configuration: configuration)
    let mime: String = contentType.components(separatedBy: ";").first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    if mime == "text/event-stream" { encoding = .events }
    else if mime == "application/json" || mime.hasSuffix("+json") { encoding = .json }
    else { encoding = .undecided }
  }

  mutating func append(_ data: Data) throws {
    guard !failed else { throw NovelTranslationError.invalidResponse }
    do {
      if encoding == .events {
        try decoder.append(data)
        return
      }
      guard data.count <= NovelTranslationStreamDecoder.maximumResponseBytes - buffered.count else { throw NovelTranslationError.invalidResponse }
      buffered.append(data)
      guard encoding == .undecided else { return }
      let prefix: [UInt8] = Array(buffered.prefix(4096))
      var index: Int = 0
      if prefix.first == 0xEF {
        guard prefix.count >= 3 else { return }
        guard Array(prefix.prefix(3)) == [0xEF, 0xBB, 0xBF] else { throw NovelTranslationError.invalidResponse }
        index = 3
      }
      while index < prefix.count, [UInt8(9), 10, 13, 32].contains(prefix[index]) { index += 1 }
      guard index < prefix.count else {
        guard buffered.count < 4096 else { throw NovelTranslationError.invalidResponse }
        return
      }
      if prefix[index] == 123 || prefix[index] == 91 { encoding = .json }
      else {
        encoding = .events
        try decoder.append(buffered)
        buffered.removeAll(keepingCapacity: false)
      }
    } catch {
      failed = true
      throw error
    }
  }

  mutating func finish() throws -> Data {
    guard !failed else { throw NovelTranslationError.invalidResponse }
    do {
      switch encoding {
      case .events:
        return try decoder.finish()
      case .json:
        guard let _: [String: Any] = try? JSONSerialization.jsonObject(with: buffered) as? [String: Any] else { throw NovelTranslationError.invalidResponse }
        return buffered
      case .undecided:
        throw NovelTranslationError.invalidResponse
      }
    } catch {
      failed = true
      throw error
    }
  }
}
