import XCTest
import UIKit
@testable import STV

private actor MangaTranslationTestWorker {
  private var pending: [String: CheckedContinuation<UIImage, Error>] = [:]
  private var progress: [String: @Sendable (Double) -> Void] = [:]
  private(set) var started: [String] = []

  func run(_ request: MangaTranslationRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> UIImage {
    started.append(request.pageKey)
    self.progress[request.pageKey] = progress
    return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UIImage, Error>) -> Void in pending[request.pageKey] = continuation }
  }

  func report(_ key: String, value: Double) { progress[key]?(value) }

  func finish(_ key: String, fail: Bool = false) {
    let continuation: CheckedContinuation<UIImage, Error>? = pending.removeValue(forKey: key)
    progress[key] = nil
    if fail { continuation?.resume(throwing: NSError(domain: "MangaTest", code: 1)) }
    else { continuation?.resume(returning: UIImage()) }
  }

  func finishAll() {
    for key: String in Array(pending.keys) { finish(key) }
  }
}

@MainActor
final class MangaTranslationQueueTests: XCTestCase {
  private func requests(_ chapter: String, count: Int) -> [MangaTranslationRequest] {
    (0..<count).map { (index: Int) -> MangaTranslationRequest in MangaTranslationRequest(pageKey: chapter + "#" + String(index), url: "fixture://" + chapter + "/" + String(index), headers: [:]) }
  }

  private func settle(_ condition: @escaping @MainActor () async -> Bool) async {
    for _: Int in 0..<400 {
      if await condition() { return }
      try? await Task.sleep(nanoseconds: 1_000_000)
    }
    XCTFail("Queue did not settle")
  }

  func testChapterQueuePrioritizesSelectedPageAndProgressIsMonotonic() async {
    let worker: MangaTranslationTestWorker = MangaTranslationTestWorker()
    let controller: MangaTranslationController = MangaTranslationController(operation: { (request: MangaTranslationRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> UIImage in try await worker.run(request, progress: progress) })
    let pages: [MangaTranslationRequest] = requests("chapter", count: 5)
    controller.updateVisiblePages(pages, selectedPageKey: "chapter#3", translateAllPages: true, visiblePageKeys: ["chapter#3"])
    controller.setAutomaticMode(true)
    await settle { await worker.started.count == 2 }
    let initialStarted: [String] = await worker.started
    XCTAssertEqual(Set(initialStarted), ["chapter#3", "chapter#0"])
    XCTAssertEqual(controller.activeTaskCount, 2)
    XCTAssertEqual(controller.currentProgress ?? -1, 0, accuracy: 0.0001)
    await worker.report("chapter#3", value: 0.5)
    await settle { (controller.currentProgress ?? 0) >= 0.1 }
    let previous: Double = controller.currentProgress ?? 0
    await worker.report("chapter#3", value: 0.1)
    controller.selectPage("chapter#4")
    XCTAssertGreaterThanOrEqual(controller.currentProgress ?? 0, previous)
    await worker.finish("chapter#3")
    await settle { await worker.started.count == 3 }
    let reprioritizedStarted: [String] = await worker.started
    XCTAssertEqual(reprioritizedStarted.last, "chapter#4")
    XCTAssertGreaterThanOrEqual(controller.currentProgress ?? 0, 0.2)
    XCTAssertLessThanOrEqual(controller.retainedPageImageCount, 1)
    controller.setAutomaticMode(false)
    await worker.finishAll()
    await settle { controller.activeTaskCount == 0 }
    XCTAssertNil(controller.currentProgress)
  }

  func testCancelledWorkersOccupySlotsUntilTheyActuallyExit() async {
    let worker: MangaTranslationTestWorker = MangaTranslationTestWorker()
    let controller: MangaTranslationController = MangaTranslationController(operation: { (request: MangaTranslationRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> UIImage in try await worker.run(request, progress: progress) })
    controller.updateVisiblePages(requests("old", count: 4), selectedPageKey: "old#0", translateAllPages: true, visiblePageKeys: ["old#0"])
    controller.setAutomaticMode(true)
    await settle { await worker.started.count == 2 }
    controller.updateVisiblePages(requests("new", count: 3), selectedPageKey: "new#2", translateAllPages: true, visiblePageKeys: ["new#2"])
    XCTAssertEqual(controller.activeTaskCount, 2)
    XCTAssertNil(controller.pageState(for: "old#0").image)
    await worker.finishAll()
    await settle { await worker.started.count == 4 }
    let switchedStarted: [String] = await worker.started
    XCTAssertEqual(Set(switchedStarted.suffix(2)), ["new#2", "new#0"])
    XCTAssertNil(controller.pageState(for: "old#0").image)
    controller.setAutomaticMode(false)
    await worker.finishAll()
    await settle { controller.activeTaskCount == 0 }
  }

  func testFailureRetryAndOffscreenCompletedPageCanReload() async {
    let worker: MangaTranslationTestWorker = MangaTranslationTestWorker()
    let controller: MangaTranslationController = MangaTranslationController(operation: { (request: MangaTranslationRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> UIImage in try await worker.run(request, progress: progress) })
    let pages: [MangaTranslationRequest] = requests("reload", count: 2)
    controller.updateVisiblePages(pages, selectedPageKey: "reload#0", translateAllPages: true, visiblePageKeys: ["reload#0"])
    controller.setAutomaticMode(true)
    await settle { await worker.started.count == 2 }
    await worker.finish("reload#0", fail: true)
    await worker.finish("reload#1")
    await settle { controller.activeTaskCount == 0 }
    XCTAssertEqual(controller.retainedPageImageCount, 0)
    let previous: Double = controller.currentProgress ?? 0
    controller.retryFailedPages()
    await settle { await worker.started.count == 3 }
    await worker.finish("reload#0")
    await settle { controller.activeTaskCount == 0 }
    XCTAssertGreaterThanOrEqual(controller.currentProgress ?? 0, previous)
    controller.updateVisiblePages(pages, selectedPageKey: "reload#1", translateAllPages: true, visiblePageKeys: ["reload#1"])
    XCTAssertNil(controller.pageState(for: "reload#0").image)
    await settle { await worker.started.count == 4 }
    await worker.finish("reload#1")
    await settle { controller.pageState(for: "reload#1").hasTranslation }
    XCTAssertEqual(controller.currentProgress ?? 0, 1, accuracy: 0.0001)
    XCTAssertEqual(controller.retainedPageImageCount, 1)
    controller.setAutomaticMode(false)
  }

  func testSwitchOffOnRejectsStaleCompletionWithSameRequestID() async {
    let worker: MangaTranslationTestWorker = MangaTranslationTestWorker()
    let controller: MangaTranslationController = MangaTranslationController(operation: { (request: MangaTranslationRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> UIImage in try await worker.run(request, progress: progress) })
    let pages: [MangaTranslationRequest] = requests("toggle", count: 1)
    controller.updateVisiblePages(pages, selectedPageKey: "toggle#0")
    controller.setAutomaticMode(true)
    await settle { await worker.started.count == 1 }
    controller.setAutomaticMode(false)
    await worker.finish("toggle#0")
    await settle { controller.activeTaskCount == 0 }
    XCTAssertFalse(controller.pageState(for: "toggle#0").hasTranslation)
    controller.setAutomaticMode(true)
    await settle { await worker.started.count == 2 }
    await worker.finish("toggle#0")
    await settle { controller.pageState(for: "toggle#0").hasTranslation }
    controller.setAutomaticMode(false)
  }
}
