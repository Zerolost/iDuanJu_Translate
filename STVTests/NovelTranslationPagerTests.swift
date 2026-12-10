import XCTest
import UIKit
@testable import STV

@MainActor
final class NovelTranslationPagerTests: XCTestCase {
    func testWhenPageIdleWaitsForCancelledInteractiveTransition() throws {
        let controller = try makePagerController()
        let pageController = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
        controller.pageViewController(pageController, willTransitionTo: [UIViewController()])

        var didRun = false
        controller.whenPageIdle { didRun = true }
        XCTAssertFalse(didRun)
        XCTAssertTrue(controller.isPageTransitioning)

        controller.pageViewController(pageController, didFinishAnimating: true, previousViewControllers: [], transitionCompleted: false)
        XCTAssertTrue(didRun)
        XCTAssertFalse(controller.isPageTransitioning)
    }

    func testWhenPageIdleWaitsForCompletedInteractiveTransition() throws {
        let controller = try makePagerController()
        let pageController = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
        controller.pageViewController(pageController, willTransitionTo: [UIViewController()])

        var didRun = false
        controller.whenPageIdle { didRun = true }
        XCTAssertFalse(didRun)

        controller.pageViewController(pageController, didFinishAnimating: true, previousViewControllers: [], transitionCompleted: true)
        XCTAssertTrue(didRun)
        XCTAssertFalse(controller.isPageTransitioning)
    }

    private func makePagerController() throws -> NovelPagerController {
        let store = NovelStore.shared
        let text = "Chapter\nBody"
        let parsed = NovelParsed(
            title: "Pager transition test",
            author: "QA",
            text: text,
            chapters: [NovelChapter(title: "Chapter", start: 0, end: (text as NSString).length)],
            cover: nil
        )
        let book = try store.add(parsed, format: "txt")
        defer { store.remove(book) }
        return NovelPagerController(paginator: NovelPaginator(book: book), start: NovelPageRef(chapter: 0, index: 0))
    }
}
