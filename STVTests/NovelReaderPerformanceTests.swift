import XCTest
import UIKit
@testable import STV

@MainActor
final class NovelReaderPerformanceTests: XCTestCase {
  func testChapterCacheKeepsNearestEntriesAndEvictsFarEntry() {
    var cache = NovelChapterCache<String>(capacity: 2)
    cache.insert("chapter 1", for: 1, around: 1)
    cache.insert("chapter 2", for: 2, around: 2)
    cache.insert("chapter 10", for: 10, around: 10)
    XCTAssertNil(cache.value(for: 1))
    XCTAssertEqual(cache.value(for: 2), "chapter 2")
    XCTAssertEqual(cache.value(for: 10), "chapter 10")
    cache.removeValue(for: 2)
    XCTAssertNil(cache.value(for: 2))
  }

  func testProgressCommitterCoalescesUpdatesAndWritesLatestValue() async throws {
    let committer = NovelProgressCommitter(delayNanoseconds: 10_000_000)
    var writes: [(NovelProgressUpdate, Bool)] = []
    let handler: NovelProgressCommitter.Handler = { update, forced in writes.append((update, forced)) }
    committer.submit(NovelProgressUpdate(chapter: 1, offset: 100), handler: handler)
    committer.submit(NovelProgressUpdate(chapter: 1, offset: 200), handler: handler)
    committer.submit(NovelProgressUpdate(chapter: 2, offset: 12), handler: handler)
    try await Task.sleep(for: .milliseconds(40))
    XCTAssertEqual(writes.count, 1)
    XCTAssertEqual(writes.first?.0, NovelProgressUpdate(chapter: 2, offset: 12))
    XCTAssertEqual(writes.first?.1, false)
  }

  func testProgressCommitterCancelAndFlushKeepsFinalProgress() {
    let committer = NovelProgressCommitter(delayNanoseconds: 5_000_000_000)
    var writes: [(NovelProgressUpdate, Bool)] = []
    committer.submit(NovelProgressUpdate(chapter: 4, offset: 876), handler: { update, forced in
      writes.append((update, forced))
    })
    committer.cancelAndFlush()
    XCTAssertEqual(writes.count, 1)
    XCTAssertEqual(writes[0].0, NovelProgressUpdate(chapter: 4, offset: 876))
    XCTAssertTrue(writes[0].1)
  }

  func testPaginatorKeepsPageRangesStableAcrossCachedReads() throws {
    let store = NovelStore.shared
    let text = "第一章\n" + String(repeating: "正文内容，保持分页结果一致。\n", count: 120)
    let parsed = NovelParsed(
      title: "分页性能测试",
      author: "测试",
      text: text,
      chapters: [NovelChapter(title: "第一章", start: 0, end: (text as NSString).length)],
      cover: nil
    )
    let book = try store.add(parsed, format: "txt")
    defer { store.remove(book) }
    let paginator = NovelPaginator(book: book)
    let style = NovelPageStyle(
      size: CGSize(width: 280, height: 480),
      fontSize: 18,
      lineSpacing: 0.5,
      indent: true,
      fontID: "system",
      text: .black,
      secondary: .gray,
      background: .white,
      highlight: .green
    )
    XCTAssertTrue(paginator.configure(style))
    XCTAssertFalse(paginator.cachedSourceChapters.contains(0))
    let first = paginator.chapter(0)
    XCTAssertTrue(paginator.cachedSourceChapters.contains(0))
    XCTAssertTrue(paginator.cachedLayoutChapters.contains(0))
    let second = paginator.chapter(0)
    XCTAssertFalse(first.pages.isEmpty)
    XCTAssertEqual(first.pages, second.pages)
    XCTAssertEqual(first.text.string, second.text.string)
    paginator.invalidate(chapter: 0)
    XCTAssertFalse(paginator.cachedSourceChapters.contains(0))
    XCTAssertFalse(paginator.cachedLayoutChapters.contains(0))
    let afterInvalidation = paginator.chapter(0)
    XCTAssertEqual(first.pages, afterInvalidation.pages)
    XCTAssertEqual(first.text.string, afterInvalidation.text.string)
  }
}
