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

@MainActor
final class MangaTranslationController: ObservableObject {
    enum Status: Equatable {
        case idle
        case recognizing
        case translating
        case translated
        case failed
    }

    private var statuses: [String: Status] = [:]
    private var selectedPageKey: String?
    private var pageStates: [String: MangaTranslationPageState] = [:]
    private let renderedImages: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()
    @Published private(set) var automaticMode = false
    @Published private(set) var currentProgress: Double?
    @Published var showAlert = false
    @Published var alertMessage = ""

    private let store = NovelTranslationStore.shared
    private var configurationIdentity: String
    private var latestVisibleRequests: [MangaTranslationRequest] = []
    private var queuedRequests: [MangaTranslationRequest] = []
    private var activeTasks: [String: (UUID, Task<Void, Never>)] = [:]

    init() {
        configurationIdentity = Self.identity(for: NovelTranslationStore.shared)
    }

    func pageState(for key: String) -> MangaTranslationPageState {
        if let state = pageStates[key] { return state }
        let state = MangaTranslationPageState()
        pageStates[key] = state
        return state
    }

    func selectPage(_ key: String?) {
        selectedPageKey = key
        refreshCurrentProgress()
    }

    private func refreshCurrentProgress() {
        guard automaticMode else { currentProgress = nil; return }
        if let key: String = selectedPageKey, let progress: Double = pageStates[key]?.currentProgress {
            currentProgress = progress
        } else {
            let progress: [Double] = activeTasks.keys.compactMap { (key: String) -> Double? in pageStates[key]?.currentProgress }
            currentProgress = progress.isEmpty ? nil : progress.reduce(0, +) / Double(progress.count)
        }
    }

    private func updateProgress(_ request: MangaTranslationRequest, value: Double) {
        guard isCurrent(request), automaticMode else { return }
        let state: MangaTranslationPageState = pageState(for: request.pageKey)
        state.setProgress(max(state.currentProgress ?? 0, value))
        refreshCurrentProgress()
    }

    private func cancelObsoleteTasks(keeping scopes: Set<String>) {
        let obsolete: [String] = activeTasks.keys.filter { (key: String) -> Bool in !scopes.contains(Self.readerScope(key)) }
        for key: String in obsolete {
            activeTasks[key]?.1.cancel()
            activeTasks[key] = nil
            pageStates[key]?.setProgress(nil)
            if statuses[key] != .translated { statuses[key] = .idle }
        }
        refreshCurrentProgress()
    }

    private static func readerScope(_ key: String) -> String {
        guard let separator: String.Index = key.lastIndex(of: "#") else { return key }
        return String(key[..<separator])
    }

    func setAutomaticMode(_ enabled: Bool) {
        synchronizeConfiguration()
        guard automaticMode != enabled else { return }
        automaticMode = enabled
        pageStates.values.forEach { $0.setVisible(enabled) }
        if enabled {
            for request in latestVisibleRequests where statuses[request.pageKey] == .failed {
                statuses[request.pageKey] = .idle
            }
            enqueueVisibleRequests()
        } else {
            queuedRequests.removeAll()
            cancelObsoleteTasks(keeping: [])
            pageStates.values.forEach { $0.setProgress(nil) }
            currentProgress = nil
        }
    }

    func updateVisiblePages(_ requests: [MangaTranslationRequest], selectedPageKey: String?) {
        self.selectedPageKey = selectedPageKey
        latestVisibleRequests = requests.map { request in
            var updated = request
            updated.configurationRevision = configurationIdentity
            return updated
        }
        let targetKeys: Set<String> = Set(latestVisibleRequests.map(\.pageKey))
        cancelObsoleteTasks(keeping: Set(targetKeys.map(Self.readerScope)))
        for (key, state) in pageStates where !targetKeys.contains(key) { state.releaseImages() }
        for request in latestVisibleRequests {
            let state = pageState(for: request.pageKey)
            if let original = MangaPageImageCache.shared.cached(request.url) { state.setOriginal(original) }
            if let rendered = renderedImages.object(forKey: request.pageKey as NSString) {
                state.setTranslation(rendered, visible: automaticMode)
            }
        }
        queuedRequests.removeAll { !targetKeys.contains($0.pageKey) }
        if automaticMode { enqueueVisibleRequests() }
        refreshCurrentProgress()
    }

    func configurationDidChange() {
        synchronizeConfiguration()
        if automaticMode { enqueueVisibleRequests() }
    }

    private func synchronizeConfiguration() {
        let next = Self.identity(for: store)
        guard next != configurationIdentity else { return }
        configurationIdentity = next
        activeTasks.values.forEach { $0.1.cancel() }
        activeTasks.removeAll()
        queuedRequests.removeAll()
        renderedImages.removeAllObjects()
        pageStates.values.forEach { $0.clearTranslation(); $0.setProgress(nil) }
        currentProgress = nil
        statuses.removeAll()
        latestVisibleRequests = latestVisibleRequests.map { request in
            var updated = request
            updated.configurationRevision = next
            return updated
        }
    }

    private func enqueueVisibleRequests() {
        guard automaticMode else { return }
        guard store.isEnabled else {
            present("尚未配置漫画翻译服务。请长按翻译按钮打开共享翻译设置，配置服务地址、模型和 API Key。")
            automaticMode = false
            pageStates.values.forEach { $0.setVisible(false) }
            return
        }
        let targetKeys = Set(latestVisibleRequests.map(\.pageKey))
        queuedRequests.removeAll { !targetKeys.contains($0.pageKey) }
        for request in latestVisibleRequests {
            if pageState(for: request.pageKey).hasTranslation || activeTasks[request.pageKey] != nil || queuedRequests.contains(where: { $0.pageKey == request.pageKey }) { continue }
            if statuses[request.pageKey] == .failed { continue }
            statuses[request.pageKey] = .recognizing
            pageState(for: request.pageKey).setProgress(0)
            queuedRequests.append(request)
        }
        if let selected: String = selectedPageKey {
            queuedRequests.sort { (left: MangaTranslationRequest, right: MangaTranslationRequest) -> Bool in
                left.pageKey == selected && right.pageKey != selected
            }
        }
        startQueuedRequests()
        refreshCurrentProgress()
    }

    private func startQueuedRequests() {
        while automaticMode, activeTasks.count < 2, !queuedRequests.isEmpty {
            let request = queuedRequests.removeFirst()
            guard request.configurationRevision == configurationIdentity else { continue }
            let configuration = store.configuration
            let apiKey = store.apiKey
            let authorizationHeader = store.authorizationHeader
            let cacheKey = Self.cacheKey(pageKey: request.pageKey, url: request.url, revision: configurationIdentity)
            let priority: TaskPriority = request.pageKey == selectedPageKey ? .userInitiated : .utility
            let task = Task.detached(priority: priority) { [weak self] in
                do {
                    let image = try await MangaPageImageCache.shared.image(url: request.url, headers: request.headers)
                    if let cached = MangaTranslationDiskCache.read(cacheKey) {
                        let rendered = try MangaTranslationRenderer.render(image, regions: cached)
                        await self?.complete(request, image: rendered)
                        return
                    }
                    let lines = try MangaTextRecognizer.recognize(image, sourceLanguage: configuration.source) { [weak self] progress in
                        Task { await self?.updateProgress(request, value: progress * 0.18) }
                    }
                    guard !lines.isEmpty else {
                        MangaTranslationDiskCache.write([], key: cacheKey)
                        await self?.complete(request, image: image)
                        return
                    }
                    await self?.beginTranslation(request)
                    let rows = try await NovelTranslationClient(config: configuration, key: apiKey, authorizationHeader: authorizationHeader)
                        .translateRows(lines.map(\.text), context: request.context, progress: { [weak self] completed, total in
                            let value: Double = 0.18 + 0.70 * Double(completed) / Double(max(1, total))
                            Task { await self?.updateProgress(request, value: value) }
                        })
                    guard rows.count == lines.count else { throw NovelTranslationError.invalidParagraphs }
                    try Task.checkCancellation()
                    let regions = zip(lines, rows).enumerated().map { index, pair in
                        MangaTranslationRegion(id: index, rect: pair.0.rect, text: pair.1, background: pair.0.background, foreground: pair.0.foreground, eraseImage: pair.0.eraseImage)
                    }
                    let rendered = try MangaTranslationRenderer.render(image, regions: regions)
                    try Task.checkCancellation()
                    MangaTranslationDiskCache.write(regions, key: cacheKey)
                    await self?.complete(request, image: rendered)
                } catch is CancellationError {
                    await self?.cancelled(request)
                } catch {
                    await self?.fail(request, message: error.localizedDescription)
                }
            }
            activeTasks[request.pageKey] = (request.id, task)
        }
    }

    private func beginTranslation(_ request: MangaTranslationRequest) {
        guard isCurrent(request) else { return }
        statuses[request.pageKey] = .translating
        updateProgress(request, value: 0.18)
    }

    private func complete(_ request: MangaTranslationRequest, image: UIImage) {
        guard isCurrent(request) else { return }
        activeTasks[request.pageKey] = nil
        renderedImages.setObject(image, forKey: request.pageKey as NSString, cost: (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0))
        if latestVisibleRequests.contains(where: { $0.pageKey == request.pageKey }) {
            pageState(for: request.pageKey).setTranslation(image, visible: automaticMode)
        }
        statuses[request.pageKey] = .translated
        pageStates[request.pageKey]?.setProgress(nil)
        refreshCurrentProgress()
        startQueuedRequests()
    }

    private func fail(_ request: MangaTranslationRequest, message: String) {
        guard isCurrent(request) else { return }
        activeTasks[request.pageKey] = nil
        statuses[request.pageKey] = .failed
        pageStates[request.pageKey]?.setProgress(nil)
        refreshCurrentProgress()
        if selectedPageKey == request.pageKey { present(message) }
        startQueuedRequests()
    }

    private func cancelled(_ request: MangaTranslationRequest) {
        guard isCurrent(request) else { return }
        activeTasks[request.pageKey] = nil
        statuses[request.pageKey] = .idle
        pageStates[request.pageKey]?.setProgress(nil)
        refreshCurrentProgress()
        startQueuedRequests()
    }

    private func isCurrent(_ request: MangaTranslationRequest) -> Bool {
        request.configurationRevision == configurationIdentity && activeTasks[request.pageKey]?.0 == request.id
    }

    func present(_ message: String) {
        alertMessage = message
        showAlert = true
    }

    private static func identity(for store: NovelTranslationStore) -> String {
        let credentialFingerprint = SHA256.hash(data: Data((store.apiKey + "\u{1F}" + store.authorizationHeader).utf8))
            .map { String(format: "%02x", $0) }.joined()
        return store.configurationRevision + "-" + credentialFingerprint
    }

    private static func cacheKey(pageKey: String, url: String, revision: String) -> String {
        SHA256.hash(data: Data(("speech-block-inpaint-v3\u{1F}" + pageKey + "\u{1F}" + url + "\u{1F}" + revision).utf8))
            .map { String(format: "%02x", $0) }.joined()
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
        let pageSize: CGSize = CGSize(width: CGFloat(image.width), height: CGFloat(image.height))
        let tiles: [CGRect] = MangaTranslationGeometry.recognitionTiles(in: pageSize)
        var lines: [MangaOCRLine] = []
        for (index, tile) in tiles.enumerated() {
            try Task.checkCancellation()
            guard let cropped: CGImage = image.cropping(to: tile.integral) else { continue }
            let recognized: [MangaOCRLine] = try recognizeTile(UIImage(cgImage: cropped), sourceLanguage: sourceLanguage)
            for line: MangaOCRLine in recognized {
                let rect: CGRect = MangaTranslationGeometry.globalRect(line.rect, tile: tile, pageSize: pageSize)
                let duplicate: Bool = lines.contains { (other: MangaOCRLine) -> Bool in
                    let overlap: CGRect = rect.intersection(other.rect)
                    let minimumArea: CGFloat = min(rect.width * rect.height, other.rect.width * other.rect.height)
                    return !overlap.isNull && overlap.width * overlap.height > minimumArea * 0.45
                }
                if !duplicate {
                    lines.append(MangaOCRLine(text: line.text, rect: rect, background: line.background, foreground: line.foreground, eraseImage: line.eraseImage))
                }
            }
            progress?(Double(index + 1) / Double(max(1, tiles.count)))
        }
        let order: [Int] = MangaTranslationGeometry.readingOrder(lines.map(\.rect))
        return order.map { (index: Int) -> MangaOCRLine in lines[index] }
    }

    private static func recognizeTile(_ source: UIImage, sourceLanguage: String) throws -> [MangaOCRLine] {
        guard let raster: MangaRaster = makeRaster(source), let cgImage: CGImage = raster.image.cgImage else {
            throw NSError(domain: "MangaTranslation", code: 1, userInfo: [NSLocalizedDescriptionKey: "漫画图片无法解码。"])
        }
        let request: VNRecognizeTextRequest = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.minimumTextHeight = 0.003
        request.usesLanguageCorrection = false
        if #available(iOS 16.0, *) { request.automaticallyDetectsLanguage = true }
        if let supported: [String] = try? request.supportedRecognitionLanguages() {
            let language: String? = ["英语": "en-US", "English": "en-US", "日语": "ja-JP", "Japanese": "ja-JP", "韩语": "ko-KR", "Korean": "ko-KR", "简体中文": "zh-Hans", "繁体中文": "zh-Hant"][sourceLanguage]
            let preferred: [String] = (language.map { [$0] } ?? []) + ["en-US", "ja-JP", "ko-KR", "zh-Hans", "zh-Hant"]
            var seen: Set<String> = []
            let languages: [String] = preferred.filter { supported.contains($0) && seen.insert($0).inserted }
            if !languages.isEmpty { request.recognitionLanguages = languages }
        }
        let handler: VNImageRequestHandler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        try handler.perform([request])
        let spans: [MangaOCRSpan] = (request.results ?? []).compactMap { (observation: VNRecognizedTextObservation) -> MangaOCRSpan? in
            guard let candidate: VNRecognizedText = observation.topCandidates(1).first,
                  candidate.confidence >= 0.15,
                  candidate.string.rangeOfCharacter(from: .letters) != nil else { return nil }
            let box: CGRect = observation.boundingBox
            let rect: CGRect = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
            guard rect.width > 0, rect.height > 0 else { return nil }
            return MangaOCRSpan(text: candidate.string.trimmingCharacters(in: .whitespacesAndNewlines), rect: rect)
        }
        var accepted: [MangaOCRLine] = []
        for group: [Int] in MangaTranslationGeometry.groupedTextRects(spans.map(\.rect)) {
            try Task.checkCancellation()
            guard let first: Int = group.first else { continue }
            let bounds: CGRect = group.dropFirst().reduce(spans[first].rect) { (result: CGRect, index: Int) -> CGRect in result.union(spans[index].rect) }
            let lineHeight: CGFloat = group.map { (index: Int) -> CGFloat in spans[index].rect.height * CGFloat(raster.height) }.min() ?? 12
            let padding: CGFloat = min(8, max(3, lineHeight * 0.16))
            let rect: CGRect = bounds.insetBy(dx: -padding / CGFloat(raster.width), dy: -padding / CGFloat(raster.height)).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard MangaTranslationRenderer.isSafeTextRect(rect),
                  let background: UIColor = sampleBackground(raster, rect: rect),
                  let eraseImage: UIImage = makeEraseImage(raster, rect: rect, background: background) else { continue }
            let color: (Int, Int, Int) = rgb(background)
            let brightness: Double = (0.2126 * Double(color.0) + 0.7152 * Double(color.1) + 0.0722 * Double(color.2)) / 255
            let foreground: UIColor = brightness > 0.48 ? UIColor(white: 0.04, alpha: 1) : UIColor(white: 0.98, alpha: 1)
            let text: String = group.map { (index: Int) -> String in spans[index].text }.joined(separator: " ")
            accepted.append(MangaOCRLine(text: text, rect: rect, background: background, foreground: foreground, eraseImage: eraseImage))
        }
        return accepted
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
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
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

    private static func makeEraseImage(_ raster: MangaRaster, rect: CGRect, background: UIColor) -> UIImage? {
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
        guard let pixels: [UInt8] = MangaTranslationInpainting.cleanedPixels(source, width: width, height: height, background: [UInt8(bg.0), UInt8(bg.1), UInt8(bg.2)]),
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
        let clipped = normalized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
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
        let format = UIGraphicsImageRendererFormat()
        format.scale = source.scale
        format.opaque = true
        var accepted: [CGRect] = []
        return UIGraphicsImageRenderer(size: source.size, format: format).image { context in
            source.draw(in: CGRect(origin: .zero, size: source.size))
            for region in regions.sorted(by: { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }) {
                guard isSafeTextRect(region.rect), let erase = region.eraseImage else { continue }
                let rect = pixelRect(region.rect, in: source.size)
                guard !accepted.contains(where: { $0.intersects(rect) }) else { continue }
                accepted.append(rect)
                context.cgContext.saveGState()
                context.cgContext.clip(to: rect)
                erase.draw(in: rect)
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = .center
                paragraph.lineBreakMode = .byCharWrapping
                let inset = min(1, min(rect.width, rect.height) * 0.04)
                let textRect = rect.insetBy(dx: inset, dy: inset)
                var low: CGFloat = 2
                var high: CGFloat = min(64, max(2, min(textRect.height * 0.78, textRect.width * 0.85)))
                var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: region.foreground, .paragraphStyle: paragraph]
                for _: Int in 0..<9 {
                    let fontSize: CGFloat = (low + high) / 2
                    attributes[.font] = UIFont.systemFont(ofSize: fontSize, weight: .medium)
                    let measured: CGSize = (region.text as NSString).boundingRect(with: CGSize(width: textRect.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil).size
                    if measured.height <= textRect.height && measured.width <= textRect.width + 0.5 { low = fontSize }
                    else { high = fontSize }
                }
                attributes[.font] = UIFont.systemFont(ofSize: low, weight: .medium)
                let measured: CGSize = (region.text as NSString).boundingRect(with: CGSize(width: textRect.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil).size
                let drawRect = CGRect(x: textRect.minX, y: textRect.midY - min(textRect.height, measured.height) / 2, width: textRect.width, height: textRect.height)
                (region.text as NSString).draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil)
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
