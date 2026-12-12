import SwiftUI
import CryptoKit

@MainActor
final class NovelMetadataTranslationModel: ObservableObject {
  @Published private(set) var translatedTitle: String?
  @Published private(set) var translatedIntro: String?
  @Published private(set) var isTranslating = false
  @Published private(set) var isShowingTranslation = false
  @Published private(set) var currentProgress: Double?
  @Published private(set) var message: String?

  private var entry: NovelMetadataTranslationEntry = NovelMetadataTranslationEntry(sourceID: "", title: "", intro: "")
  private var cacheScope: String = ""
  private var generation = UUID()
  private var request: Task<Void, Never>?

  struct Snapshot {
    let configuration: NovelTranslationConfiguration
    let key: String
    let authorizationHeader: String
    let revision: String
    let credentialFingerprint: String
    let cacheScope: String
    var isEnabled: Bool {
      !configuration.endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
      !configuration.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
      (!key.isEmpty || !authorizationHeader.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
  }

  private static var snapshotCache: Snapshot?

  static func pageSnapshot() -> Snapshot {
    let store: NovelTranslationStore = NovelTranslationStore.shared
    let revision: String = store.configurationRevision
    if let cached: Snapshot = snapshotCache, cached.revision == revision { return cached }
    let key: String = store.apiKey
    let authorizationHeader: String = store.authorizationHeader
    let credentials: String = SHA256.hash(data: Data((key + "\u{1F}" + authorizationHeader).utf8)).map { String(format: "%02x", $0) }.joined()
    let encoder: JSONEncoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let data: Data = (try? encoder.encode(store.configuration)) ?? Data()
    let scope: String = SHA256.hash(data: data + Data(credentials.utf8)).map { String(format: "%02x", $0) }.joined()
    let snapshot: Snapshot = Snapshot(configuration: store.configuration, key: key, authorizationHeader: authorizationHeader, revision: revision, credentialFingerprint: credentials, cacheScope: scope)
    snapshotCache = snapshot
    return snapshot
  }

  func updateInput(sourceID: String, title: String, intro: String) {
    let next: NovelMetadataTranslationEntry = NovelMetadataTranslationEntry(sourceID: sourceID, title: title, intro: intro)
    guard next != entry else { return }
    cancel()
    entry = next
    cacheScope = ""
    translatedTitle = nil
    translatedIntro = nil
    isShowingTranslation = false
    message = nil
  }

  func cancel() {
    request?.cancel()
    request = nil
    generation = UUID()
    isTranslating = false
    currentProgress = nil
  }

  func refreshConfiguration() {
    let snapshot: Snapshot = Self.pageSnapshot()
    guard cacheScope != snapshot.cacheScope else { return }
    cancel()
    cacheScope = snapshot.cacheScope
    translatedTitle = nil
    translatedIntro = nil
    isShowingTranslation = false
    message = nil
  }

  func translateOrToggle() {
    refreshConfiguration()
    guard entry.hasContent else { return }
    if translatedTitle != nil || translatedIntro != nil { isShowingTranslation.toggle(); return }
    guard !isTranslating else { return }
    let snapshot: Snapshot = Self.pageSnapshot()
    guard snapshot.isEnabled else { message = "请长按此按钮配置翻译服务"; return }
    let token: UUID = UUID()
    generation = token
    isTranslating = true
    currentProgress = 0
    message = nil
    let value: NovelMetadataTranslationEntry = entry
    request = Task { [weak self] in
      do {
        let results: [NovelMetadataTranslationValue] = try await NovelMetadataTranslationPipeline.shared.translate([value], snapshot: snapshot) { [weak self] completed, total in
          Task { @MainActor [weak self] in
            guard let self, self.generation == token, self.isTranslating, total > 0 else { return }
            self.currentProgress = max(self.currentProgress ?? 0, min(1, Double(completed) / Double(total)))
          }
        }
        try Task.checkCancellation()
        guard let self, self.generation == token, Self.pageSnapshot().cacheScope == snapshot.cacheScope, let result: NovelMetadataTranslationValue = results.first else { return }
        self.translatedTitle = result.title
        self.translatedIntro = result.intro
        self.isShowingTranslation = true
      } catch is CancellationError {
      } catch {
        guard let self, self.generation == token else { return }
        self.message = "翻译失败：\(error.localizedDescription)"
      }
      guard let self, self.generation == token else { return }
      self.request = nil
      self.isTranslating = false
      self.currentProgress = nil
    }
  }
}

struct NovelMetadataTranslationEntry: Hashable, Sendable {
  let sourceID: String
  let title: String
  let intro: String

  var hasContent: Bool {
    !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !intro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
}

struct NovelMetadataFields {
  let lines: [String]
  private let positions: [(row: Int, title: Bool)]
  private let count: Int

  init(entries: [NovelMetadataTranslationEntry]) {
    var lines: [String] = []
    var slots: [(Int, Bool)] = []
    for (row, entry) in entries.enumerated() {
      for (title, text) in [(true, entry.title), (false, entry.intro)] where !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        lines.append(text)
        slots.append((row, title))
      }
    }
    self.lines = lines
    positions = slots
    count = entries.count
  }

  func restore(_ output: [String]) throws -> [(String?, String?)] {
    guard output.count == positions.count else { throw NovelTranslationError.invalidParagraphs }
    var titles: [String?] = Array(repeating: nil, count: count)
    var intros: [String?] = Array(repeating: nil, count: count)
    for (slot, text) in zip(positions, output) {
      guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw NovelTranslationError.invalidParagraphs }
      if slot.title { titles[slot.row] = text } else { intros[slot.row] = text }
    }
    return zip(titles, intros).map { ($0.0, $0.1) }
  }

  static func batches(_ entries: [NovelMetadataTranslationEntry]) -> [[NovelMetadataTranslationEntry]] {
    var seen: Set<NovelMetadataTranslationEntry> = []
    var batches: [[NovelMetadataTranslationEntry]] = []
    var batch: [NovelMetadataTranslationEntry] = []
    var characters: Int = 0
    for entry in entries where entry.hasContent && seen.insert(entry).inserted {
      let size: Int = entry.title.count + entry.intro.count
      if !batch.isEmpty && (batch.count >= 12 || characters + size > 8000) {
        batches.append(batch)
        batch = []
        characters = 0
      }
      batch.append(entry)
      characters += size
    }
    if !batch.isEmpty { batches.append(batch) }
    return batches
  }
}

struct NovelMetadataTranslationValue: Codable, Sendable {
  let title: String?
  let intro: String?
}

actor NovelMetadataTranslationPipeline {
  static let shared: NovelMetadataTranslationPipeline = NovelMetadataTranslationPipeline()
  typealias RowTranslator = @Sendable (NovelMetadataTranslationModel.Snapshot, [String], NovelTranslationProgress?) async throws -> [String]

  private final class WaiterState: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
      lock.lock()
      defer { lock.unlock() }
      return cancelled
    }

    func cancel() {
      lock.lock()
      cancelled = true
      lock.unlock()
    }

    func whileActive<T>(_ operation: () throws -> T) throws -> T {
      lock.lock()
      defer { lock.unlock() }
      guard !cancelled else { throw CancellationError() }
      return try operation()
    }
  }

  private struct BatchWork {
    let identities: [String]
    let task: Task<Void, Never>
    var waiters: Set<UUID>
    var result: Result<[NovelMetadataTranslationValue], Error>?
    var progress: Double = 0
  }

  private struct WaiterWork {
    let identities: [String]
    let cachedValues: [String: NovelMetadataTranslationValue]
    let weights: [String: Int]
    let tickets: Set<UUID>
    let state: WaiterState
    let progress: NovelTranslationProgress
    let continuation: CheckedContinuation<[NovelMetadataTranslationValue], Error>
    var completed: Int = 0
  }

  private let cacheRoot: URL?
  private let translator: RowTranslator
  private var memory: [String: NovelMetadataTranslationValue] = [:]
  private var inFlight: [String: UUID] = [:]
  private var batches: [UUID: BatchWork] = [:]
  private var waiters: [UUID: WaiterWork] = [:]

  init(cacheRoot: URL? = nil, translator: RowTranslator? = nil) {
    self.cacheRoot = cacheRoot
    self.translator = translator ?? { snapshot, lines, progress in
      try await NovelTranslationClient(config: snapshot.configuration, key: snapshot.key, authorizationHeader: snapshot.authorizationHeader)
        .translateRows(lines, context: "Translate book or comic metadata, preserving title and synopsis order. Keep names consistent. Do not invent fields. Translate every complete field.", progress: progress)
    }
  }

  private func identity(_ entry: NovelMetadataTranslationEntry, snapshot: NovelMetadataTranslationModel.Snapshot) -> String {
    let input: String = [entry.sourceID, entry.title, entry.intro, snapshot.cacheScope].joined(separator: "\u{1F}")
    return SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  private func cacheURL(_ identity: String) -> URL {
    (cacheRoot ?? NovelStore.root).appendingPathComponent("metadata-translations", isDirectory: true).appendingPathComponent(identity + ".json")
  }

  private func cached(_ identity: String) -> NovelMetadataTranslationValue? {
    if let value: NovelMetadataTranslationValue = memory[identity] { return value }
    guard let data: Data = try? Data(contentsOf: cacheURL(identity)),
          let value: NovelMetadataTranslationValue = try? JSONDecoder().decode(NovelMetadataTranslationValue.self, from: data) else { return nil }
    memory[identity] = value
    return value
  }

  func cached(_ entries: [NovelMetadataTranslationEntry], snapshot: NovelMetadataTranslationModel.Snapshot) -> [NovelMetadataTranslationValue?] {
    entries.map { cached(identity($0, snapshot: snapshot)) }
  }

  func translate(_ entries: [NovelMetadataTranslationEntry], snapshot: NovelMetadataTranslationModel.Snapshot, progress: @escaping @Sendable (Int, Int) -> Void) async throws -> [NovelMetadataTranslationValue] {
    let waiter = UUID()
    let state = WaiterState()
    return try await withTaskCancellationHandler {
      try Task.checkCancellation()
      return try await withCheckedThrowingContinuation { continuation in
        register(waiter: waiter, state: state, entries: entries, snapshot: snapshot, progress: progress, continuation: continuation)
      }
    } onCancel: {
      state.cancel()
      Task { await self.cancel(waiter: waiter) }
    }
  }

  private func register(waiter: UUID, state: WaiterState, entries: [NovelMetadataTranslationEntry], snapshot: NovelMetadataTranslationModel.Snapshot, progress: @escaping NovelTranslationProgress, continuation: CheckedContinuation<[NovelMetadataTranslationValue], Error>) {
    guard !state.isCancelled else { continuation.resume(throwing: CancellationError()); return }
    let identities = entries.map { identity($0, snapshot: snapshot) }
    var seen: Set<String> = []
    var cachedValues: [String: NovelMetadataTranslationValue] = [:]
    var weights: [String: Int] = [:]
    var missing: [(id: String, entry: NovelMetadataTranslationEntry)] = []
    var tickets: Set<UUID> = []
    for (entry, id) in zip(entries, identities) where seen.insert(id).inserted {
      let fields = NovelMetadataFields(entries: [entry])
      weights[id] = fields.lines.count
      if !entry.hasContent {
        cachedValues[id] = NovelMetadataTranslationValue(title: nil, intro: nil)
      } else if let value = cached(id) {
        cachedValues[id] = value
      } else if let ticket = inFlight[id], batches[ticket] != nil {
        tickets.insert(ticket)
      } else {
        missing.append((id, entry))
      }
    }
    if !missing.isEmpty {
      let ticket = UUID()
      let fields = NovelMetadataFields(entries: missing.map(\.entry))
      let translate = translator
      let task = Task.detached(priority: .userInitiated) { [weak self] in
        let result: Result<[NovelMetadataTranslationValue], Error>
        do {
          try Task.checkCancellation()
          let output = try await translate(snapshot, fields.lines) { [weak self] completed, total in
            Task { await self?.report(ticket: ticket, completed: completed, total: total) }
          }
          try Task.checkCancellation()
          result = .success(try fields.restore(output).map { NovelMetadataTranslationValue(title: $0.0, intro: $0.1) })
        } catch {
          result = .failure(error)
        }
        await self?.complete(ticket: ticket, result: result)
      }
      batches[ticket] = BatchWork(identities: missing.map(\.id), task: task, waiters: [])
      for value in missing { inFlight[value.id] = ticket }
      tickets.insert(ticket)
    }
    waiters[waiter] = WaiterWork(identities: identities, cachedValues: cachedValues, weights: weights, tickets: tickets, state: state, progress: progress, continuation: continuation)
    for ticket in tickets { batches[ticket]?.waiters.insert(waiter) }
    emitProgress(waiter: waiter)
    advance(waiter: waiter)
  }

  private func advance(waiter: UUID) {
    guard let work = waiters[waiter] else { return }
    guard !work.state.isCancelled else { cancel(waiter: waiter); return }
    var values = work.cachedValues
    for ticket in work.tickets {
      guard let batch = batches[ticket] else {
        fail(waiter: waiter, error: NovelTranslationError.invalidParagraphs)
        return
      }
      guard let result = batch.result else { return }
      switch result {
      case .failure(let error):
        fail(waiter: waiter, error: error)
        return
      case .success(let output):
        guard output.count == batch.identities.count else {
          fail(waiter: waiter, error: NovelTranslationError.invalidParagraphs)
          return
        }
        for (id, value) in zip(batch.identities, output) { values[id] = value }
      }
    }
    do {
      let ordered = try work.identities.map { id -> NovelMetadataTranslationValue in
        guard let value = values[id] else { throw NovelTranslationError.invalidParagraphs }
        return value
      }
      let pending = try work.weights.keys.filter { work.cachedValues[$0] == nil && memory[$0] == nil }.map { id -> (String, NovelMetadataTranslationValue, Data) in
        guard let value = values[id] else { throw NovelTranslationError.invalidParagraphs }
        return (id, value, try JSONEncoder().encode(value))
      }
      try work.state.whileActive {
        for (id, value, data) in pending {
          let url = cacheURL(id)
          try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
          try? data.write(to: url, options: .atomic)
          memory[id] = value
        }
      }
      release(waiter: waiter)
      work.continuation.resume(returning: ordered)
    } catch {
      fail(waiter: waiter, error: error)
    }
  }

  private func report(ticket: UUID, completed: Int, total: Int) {
    guard total > 0, var batch = batches[ticket], batch.result == nil else { return }
    batch.progress = max(batch.progress, min(1, max(0, Double(completed) / Double(total))))
    batches[ticket] = batch
    for waiter in batch.waiters { emitProgress(waiter: waiter) }
  }

  private func emitProgress(waiter: UUID) {
    guard var work = waiters[waiter], !work.state.isCancelled else { return }
    let total = work.weights.values.reduce(0, +)
    var done = Double(work.cachedValues.keys.reduce(0) { $0 + (work.weights[$1] ?? 0) })
    for ticket in work.tickets {
      guard let batch = batches[ticket] else { continue }
      let weight = batch.identities.reduce(0) { $0 + (work.weights[$1] ?? 0) }
      done += Double(weight) * batch.progress
    }
    work.completed = max(work.completed, min(total, Int(done)))
    waiters[waiter] = work
    work.progress(work.completed, total)
  }

  private func complete(ticket: UUID, result: Result<[NovelMetadataTranslationValue], Error>) {
    guard var batch = batches[ticket] else { return }
    batch.result = result
    if case .success = result { batch.progress = 1 }
    batches[ticket] = batch
    if case .failure(let error) = result {
      finish(ticket)
      for waiter in batch.waiters { fail(waiter: waiter, error: error) }
    } else {
      for waiter in batch.waiters {
        emitProgress(waiter: waiter)
        advance(waiter: waiter)
      }
    }
  }

  private func cancel(waiter: UUID) {
    fail(waiter: waiter, error: CancellationError())
  }

  private func fail(waiter: UUID, error: Error) {
    guard let work = waiters[waiter] else { return }
    release(waiter: waiter)
    work.continuation.resume(throwing: work.state.isCancelled ? CancellationError() : error)
  }

  private func finish(_ ticket: UUID) {
    guard let batch = batches.removeValue(forKey: ticket) else { return }
    for id in batch.identities where inFlight[id] == ticket { inFlight[id] = nil }
  }

  private func release(waiter: UUID) {
    guard let work = waiters.removeValue(forKey: waiter) else { return }
    for ticket in work.tickets {
      guard var batch = batches[ticket], batch.waiters.remove(waiter) != nil else { continue }
      if batch.waiters.isEmpty {
        if batch.result == nil { batch.task.cancel() }
        finish(ticket)
      } else {
        batches[ticket] = batch
      }
    }
  }
}

@MainActor
final class NovelMetadataTranslationPageModel: ObservableObject {
  @Published private(set) var translations: [NovelMetadataTranslationEntry: (title: String?, intro: String?)] = [:]
  @Published private(set) var isTranslating: Bool = false
  @Published private(set) var isShowingTranslation: Bool = false
  @Published private(set) var currentProgress: Double?
  @Published private(set) var completedItemCount: Int = 0
  @Published private(set) var totalItemCount: Int = 0
  @Published private(set) var message: String?
  private var request: Task<Void, Never>?
  private var generation: UUID = UUID()
  private var cacheScope: String = ""
  private var activeEntries: [NovelMetadataTranslationEntry] = []
  private var batchProgress: [Int: Double] = [:]
  private var completedBatches: Set<Int> = []

  private let pipeline: NovelMetadataTranslationPipeline
  private let snapshotProvider: @MainActor () -> NovelMetadataTranslationModel.Snapshot

  init(pipeline: NovelMetadataTranslationPipeline = .shared, snapshotProvider: @escaping @MainActor () -> NovelMetadataTranslationModel.Snapshot = { NovelMetadataTranslationModel.pageSnapshot() }) {
    self.pipeline = pipeline
    self.snapshotProvider = snapshotProvider
  }

  deinit { request?.cancel() }

  func translatedTitle(for entry: NovelMetadataTranslationEntry) -> String? {
    guard isShowingTranslation, cacheScope == snapshotProvider().cacheScope else { return nil }
    return translations[entry]?.title
  }

  func translatedIntro(for entry: NovelMetadataTranslationEntry) -> String? {
    guard isShowingTranslation, cacheScope == snapshotProvider().cacheScope else { return nil }
    return translations[entry]?.intro
  }

  func hasTranslation(for entries: [NovelMetadataTranslationEntry]) -> Bool {
    guard cacheScope == snapshotProvider().cacheScope else { return false }
    let values: [NovelMetadataTranslationEntry] = entries.filter(\.hasContent)
    return !values.isEmpty && values.allSatisfy { entry in
      guard let result: (title: String?, intro: String?) = translations[entry] else { return false }
      return (entry.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || result.title != nil) && (entry.intro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || result.intro != nil)
    }
  }

  func cancel() {
    request?.cancel()
    request = nil
    generation = UUID()
    isTranslating = false
    currentProgress = nil
    batchProgress = [:]
    completedBatches = []
  }

  func translateOrToggle(_ entries: [NovelMetadataTranslationEntry]) {
    configurationDidChange()
    if hasTranslation(for: entries) { isShowingTranslation.toggle(); return }
    guard !isTranslating || activeEntries != entries else { return }
    translate(entries)
  }

  func configurationDidChange() {
    let snapshot: NovelMetadataTranslationModel.Snapshot = snapshotProvider()
    guard cacheScope != snapshot.cacheScope else { return }
    cancel()
    cacheScope = snapshot.cacheScope
    translations = [:]
    isShowingTranslation = false
    message = nil
  }

  func translate(_ entries: [NovelMetadataTranslationEntry]) {
    cancel()
    configurationDidChange()
    let snapshot: NovelMetadataTranslationModel.Snapshot = snapshotProvider()
    guard snapshot.isEnabled else { message = "请长按此按钮配置翻译服务"; return }
    let batches: [[NovelMetadataTranslationEntry]] = NovelMetadataFields.batches(entries)
    let values: [NovelMetadataTranslationEntry] = batches.flatMap { $0 }
    guard !values.isEmpty else { return }
    activeEntries = entries
    totalItemCount = values.count
    completedItemCount = 0
    currentProgress = nil
    isTranslating = true
    message = nil
    let token: UUID = UUID()
    generation = token
    let pipeline: NovelMetadataTranslationPipeline = self.pipeline
    request = Task { [weak self] in
      do {
        let cached: [NovelMetadataTranslationValue?] = await pipeline.cached(values, snapshot: snapshot)
        try Task.checkCancellation()
        guard let self, self.generation == token else { return }
        for (entry, value) in zip(values, cached) {
          if let value { self.translations[entry] = (value.title, value.intro) }
        }
        let missing: [NovelMetadataTranslationEntry] = values.filter { self.translations[$0] == nil }
        let workBatches: [[NovelMetadataTranslationEntry]] = NovelMetadataFields.batches(missing)
        self.completedItemCount = values.count - missing.count
        self.isShowingTranslation = self.completedItemCount > 0
        self.currentProgress = self.completedItemCount > 0 ? Double(self.completedItemCount) / Double(self.totalItemCount) : nil
        let runBatch: @Sendable (Int) async throws -> (Int, [NovelMetadataTranslationValue]) = { [weak self] index in
          let output: [NovelMetadataTranslationValue] = try await pipeline.translate(workBatches[index], snapshot: snapshot) { [weak self] completed, total in
            Task { @MainActor [weak self] in
              guard let self, self.generation == token, self.isTranslating, !self.completedBatches.contains(index), total > 0 else { return }
              self.batchProgress[index] = Double(workBatches[index].count) * min(1, Double(completed) / Double(total))
              let done: Double = Double(self.completedItemCount) + self.batchProgress.values.reduce(0, +)
              self.currentProgress = max(self.currentProgress ?? 0, min(1, done / Double(self.totalItemCount)))
            }
          }
          try Task.checkCancellation()
          return (index, output)
        }
        try await withThrowingTaskGroup(of: (Int, [NovelMetadataTranslationValue]).self) { group in
          var next: Int = 0
          while next < min(3, workBatches.count) {
            let index: Int = next
            group.addTask { try await runBatch(index) }
            next += 1
          }
          while let (index, output) = try await group.next() {
            try Task.checkCancellation()
            guard self.generation == token, self.snapshotProvider().cacheScope == snapshot.cacheScope else { group.cancelAll(); return }
            for (entry, value) in zip(workBatches[index], output) { self.translations[entry] = (value.title, value.intro) }
            self.completedBatches.insert(index)
            self.batchProgress[index] = nil
            self.completedItemCount += workBatches[index].count
            self.currentProgress = max(self.currentProgress ?? 0, Double(self.completedItemCount) / Double(self.totalItemCount))
            self.isShowingTranslation = true
            if next < workBatches.count {
              let index: Int = next
              group.addTask { try await runBatch(index) }
              next += 1
            }
          }
        }
      } catch is CancellationError {
      } catch {
        guard let self, self.generation == token else { return }
        self.message = "翻译失败：\(error.localizedDescription)"
      }
      guard let self, self.generation == token else { return }
      self.request = nil
      self.isTranslating = false
      self.currentProgress = nil
      self.batchProgress = [:]
    }
  }
}

struct NovelTranslationProgressRing: View {
  @Environment(\.accessibilityReduceMotion) private var systemReduceMotion: Bool
  let progress: Double?
  var lineWidth: CGFloat = 2
  var isActive: Bool = false
  var shape: NovelTranslationProgressShape = .circle
  var tint: Color = STVTheme.accent
  var reduceMotionOverride: Bool? = nil
  @State private var breathing: Bool = false

  private var reduceMotion: Bool { reduceMotionOverride ?? systemReduceMotion }

  private var presentation: NovelTranslationProgressPresentation {
    NovelTranslationProgressPresentation(progress: progress, isActive: isActive)
  }

  var body: some View {
    if presentation.isVisible {
      ZStack {
        NovelTranslationProgressOutline(shape: shape)
          .stroke(tint.opacity(presentation.isIndeterminate ? 0 : 0.15), lineWidth: lineWidth)
        NovelTranslationProgressOutline(shape: shape)
          .trim(from: 0, to: CGFloat(presentation.fraction ?? 1))
          .stroke(tint.opacity(0.8), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
          .opacity(presentation.isIndeterminate ? (reduceMotion ? 0.55 : (breathing ? 0.75 : 0.3)) : 1)
          .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: presentation.fraction)
          .animation(reduceMotion || !presentation.isIndeterminate ? nil : .easeInOut(duration: 1).repeatForever(autoreverses: true), value: breathing)
      }
      .rotationEffect(shape == .circle ? .degrees(-90) : .zero)
      .task(id: presentation.isIndeterminate && !reduceMotion) {
        breathing = false
        if presentation.isIndeterminate && !reduceMotion { breathing = true }
      }
      .allowsHitTesting(false)
      .accessibilityHidden(true)
    }
  }
}

struct NovelTranslationProgressPresentation {
  let progress: Double?
  let isActive: Bool

  var fraction: Double? {
    guard let progress: Double, progress.isFinite else { return nil }
    return max(0, min(1, progress))
  }

  var isVisible: Bool { isActive || fraction != nil }
  var isIndeterminate: Bool { isVisible && fraction == nil }
  var accessibilityValue: String {
    if let fraction: Double { return "\(Int(fraction * 100))%" }
    return isActive ? "正在处理" : ""
  }
}

enum NovelTranslationProgressShape: Equatable {
  case automatic
  case circle
  case capsule
  case roundedRectangle(CGFloat)
}

private struct NovelTranslationProgressOutline: Shape {
  let shape: NovelTranslationProgressShape

  func path(in rect: CGRect) -> Path {
    switch shape {
    case .circle:
      return Circle().path(in: rect)
    case .capsule:
      return Capsule(style: .continuous).path(in: rect)
    case .roundedRectangle(let radius):
      return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)
    case .automatic:
      if rect.width > rect.height * 1.2 {
        return RoundedRectangle(cornerRadius: min(14, rect.height / 2), style: .continuous).path(in: rect)
      }
      return Circle().path(in: rect)
    }
  }
}

struct NovelTranslationProgressRingModifier: ViewModifier {
  let progress: Double?
  let inset: CGFloat
  let isActive: Bool
  let shape: NovelTranslationProgressShape
  let tint: Color
  var reduceMotionOverride: Bool? = nil

  private var insetShape: NovelTranslationProgressShape {
    if case .roundedRectangle(let radius) = shape { return .roundedRectangle(max(0, radius - inset)) }
    return shape
  }

  func body(content: Content) -> some View {
    content
      .overlay {
        NovelTranslationProgressRing(progress: progress, lineWidth: 1.5, isActive: isActive, shape: insetShape, tint: tint, reduceMotionOverride: reduceMotionOverride)
          .padding(inset)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
      .accessibilityValue(NovelTranslationProgressPresentation(progress: progress, isActive: isActive).accessibilityValue)
  }
}

extension View {
  func translationProgressRing(progress: Double?, inset: CGFloat = 3, isActive: Bool = false, shape: NovelTranslationProgressShape = .automatic, tint: Color = STVTheme.accent, reduceMotionOverride: Bool? = nil) -> some View {
    modifier(NovelTranslationProgressRingModifier(progress: progress, inset: inset, isActive: isActive, shape: shape, tint: tint, reduceMotionOverride: reduceMotionOverride))
  }
}

struct NovelMetadataTranslationPageButton: View {
  let entries: [NovelMetadataTranslationEntry]
  @ObservedObject var model: NovelMetadataTranslationPageModel
  @State private var showingSettings: Bool = false
  @State private var longPressTriggered: Bool = false

  var body: some View {
    VStack(alignment: .trailing, spacing: 5) {
      Button {
        if longPressTriggered { longPressTriggered = false }
        else { model.translateOrToggle(entries) }
      } label: {
        Image(systemName: model.isShowingTranslation ? "character.book.closed.fill" : "character.book.closed")
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(STVTheme.accent)
        .frame(width: 48, height: 48)
        .background(Circle().fill(STVTheme.glass))
        .overlay(Circle().strokeBorder(STVTheme.accent.opacity(0.18), lineWidth: 1))
        .translationProgressRing(progress: model.currentProgress, isActive: model.isTranslating, shape: .circle)
        .contentShape(Circle())
      }
      .accessibilityIdentifier("novel.metadata.page.translation")
      .buttonStyle(PressScale())
      .highPriorityGesture(LongPressGesture(minimumDuration: 0.6).onEnded { _ in longPressTriggered = true; showingSettings = true })
      .accessibilityLabel(model.isTranslating ? "正在翻译作品信息" : (model.hasTranslation(for: entries) && model.isShowingTranslation ? "隐藏作品信息译文" : "翻译当前作品列表标题与简介"))
      .accessibilityHint("长按打开翻译设置")
      .accessibilityValue(model.isTranslating ? "已完成 \(model.completedItemCount)/\(model.totalItemCount) 部作品" : "")
      if let message = model.message { Text(message).font(.system(size: 11)).foregroundStyle(STVTheme.accentWarm) }
    }
    .sheet(isPresented: $showingSettings, onDismiss: {
      longPressTriggered = false
      model.configurationDidChange()
    }) {
      NovelTranslationSettingsView(initialPreview: "作品标题\n作品简介")
    }
    .onDisappear { model.cancel() }
  }
}

struct NovelMetadataTranslationText: View {
  enum Field { case title, intro }
  let entry: NovelMetadataTranslationEntry
  let field: Field
  var override: String? = nil
  @ObservedObject var model: NovelMetadataTranslationPageModel

  var body: some View {
    let value = field == .title ? model.translatedTitle(for: entry) : model.translatedIntro(for: entry)
    Text(override ?? value ?? (field == .title ? entry.title : entry.intro))
  }
}

struct NovelMetadataTranslationButton: View {
  enum Style {
    case inline
    case detail
  }

  let sourceID: String
  let title: String
  let intro: String
  let style: Style
  @StateObject private var model: NovelMetadataTranslationModel
  @State private var showingSettings = false
  @State private var longPressTriggered = false

  @MainActor init(sourceID: String, title: String, intro: String, style: Style = .inline, model: NovelMetadataTranslationModel? = nil) {
    _model = StateObject(wrappedValue: model ?? NovelMetadataTranslationModel())
    self.sourceID = sourceID
    self.title = title
    self.intro = intro
    self.style = style
  }

  private var inputIdentity: String { [sourceID, title, intro].joined(separator: "\u{1F}") }

  var body: some View {
    VStack(alignment: .leading, spacing: style == .detail ? 10 : 6) {
      Button {
        if longPressTriggered {
          longPressTriggered = false
        } else {
          model.translateOrToggle()
        }
      } label: {
        buttonLabel
      }
      .buttonStyle(PressScale(scale: style == .detail ? 0.98 : 0.96))
      .highPriorityGesture(LongPressGesture(minimumDuration: 0.6).onEnded { _ in
        longPressTriggered = true
        showingSettings = true
      })
      .accessibilityLabel("翻译作品标题与简介")
      .accessibilityHint("点按翻译，长按打开翻译设置")
      .accessibilityIdentifier("novel.metadata.translation")

      if let message = model.message {
        Text(message).font(.system(size: 12)).foregroundStyle(STVTheme.accentWarm).textSelection(.enabled)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .onAppear { model.updateInput(sourceID: sourceID, title: title, intro: intro) }
    .compatOnChange(of: inputIdentity) { _ in model.updateInput(sourceID: sourceID, title: title, intro: intro) }
    .onDisappear { model.cancel() }
    .sheet(isPresented: $showingSettings, onDismiss: {
      longPressTriggered = false
      model.refreshConfiguration()
    }) {
      NovelTranslationSettingsView(initialPreview: [title, intro].filter { !$0.isEmpty }.joined(separator: "\n"))
    }
  }

  @ViewBuilder private var buttonLabel: some View {
    let showing: Bool = model.isShowingTranslation && (model.translatedTitle != nil || model.translatedIntro != nil)
    let title: String = showing ? "隐藏译文" : (model.translatedTitle != nil || model.translatedIntro != nil ? "显示译文" : "翻译作品信息")
    switch style {
    case .inline:
      Label(title, systemImage: "character.book.closed")
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(STVTheme.accent)
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(STVTheme.accent.opacity(0.10)))
        .translationProgressRing(progress: model.currentProgress, inset: 1, isActive: model.isTranslating, shape: .roundedRectangle(10))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    case .detail:
      Label(title, systemImage: "character.book.closed")
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(STVTheme.accent)
        .frame(maxWidth: .infinity).frame(height: 48)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(STVTheme.accent.opacity(0.11)))
        .translationProgressRing(progress: model.currentProgress, inset: 2, isActive: model.isTranslating, shape: .roundedRectangle(14))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
  }

  private var translatedMetadata: some View {
    VStack(alignment: .leading, spacing: 5) {
      if let translatedTitle = model.translatedTitle {
        Text(translatedTitle)
          .font(.system(size: style == .detail ? 17 : 13, weight: .semibold))
          .foregroundStyle(STVTheme.text)
          .fixedSize(horizontal: false, vertical: true)
      }
      if let translatedIntro = model.translatedIntro {
        Text(translatedIntro)
          .font(.system(size: style == .detail ? 14 : 12))
          .foregroundStyle(STVTheme.secondary)
          .lineSpacing(2)
          .lineLimit(style == .detail ? nil : 3)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(style == .detail ? 12 : 8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(STVTheme.glass))
    .accessibilityIdentifier("novel.metadata.translation.result")
  }
}

struct NovelTranslationButton: View {
  enum Style {
    case glass
    case action
    case detailAction
    case media
  }

  let style: Style
  let title: String
  let contextText: String
  @ObservedObject private var store = NovelTranslationStore.shared
  @State private var presented = false
  @State private var longPressTriggered = false

  init(style: Style, title: String = "翻译", contextText: String = "") {
    self.style = style
    self.title = title
    self.contextText = contextText
  }

  private var icon: String { store.readerEnabled ? "character.book.closed.fill" : "character.book.closed" }
  private var label: String { store.readerEnabled ? "关闭自动翻译" : "开启自动翻译" }
  private var progressShape: NovelTranslationProgressShape {
    switch style {
    case .glass, .media: return .circle
    case .action: return .roundedRectangle(14)
    case .detailAction: return .capsule
    }
  }
  private var isForegroundTranslating: Bool {
    if case .translating = store.status { return true }
    return false
  }
  private var isTranslating: Bool {
    switch store.status {
    case .translating, .prefetching:
      return true
    default:
      return store.readerHasPendingWork
    }
  }
  private var translationProgress: Double? {
    if let progress: Double = store.currentProgress {
      return progress > 0 ? min(1, progress) : nil
    }
    guard !isForegroundTranslating, isTranslating, let progress: Double = store.readerQueueProgress, progress > 0 else { return nil }
    return min(1, progress)
  }

  var body: some View {
    Button {
      if longPressTriggered {
        longPressTriggered = false
      } else if store.isEnabled {
        store.readerEnabled.toggle()
      } else {
        presented = true
      }
    } label: {
      buttonLabel
        .translationProgressRing(progress: translationProgress, inset: 2, isActive: isTranslating, shape: progressShape, tint: style == .action || style == .detailAction ? .white : STVTheme.accent)
    }
    .buttonStyle(PressScale(scale: style == .glass || style == .media ? 0.94 : 0.98))
    .highPriorityGesture(LongPressGesture(minimumDuration: 0.6).onEnded { _ in
      longPressTriggered = true
      presented = true
    })
    .accessibilityLabel(label)
    .accessibilityHint("点按切换，未配置时点按进入设置；长按打开设置")
    .accessibilityIdentifier("translation.button")
    .sheet(isPresented: $presented, onDismiss: { longPressTriggered = false }) {
      NovelTranslationSettingsView(initialPreview: contextText)
    }
  }

  @ViewBuilder private var buttonLabel: some View {
    switch style {
    case .glass:
      Image(systemName: icon)
        .font(.system(size: 19, weight: .semibold))
        .foregroundStyle(store.readerEnabled ? STVTheme.accent : STVTheme.text)
        .frame(width: 46, height: 46)
        .liquidGlass(Circle(), interactive: true)
        .contentShape(Circle())
    case .action:
      Label(store.readerEnabled ? "已开启翻译" : title, systemImage: icon)
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .frame(height: 46)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(STVTheme.accent))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    case .detailAction:
      PillButtonLabel(title: store.readerEnabled ? "已开启自动翻译" : title, icon: icon, tone: .accent, height: 52, expand: true, glass: true)
    case .media:
      Image(systemName: icon)
        .font(.system(size: 20, weight: .semibold))
        .foregroundStyle(store.readerEnabled ? STVTheme.accent : .white)
        .frame(width: 52, height: 52)
        .liquidGlass(Circle(), tone: .clear, interactive: true, onMedia: true)
        .contentShape(Circle())
    }
  }
}

struct NovelTranslationSettingsView: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var store = NovelTranslationStore.shared
  @State private var draft: NovelTranslationConfiguration = NovelTranslationStore.shared.configuration
  @State private var apiKey: String = NovelTranslationStore.shared.apiKey
  @State private var authorizationHeader: String = NovelTranslationStore.shared.authorizationHeader
  @State private var loadedAPIKey = ""
  @State private var loadedAuthorizationHeader = ""
  @State private var draftSecretOrigin: String?
  @State private var authorizationOrigin = ""
  @State private var retainCredentials = false
  @State private var readerEnabledDraft: Bool = NovelTranslationStore.shared.readerEnabled
  @State private var showModelManager = false
  @State private var previewInput = "春の風が、窓辺のカーテンを静かに揺らした。"
  @State private var previewResult: String?
  @State private var previewError: String?
  @State private var previewing: Bool = false
  @State private var previewProgress: Double?
  @State private var previewGeneration: UUID = UUID()
  @State private var previewTask: Task<Void, Never>?
  @ScaledMetric(relativeTo: .body) private var modelBarHeight: CGFloat = 34
  let initialPreview: String

  init(initialPreview: String = "春の風が、窓辺のカーテンを静かに揺らした。") {
    self.initialPreview = initialPreview
    _previewInput = State(initialValue: initialPreview)
  }

  private let formats: [(String, String)] = [
    ("openai", "OpenAI 兼容"),
    ("anthropic", "Anthropic"),
    ("gemini", "Gemini")
  ]
  private typealias SettingsGroup = (id: String, title: String, icon: String)
  private static let settingsGroups: [SettingsGroup] = [
    ("service", "接口与凭据", "key"),
    ("api", "API 格式与流式响应", "network"),
    ("models", "模型角色", "square.stack.3d.up"),
    ("manga", "漫画图片翻译", "photo"),
    ("speech", "听书语音", "speaker.wave.2"),
    ("reading", "阅读器与预取", "book"),
    ("text", "文本语言与风格", "character.book.closed"),
    ("preview", "手动翻译预览", "play.circle")
  ]
  private static let defaultUserAgent: String = "Mozilla/5.0"
  private let presets: [(String, String)] = [
    ("", "自然"),
    ("保留人物语气和情绪，译文读起来像自然的中文小说。", "轻小说"),
    ("尽量忠实原文，不补写情节，不删减信息，保持原有语气。", "忠实"),
    ("在不改变情节的前提下，让中文更有文学感，保持段落和人物语气。", "文学"),
    ("用简洁顺畅的中文表达，避免生硬直译和多余解释。", "简洁"),
    ("custom", "自定义")
  ]

  var body: some View {
    NavigationStack {
      ScrollViewReader { (proxy: ScrollViewProxy) in
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            privacyNotice

            section("翻译服务") {
              TextField("服务商名称", text: draftBinding(\.providerName))
                .textInputAutocapitalization(.words)
              TextField("接口地址（HTTPS 或 HTTP）", text: draftBinding(\.endpoint), axis: .vertical)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityIdentifier("translation.settings.endpoint")
              if endpointIsPlaintextHTTP {
                Label("此地址使用明文 HTTP，API Key 与翻译内容可能被同一网络中的他人读取。", systemImage: "exclamationmark.triangle.fill")
                  .font(.system(size: 12))
                  .foregroundStyle(STVTheme.accentWarm)
                  .fixedSize(horizontal: false, vertical: true)
                  .accessibilityIdentifier("translation.settings.httpWarning")
              }
              modelManagerButton
              SecureField("API Key（可留空使用自定义 Authorization）", text: $apiKey)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(nil)
                .accessibilityIdentifier("translation.settings.apiKey")
              HStack(spacing: 8) {
                TextField("User-Agent", text: draftBinding(\.userAgent))
                  .textInputAutocapitalization(.never)
                  .autocorrectionDisabled()
                  .accessibilityIdentifier("translation.settings.userAgent")
                Button("默认") { draft.userAgent = Self.defaultUserAgent }
                  .font(.system(size: 12, weight: .semibold))
                  .foregroundStyle(draft.userAgent == Self.defaultUserAgent ? STVTheme.tertiary : STVTheme.accent)
                  .disabled(draft.userAgent == Self.defaultUserAgent)
                  .accessibilityIdentifier("translation.settings.userAgentReset")
              }
              SecureField("Authorization 请求头（可选，仅保存在本机钥匙串）", text: $authorizationHeader)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("translation.settings.authorization")
              Text("自定义 Authorization 会优先于 API Key。编辑地址时凭据仍留在草稿中，只有点击保存或保存并测试才会写入本机钥匙串。")
                .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
              if credentialsBelongToOtherOrigin {
                Toggle("沿用原 Authorization", isOn: $retainCredentials)
                  .tint(STVTheme.accent)
                  .accessibilityIdentifier("translation.settings.retainCredentials")
                Text("API Key 会保留并用于新地址。旧主机的自定义 Authorization 只有重新编辑或明确沿用后才会发送到新主机。")
                  .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
              }
            }
            .id("translation.settings.group.service")

            section("API 格式") {
              Picker("API 格式", selection: draftBinding(\.apiFormat)) {
                ForEach(formats, id: \.0) { value, title in
                  Text(title).tag(value)
                }
              }
              .pickerStyle(.segmented)
              .accessibilityIdentifier("translation.settings.apiFormat")
              if draft.apiFormat == "openai" {
                Picker("API 协议", selection: draftBinding(\.openAIRequestFormat)) {
                  Text("Completions").tag("completions")
                  Text("Responses").tag("responses")
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("translation.settings.openAIRequestFormat")
                Text("仅 OpenAI 兼容接口提供 Chat Completions 与 Responses 两种请求协议。")
                  .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
              }
              Text("选择与你的服务端兼容的请求格式；OpenAI 兼容接口也可用于第三方服务。")
                .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
              Toggle("流式响应", isOn: draftBinding(\.streamResponses))
                .accessibilityIdentifier("translation.settings.streaming")
              Text("默认开启；翻译与支持的快速测试将使用流式响应，不支持流式的服务可关闭。")
                .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
            }
            .id("translation.settings.group.api")

            modelRoleSettings
            mangaSettings
            speechSettings
            readingSettings
            textSettings

            section("手动翻译预览") {
              Text(initialPreview.isEmpty ? "输入一小段文本，点击下方按钮保存当前设置并发起真实请求。" : "已填入本页书名与简介；点击后才会将这段文字发送给你配置的服务商。")
                .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
              TextEditor(text: $previewInput)
                .frame(minHeight: 76)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(STVTheme.bg))
                .accessibilityLabel("翻译预览原文")
              Button {
                previewTask = Task { await runPreview() }
              } label: {
                Label("保存并测试翻译", systemImage: "character.book.closed")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 46)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(STVTheme.accent))
              }
              .translationProgressRing(progress: previewProgress, inset: 2, isActive: previewing, shape: .roundedRectangle(14), tint: .white)
              .buttonStyle(PressScale(scale: 0.98))
              .disabled(previewing || previewInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
              .accessibilityIdentifier("translation.preview.run")
              if let previewResult {
                VStack(alignment: .leading, spacing: 6) {
                  Text("预览译文").font(.system(size: 12, weight: .semibold)).foregroundStyle(STVTheme.secondary)
                  Text(previewResult).font(.system(size: 14)).foregroundStyle(STVTheme.text).textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(STVTheme.bg))
                .accessibilityIdentifier("translation.preview.result")
              }
              if let previewError {
                Text(previewError).font(.system(size: 12)).foregroundStyle(STVTheme.accentWarm).textSelection(.enabled)
                  .accessibilityIdentifier("translation.preview.error")
              }
            }
            .id("translation.settings.group.preview")
          }
          .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("translation.settings.scroll")
        .background(STVTheme.bg.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
          HStack(spacing: 8) {
            Circle().fill(statusColor).frame(width: 8, height: 8)
              .accessibilityHidden(true)
            Text(store.statusText).font(.system(size: 12, weight: .medium)).foregroundStyle(STVTheme.secondary)
              .accessibilityIdentifier("translation.settings.statusText")
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 20)
          .padding(.vertical, 10)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(.regularMaterial)
          .overlay(alignment: .top) { Rectangle().fill(STVTheme.hairline).frame(height: 0.5) }
        }
        .navigationTitle("翻译设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .principal) {
            Menu {
              ForEach(Self.settingsGroups, id: \.id) { (group: SettingsGroup) in
                Button {
                  withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                    proxy.scrollTo("translation.settings.group.\(group.id)", anchor: .top)
                  }
                } label: {
                  Label(group.title, systemImage: group.icon)
                }
                .accessibilityIdentifier("translation.settings.jump.\(group.id)")
              }
            } label: {
              HStack(spacing: 5) {
                Text("翻译设置").font(.system(size: 17, weight: .semibold))
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
              }
              .foregroundStyle(STVTheme.text)
              .frame(minHeight: 44)
              .contentShape(Rectangle())
            }
            .accessibilityLabel("翻译设置分组")
            .accessibilityHint("跳转到设置分组，所有字段均直接展开")
            .accessibilityIdentifier("translation.settings.groups")
          }
          ToolbarItem(placement: .cancellationAction) {
            Button("关闭") { dismiss() }
              .accessibilityIdentifier("translation.settings.close")
          }
          ToolbarItem(placement: .confirmationAction) {
            Button("保存") { saveDraft(); dismiss() }
              .fontWeight(.semibold)
              .accessibilityIdentifier("translation.settings.save")
          }
        }
        .onAppear {
          draft = store.configuration
          apiKey = store.apiKey
          authorizationHeader = store.authorizationHeader
          loadedAPIKey = store.apiKey
          loadedAuthorizationHeader = store.authorizationHeader
          draftSecretOrigin = serviceOrigin(store.configuration.endpoint) ?? ""
          authorizationOrigin = draftSecretOrigin ?? ""
          retainCredentials = false
          readerEnabledDraft = store.readerEnabled
        }
        .onDisappear {
          previewTask?.cancel()
          previewTask = nil
          previewGeneration = UUID()
          previewing = false
          previewProgress = nil
        }
        .compatOnChange(of: authorizationHeader) { _ in authorizationOrigin = serviceOrigin(draft.endpoint) ?? "" }
        .sheet(isPresented: $showModelManager) {
          let headerMatchesEndpoint: Bool = authorizationOrigin == (serviceOrigin(draft.endpoint) ?? "")
          let shareHeader: Bool = headerMatchesEndpoint || retainCredentials
          NovelTranslationModelManagerView(configuration: $draft, key: apiKey, authorizationHeader: shareHeader ? authorizationHeader : "")
        }
      }
    }
  }

  private var modelManagerButton: some View {
    Button { showModelManager = true } label: {
      HStack(spacing: 9) {
        Image(systemName: "square.stack.3d.up.fill").foregroundStyle(STVTheme.accent)
        Text("模型列表与设置")
        Spacer()
        Text("\(draft.models.count)").foregroundStyle(STVTheme.secondary).monospacedDigit()
        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(STVTheme.tertiary)
      }
      .font(.system(size: 14, weight: .medium))
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("translation.models.open")
  }

  private var modelRoleSettings: some View {
    section("模型角色") {
      Text("文本、视觉与语音模型共用上方的接口地址、凭据和 API 格式；不支持为各角色配置独立服务商。模型中的服务商名称仅为标签。")
        .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
        .accessibilityIdentifier("translation.settings.sharedServiceNotice")
      Text("文本翻译模型").font(.system(size: 14, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
      if visibleModels.isEmpty {
        TextField("未配置文本模型，请先添加模型", text: draftBinding(\.model))
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .accessibilityLabel("文本翻译模型 ID")
          .accessibilityIdentifier("translation.settings.modelField")
      } else {
        GeometryReader { (geometry: GeometryProxy) in
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
              Picker("文本翻译模型", selection: draftBinding(\.model)) {
                ForEach(visibleModels) { (model: NovelTranslationModelProfile) in
                  Text(model.displayName).tag(model.modelID)
                    .accessibilityIdentifier("translation.settings.textModel.option.\(model.modelID)")
                }
              }
              .pickerStyle(.segmented)
              .labelsHidden()
              .fixedSize()
              .accessibilityIdentifier("translation.settings.textModel")
              Spacer(minLength: 0)
            }
            .frame(minWidth: geometry.size.width, alignment: .leading)
          }
        }
        .frame(height: modelBarHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("translation.settings.modelBar")
      }
      Divider().overlay(STVTheme.hairline)
      NovelTranslationRoleModelPicker(title: "视觉模型", fallback: "未配置（本机 OCR）", models: draft.visionModels, selection: draftBinding(\.visionModelID), identifier: "translation.settings.visionModel")
      NovelTranslationRoleModelPicker(title: "语音模型", fallback: "系统朗读", models: draft.speechModels, selection: draftBinding(\.speechModelID), identifier: "translation.settings.speechModel")
      Text("未配置视觉模型时默认使用本机 OCR；未配置语音模型时使用系统朗读。")
        .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
        .accessibilityIdentifier("translation.settings.roleFallbackNotice")
      Text("视觉仅列出标记「图片输入」的模型，语音仅列出标记「音频输出」的模型；隐藏模型不参与选择。能力标记来自目录或手动元数据，不代表已验证可用，不会自动探测。可在「模型列表与设置」中编辑。")
        .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
        .accessibilityIdentifier("translation.settings.capabilityNotice")
    }
    .id("translation.settings.group.models")
  }

  private var mangaSettings: some View {
    section("漫画 · 图片翻译") {
      Toggle("滚动阅读时翻译全部页", isOn: draftBinding(\.mangaTranslateAllPages))
        .tint(STVTheme.accent)
        .accessibilityIdentifier("translation.settings.mangaAllPages")
      Text("仅对滚动阅读生效。会按所选模式在后台翻译本章全部页，增加接口用量；需要较快的输出速度才能保持连续阅读体验。")
        .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
      Picker("图片处理模式", selection: draftBinding(\.mangaVisionMode)) {
        Text("本机 OCR").tag("localOCR").accessibilityIdentifier("translation.settings.mangaMode.localOCR")
        Text("视觉直译").tag("visionTranslate").accessibilityIdentifier("translation.settings.mangaMode.visionTranslate")
        Text("视觉＋文本").tag("visionThenText").accessibilityIdentifier("translation.settings.mangaMode.visionThenText")
      }
      .pickerStyle(.segmented)
      .accessibilityIdentifier("translation.settings.mangaMode")
      Text(mangaModeDescription)
        .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
        .accessibilityIdentifier("translation.settings.mangaModeDescription")
      if draft.normalizedMangaVisionMode == .visionThenText {
        Label("两阶段会先调用视觉模型识别原文，再调用文本模型翻译；有两次模型调用的费用与等待时间，通常比视觉直译用量更高。", systemImage: "exclamationmark.triangle.fill")
          .font(.system(size: 12)).foregroundStyle(STVTheme.accentWarm)
          .accessibilityIdentifier("translation.settings.visionCostWarning")
      }
      if draft.normalizedMangaVisionMode != .localOCR && draft.configuration(for: .vision) == nil {
        Label("请在模型角色中选择视觉模型；未配置时无法使用图片上传模式。", systemImage: "exclamationmark.triangle")
          .font(.system(size: 12)).foregroundStyle(STVTheme.accentWarm)
          .accessibilityIdentifier("translation.settings.visionUnconfiguredWarning")
      }
      TextField("视觉补充提示词（可选）", text: draftBinding(\.visionPrompt), axis: .vertical)
        .lineLimit(2...5)
        .accessibilityLabel("视觉补充提示词")
        .accessibilityIdentifier("translation.settings.visionPrompt")
      Text("仅作为视觉模式的辅助要求，例如阅读顺序或专有名词；不会替代任务指令或结构化输出约束。本机 OCR 模式不发送此提示词。")
        .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
    }
    .id("translation.settings.group.manga")
  }

  private var mangaModeDescription: String {
    switch draft.normalizedMangaVisionMode {
    case .localOCR:
      return "在本机识别图片中的文字，只将识别出的文本交给文本模型翻译，不上传图片。"
    case .visionTranslate:
      return "每页上传图片，直接由视觉模型一次请求返回译文，不再调用文本模型。"
    case .visionThenText:
      return "每页上传图片，由视觉模型识别原文，再将识别文本交给文本模型翻译。"
    }
  }

  private var speechSettings: some View {
    section("听书 · 语音合成") {
      TextField("Voice ID（默认 alloy）", text: draftBinding(\.speechVoice))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .accessibilityLabel("语音 Voice ID")
        .accessibilityIdentifier("translation.settings.speechVoice")
      Text("填写当前服务与语音模型支持的 Voice ID，留空使用 alloy。仅用于语音接口；系统朗读的音色仍在阅读器中选择。")
        .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
      if draft.apiFormat.lowercased() != "openai" {
        Label("当前 API 格式不支持语音合成。语音客户端只支持 OpenAI 兼容 audio/speech；请使用系统朗读，或切换共享 API 格式。", systemImage: "exclamationmark.triangle.fill")
          .font(.system(size: 12)).foregroundStyle(STVTheme.accentWarm)
          .accessibilityIdentifier("translation.settings.speechFormatWarning")
      }
      Text("未配置语音模型时使用系统朗读，不调用配置的语音接口。选择模型或编辑 Voice 不会发起请求；只有主动触发听书后，才会向当前服务发送要朗读的文本。")
        .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
    }
    .id("translation.settings.group.speech")
  }

  private var readingSettings: some View {
    section("阅读器 · 按章预取") {
      Toggle("在阅读器中显示译文", isOn: $readerEnabledDraft)
        .tint(STVTheme.accent)
      Text("不同小说独立处理，不复用其他书籍的对话历史。每次请求只发送当前章节片段，不携带上一章的对话内容。关闭后仍可手动测试；开启后使用已有缓存并按需翻译。")
        .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
      Picker("预取章节", selection: draftBinding(\.prefetchCount)) {
        Text("关闭").tag(0).accessibilityIdentifier("translation.settings.prefetch.0")
        Text("下一章").tag(1).accessibilityIdentifier("translation.settings.prefetch.1")
        Text("后 2 章").tag(2).accessibilityIdentifier("translation.settings.prefetch.2")
        Text("后 3 章").tag(3).accessibilityIdentifier("translation.settings.prefetch.3")
      }
      .pickerStyle(.segmented)
      .accessibilityIdentifier("translation.settings.prefetch")
      Text("仅在阅读器翻译开启时提前请求后续章节；即使未读到也可能产生额外用量和费用，预取越多用量越大。选择关闭可避免提前请求。")
        .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
    }
    .id("translation.settings.group.reading")
  }

  private var textSettings: some View {
    VStack(alignment: .leading, spacing: 16) {
      section("文本翻译 · 语言") {
        HStack(spacing: 10) {
          TextField("原文语言（如 ja、en）", text: draftBinding(\.source))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          Image(systemName: "arrow.right").foregroundStyle(STVTheme.secondary)
          Menu {
            ForEach([("zh-Hans", "简体中文"), ("zh-Hant", "繁體中文"), ("en", "英语"), ("ja", "日语"), ("ko", "韩语")], id: \.0) { value, title in
              Button(title) { draft.target = value }
            }
          } label: {
            HStack(spacing: 5) {
              Text(draft.target)
              Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
            }
            .font(.system(size: 13, weight: .medium)).foregroundStyle(STVTheme.accent)
          }
        }
        Text("也可手动输入服务商支持的 BCP-47 语言代码。")
          .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
      }
      section("译文风格") {
        Menu {
          ForEach(presets, id: \.0) { value, title in
            Button {
              draft.preset = value
            } label: {
              if selectedPreset == value { Label(title, systemImage: "checkmark") }
              else { Text(title) }
            }
          }
        } label: {
          HStack {
            Text("预设")
            Spacer()
            Text(presetTitle).foregroundStyle(STVTheme.secondary)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(STVTheme.tertiary)
          }
          .font(.system(size: 14, weight: .medium))
          .frame(minHeight: 44)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if selectedPreset == "custom" {
          TextEditor(text: draftBinding(\.prompt))
            .frame(minHeight: 104)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(STVTheme.bg))
            .accessibilityLabel("自定义翻译提示词")
        } else {
          Text("预设按需展开选择；也可选「自定义」编写额外的翻译要求。")
            .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
        }
      }
      section("思考强度") {
        Picker("思考强度", selection: draftBinding(\.thinkingLevel)) {
          Text("自动").tag("auto")
          Text("关闭").tag("off")
          Text("低").tag("low")
          Text("中").tag("medium")
          Text("高").tag("high")
        }
        .pickerStyle(.segmented)
        Text("支持该参数的模型会使用所选强度；不支持的模型会忽略，默认自动不额外发送参数。")
          .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
      }
    }
    .id("translation.settings.group.text")
  }

  private var privacyNotice: some View {
    VStack(alignment: .leading, spacing: 8) {
      Label("仅向你配置的服务发送内容", systemImage: "arrow.up.doc")
        .font(.system(size: 14, weight: .semibold)).foregroundStyle(STVTheme.text)
      Text("阅读器已开启翻译时，会按需发送当前章节文本片段；手动预览只在点击「保存并测试」后发送。漫画图片只在明确选择视觉模式并触发翻译时上传；本机 OCR 不上传图片。听书文本只在选择语音模型、主动触发听书且当前接口受支持时发送；未配置语音模型时使用系统朗读。本应用不代收费用；编辑或选择模型不会自动请求或探测。API Key 仅在保存时写入本机钥匙串，不写入日志。HTTP 明文风险会在地址下方提示。请勿发送敏感内容，并先确认服务的隐私政策与用量费用。")
        .font(.system(size: 12)).foregroundStyle(STVTheme.secondary).fixedSize(horizontal: false, vertical: true)
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(STVTheme.accent.opacity(0.10)))
    .accessibilityIdentifier("translation.settings.privacyNotice")
  }

  private var selectedPreset: String {
    if draft.preset == "custom" { return "custom" }
    return presets.contains(where: { $0.0 != "custom" && $0.0 == draft.preset }) ? draft.preset : "custom"
  }

  private var presetTitle: String {
    presets.first(where: { $0.0 == selectedPreset })?.1 ?? "自定义"
  }

  private var statusColor: Color {
    store.isEnabled ? STVTheme.accent : STVTheme.secondary
  }

  private var visibleModels: [NovelTranslationModelProfile] {
    draft.selectableModels
  }

  private var endpointIsPlaintextHTTP: Bool {
    URLComponents(string: draft.endpoint)?.scheme?.lowercased() == "http"
  }

  private var credentialsBelongToOtherOrigin: Bool {
    guard !authorizationHeader.isEmpty else { return false }
    return authorizationOrigin != (serviceOrigin(draft.endpoint) ?? "")
  }

  private func saveDraft() {
    let nextOrigin: String = serviceOrigin(draft.endpoint) ?? ""
    let keepHeader: Bool = authorizationOrigin == nextOrigin || retainCredentials
    if !keepHeader { store.clearAuthorizationHeader() }
    store.update(draft)
    store.setAPIKey(apiKey)
    if keepHeader { store.setAuthorizationHeader(authorizationHeader) }
    loadedAPIKey = apiKey
    if keepHeader { loadedAuthorizationHeader = authorizationHeader }
    draftSecretOrigin = nextOrigin
    if keepHeader { authorizationOrigin = nextOrigin }
    retainCredentials = false
    store.readerEnabled = readerEnabledDraft
    previewError = nil
  }

  private func serviceOrigin(_ endpoint: String) -> String? {
    guard let parts = URLComponents(string: endpoint),
          let scheme = parts.scheme?.lowercased(),
          let host = parts.host?.lowercased() else { return nil }
    return "\(scheme)://\(host):\(parts.port ?? (scheme == "https" ? 443 : 80))"
  }

  @MainActor
  private func runPreview() async {
    guard !previewing else { return }
    saveDraft()
    let snapshot: NovelMetadataTranslationModel.Snapshot = NovelMetadataTranslationModel.pageSnapshot()
    let token: UUID = UUID()
    let original: String = previewInput.trimmingCharacters(in: .whitespacesAndNewlines)
    previewGeneration = token
    previewing = true
    previewProgress = nil
    previewResult = nil
    previewError = nil
    defer {
      if previewGeneration == token {
        previewing = false
        previewProgress = nil
        previewTask = nil
      }
    }
    do {
      guard snapshot.isEnabled else { throw NovelTranslationError.notConfigured }
      let output: [String] = try await store.translateRows([original], progress: { (completed: Int, total: Int) -> Void in
        Task { @MainActor in
          guard previewGeneration == token, previewing, total > 0 else { return }
          previewProgress = max(previewProgress ?? 0, min(1, max(0, Double(completed) / Double(total))))
        }
      })
      try Task.checkCancellation()
      guard previewGeneration == token, NovelMetadataTranslationModel.pageSnapshot().cacheScope == snapshot.cacheScope else { return }
      previewResult = output.first
    } catch is CancellationError {
    } catch {
      guard previewGeneration == token else { return }
      previewError = error.localizedDescription
    }
  }

  private func draftBinding(_ keyPath: WritableKeyPath<NovelTranslationConfiguration, String>) -> Binding<String> {
    Binding(
      get: { draft[keyPath: keyPath] },
      set: { value in draft[keyPath: keyPath] = value }
    )
  }

  private func draftBinding(_ keyPath: WritableKeyPath<NovelTranslationConfiguration, Int>) -> Binding<Int> {
    Binding(
      get: { draft[keyPath: keyPath] },
      set: { value in draft[keyPath: keyPath] = value }
    )
  }

  private func draftBinding(_ keyPath: WritableKeyPath<NovelTranslationConfiguration, Bool>) -> Binding<Bool> {
    Binding(
      get: { draft[keyPath: keyPath] },
      set: { (value: Bool) -> Void in draft[keyPath: keyPath] = value }
    )
  }

  private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(STVTheme.text)
      VStack(spacing: 10) {
        content()
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .liquidGlass(corner: 22, tone: .panel)
      .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(STVTheme.hairline, lineWidth: 0.7))
    }
  }
}
