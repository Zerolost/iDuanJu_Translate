import XCTest
import UIKit
@testable import STV

@MainActor
final class NovelTranslationRuntimeTests: XCTestCase {
  func testRapidNextChapterSelectionSharesInFlightAndCancelsOnlyObsolete() async throws {
    let spy = RuntimeSpy()
    let gate = RuntimeGate()
    let store = makeStore(spy: spy, translateGate: gate)
    let book = try makeBook(chapters: 12)
    defer {
      store.cancelPrefetch(book: book)
      for chapter in book.chapters.indices { gate.open(chapter) }
      NovelStore.shared.remove(book)
    }

    store.prefetch(book: book, around: 0)
    try await waitUntil { spy.translationCount(0) == 1 && spy.translationCount(1) == 1 && spy.translationCount(2) == 1 }
    XCTAssertEqual(store.currentProgress ?? -1, 0)
    XCTAssertEqual(spy.loadedChapters, [0, 1, 2])

    store.prefetch(book: book, around: 1)
    XCTAssertEqual(spy.translationCount(1), 1, "promoting chapter 1 must reuse its in-flight task")
    XCTAssertNotNil(store.currentProgress)

    for chapter in [0, 1, 2, 3] { gate.open(chapter) }
    let chapterOne = "orig-1"
    try await waitUntil { store.storedText(book: book, chapter: 1, original: chapterOne) != nil }
    XCTAssertEqual(spy.translationCount(1), 1)
    try await waitUntil { spy.cancelledChapters.contains(0) }
    XCTAssertEqual(spy.cancelledChapters, [0])
    try await waitUntil { store.currentProgress == nil }
  }

  func testForegroundChapterIsNotBlockedByFutureChapterLoads() async throws {
    let spy = RuntimeSpy()
    let gate = RuntimeGate()
    let store = makeStore(spy: spy, loadGate: gate)
    let book = try makeBook(chapters: 9)
    defer { NovelStore.shared.remove(book) }

    gate.open(0)
    store.prefetch(book: book, around: 0)
    try await waitUntil {
      store.storedText(book: book, chapter: 0, original: "orig-0") != nil
    }
    XCTAssertTrue(gate.isWaiting(1), "background chapter 1 must still be loading")
    try await waitUntil { store.currentProgress == nil }
    XCTAssertNil(store.currentProgress, "foreground progress clears when the visible chapter finishes")
    XCTAssertTrue(store.readerHasPendingWork, "blocked background loaders remain pending")
    XCTAssertNil(store.readerQueueProgress, "background loading without translation progress is indeterminate")
    store.cancelPrefetch(book: book)
    XCTAssertNil(store.readerQueueProgress)
    XCTAssertFalse(store.readerHasPendingWork)
    for chapter in 1...8 { gate.open(chapter) }
  }

  func testPrefetchLoadsStayBounded() async throws {
    let spy = RuntimeSpy()
    let gate = RuntimeGate()
    let store = makeStore(spy: spy, loadGate: gate)
    let book = try makeBook(chapters: 12)
    defer {
      store.cancelPrefetch(book: book)
      for chapter in book.chapters.indices { gate.open(chapter) }
      NovelStore.shared.remove(book)
    }

    store.prefetch(book: book, around: 0)
    try await waitUntil { spy.loadCount(0) == 1 && spy.loadCount(1) == 1 && spy.loadCount(2) == 1 }
    XCTAssertLessThanOrEqual(spy.peakLoads, 3)
    XCTAssertLessThanOrEqual(spy.peakBackgroundLoads, 2)
    for chapter in [0, 1, 2] { gate.open(chapter) }
  }

  func testProgressIsMonotonicAndClearsWhenIdle() async throws {
    let spy = RuntimeSpy()
    let store = makeStore(spy: spy, progressSteps: [0, 0.25, 0.75, 0.5])
    let book = try makeBook(chapters: 6)
    defer { NovelStore.shared.remove(book) }

    store.prefetch(book: book, around: 0)
    var samples: [Double] = []
    try await waitUntil {
      if let value = store.currentProgress { samples.append(value) }
      return store.storedText(book: book, chapter: 0, original: "orig-0") != nil
    }
    XCTAssertEqual(samples.first ?? -1, 0)
    XCTAssertTrue(samples.contains { $0 >= 0.75 })
    XCTAssertTrue(zip(samples, samples.dropFirst()).allSatisfy { (pair: (Double, Double)) -> Bool in pair.0 <= pair.1 })
    try await waitUntil { store.currentProgress == nil }
  }

  func testThreeConsecutiveChaptersReuseCompletedCacheOnPromotion() async throws {
    let spy = RuntimeSpy()
    let store = makeStore(spy: spy)
    let book = try makeBook(chapters: 4)
    defer { NovelStore.shared.remove(book) }

    store.prefetch(book: book, around: 0)
    try await waitUntil {
      (0...3).allSatisfy { store.storedText(book: book, chapter: $0, original: "orig-\($0)") != nil } && !store.readerHasPendingWork
    }
    XCTAssertEqual(spy.translationCount(0), 1)
    XCTAssertEqual(spy.translationCount(1), 1)
    XCTAssertEqual(spy.translationCount(2), 1)
    XCTAssertEqual(spy.translationCount(3), 1)
    for chapter in 1...3 {
      store.prefetch(book: book, around: chapter)
      XCTAssertNil(store.currentProgress)
      XCTAssertEqual(spy.translationCount(chapter), 1)
    }
    XCTAssertNil(store.readerQueueProgress)
    XCTAssertFalse(store.readerHasPendingWork)
    XCTAssertEqual(store.activePrefetchCount, 0)
  }

  func testBackgroundFailurePromotesToOneRetryWithoutRetryStorm() async throws {
    let spy = RuntimeSpy()
    let store = makeStore(spy: spy, failFirstTranslationChapters: [1])
    let book = try makeBook(chapters: 7)
    defer { NovelStore.shared.remove(book) }

    store.prefetch(book: book, around: 0)
    try await waitUntil { spy.translationCount(1) == 1 }
    try await waitUntil { !store.readerHasPendingWork && store.activePrefetchCount < 3 }
    XCTAssertNil(store.storedText(book: book, chapter: 1, original: "orig-1"))
    store.prefetch(book: book, around: 0)
    try await Task.sleep(nanoseconds: 40_000_000)
    XCTAssertEqual(spy.translationCount(1), 1)
    store.prefetch(book: book, around: 1)
    try await waitUntil { store.storedText(book: book, chapter: 1, original: "orig-1") != nil }
    XCTAssertEqual(spy.translationCount(1), 2)
    store.prefetch(book: book, around: 1)
    try await Task.sleep(nanoseconds: 40_000_000)
    XCTAssertEqual(spy.translationCount(1), 2)
  }

  func testBackgroundProgressDoesNotMaskForegroundZero() async throws {
    let spy = RuntimeSpy()
    let gate = RuntimeGate()
    let store = makeStore(spy: spy, translateGate: gate, progressSteps: [0.5])
    let book = try makeBook(chapters: 7)
    defer {
      store.cancelPrefetch(book: book)
      for chapter in book.chapters.indices { gate.open(chapter) }
      NovelStore.shared.remove(book)
    }

    store.prefetch(book: book, around: 0)
    try await waitUntil { spy.translationCount(0) == 1 && spy.translationCount(1) == 1 && spy.translationCount(2) == 1 }
    XCTAssertEqual(store.currentProgress ?? -1, 0)
    XCTAssertTrue(store.readerHasPendingWork)
    XCTAssertNil(store.readerQueueProgress)
    gate.open(1)
    gate.open(2)
    try await waitUntil { (store.readerQueueProgress ?? 0) > 0 }
    XCTAssertEqual(store.currentProgress ?? -1, 0)
    XCTAssertGreaterThan(store.readerQueueProgress ?? 0, 0)
    gate.open(0)
    try await waitUntil { store.currentProgress == nil }
  }

  func testCancelReenterIgnoresStaleCompletionAndCleansIdleState() async throws {
    let spy = RuntimeSpy()
    let gate = RuntimeGate()
    let store = makeStore(spy: spy, loadGate: gate)
    let book = try makeBook(chapters: 8)
    defer { NovelStore.shared.remove(book) }

    store.prefetch(book: book, around: 0)
    try await waitUntil { spy.loadCount(0) == 1 }
    store.prefetch(book: book, around: 4)
    try await waitUntil { spy.loadCount(4) == 1 }
    store.prefetch(book: book, around: 0)
    try await waitUntil { spy.loadCount(0) == 2 }
    for chapter in 0..<8 { gate.open(chapter) }
    try await waitUntil { store.storedText(book: book, chapter: 0, original: "orig-0") != nil }
    try await waitUntil { !store.readerHasPendingWork && store.currentProgress == nil }
    XCTAssertEqual(spy.translationCount(0), 1, "the cancelled loader must not launch a stale translation")
    XCTAssertNil(store.currentProgress)
    XCTAssertNil(store.readerQueueProgress)
    XCTAssertEqual(store.activePrefetchCount, 0)
    store.readerEnabled = false
    XCTAssertNil(store.readerQueueProgress)
    XCTAssertFalse(store.readerHasPendingWork)
    XCTAssertEqual(store.activePrefetchCount, 0)
  }

  func testEndpointChangeKeepsAPIKeyButClearsCustomAuthorization() async throws {
    let spy = RuntimeSpy()
    let store = makeStore(spy: spy)
    store.setAPIKey("sk-runtime-test")
    store.setAuthorizationHeader("Bearer old")
    var next = store.configuration
    next.endpoint = "https://other-host.test/v1"
    store.update(next)
    XCTAssertEqual(store.apiKey, "sk-runtime-test")
    XCTAssertTrue(store.authorizationHeader.isEmpty)
    XCTAssertNil(store.currentProgress)
    XCTAssertEqual(store.status, .ready)

    store.setAuthorizationHeader("Bearer new")
    var sameOrigin = store.configuration
    sameOrigin.model = "gpt-4o"
    store.update(sameOrigin)
    XCTAssertEqual(store.authorizationHeader, "Bearer new")
    XCTAssertEqual(store.apiKey, "sk-runtime-test")
    store.clearAPIKey()
    store.clearAuthorizationHeader()
  }

  func testScrollIdleCommitRunsAndPreservesRequestedOffset() async throws {
    let handle = NovelPagerHandle()
    let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
    scroll.contentSize = CGSize(width: 320, height: 2000)
    scroll.setContentOffset(CGPoint(x: 0, y: 120), animated: false)
    handle.scrollView = scroll
    var committedOffset: CGFloat = -1
    let committed = expectation(description: "scroll idle commit")
    handle.whenScrollIdle {
      committedOffset = scroll.contentOffset.y
      scroll.contentOffset = CGPoint(x: 0, y: 0)
      committed.fulfill()
    }
    await fulfillment(of: [committed], timeout: 2)
    XCTAssertEqual(committedOffset, 120)
    try await Task.sleep(nanoseconds: 60_000_000)
    XCTAssertEqual(scroll.contentOffset.y, 120, "idle commit must restore the requested reading offset")
    handle.cancelIdleActions()
  }

  private func makeBook(chapters: Int) throws -> NovelBook {
    var text = ""
    var list: [NovelChapter] = []
    for index in 0..<chapters {
      let title = "第\(index + 1)章"
      let body = "\(title)\n正文\(index)"
      if !text.isEmpty { text += "\n" }
      let startOffset = (text as NSString).length
      text += body
      list.append(NovelChapter(title: title, start: startOffset, end: (text as NSString).length))
    }
    let parsed = NovelParsed(title: "Runtime test", author: "QA", text: text, chapters: list, cover: nil)
    return try NovelStore.shared.add(parsed, format: "txt")
  }

  private func makeStore(spy: RuntimeSpy, loadGate: RuntimeGate? = nil, translateGate: RuntimeGate? = nil, progressSteps: [Double] = [], failFirstTranslationChapters: Set<Int> = []) -> NovelTranslationStore {
    let defaults = UserDefaults(suiteName: "stv.runtime.tests.\(UUID().uuidString)") ?? .standard
    let loader: NovelTranslationStore.ChapterLoader = { book, chapter in
      spy.beginLoad(chapter)
      defer { spy.endLoad(chapter) }
      if let gate = loadGate { await gate.wait(chapter) }
      try Task.checkCancellation()
      return "orig-\(chapter)"
    }
    let failurePlan = RuntimeFailurePlan(chapters: failFirstTranslationChapters)
    let translator: NovelTranslationStore.ChapterTranslator = { _, _, _, original, _, progress in
      spy.beginTranslate(original)
      defer { spy.endTranslate(original) }
      let chapter: Int = Int(original.split(separator: "-").last ?? "0") ?? 0
      if failurePlan.consume(chapter) { throw RuntimeTranslationError.failed }
      do {
        if let gate = translateGate { await gate.wait(Int(original.split(separator: "-").last ?? "0") ?? 0) }
        try Task.checkCancellation()
      } catch {
        let cancelledChapter: Int = Int(original.split(separator: "-").last ?? "0") ?? 0
        spy.recordCancel(cancelledChapter)
        throw error
      }
      if !progressSteps.isEmpty {
        for step in progressSteps {
          progress?(Int(step * 4), 4)
          try await Task.sleep(nanoseconds: 20_000_000)
        }
      }
      return "T-" + original
    }
    let credentials: RuntimeCredentials = RuntimeCredentials()
    let store = NovelTranslationStore(
      defaults: defaults,
      fileManager: .default,
      chapterLoader: loader,
      chapterTranslator: translator,
      keychainScope: "-\(UUID().uuidString)",
      credentialReader: { (account: String) -> String? in credentials.values[account] },
      credentialWriter: { (account: String, value: String) -> Void in credentials.values[account] = value },
      credentialDeleter: { (account: String) -> Void in credentials.values[account] = nil }
    )
    var configuration: NovelTranslationConfiguration = store.configuration
    configuration.prefetchCount = 3
    store.update(configuration)
    store.setAuthorizationHeader("Bearer runtime-test")
    store.readerEnabled = true
    XCTAssertEqual(store.authorizationHeader, "Bearer runtime-test", "test credentials must round-trip without Keychain")
    XCTAssertTrue(store.readerEnabled)
    XCTAssertTrue(store.isEnabled, "reader jobs require a working injected credential backend")
    return store
  }

  private static func index(of original: String) -> Int {
    Int(original.split(separator: "-").last ?? "0") ?? 0
  }

  private func waitUntil(timeout: TimeInterval = 3, _ condition: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if condition() { return }
      try await Task.sleep(nanoseconds: 5_000_000)
    }
    if !condition() { XCTFail("condition not met within \(timeout)s") }
  }
}

enum RuntimeTranslationError: Error {
  case failed
}

final class RuntimeFailurePlan: @unchecked Sendable {
  private let lock = NSLock()
  private var remaining: Set<Int>

  init(chapters: Set<Int>) {
    remaining = chapters
  }

  func consume(_ chapter: Int) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard remaining.remove(chapter) != nil else { return false }
    return true
  }
}

final class RuntimeSpy: @unchecked Sendable {
  private let lock = NSLock()
  private var loads: [Int: Int] = [:]
  private var translations: [Int: Int] = [:]
  private var cancellations: [Int] = []
  private var activeLoads: [Int: Int] = [:]
  private var activeBackground: [Int: Int] = [:]
  private var activeTranslations: [Int: Int] = [:]
  private var focus: Int = 0
  private(set) var peakLoads: Int = 0
  private(set) var peakBackgroundLoads: Int = 0
  private(set) var peakTranslations: Int = 0

  var loadedChapters: [Int] { lock.lock(); defer { lock.unlock() }; return loads.keys.sorted() }
  var cancelledChapters: [Int] { lock.lock(); defer { lock.unlock() }; return cancellations }

  func loadCount(_ chapter: Int) -> Int { lock.lock(); defer { lock.unlock() }; return loads[chapter] ?? 0 }
  func translationCount(_ chapter: Int) -> Int { lock.lock(); defer { lock.unlock() }; return translations[chapter] ?? 0 }

  func beginLoad(_ chapter: Int) {
    lock.lock()
    loads[chapter, default: 0] += 1
    activeLoads[chapter, default: 0] += 1
    peakLoads = max(peakLoads, activeLoads.values.reduce(0, +))
    if chapter != focus {
      activeBackground[chapter, default: 0] += 1
      peakBackgroundLoads = max(peakBackgroundLoads, activeBackground.count)
    }
    lock.unlock()
  }

  func endLoad(_ chapter: Int) {
    lock.lock()
    decrement(&activeLoads, chapter)
    decrement(&activeBackground, chapter)
    lock.unlock()
  }

  func beginTranslate(_ original: String) {
    let chapter = Self.index(of: original)
    lock.lock()
    translations[chapter, default: 0] += 1
    activeTranslations[chapter, default: 0] += 1
    peakTranslations = max(peakTranslations, activeTranslations.values.reduce(0, +))
    lock.unlock()
  }

  func endTranslate(_ original: String) {
    lock.lock()
    decrement(&activeTranslations, Self.index(of: original))
    lock.unlock()
  }

  func recordCancel(_ chapter: Int) {
    lock.lock()
    cancellations.append(chapter)
    lock.unlock()
  }

  private func decrement(_ map: inout [Int: Int], _ chapter: Int) {
    if let value = map[chapter], value > 1 { map[chapter] = value - 1 } else { map[chapter] = nil }
  }

  private static func index(of original: String) -> Int {
    Int(original.split(separator: "-").last ?? "0") ?? 0
  }
}

final class RuntimeGate: @unchecked Sendable {
  private let lock = NSLock()
  private var open: Set<Int> = []
  private var waiters: [Int: [CheckedContinuation<Void, Never>]] = [:]

  func wait(_ chapter: Int) async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      lock.lock()
      if open.contains(chapter) {
        lock.unlock()
        continuation.resume()
        return
      }
      waiters[chapter, default: []].append(continuation)
      lock.unlock()
    }
  }

  func open(_ chapter: Int) {
    lock.lock()
    open.insert(chapter)
    let list = waiters.removeValue(forKey: chapter) ?? []
    lock.unlock()
    for continuation in list { continuation.resume() }
  }

  func isWaiting(_ chapter: Int) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return !(waiters[chapter]?.isEmpty ?? true)
  }
}

@MainActor
final class RuntimeCredentials {
  var values: [String: String] = [:]
}
