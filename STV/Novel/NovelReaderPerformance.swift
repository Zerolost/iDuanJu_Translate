import Foundation

struct NovelProgressUpdate: Equatable {
  let chapter: Int
  let offset: Int
}

struct NovelChapterCache<Value> {
  private(set) var values: [Int: Value] = [:]
  let capacity: Int

  init(capacity: Int) {
    self.capacity = max(1, capacity)
  }

  func value(for chapter: Int) -> Value? {
    values[chapter]
  }

  mutating func insert(_ value: Value, for chapter: Int, around pivot: Int? = nil) {
    values[chapter] = value
    guard values.count > capacity else { return }
    let center: Int = pivot ?? chapter
    let retained: Set<Int> = Set(values.keys.sorted {
      let left = abs($0 - center)
      let right = abs($1 - center)
      return left == right ? $0 < $1 : left < right
    }.prefix(capacity))
    values = values.filter { retained.contains($0.key) }
  }

  mutating func removeValue(for chapter: Int) {
    values.removeValue(forKey: chapter)
  }

  mutating func removeAll() {
    values.removeAll(keepingCapacity: true)
  }
}

@MainActor
final class NovelProgressCommitter {
  typealias Handler = (NovelProgressUpdate, Bool) -> Void

  private(set) var pending: NovelProgressUpdate?
  private let delayNanoseconds: UInt64
  private var handler: Handler?
  private var task: Task<Void, Never>?

  init(delayNanoseconds: UInt64 = 500_000_000) {
    self.delayNanoseconds = delayNanoseconds
  }

  func submit(_ update: NovelProgressUpdate, force: Bool = false, handler: @escaping Handler) {
    pending = update
    self.handler = handler
    if force {
      flush(force: true)
      return
    }
    guard task == nil else { return }
    task = Task { [weak self] in
      guard let self else { return }
      try? await Task.sleep(nanoseconds: self.delayNanoseconds)
      guard !Task.isCancelled else { return }
      self.flush()
    }
  }

  func flush(force: Bool = false) {
    task?.cancel()
    task = nil
    guard let update = pending, let handler else { return }
    pending = nil
    self.handler = nil
    handler(update, force)
  }

  func cancelAndFlush() {
    flush(force: true)
  }
}

#if canImport(Combine)
import Combine

@MainActor
final class NovelTranslationReaderObservation: ObservableObject {
  @Published private(set) var readerEnabled: Bool
  @Published private(set) var isEnabled: Bool
  @Published private(set) var configurationRevision: String
  @Published private(set) var lastCacheEvent: NovelTranslationCacheEvent?

  private let store: NovelTranslationStore
  private var subscriptions: Set<AnyCancellable> = []

  init(store: NovelTranslationStore = .shared) {
    self.store = store
    readerEnabled = store.readerEnabled
    isEnabled = store.isEnabled
    configurationRevision = store.configurationRevision
    lastCacheEvent = store.lastCacheEvent

    store.$readerEnabled
      .removeDuplicates()
      .receive(on: DispatchQueue.main)
      .sink { [weak self] value in
        guard let self, self.readerEnabled != value else { return }
        self.readerEnabled = value
      }
      .store(in: &subscriptions)

    store.$configuration
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in self?.refreshSettings() }
      .store(in: &subscriptions)

    store.$status
      .removeDuplicates()
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in self?.refreshSettings() }
      .store(in: &subscriptions)

    store.$lastCacheEvent
      .removeDuplicates()
      .receive(on: DispatchQueue.main)
      .sink { [weak self] event in self?.updateCacheEvent(event) }
      .store(in: &subscriptions)
  }

  private func refreshSettings() {
    let nextReaderEnabled: Bool = store.readerEnabled
    let nextIsEnabled: Bool = store.isEnabled
    let nextRevision: String = store.configurationRevision
    if readerEnabled != nextReaderEnabled { readerEnabled = nextReaderEnabled }
    if isEnabled != nextIsEnabled { isEnabled = nextIsEnabled }
    if configurationRevision != nextRevision { configurationRevision = nextRevision }
  }

  private func updateCacheEvent(_ event: NovelTranslationCacheEvent?) {
    if lastCacheEvent != event { lastCacheEvent = event }
  }
}
#endif

@MainActor
final class NovelFrameCoalescer<Value> {
  private var latest: Value?
  private var scheduled = false
  private var generation: Int = 0

  func submit(_ value: Value, apply: @escaping (Value) -> Void) {
    latest = value
    guard !scheduled else { return }
    scheduled = true
    let ticket: Int = generation
    DispatchQueue.main.async { [weak self] in
      guard let self, ticket == self.generation else { return }
      self.scheduled = false
      guard let latest = self.latest else { return }
      self.latest = nil
      apply(latest)
    }
  }

  func cancel() {
    generation += 1
    latest = nil
    scheduled = false
  }
}
