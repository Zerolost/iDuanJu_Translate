import XCTest
@testable import STV

@MainActor
final class NovelMetadataPipelineTests: XCTestCase {
  func testDuplicateIdentitiesAreSentOnceAndKeepOriginalSlots() async throws {
    let gate = MetadataPipelineGate()
    let fixture = makeFixture(gate)
    let a = entry("A")
    let b = entry("B")
    let task = Task { try await fixture.pipeline.translate([b, a, b, a], snapshot: fixture.snapshot) { _, _ in } }
    try await waitUntil { await gate.callCount == 1 }
    await gate.open()
    let values = try await task.value
    XCTAssertEqual(values.map(\.title), ["T(B)", "T(A)", "T(B)", "T(A)"])
    let sent = await gate.received
    XCTAssertEqual(sent, [["B", "intro-B", "A", "intro-A"]])
    let cached = await fixture.pipeline.cached([a, b], snapshot: fixture.snapshot)
    XCTAssertEqual(cached.compactMap { $0 }.count, 2)
    XCTAssertEqual(cacheFiles(fixture.root).count, 2)
  }

  func testOwnerCancellationDoesNotCancelCoWaiter() async throws {
    let gate = MetadataPipelineGate()
    let fixture = makeFixture(gate)
    let a = entry("owner")
    let coRegistered = MetadataPipelineCounter()
    let ownerDone = MetadataPipelineCounter()
    let owner = Task<Result<[NovelMetadataTranslationValue], Error>, Never> {
      defer { ownerDone.add() }
      do { return .success(try await fixture.pipeline.translate([a], snapshot: fixture.snapshot) { _, _ in }) }
      catch { return .failure(error) }
    }
    try await waitUntil { await gate.callCount == 1 }
    let coWaiter = Task { try await fixture.pipeline.translate([a], snapshot: fixture.snapshot) { _, _ in coRegistered.add() } }
    try await waitUntil { coRegistered.count > 0 }
    owner.cancel()
    try await waitUntil { ownerDone.count == 1 }
    let result = await owner.value
    if case .failure(let error) = result { XCTAssertTrue(error is CancellationError) }
    else { XCTFail("cancelled owner unexpectedly succeeded") }
    let cancelledBeforeOpen = await gate.cancellationCount
    XCTAssertEqual(cancelledBeforeOpen, 0)
    await gate.open()
    let values = try await coWaiter.value
    XCTAssertEqual(values.map(\.title), ["T(owner)"])
    let calls = await gate.callCount
    let cancellations = await gate.cancellationCount
    XCTAssertEqual(calls, 1)
    XCTAssertEqual(cancellations, 0)
    XCTAssertEqual(cacheFiles(fixture.root).count, 1)
  }

  func testLastWaiterCancellationReturnsBeforeUncooperativeWorkAndLeavesZeroCache() async throws {
    let gate = MetadataPipelineGate(ignoreCancellation: true)
    let fixture = makeFixture(gate)
    let entries = [entry("cancel-a"), entry("cancel-b"), entry("cancel-c")]
    let done = MetadataPipelineCounter()
    let request = Task<Result<[NovelMetadataTranslationValue], Error>, Never> {
      defer { done.add() }
      do { return .success(try await fixture.pipeline.translate(entries, snapshot: fixture.snapshot) { _, _ in }) }
      catch { return .failure(error) }
    }
    try await waitUntil { await gate.callCount == 1 }
    request.cancel()
    try await waitUntil { done.count == 1 }
    try await waitUntil { await gate.cancellationCount == 1 }
    let result = await request.value
    if case .failure(let error) = result { XCTAssertTrue(error is CancellationError) }
    else { XCTFail("cancelled request unexpectedly succeeded") }
    let beforeLateCompletion = await fixture.pipeline.cached(entries, snapshot: fixture.snapshot)
    XCTAssertTrue(beforeLateCompletion.allSatisfy { $0 == nil })
    XCTAssertTrue(cacheFiles(fixture.root).isEmpty)
    await gate.open()
    let retried = try await fixture.pipeline.translate(entries, snapshot: fixture.snapshot) { _, _ in }
    XCTAssertEqual(retried.count, 3)
    let callCount = await gate.callCount
    XCTAssertEqual(callCount, 2)
    XCTAssertEqual(cacheFiles(fixture.root).count, 3)
  }

  func testSharedFailureClearsAllIdentitiesAndRetryDoesNotHang() async throws {
    let gate = MetadataPipelineGate(failFirst: true)
    let fixture = makeFixture(gate)
    let entries = [entry("failure-a"), entry("failure-b"), entry("failure-c")]
    let registered = MetadataPipelineCounter()
    let owner = Task { try await fixture.pipeline.translate(entries, snapshot: fixture.snapshot) { _, _ in } }
    try await waitUntil { await gate.callCount == 1 }
    let coWaiter = Task { try await fixture.pipeline.translate([entries[2]], snapshot: fixture.snapshot) { _, _ in registered.add() } }
    try await waitUntil { registered.count > 0 }
    await gate.open()
    do { _ = try await owner.value; XCTFail("owner should fail") } catch {}
    do { _ = try await coWaiter.value; XCTFail("co-waiter should fail") } catch {}
    let failedCache = await fixture.pipeline.cached(entries, snapshot: fixture.snapshot)
    XCTAssertTrue(failedCache.allSatisfy { $0 == nil })
    XCTAssertTrue(cacheFiles(fixture.root).isEmpty)
    let retried = try await fixture.pipeline.translate(Array(entries.reversed()), snapshot: fixture.snapshot) { _, _ in }
    XCTAssertEqual(retried.map(\.title), ["T(failure-c)", "T(failure-b)", "T(failure-a)"])
    let calls = await gate.callCount
    XCTAssertEqual(calls, 2)
  }

  func testOverlappingCallReusesInFlightIdentityAndPreservesOrder() async throws {
    let gate = MetadataPipelineGate()
    let fixture = makeFixture(gate)
    let a = entry("overlap-a")
    let b = entry("overlap-b")
    let first = Task { try await fixture.pipeline.translate([a], snapshot: fixture.snapshot) { _, _ in } }
    try await waitUntil { await gate.callCount == 1 }
    let second = Task { try await fixture.pipeline.translate([b, a, b], snapshot: fixture.snapshot) { _, _ in } }
    try await waitUntil { await gate.callCount == 2 }
    await gate.open()
    let firstValues = try await first.value
    let secondValues = try await second.value
    XCTAssertEqual(firstValues.map(\.title), ["T(overlap-a)"])
    XCTAssertEqual(secondValues.map(\.title), ["T(overlap-b)", "T(overlap-a)", "T(overlap-b)"])
    let sent = await gate.received.flatMap { $0 }
    XCTAssertEqual(sent.filter { $0 == a.title }.count, 1)
    XCTAssertEqual(sent.filter { $0 == b.title }.count, 1)
  }

  private func makeFixture(_ gate: MetadataPipelineGate) -> (pipeline: NovelMetadataTranslationPipeline, snapshot: NovelMetadataTranslationModel.Snapshot, root: URL) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("metadata-pipeline-\(UUID().uuidString)", isDirectory: true)
    let configuration = NovelTranslationConfiguration(endpoint: "https://unused.invalid/v1", model: "offline-test")
    let snapshot = NovelMetadataTranslationModel.Snapshot(configuration: configuration, key: "", authorizationHeader: "", revision: UUID().uuidString, credentialFingerprint: "test", cacheScope: UUID().uuidString)
    let pipeline = NovelMetadataTranslationPipeline(cacheRoot: root, translator: { _, lines, progress in
      try await gate.translate(lines, progress: progress)
    })
    return (pipeline, snapshot, root)
  }

  private func entry(_ name: String) -> NovelMetadataTranslationEntry {
    NovelMetadataTranslationEntry(sourceID: name, title: name, intro: "intro-\(name)")
  }

  private func cacheFiles(_ root: URL) -> [String] {
    let directory = root.appendingPathComponent("metadata-translations", isDirectory: true)
    return (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
  }

  private func waitUntil(timeout: TimeInterval = 3, _ condition: @escaping () async -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if await condition() { return }
      try await Task.sleep(nanoseconds: 5_000_000)
    }
    XCTFail("condition not met within \(timeout)s")
    throw MetadataPipelineFailure.timeout
  }
}

private final class MetadataPipelineCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var stored = 0
  var count: Int { lock.lock(); defer { lock.unlock() }; return stored }
  func add() { lock.lock(); stored += 1; lock.unlock() }
}

private actor MetadataPipelineGate {
  private var calls: [[String]] = []
  private var opened = false
  private var failFirst: Bool
  private let ignoreCancellation: Bool
  private var cancellations = 0
  private var pending: [Int: CheckedContinuation<Void, Error>] = [:]
  private var cancelledCalls: Set<Int> = []

  init(failFirst: Bool = false, ignoreCancellation: Bool = false) {
    self.failFirst = failFirst
    self.ignoreCancellation = ignoreCancellation
  }

  func translate(_ lines: [String], progress: NovelTranslationProgress?) async throws -> [String] {
    calls.append(lines)
    let call = calls.count
    progress?(0, max(1, lines.count))
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        if cancelledCalls.remove(call) != nil {
          continuation.resume(throwing: CancellationError())
        } else if opened {
          continuation.resume()
        } else {
          pending[call] = continuation
        }
      }
    } onCancel: {
      Task { await self.cancel(call) }
    }
    try Task.checkCancellation()
    if failFirst && call == 1 { throw MetadataPipelineFailure.expected }
    progress?(lines.count, max(1, lines.count))
    return lines.map { "T(" + $0 + ")" }
  }

  func open() {
    opened = true
    let values = pending
    pending = [:]
    for continuation in values.values { continuation.resume() }
  }

  func cancel(_ call: Int) {
    cancellations += 1
    if ignoreCancellation { return }
    if let continuation = pending.removeValue(forKey: call) {
      continuation.resume(throwing: CancellationError())
    } else {
      cancelledCalls.insert(call)
    }
  }

  var callCount: Int { calls.count }
  var cancellationCount: Int { cancellations }
  var received: [[String]] { calls }
}

private enum MetadataPipelineFailure: Error {
  case expected
  case timeout
}
