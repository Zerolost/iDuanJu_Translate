# Real-source ranking compatibility — 2026-11-17

> Upstream historical evidence only. This records the iOS side of a joint upstream investigation; it is not current fork acceptance, source parity, or release authorization. The fork now maintains iOS / iPadOS only, and runs build, test and package workflows through GitHub Actions.

## Scope and iOS results

- User-provided source collection: <https://www.yckceo.com/yuedu/shuyuans/json/id/1335.json>. The original collection and restricted source entries were not committed.
- At the time, the iOS production engine probe found books in **35/105** text sources before the fixes and **63/105** afterwards. A listing result does not establish that every book, table of contents or chapter works.
- Changes addressed empty page alternatives, CSS segment indexes, scoped XPath and `nth-child`, JS/list host behavior, JSON paths and source-specific headers, charset detection, URL handling and visible ranking-source state. No site-specific exception was added.
- The iOS live regression on four sample sources passed at the time. An isolated iPhone 17 simulator exercised collection import, 七猫 → 爽文 → 无敌天命, book detail, 1,694 chapter TOC and reader. The optional real-collection unit test was skipped; the separate UI path is the live-flow evidence.
- Screenshots mentioned in the upstream report lived outside this repository and are not included here.

## Reproduction and limits

The upstream report also documented Android commands and Android-specific results. That project and its run scripts have been removed from this iOS-only fork. The following iOS command is preserved as **historical provenance only**, not as an authorized local build/test route:

```sh
xcodebuild -project STV.xcodeproj -scheme STV \
  -destination 'platform=iOS Simulator,id=<isolated-UDID>' \
  -derivedDataPath <own-DD> test \
  -only-testing:STVTests/LegadoTests \
  -only-testing:STVTests/NovelSourceBundleTests \
  -only-testing:STVTests/RealRankRegressionTests \
  CODE_SIGNING_ALLOWED=NO
```

Current acceptance must use the GitHub Actions workflow and its exact commit's test evidence. Historical network failures (403, 502, timeout, certificate error or malformed source URLs) were not bypassed and must not be reported as fixed. Full-book, paywall and future availability behavior was not exhaustively tested. The prior upstream Release is not a release of this fork.
