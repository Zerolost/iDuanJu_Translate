import SwiftUI
import Vision
import UIKit
import ImageIO
import CryptoKit

struct MangaTranslationRegion: Identifiable, Equatable, @unchecked Sendable {
    let id: Int
    let rect: CGRect
    let text: String
    let background: UIColor
    let foreground: UIColor
    let eraseImage: UIImage?

    static func == (lhs: MangaTranslationRegion, rhs: MangaTranslationRegion) -> Bool {
        lhs.id == rhs.id && lhs.rect == rhs.rect && lhs.text == rhs.text && lhs.background.isEqual(rhs.background) && lhs.foreground.isEqual(rhs.foreground) && lhs.eraseImage === rhs.eraseImage
    }
}

struct MangaTranslationRequest: Identifiable, Sendable {
    let id: UUID
    let pageKey: String
    let url: String
    let headers: [String: String]
    let context: String
    var configurationRevision: String

    init(id: UUID = UUID(), pageKey: String, url: String, headers: [String: String], context: String = "", configurationRevision: String = "") {
        self.id = id
        self.pageKey = pageKey
        self.url = url
        self.headers = headers
        self.context = context
        self.configurationRevision = configurationRevision
    }
}

private struct MangaTranslationDiskRegion: Codable {
    let id: Int
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    let text: String
    let background: [Double]
    let foreground: [Double]
    let erasePNG: Data?

    init(_ region: MangaTranslationRegion) {
        var br: CGFloat = 1
        var bg: CGFloat = 1
        var bb: CGFloat = 1
        var ba: CGFloat = 1
        region.background.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        var fr: CGFloat = 0
        var fg: CGFloat = 0
        var fb: CGFloat = 0
        var fa: CGFloat = 1
        region.foreground.getRed(&fr, green: &fg, blue: &fb, alpha: &fa)
        id = region.id
        x = region.rect.minX
        y = region.rect.minY
        width = region.rect.width
        height = region.rect.height
        text = region.text
        background = [Double(br), Double(bg), Double(bb), Double(ba)]
        foreground = [Double(fr), Double(fg), Double(fb), Double(fa)]
        erasePNG = region.eraseImage?.pngData()
    }

    var region: MangaTranslationRegion {
        let bg = background.count == 4 ? background : [1, 1, 1, 1]
        let fg = foreground.count == 4 ? foreground : [0, 0, 0, 1]
        return MangaTranslationRegion(
            id: id,
            rect: CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(width), height: CGFloat(height)),
            text: text,
            background: UIColor(red: CGFloat(bg[0]), green: CGFloat(bg[1]), blue: CGFloat(bg[2]), alpha: CGFloat(bg[3])),
            foreground: UIColor(red: CGFloat(fg[0]), green: CGFloat(fg[1]), blue: CGFloat(fg[2]), alpha: CGFloat(fg[3])),
            eraseImage: erasePNG.flatMap { UIImage(data: $0) }
        )
    }
}

private enum MangaTranslationDiskCache {
    static func read(_ key: String) -> [MangaTranslationRegion]? {
        guard let data = try? Data(contentsOf: file(key)),
              let records = try? JSONDecoder().decode([MangaTranslationDiskRegion].self, from: data) else { return nil }
        return records.map(\.region)
    }

    static func write(_ regions: [MangaTranslationRegion], key: String) {
        let destination = file(key)
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(regions.map(MangaTranslationDiskRegion.init))
            try data.write(to: destination, options: .atomic)
        } catch { }
    }

    private static func file(_ key: String) -> URL {
        MangaStore.root.appendingPathComponent("Translation", isDirectory: true).appendingPathComponent(key + ".json")
    }
}

@MainActor
final class MangaTranslationPageState: ObservableObject {
    @Published private(set) var image: UIImage?
    @Published private(set) var currentProgress: Double?
    private var original: UIImage?
    private var translated: UIImage?
    private var translationVisible = false
    var hasTranslation: Bool { translated != nil }

    func setProgress(_ progress: Double?) {
        currentProgress = progress.map { (value: Double) -> Double in min(1, max(0, value)) }
    }

    func releaseImages() {
        original = nil
        translated = nil
        if image != nil { image = nil }
    }

    func setOriginal(_ image: UIImage) {
        guard original !== image else { return }
        original = image
        setVisible(translationVisible)
    }

    func setTranslation(_ image: UIImage, visible: Bool) {
        translated = image
        setVisible(visible)
    }

    func setVisible(_ visible: Bool) {
        translationVisible = visible
        let next = visible ? translated ?? original : original
        if image !== next { image = next }
    }

    func clearTranslation() {
        translated = nil
        setVisible(false)
    }
}

typealias MangaTranslationOperation = @Sendable (MangaTranslationRequest, @escaping @Sendable (Double) -> Void) async throws -> UIImage

@MainActor
final class MangaTranslationController: ObservableObject {
  enum Status: Equatable {
    case idle
    case recognizing
    case translating
    case translated
    case failed
  }

  private struct Flight {
    let request: MangaTranslationRequest
    let task: Task<Void, Never>
  }

  @Published private(set) var automaticMode: Bool = false
  @Published private(set) var currentProgress: Double?
  @Published var showAlert: Bool = false
  @Published var alertMessage: String = ""
  private let store: NovelTranslationStore = NovelTranslationStore.shared
  private let operation: MangaTranslationOperation?
  private var configurationIdentity: String
  private var selectedPageKey: String?
  private var latestRequests: [MangaTranslationRequest] = []
  private var visibleKeys: Set<String> = []
  private var translateAllPages: Bool = false
  private var statuses: [String: Status] = [:]
  private var pageStates: [String: MangaTranslationPageState] = [:]
  private var queuedRequests: [MangaTranslationRequest] = []
  private var flights: [UUID: Flight] = [:]
  private var currentFlights: [String: UUID] = [:]
  private var pageProgress: [String: Double] = [:]
  private var chapterProgress: Double = 0
  private let renderedImages: NSCache<NSString, UIImage> = {
    let cache: NSCache<NSString, UIImage> = NSCache<NSString, UIImage>()
    cache.totalCostLimit = 48 * 1024 * 1024
    cache.countLimit = 8
    return cache
  }()

  var activeTaskCount: Int { flights.count }
  var queuedPageKeys: [String] { queuedRequests.map(\.pageKey) }
  var retainedPageImageCount: Int { pageStates.values.filter { (state: MangaTranslationPageState) -> Bool in state.image != nil }.count }

  init(operation: MangaTranslationOperation? = nil) {
    self.operation = operation
    configurationIdentity = Self.identity(for: NovelTranslationStore.shared)
  }

  deinit {
    for flight: Flight in flights.values { flight.task.cancel() }
  }

  func pageState(for key: String) -> MangaTranslationPageState {
    if let state: MangaTranslationPageState = pageStates[key] { return state }
    let state: MangaTranslationPageState = MangaTranslationPageState()
    pageStates[key] = state
    return state
  }

  func selectPage(_ key: String?) {
    selectedPageKey = key
    prioritizeQueue()
    refreshCurrentProgress()
  }

  func setAutomaticMode(_ enabled: Bool) {
    synchronizeConfiguration()
    guard automaticMode != enabled else { return }
    automaticMode = enabled
    for state: MangaTranslationPageState in pageStates.values { state.setVisible(enabled) }
    if enabled {
      retryFailedPages()
      enqueueRequests()
    } else {
      queuedRequests.removeAll()
      cancelFlights(keeping: [])
      for state: MangaTranslationPageState in pageStates.values { state.setProgress(nil) }
      currentProgress = nil
    }
  }

  func updateVisiblePages(_ requests: [MangaTranslationRequest], selectedPageKey: String?, translateAllPages: Bool = false, visiblePageKeys: Set<String>? = nil) {
    synchronizeConfiguration()
    self.selectedPageKey = selectedPageKey
    let previousKeys: Set<String> = Set(latestRequests.map(\.pageKey))
    let nextKeys: Set<String> = Set(requests.map(\.pageKey))
    let scopeChanged: Bool = Set(previousKeys.map(Self.readerScope)) != Set(nextKeys.map(Self.readerScope))
    if scopeChanged || self.translateAllPages != translateAllPages {
      cancelFlights(keeping: [])
      queuedRequests.removeAll()
      chapterProgress = 0
      pageProgress.removeAll()
    }
    self.translateAllPages = translateAllPages
    var seen: Set<String> = []
    latestRequests = requests.filter { (request: MangaTranslationRequest) -> Bool in seen.insert(request.pageKey).inserted }.map { (request: MangaTranslationRequest) -> MangaTranslationRequest in
      var updated: MangaTranslationRequest = request
      updated.configurationRevision = configurationIdentity
      return updated
    }
    visibleKeys = (visiblePageKeys ?? (translateAllPages ? Set(selectedPageKey.map { (key: String) -> [String] in [key] } ?? Array(nextKeys.prefix(1))) : nextKeys)).intersection(nextKeys)
    let retained: Set<String> = Set(latestRequests.filter { (request: MangaTranslationRequest) -> Bool in
      guard let token: UUID = currentFlights[request.pageKey], let active: MangaTranslationRequest = flights[token]?.request else { return false }
      return active.url == request.url && active.context == request.context && active.configurationRevision == request.configurationRevision
    }.map(\.pageKey))
    cancelFlights(keeping: retained)
    for key: String in Array(pageStates.keys) where !visibleKeys.contains(key) {
      pageStates[key]?.releaseImages()
      renderedImages.removeObject(forKey: key as NSString)
      if !nextKeys.contains(key) { pageStates[key] = nil; statuses[key] = nil; pageProgress[key] = nil }
    }
    for request: MangaTranslationRequest in latestRequests where visibleKeys.contains(request.pageKey) {
      let state: MangaTranslationPageState = pageState(for: request.pageKey)
      if let original: UIImage = MangaPageImageCache.shared.cached(request.url) { state.setOriginal(original) }
      if let translated: UIImage = renderedImages.object(forKey: request.pageKey as NSString) { state.setTranslation(translated, visible: automaticMode) }
    }
    queuedRequests.removeAll()
    if automaticMode { enqueueRequests() }
    refreshCurrentProgress()
  }

  func configurationDidChange() {
    synchronizeConfiguration()
    if automaticMode { enqueueRequests() }
  }

  func retryFailedPages() {
    for key: String in Array(statuses.keys) where statuses[key] == .failed { statuses[key] = .idle }
    if automaticMode { enqueueRequests() }
  }

  private func synchronizeConfiguration() {
    let next: String = Self.identity(for: store)
    guard next != configurationIdentity else { return }
    configurationIdentity = next
    cancelFlights(keeping: [])
    queuedRequests.removeAll()
    renderedImages.removeAllObjects()
    for state: MangaTranslationPageState in pageStates.values { state.clearTranslation(); state.setProgress(nil) }
    statuses.removeAll()
    pageProgress.removeAll()
    chapterProgress = 0
    currentProgress = nil
    latestRequests = latestRequests.map { (request: MangaTranslationRequest) -> MangaTranslationRequest in
      var updated: MangaTranslationRequest = request
      updated.configurationRevision = next
      return updated
    }
  }

  private func cancelFlights(keeping keys: Set<String>) {
    for key: String in Array(currentFlights.keys) where !keys.contains(key) {
      if let token: UUID = currentFlights.removeValue(forKey: key) { flights[token]?.task.cancel() }
      pageStates[key]?.setProgress(nil)
      if statuses[key] != .translated { statuses[key] = .idle }
    }
  }

  private func enqueueRequests() {
    guard automaticMode else { return }
    guard operation != nil || store.isEnabled else {
      present("尚未配置漫画翻译服务。请长按翻译按钮打开共享翻译设置，配置服务地址、模型和 API Key。")
      setAutomaticMode(false)
      return
    }
    for request: MangaTranslationRequest in latestRequests {
      let key: String = request.pageKey
      if currentFlights[key] != nil || queuedRequests.contains(where: { (queued: MangaTranslationRequest) -> Bool in queued.pageKey == key }) || statuses[key] == .failed { continue }
      if statuses[key] == .translated && (!visibleKeys.contains(key) || pageStates[key]?.hasTranslation == true) { continue }
      if visibleKeys.contains(key) { pageState(for: key).setProgress(pageProgress[key] ?? 0) }
      queuedRequests.append(request)
    }
    prioritizeQueue()
    startQueuedRequests()
    refreshCurrentProgress()
  }

  private func prioritizeQueue() {
    let order: [String: Int] = Dictionary(uniqueKeysWithValues: latestRequests.enumerated().map { (pair: (offset: Int, element: MangaTranslationRequest)) -> (String, Int) in (pair.element.pageKey, pair.offset) })
    queuedRequests.sort { (left: MangaTranslationRequest, right: MangaTranslationRequest) -> Bool in
      let a: Int = left.pageKey == selectedPageKey ? 0 : visibleKeys.contains(left.pageKey) ? 1 : 2
      let b: Int = right.pageKey == selectedPageKey ? 0 : visibleKeys.contains(right.pageKey) ? 1 : 2
      return a == b ? (order[left.pageKey] ?? 0) < (order[right.pageKey] ?? 0) : a < b
    }
  }

  private func startQueuedRequests() {
    while automaticMode && flights.count < 2 && !queuedRequests.isEmpty {
      let request: MangaTranslationRequest = queuedRequests.removeFirst()
      guard request.configurationRevision == configurationIdentity else { continue }
      let token: UUID = UUID()
      let configuration: NovelTranslationConfiguration = store.configuration
      let apiKey: String = store.apiKey
      let authorizationHeader: String = store.authorizationHeader
      let operation: MangaTranslationOperation? = operation
      let priority: TaskPriority = request.pageKey == selectedPageKey ? .userInitiated : .utility
      currentFlights[request.pageKey] = token
      statuses[request.pageKey] = .recognizing
      let task: Task<Void, Never> = Task.detached(priority: priority) { [weak self] in
        do {
          let progress: @Sendable (Double) -> Void = { [weak self] (value: Double) -> Void in
            Task { await self?.updateProgress(request, token: token, value: value) }
          }
          let image: UIImage
          if let operation: MangaTranslationOperation = operation {
            image = try await operation(request, progress)
          } else {
            image = try await Self.perform(request, configuration: configuration, apiKey: apiKey, authorizationHeader: authorizationHeader, progress: progress)
          }
          try Task.checkCancellation()
          await self?.finish(request, token: token, image: image, message: nil)
        } catch is CancellationError {
          await self?.finish(request, token: token, image: nil, message: nil)
        } catch {
          await self?.finish(request, token: token, image: nil, message: error.localizedDescription)
        }
      }
      flights[token] = Flight(request: request, task: task)
    }
  }

  private nonisolated static func perform(_ request: MangaTranslationRequest, configuration: NovelTranslationConfiguration, apiKey: String, authorizationHeader: String, progress: @escaping @Sendable (Double) -> Void) async throws -> UIImage {
    try Task.checkCancellation()
    let cacheKey: String = Self.cacheKey(pageKey: request.pageKey, url: request.url, revision: request.configurationRevision, context: request.context)
    let image: UIImage = try await MangaPageImageCache.shared.image(url: request.url, headers: request.headers)
    try Task.checkCancellation()
    if let cached: [MangaTranslationRegion] = MangaTranslationDiskCache.read(cacheKey) {
      try Task.checkCancellation()
      return try MangaTranslationRenderer.render(image, regions: cached)
    }
    if configuration.normalizedMangaVisionMode != .localOCR {
      let regions: [MangaTranslationRegion] = try await Self.performVision(image, request: request, configuration: configuration, apiKey: apiKey, authorizationHeader: authorizationHeader, progress: progress)
      try Task.checkCancellation()
      let rendered: UIImage = try autoreleasepool { try MangaTranslationRenderer.render(image, regions: regions) }
      try Task.checkCancellation()
      MangaTranslationDiskCache.write(regions, key: cacheKey)
      return rendered
    }
    let lines: [MangaOCRLine] = try autoreleasepool {
      try MangaTextRecognizer.recognize(image, sourceLanguage: configuration.source) { (value: Double) -> Void in progress(value * 0.18) }
    }
    try Task.checkCancellation()
    guard !lines.isEmpty else {
      MangaTranslationDiskCache.write([], key: cacheKey)
      return image
    }
    progress(0.18)
    let context: String = request.context + "\n漫画翻译：每个输入行是一段完整人物对白、旁白或情绪文字。保持逐项对应，保留短词的语义，不把相邻项目拼为一句，不添加道具或环境说明。"
    let rows: [String] = try await NovelTranslationClient(config: configuration, key: apiKey, authorizationHeader: authorizationHeader).translateRows(lines.map(\.text), context: context, progress: { (completed: Int, total: Int) -> Void in
      progress(0.18 + 0.70 * Double(completed) / Double(max(1, total)))
    })
    guard rows.count == lines.count else { throw NovelTranslationError.invalidParagraphs }
    try Task.checkCancellation()
    let regions: [MangaTranslationRegion] = zip(lines, rows).enumerated().map { (pair: (offset: Int, element: (MangaOCRLine, String))) -> MangaTranslationRegion in
      MangaTranslationRegion(id: pair.offset, rect: pair.element.0.rect, text: pair.element.1, background: pair.element.0.background, foreground: pair.element.0.foreground, eraseImage: pair.element.0.eraseImage)
    }
    let rendered: UIImage = try autoreleasepool { try MangaTranslationRenderer.render(image, regions: regions) }
    try Task.checkCancellation()
    MangaTranslationDiskCache.write(regions, key: cacheKey)
    return rendered
  }

  private nonisolated static func performVision(_ image: UIImage, request: MangaTranslationRequest, configuration: NovelTranslationConfiguration, apiKey: String, authorizationHeader: String, progress: @escaping @Sendable (Double) -> Void) async throws -> [MangaTranslationRegion] {
    guard configuration.configuration(for: .vision) != nil else { throw MangaTranslationVisionError.unavailableModel }
    guard let page: CGImage = image.cgImage else { throw MangaTranslationVisionError.invalidImage }
    let tiles: [MangaVisionTile] = try MangaVisionGeometry.tiles(in: CGSize(width: page.width, height: page.height))
    let context: String = request.context + "\n漫画翻译：每个输入行是一段完整人物对白、旁白或情绪文字。保持逐项对应，保留短词的语义，不把相邻项目拼为一句，不添加道具或环境说明。"
    var rows: [NovelTranslationVisionRow] = []
    var rects: [CGRect] = []
    for tile: MangaVisionTile in tiles {
      try Task.checkCancellation()
      let payload: MangaVisionPayload = try autoreleasepool { try MangaTranslationVision.payload(page: page, tile: tile) }
      let result: NovelTranslationVisionResult = try await MangaTranslationVision.translateTile(payload, configuration: configuration, apiKey: apiKey, authorizationHeader: authorizationHeader, context: context, progress: { (completed: Int, total: Int) -> Void in
        progress(0.05 + 0.78 * (Double(tile.index) + 0.45 + 0.5 * Double(completed) / Double(max(1, total))) / Double(tiles.count))
      })
      try Task.checkCancellation()
      _ = MangaTranslationVision.mergedRows(result, tile: tile, accepted: &rows, rects: &rects)
      progress(0.05 + 0.78 * Double(tile.index + 1) / Double(tiles.count))
    }
    var regions: [MangaTranslationRegion] = []
    for index: Int in MangaTranslationGeometry.readingOrder(rects) {
      try Task.checkCancellation()
      let row: NovelTranslationVisionRow = rows[index]
      let rect: CGRect = rects[index]
      let prepared: MangaOCRLine? = try autoreleasepool { try MangaTextRecognizer.prepareVisionRegion(image, rect: rect, text: row.source) }
      guard let line: MangaOCRLine = prepared else { continue }
      regions.append(MangaTranslationRegion(id: index, rect: line.rect, text: row.text, background: line.background, foreground: line.foreground, eraseImage: line.eraseImage))
    }
    guard !regions.isEmpty else { throw MangaTranslationVisionError.unsafeRegions }
    progress(0.9)
    return regions
  }

  private func updateProgress(_ request: MangaTranslationRequest, token: UUID, value: Double) {
    guard automaticMode && isCurrent(request, token: token), value.isFinite else { return }
    let value: Double = max(pageProgress[request.pageKey] ?? 0, min(0.99, max(0, value)))
    pageProgress[request.pageKey] = value
    if value >= 0.18 { statuses[request.pageKey] = .translating }
    if visibleKeys.contains(request.pageKey) { pageState(for: request.pageKey).setProgress(value) }
    refreshCurrentProgress()
  }

  private func finish(_ request: MangaTranslationRequest, token: UUID, image: UIImage?, message: String?) {
    flights[token] = nil
    guard isCurrent(request, token: token) else { startQueuedRequests(); return }
    currentFlights[request.pageKey] = nil
    if let image: UIImage = image {
      statuses[request.pageKey] = .translated
      pageProgress[request.pageKey] = 1
      if visibleKeys.contains(request.pageKey) {
        renderedImages.setObject(image, forKey: request.pageKey as NSString, cost: (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0))
        pageState(for: request.pageKey).setTranslation(image, visible: automaticMode)
      }
    } else {
      statuses[request.pageKey] = message == nil ? .idle : .failed
      if let message: String = message {
        pageStates[request.pageKey]?.clearTranslation()
        renderedImages.removeObject(forKey: request.pageKey as NSString)
        if selectedPageKey == request.pageKey { present(message) }
      }
    }
    pageStates[request.pageKey]?.setProgress(nil)
    refreshCurrentProgress()
    startQueuedRequests()
  }

  private func isCurrent(_ request: MangaTranslationRequest, token: UUID) -> Bool {
    automaticMode && request.configurationRevision == configurationIdentity && currentFlights[request.pageKey] == token
  }

  private func refreshCurrentProgress() {
    guard automaticMode else { currentProgress = nil; return }
    if translateAllPages {
      let total: Int = latestRequests.count
      let sum: Double = latestRequests.reduce(0) { (sum: Double, request: MangaTranslationRequest) -> Double in sum + (statuses[request.pageKey] == .translated ? 1 : pageProgress[request.pageKey] ?? 0) }
      chapterProgress = max(chapterProgress, total == 0 ? 0 : min(1, sum / Double(total)))
      currentProgress = total == 0 ? nil : chapterProgress
    } else if let key: String = selectedPageKey {
      currentProgress = statuses[key] == .translated ? 1 : pageProgress[key]
    } else {
      currentProgress = nil
    }
  }

  func present(_ message: String) {
    alertMessage = message
    showAlert = true
  }

  private static func readerScope(_ key: String) -> String {
    guard let separator: String.Index = key.lastIndex(of: "#") else { return key }
    return String(key[..<separator])
  }

  private static func identity(for store: NovelTranslationStore) -> String {
    let credentialFingerprint: String = SHA256.hash(data: Data((store.apiKey + "\u{1F}" + store.authorizationHeader).utf8)).map { (byte: UInt8) -> String in String(format: "%02x", byte) }.joined()
    return store.configurationRevision + "-" + credentialFingerprint
  }

  private nonisolated static func cacheKey(pageKey: String, url: String, revision: String, context: String) -> String {
    SHA256.hash(data: Data((MangaTextPolicy.cacheRevision + "\u{1F}" + MangaTranslationVision.pipelineRevision + "\u{1F}" + pageKey + "\u{1F}" + url + "\u{1F}" + revision + "\u{1F}" + context).utf8)).map { (byte: UInt8) -> String in String(format: "%02x", byte) }.joined()
  }
}

struct MangaOCRLine {
    let text: String
    let rect: CGRect
    let background: UIColor
    let foreground: UIColor
    let eraseImage: UIImage
}

private struct MangaOCRSpan {
  let text: String
  let rect: CGRect
  let polygon: [CGPoint]
}

private struct MangaRaster {
    let image: UIImage
    let width: Int
    let height: Int
    let pixels: [UInt8]

    func color(atX x: Int, y: Int) -> UIColor {
        let px = min(max(x, 0), width - 1)
        let py = min(max(y, 0), height - 1)
        let offset = (py * width + px) * 4
        let alpha = max(1, Int(pixels[offset + 3]))
        let r = min(255, Int(pixels[offset]) * 255 / alpha)
        let g = min(255, Int(pixels[offset + 1]) * 255 / alpha)
        let b = min(255, Int(pixels[offset + 2]) * 255 / alpha)
        return UIColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
    }
}

enum MangaTextRecognizer {
  static func recognize(_ source: UIImage, sourceLanguage: String = "自动识别", progress: (@Sendable (Double) -> Void)? = nil) throws -> [MangaOCRLine] {
    guard let image: CGImage = source.cgImage else {
      throw NSError(domain: "MangaTranslation", code: 1, userInfo: [NSLocalizedDescriptionKey: "漫画图片无法解码。"])
    }
    let pageSize: CGSize = CGSize(width: image.width, height: image.height)
    let tiles: [CGRect] = MangaTranslationGeometry.recognitionTiles(in: pageSize)
    var initialSpans: [[MangaOCRSpan]] = Array(repeating: [], count: tiles.count)
    var candidates: [MangaRecoveryCandidate] = []
    var owners: [(Int, CGRect)] = []
    for (index, tile): (Int, CGRect) in tiles.enumerated() {
      try Task.checkCancellation()
      guard let cropped: CGImage = image.cropping(to: tile.integral) else { continue }
      let proposal: ([MangaOCRSpan], [MangaRecoveryCandidate]) = try autoreleasepool {
        guard let raster: MangaRaster = makeRaster(UIImage(cgImage: cropped)), let base: CGImage = raster.image.cgImage else { return ([], []) }
        let spans: [MangaOCRSpan] = try recognizeSpans(base, sourceLanguage: sourceLanguage)
        let size: CGSize = CGSize(width: raster.width, height: raster.height)
        let rects: [CGRect] = spans.map { (span: MangaOCRSpan) -> CGRect in MangaTranslationRenderer.pixelRect(span.rect, in: size) }
        let suspicious: [CGRect] = spans.filter { (span: MangaOCRSpan) -> Bool in
          guard span.polygon.count >= 2 else { return false }
          let a: CGPoint = span.polygon[0]
          let b: CGPoint = span.polygon[1]
          return abs(b.y - a.y) * size.height > max(2, abs(b.x - a.x) * size.width * 0.12)
        }.map { (span: MangaOCRSpan) -> CGRect in MangaTranslationRenderer.pixelRect(span.rect, in: size) }
        let local: [MangaRecoveryCandidate] = MangaTextPolicy.recoveryCandidates(pixels: raster.pixels, width: raster.width, height: raster.height, recognizedRects: rects, suspiciousRects: suspicious)
        for candidate: MangaRecoveryCandidate in local {
          let scaleX: CGFloat = tile.width / size.width
          let scaleY: CGFloat = tile.height / size.height
          let rect: CGRect = CGRect(x: tile.minX + candidate.rect.minX * scaleX, y: tile.minY + candidate.rect.minY * scaleY, width: candidate.rect.width * scaleX, height: candidate.rect.height * scaleY)
          let focus: CGRect = CGRect(x: tile.minX + candidate.focus.minX * scaleX, y: tile.minY + candidate.focus.minY * scaleY, width: candidate.focus.width * scaleX, height: candidate.focus.height * scaleY)
          candidates.append(MangaRecoveryCandidate(rect: rect, focus: focus, score: candidate.score))
          owners.append((index, candidate.rect))
        }
        return (spans, local)
      }
      initialSpans[index] = proposal.0
      progress?(0.35 * Double(index + 1) / Double(max(1, tiles.count)))
    }
    let selected: [Int] = MangaTextPolicy.boundedRecoveryIndices(candidates)
    var lines: [MangaOCRLine] = []
    for (index, tile): (Int, CGRect) in tiles.enumerated() {
      try Task.checkCancellation()
      guard let cropped: CGImage = image.cropping(to: tile.integral) else { continue }
      let crops: [CGRect] = selected.filter { (candidate: Int) -> Bool in owners[candidate].0 == index }.map { (candidate: Int) -> CGRect in owners[candidate].1 }
      let recognized: [MangaOCRLine] = try autoreleasepool { try recognizeTile(UIImage(cgImage: cropped), sourceLanguage: sourceLanguage, initialSpans: initialSpans[index], recoveryCrops: crops) }
      for line: MangaOCRLine in recognized {
        let rect: CGRect = MangaTranslationGeometry.globalRect(line.rect, tile: tile, pageSize: pageSize)
        let duplicate: Bool = lines.contains { (other: MangaOCRLine) -> Bool in
          let overlap: CGRect = rect.intersection(other.rect)
          let area: CGFloat = min(rect.width * rect.height, other.rect.width * other.rect.height)
          return !overlap.isNull && overlap.width * overlap.height > area * 0.45
        }
        if !duplicate { lines.append(MangaOCRLine(text: line.text, rect: rect, background: line.background, foreground: line.foreground, eraseImage: line.eraseImage)) }
      }
      progress?(0.35 + 0.65 * Double(index + 1) / Double(max(1, tiles.count)))
    }
    return MangaTranslationGeometry.readingOrder(lines.map(\.rect)).map { (index: Int) -> MangaOCRLine in lines[index] }
  }

  private static func recognizeTile(_ source: UIImage, sourceLanguage: String, initialSpans: [MangaOCRSpan], recoveryCrops: [CGRect]) throws -> [MangaOCRLine] {
    guard let raster: MangaRaster = makeRaster(source), let image: CGImage = raster.image.cgImage else {
      throw NSError(domain: "MangaTranslation", code: 1, userInfo: [NSLocalizedDescriptionKey: "漫画图片无法解码。"])
    }
    let size: CGSize = CGSize(width: raster.width, height: raster.height)
    var spans: [MangaOCRSpan] = initialSpans
    for crop: CGRect in recoveryCrops {
      try Task.checkCancellation()
      guard let cropped: CGImage = image.cropping(to: crop.integral) else { continue }
      for degrees: CGFloat in [-20, 20] {
        try Task.checkCancellation()
        let recovered: [MangaOCRSpan] = try autoreleasepool {
          let angle: CGFloat = degrees * .pi / 180
          let scale: CGFloat = 2
          let sourceSize: CGSize = CGSize(width: cropped.width, height: cropped.height)
          let canvasSize: CGSize = CGSize(width: ceil((abs(cos(angle)) * sourceSize.width + abs(sin(angle)) * sourceSize.height) * scale), height: ceil((abs(sin(angle)) * sourceSize.width + abs(cos(angle)) * sourceSize.height) * scale))
          let format: UIGraphicsImageRendererFormat = UIGraphicsImageRendererFormat()
          format.scale = 1
          format.opaque = true
          let rotated: UIImage = UIGraphicsImageRenderer(size: canvasSize, format: format).image { (context: UIGraphicsImageRendererContext) -> Void in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: canvasSize))
            context.cgContext.translateBy(x: canvasSize.width / 2, y: canvasSize.height / 2)
            context.cgContext.rotate(by: angle)
            context.cgContext.scaleBy(x: scale, y: scale)
            UIImage(cgImage: cropped).draw(in: CGRect(x: -sourceSize.width / 2, y: -sourceSize.height / 2, width: sourceSize.width, height: sourceSize.height))
          }
          guard let rotatedImage: CGImage = rotated.cgImage else { return [] }
          return try recognizeSpans(rotatedImage, sourceLanguage: sourceLanguage, minimumConfidence: 0.35).compactMap { (span: MangaOCRSpan) -> MangaOCRSpan? in
            let points: [CGPoint] = span.polygon.map { (point: CGPoint) -> CGPoint in
              let local: CGPoint = MangaTranslationGeometry.inverseRotatedPoint(CGPoint(x: point.x * canvasSize.width, y: point.y * canvasSize.height), sourceSize: sourceSize, canvasSize: canvasSize, angle: angle, scale: scale)
              return CGPoint(x: (local.x + crop.minX) / size.width, y: (local.y + crop.minY) / size.height)
            }
            guard points.allSatisfy({ (point: CGPoint) -> Bool in point.x >= crop.minX / size.width && point.x <= crop.maxX / size.width && point.y >= crop.minY / size.height && point.y <= crop.maxY / size.height }) else { return nil }
            let rect: CGRect = boundingRect(points)
            return MangaOCRSpan(text: span.text, rect: rect, polygon: points)
          }
        }
        for span: MangaOCRSpan in recovered {
          let duplicate: Bool = spans.contains { (existing: MangaOCRSpan) -> Bool in
            let overlap: CGRect = existing.rect.intersection(span.rect)
            let area: CGFloat = min(existing.rect.width * existing.rect.height, span.rect.width * span.rect.height)
            return !overlap.isNull && overlap.width * overlap.height >= area * 0.38
          }
          if !duplicate { spans.append(span) }
        }
      }
    }
    try Task.checkCancellation()
    let surface: MangaTextSurface = MangaTextSurface(pixels: raster.pixels, width: raster.width, height: raster.height)
    let allEvidence: [MangaTextEvidence] = spans.map { (span: MangaOCRSpan) -> MangaTextEvidence in surface.evidence(for: MangaTranslationRenderer.pixelRect(span.rect, in: size)) }
    let roles: [MangaTextRole] = MangaTextPolicy.translationRoles(texts: spans.map(\.text), rects: spans.map(\.rect), evidence: allEvidence)
    let indices: [Int] = spans.indices.filter { (index: Int) -> Bool in roles[index].shouldTranslate }
    let evidence: [MangaTextEvidence] = indices.map { (index: Int) -> MangaTextEvidence in MangaTextEvidence(component: allEvidence[index].component, role: roles[index]) }
    spans = indices.map { (index: Int) -> MangaOCRSpan in spans[index] }
    var accepted: [MangaOCRLine] = []
    for group: [Int] in MangaTranslationGeometry.groupedTextRects(spans.map(\.rect), pageSize: size, evidence: evidence) {
      try Task.checkCancellation()
      guard let first: Int = group.first else { continue }
      let bounds: CGRect = group.dropFirst().reduce(spans[first].rect) { (result: CGRect, index: Int) -> CGRect in result.union(spans[index].rect) }
      let lineHeight: CGFloat = group.map { (index: Int) -> CGFloat in spans[index].rect.height * CGFloat(raster.height) }.min() ?? 12
      let padding: CGFloat = min(8, max(3, lineHeight * 0.16))
      let rect: CGRect = bounds.insetBy(dx: -padding / CGFloat(raster.width), dy: -padding / CGFloat(raster.height)).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
      guard MangaTranslationRenderer.isSafeTextRect(rect),
            let background: UIColor = sampleBackground(raster, rect: rect) ?? sampleTextHalo(raster, rect: rect),
            let eraseImage: UIImage = makeEraseImage(raster, rect: rect, background: background, spans: group.map { (index: Int) -> MangaOCRSpan in spans[index] }) else { continue }
      let color: (Int, Int, Int) = rgb(background)
      let brightness: Double = (0.2126 * Double(color.0) + 0.7152 * Double(color.1) + 0.0722 * Double(color.2)) / 255
      let foreground: UIColor = brightness > 0.48 ? UIColor(white: 0.04, alpha: 1) : UIColor(white: 0.98, alpha: 1)
      let text: String = MangaTextPolicy.joinedText(group.map { (index: Int) -> String in spans[index].text })
      accepted.append(MangaOCRLine(text: text, rect: rect, background: background, foreground: foreground, eraseImage: eraseImage))
    }
    return accepted
  }

  static func prepareVisionRegion(_ source: UIImage, rect: CGRect, text: String) throws -> MangaOCRLine? {
    guard MangaTranslationRenderer.isSafeTextRect(rect), let page: CGImage = source.cgImage else { return nil }
    let size: CGSize = CGSize(width: page.width, height: page.height)
    let bounds: CGRect = MangaTranslationRenderer.pixelRect(rect, in: size).integral.intersection(CGRect(origin: .zero, size: size))
    guard bounds.width >= 6, bounds.height >= 6, let crop: CGImage = page.cropping(to: bounds), let raster: MangaRaster = makeRaster(UIImage(cgImage: crop)), let rasterImage: CGImage = raster.image.cgImage else { return nil }
    let spans: [MangaOCRSpan] = try recognizeSpans(rasterImage, sourceLanguage: "自动识别", minimumConfidence: 0.22)
    guard !spans.isEmpty else { return nil }
    guard let background: UIColor = sampleBackground(raster, rect: CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)) ?? sampleTextHalo(raster, rect: CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)) else { return nil }
    guard let erase: UIImage = makeEraseImage(raster, rect: CGRect(x: 0, y: 0, width: 1, height: 1), background: background, spans: spans) else { return nil }
    let color: (Int, Int, Int) = rgb(background)
    let brightness: Double = (0.2126 * Double(color.0) + 0.7152 * Double(color.1) + 0.0722 * Double(color.2)) / 255
    let foreground: UIColor = brightness > 0.48 ? UIColor(white: 0.04, alpha: 1) : UIColor(white: 0.98, alpha: 1)
    return MangaOCRLine(text: text, rect: rect, background: background, foreground: foreground, eraseImage: erase)
  }

  private static func recognizeSpans(_ image: CGImage, sourceLanguage: String, minimumConfidence: Float = 0.15) throws -> [MangaOCRSpan] {
    let request: VNRecognizeTextRequest = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.minimumTextHeight = 0.003
    request.usesLanguageCorrection = false
    if #available(iOS 16.0, *) { request.automaticallyDetectsLanguage = true }
    if let supported: [String] = try? request.supportedRecognitionLanguages() {
      let language: String? = ["英语": "en-US", "English": "en-US", "日语": "ja-JP", "Japanese": "ja-JP", "韩语": "ko-KR", "Korean": "ko-KR", "简体中文": "zh-Hans", "繁体中文": "zh-Hant"][sourceLanguage]
      let preferred: [String] = (language.map { (value: String) -> [String] in [value] } ?? []) + ["en-US", "ja-JP", "ko-KR", "zh-Hans", "zh-Hant"]
      var seen: Set<String> = []
      let languages: [String] = preferred.filter { (value: String) -> Bool in supported.contains(value) && seen.insert(value).inserted }
      if !languages.isEmpty { request.recognitionLanguages = languages }
    }
    let handler: VNImageRequestHandler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
    try handler.perform([request])
    try Task.checkCancellation()
    return (request.results ?? []).compactMap { (observation: VNRecognizedTextObservation) -> MangaOCRSpan? in
      guard let candidate: VNRecognizedText = observation.topCandidates(1).first, candidate.confidence >= minimumConfidence, candidate.string.rangeOfCharacter(from: .letters) != nil else { return nil }
      let points: [CGPoint] = [observation.topLeft, observation.topRight, observation.bottomRight, observation.bottomLeft].map { (point: CGPoint) -> CGPoint in CGPoint(x: point.x, y: 1 - point.y) }
      let rect: CGRect = boundingRect(points)
      guard rect.width > 0 && rect.height > 0 else { return nil }
      return MangaOCRSpan(text: candidate.string.trimmingCharacters(in: .whitespacesAndNewlines), rect: rect, polygon: points)
    }
  }

  private static func boundingRect(_ points: [CGPoint]) -> CGRect {
    let minX: CGFloat = points.map(\.x).min() ?? 0
    let minY: CGFloat = points.map(\.y).min() ?? 0
    return CGRect(x: minX, y: minY, width: (points.map(\.x).max() ?? minX) - minX, height: (points.map(\.y).max() ?? minY) - minY)
  }

    private static func makeRaster(_ source: UIImage) -> MangaRaster? {
        let sourceWidth = max(1, source.size.width * source.scale)
        let sourceHeight = max(1, source.size.height * source.scale)
        let dimensionScale = min(1, 2400 / max(sourceWidth, sourceHeight))
        let areaScale = min(1, sqrt(5_000_000 / (sourceWidth * sourceHeight)))
        let scale = min(dimensionScale, areaScale)
        let target = CGSize(width: max(1, (sourceWidth * scale).rounded()), height: max(1, (sourceHeight * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let normalized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            source.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let cgImage = normalized.cgImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        let rendered = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info.rawValue) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        guard rendered else { return nil }
        return MangaRaster(image: normalized, width: width, height: height, pixels: pixels)
    }

    private static func sampleBackground(_ raster: MangaRaster, rect: CGRect) -> UIColor? {
        let bounds = MangaTranslationRenderer.pixelRect(rect, in: CGSize(width: CGFloat(raster.width), height: CGFloat(raster.height)))
        var samples: [(Int, Int, Int)] = []
        for step in 0...24 {
            let fraction = CGFloat(step) / 24
            let x = Int(bounds.minX + bounds.width * fraction)
            let y = Int(bounds.minY + bounds.height * fraction)
            samples.append(rgb(raster.color(atX: x, y: Int(bounds.minY) - 2)))
            samples.append(rgb(raster.color(atX: x, y: Int(bounds.maxY) + 2)))
            samples.append(rgb(raster.color(atX: Int(bounds.minX) - 2, y: y)))
            samples.append(rgb(raster.color(atX: Int(bounds.maxX) + 2, y: y)))
        }
        let groups = Dictionary(grouping: samples) { ($0.0 / 24) * 121 + ($0.1 / 24) * 11 + $0.2 / 24 }
        guard let dominant = groups.values.max(by: { $0.count < $1.count }), let seed = dominant.first else { return nil }
        let nearby = samples.filter { max(abs($0.0 - seed.0), max(abs($0.1 - seed.1), abs($0.2 - seed.2))) <= 24 }
        guard nearby.count >= samples.count / 2 else { return nil }
        let red = nearby.map(\.0).sorted()[nearby.count / 2]
        let green = nearby.map(\.1).sorted()[nearby.count / 2]
        let blue = nearby.map(\.2).sorted()[nearby.count / 2]
        return UIColor(red: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    }

  private static func sampleTextHalo(_ raster: MangaRaster, rect: CGRect) -> UIColor? {
    let bounds: CGRect = MangaTranslationRenderer.pixelRect(rect, in: CGSize(width: raster.width, height: raster.height)).integral
    var samples: [Int] = []
    for y: Int in max(0, Int(bounds.minY))..<min(raster.height, Int(bounds.maxY)) {
      for x: Int in max(0, Int(bounds.minX))..<min(raster.width, Int(bounds.maxX)) {
        let offset: Int = (y * raster.width + x) * 4
        let value: Int = Int(min(raster.pixels[offset], min(raster.pixels[offset + 1], raster.pixels[offset + 2])))
        if value >= 232 { samples.append(value) }
      }
    }
    guard CGFloat(samples.count) > bounds.width * bounds.height * 0.15 else { return nil }
    let value: CGFloat = CGFloat(samples.sorted()[samples.count / 2]) / 255
    return UIColor(white: value, alpha: 1)
  }

    private static func makeEraseImage(_ raster: MangaRaster, rect: CGRect, background: UIColor, spans: [MangaOCRSpan]) -> UIImage? {
        let size: CGSize = CGSize(width: CGFloat(raster.width), height: CGFloat(raster.height))
        let bounds: CGRect = MangaTranslationRenderer.pixelRect(rect, in: size).integral.intersection(CGRect(origin: .zero, size: size))
        let width: Int = Int(bounds.width)
        let height: Int = Int(bounds.height)
        guard width > 0, height > 0 else { return nil }
        let bg: (Int, Int, Int) = rgb(background)
        var source: [UInt8] = []
        source.reserveCapacity(width * height * 4)
        for y: Int in 0..<height {
            let start: Int = ((Int(bounds.minY) + y) * raster.width + Int(bounds.minX)) * 4
            source.append(contentsOf: raster.pixels[start..<(start + width * 4)])
        }
        var allowed: [Bool] = Array(repeating: false, count: width * height)
        for span: MangaOCRSpan in spans {
          let polygon: [CGPoint] = span.polygon.map { (point: CGPoint) -> CGPoint in CGPoint(x: point.x * size.width - bounds.minX, y: point.y * size.height - bounds.minY) }
          for y: Int in 0..<height {
            for x: Int in 0..<width where MangaTranslationGeometry.contains(CGPoint(x: CGFloat(x), y: CGFloat(y)), in: polygon, padding: 3) { allowed[y * width + x] = true }
          }
        }
        guard let pixels: [UInt8] = MangaTranslationInpainting.cleanedPixels(source, width: width, height: height, background: [UInt8(bg.0), UInt8(bg.1), UInt8(bg.2)], allowedMask: allowed),
              let provider: CGDataProvider = CGDataProvider(data: Data(pixels) as CFData),
              let image: CGImage = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: image)
    }

    private static func rgb(_ color: UIColor) -> (Int, Int, Int) {
        var r: CGFloat = 1
        var g: CGFloat = 1
        var b: CGFloat = 1
        color.getRed(&r, green: &g, blue: &b, alpha: nil)
        return (Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }
}

enum MangaTranslationRenderer {
  static func pixelRect(_ normalized: CGRect, in size: CGSize) -> CGRect {
    guard normalized.minX.isFinite, normalized.minY.isFinite, normalized.width.isFinite, normalized.height.isFinite,
          size.width > 0, size.height > 0, normalized.width > 0, normalized.height > 0 else { return .zero }
    let clipped: CGRect = normalized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    guard !clipped.isNull else { return .zero }
    return CGRect(x: clipped.minX * size.width, y: clipped.minY * size.height, width: clipped.width * size.width, height: clipped.height * size.height)
  }

  static func isSafeTextRect(_ rect: CGRect) -> Bool {
    rect.minX.isFinite && rect.minY.isFinite && rect.width.isFinite && rect.height.isFinite &&
    rect.minX >= 0 && rect.minY >= 0 && rect.maxX <= 1 && rect.maxY <= 1 &&
    rect.width > 0 && rect.height > 0 && rect.width * rect.height <= 0.075 &&
    min(rect.width, rect.height) <= 0.22 && max(rect.width, rect.height) <= 0.85
  }

  static func render(_ source: UIImage, regions: [MangaTranslationRegion]) throws -> UIImage {
    try Task.checkCancellation()
    let format: UIGraphicsImageRendererFormat = UIGraphicsImageRendererFormat()
    format.scale = source.scale
    format.opaque = true
    var accepted: [CGRect] = []
    return UIGraphicsImageRenderer(size: source.size, format: format).image { (context: UIGraphicsImageRendererContext) -> Void in
      source.draw(in: CGRect(origin: .zero, size: source.size))
      for region: MangaTranslationRegion in regions.sorted(by: { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }) {
        guard isSafeTextRect(region.rect), let erase: UIImage = region.eraseImage else { continue }
        let rect: CGRect = pixelRect(region.rect, in: source.size)
        guard !accepted.contains(where: { $0.intersects(rect) }) else { continue }
        let inset: CGFloat = min(1, min(rect.width, rect.height) * 0.04)
        let textRect: CGRect = rect.insetBy(dx: inset, dy: inset)
        let text: String = region.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, textRect.width > 2, textRect.height > 2 else { continue }

        let minimumFontSize: CGFloat = 2
        let maximumFontSize: CGFloat = min(64, max(minimumFontSize, min(textRect.height * 0.78, textRect.width * 0.85)))
        let layout: MangaTextLayout? = MangaTextLayout.fit(text, in: textRect.size, maximumFontSize: maximumFontSize, minimumFontSize: minimumFontSize)
        let font: UIFont = UIFont.systemFont(ofSize: layout?.fontSize ?? minimumFontSize, weight: .medium)
        let paragraph: NSMutableParagraphStyle = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 0

        let drawText: NSString
        let drawRect: CGRect
        var options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        if let layout: MangaTextLayout = layout {
          paragraph.lineBreakMode = .byClipping
          drawText = layout.lines.joined(separator: "\n") as NSString
          let textHeight: CGFloat = font.lineHeight * CGFloat(layout.lines.count)
          drawRect = CGRect(x: textRect.minX, y: textRect.midY - textHeight / 2, width: textRect.width, height: textHeight)
        } else {
          guard font.lineHeight.rounded(.up) <= textRect.height else { continue }
          paragraph.lineBreakMode = .byCharWrapping
          drawText = text as NSString
          drawRect = textRect
          options.insert(.truncatesLastVisibleLine)
        }

        let attributes: [NSAttributedString.Key: Any] = [.foregroundColor: region.foreground, .paragraphStyle: paragraph, .font: font]
        accepted.append(rect)
        context.cgContext.saveGState()
        context.cgContext.clip(to: rect)
        erase.draw(in: rect)
        drawText.draw(with: drawRect, options: options, attributes: attributes, context: nil)
        context.cgContext.restoreGState()
      }
    }
  }
}

final class MangaPageImageCache: @unchecked Sendable {
    static let shared = MangaPageImageCache()
    private let images = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    private var sizes: [String: CGSize] = [:]

    private init() {
        images.totalCostLimit = 72 * 1024 * 1024
    }

    func cached(_ url: String) -> UIImage? { images.object(forKey: url as NSString) }

    func size(for url: String) -> CGSize? {
        lock.lock()
        defer { lock.unlock() }
        return sizes[url]
    }

    func image(url: String, headers: [String: String]) async throws -> UIImage {
        if let image = cached(url) { return image }
        let image = try await CoverStore.shared.image(url: url, headers: headers, maxWidth: 1800)
        images.setObject(image, forKey: url as NSString, cost: (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0))
        remember(image.size, for: url)
        return image
    }

    private func remember(_ size: CGSize, for url: String) {
        lock.lock()
        sizes[url] = size
        lock.unlock()
    }
}

struct MangaTranslatedPageImage: View {
    enum Mode { case vertical, paged }

    let url: String
    let headers: [String: String]
    let pageKey: String
    let mode: Mode
    @ObservedObject var pageState: MangaTranslationPageState
    @Binding var zoomed: Bool
    @State private var failed = false

    private var displayedImage: UIImage? { pageState.image ?? MangaPageImageCache.shared.cached(url) }
    private var pageSize: CGSize { displayedImage?.size ?? MangaPageImageCache.shared.size(for: url) ?? CGSize(width: 3, height: 4) }

    var body: some View {
        Group {
            if mode == .vertical {
                Color.clear
                    .aspectRatio(pageSize, contentMode: .fit)
                    .overlay {
                        if let image = displayedImage {
                            Image(uiImage: image).resizable().scaledToFit()
                        } else { placeholder }
                    }
            } else if let image = displayedImage {
                MangaZoomableTranslationView(image: image, pageKey: pageKey, zoomed: $zoomed)
            } else { placeholder }
        }
        .frame(maxWidth: mode == .vertical ? .infinity : nil, maxHeight: mode == .vertical ? nil : .infinity)
        .overlay(alignment: .topLeading) {
            if let progress: Double = pageState.currentProgress {
                GeometryReader { geometry in
                    Rectangle()
                        .fill(STVTheme.accent.opacity(0.75))
                        .frame(width: geometry.size.width * CGFloat(progress), height: 1.5)
                        .animation(.easeOut(duration: 0.2), value: progress)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .task(id: url) {
            failed = false
            do {
                let loaded = try await MangaPageImageCache.shared.image(url: url, headers: headers)
                try Task.checkCancellation()
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { pageState.setOriginal(loaded) }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
        }
    }

    @ViewBuilder private var placeholder: some View {
        if failed {
            Image(systemName: "photo").font(.largeTitle).foregroundStyle(.white.opacity(0.4))
        } else {
            DSSpinner(size: 28, tint: .white.opacity(0.85))
        }
    }
}

private struct MangaZoomableTranslationView: UIViewRepresentable {
    let image: UIImage
    let pageKey: String
    @Binding var zoomed: Bool

    func makeUIView(context: Context) -> MangaTranslationScrollView {
        let view = MangaTranslationScrollView()
        view.onZoomChange = { zoomed = $0 }
        view.setContent(image: image, pageKey: pageKey)
        return view
    }

    func updateUIView(_ view: MangaTranslationScrollView, context: Context) {
        view.onZoomChange = { zoomed = $0 }
        view.setContent(image: image, pageKey: pageKey)
    }
}

final class MangaTranslationScrollView: UIScrollView, UIScrollViewDelegate {
    private let canvas = UIView()
    private let imageView = UIImageView()
    private var currentImage: UIImage?
    private var currentPageKey: String?
    private var viewportSize: CGSize = .zero
    private var lastReportedZoom = false
    var onZoomChange: (Bool) -> Void = { _ in }

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        bouncesZoom = true
        minimumZoomScale = 1
        maximumZoomScale = 4
        canvas.backgroundColor = .clear
        imageView.contentMode = .scaleAspectFit
        canvas.addSubview(imageView)
        addSubview(canvas)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setContent(image: UIImage, pageKey: String) {
        let pageChanged = currentPageKey != pageKey
        let imageChanged = currentImage !== image
        guard pageChanged || imageChanged else { return }
        currentPageKey = pageKey
        currentImage = image
        imageView.image = image
        if pageChanged {
            setZoomScale(1, animated: false)
            contentOffset = .zero
            reportZoom(false)
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, viewportSize != bounds.size else { return }
        viewportSize = bounds.size
        let previousScale = zoomScale
        setZoomScale(1, animated: false)
        canvas.frame = CGRect(origin: .zero, size: viewportSize)
        imageView.frame = canvas.bounds
        contentSize = viewportSize
        setZoomScale(previousScale, animated: false)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { canvas }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        reportZoom(zoomScale > minimumZoomScale + 0.01)
    }

    @objc private func toggleZoom(_ gesture: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale + 0.01 {
            setZoomScale(minimumZoomScale, animated: true)
        } else {
            let point = gesture.location(in: canvas)
            let targetScale = min(maximumZoomScale, 2.5)
            let width = bounds.width / targetScale
            let height = bounds.height / targetScale
            zoom(to: CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height), animated: true)
        }
    }

    private func reportZoom(_ zoomed: Bool) {
        guard lastReportedZoom != zoomed else { return }
        lastReportedZoom = zoomed
        onZoomChange(zoomed)
    }
}
