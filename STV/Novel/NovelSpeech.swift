import AVFoundation
import MediaPlayer
import Combine

@MainActor
final class NovelSpeaker: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate, ObservableObject {
  enum Sleep: Equatable { case off, minutes(Int), chapterEnd }

  @Published private(set) var active: Bool = false
  @Published private(set) var paused: Bool = false
  @Published private(set) var sentence: NSRange?
  @Published private(set) var chapter: Int = 0
  @Published private(set) var sleepUntil: Date?
  @Published private(set) var isPreparing: Bool = false
  @Published private(set) var speechError: String?
  @Published var sleep: Sleep = .off {
    didSet { sleepUntil = { if case .minutes(let m) = sleep { Date().addingTimeInterval(Double(m) * 60) } else { nil } }() }
  }
  @Published var speed: Double = UserDefaults.standard.object(forKey: "stv.novel.tts.speed") as? Double ?? 1 {
    didSet {
      UserDefaults.standard.set(speed, forKey: "stv.novel.tts.speed")
      if isRemotePlayback {
        audioPlayer?.rate = remoteRate
        publish()
      } else {
        restartAtSentence()
      }
    }
  }
  @Published var voiceID: String? = UserDefaults.standard.string(forKey: "stv.novel.tts.voice") {
    didSet {
      UserDefaults.standard.set(voiceID, forKey: "stv.novel.tts.voice")
      if !isRemotePlayback { restartAtSentence() }
    }
  }

  var onChapterEnd: ((Int) -> Void)?
  var nowPlaying: (title: String, chapter: String) = ("", "")

  private let synth: AVSpeechSynthesizer = AVSpeechSynthesizer()
  private let audioCache: NSCache<NSString, NSData> = NSCache()
  private var queue: [(NSRange, AVSpeechUtterance)] = []
  private var localQueuePending: Bool = false
  private var text: String = ""
  private var generation: Int = 0
  private var remoteGeneration: Int = 0
  private var remoteConfiguration: NovelTranslationConfiguration?
  private var remoteRequested: Bool = false
  private var remoteKey: String = ""
  private var remoteAuthorizationHeader: String = ""
  private var remoteRevision: String = ""
  private var remoteSegments: [NovelSpeechSegment] = []
  private var remoteIndex: Int = 0
  private var remoteAudioTasks: [Int: Task<NovelTranslationSpeechAudio, Error>] = [:]
  private var remoteFailures: [Int: String] = [:]
  private var audioPlayer: AVAudioPlayer?
  private var sentenceTimer: Timer?
  private var remoteCacheBytes: Int = 0
  private let remoteCacheLimit: Int = 32 * 1024 * 1024

  override init() {
    super.init()
    synth.delegate = self
    audioCache.countLimit = 8
    audioCache.totalCostLimit = remoteCacheLimit
  }

  static var voices: [AVSpeechSynthesisVoice] {
    AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("zh") }
      .sorted { ($0.quality.rawValue, $0.name) > ($1.quality.rawValue, $1.name) }
  }

  static func label(_ voice: AVSpeechSynthesisVoice) -> String {
    let region: String = voice.language == "zh-CN" ? "普通话" : voice.language == "zh-TW" ? "台湾" : voice.language == "zh-HK" ? "粤语" : voice.language
    let quality: String = voice.quality == .premium ? " · 高级" : voice.quality == .enhanced ? " · 增强" : ""
    return "\(voice.name)（\(region)\(quality)）"
  }

  nonisolated static func sentences(_ text: String, from offset: Int) -> [NSRange] {
    let ns: NSString = text as NSString
    var result: [NSRange] = []
    var start: Int = max(0, min(offset, ns.length))
    if start < ns.length { start = ns.rangeOfComposedCharacterSequence(at: start).location }
    var index: Int = start
    let enders: Set<unichar> = Set("。！？!?…；;\n".utf16)
    let closers: Set<unichar> = Set("”’」』）)\"".utf16)
    while index < ns.length {
      let character: unichar = ns.character(at: index)
      index += 1
      if enders.contains(character) {
        while index < ns.length && (enders.contains(ns.character(at: index)) || closers.contains(ns.character(at: index))) { index += 1 }
        let range: NSRange = NSRange(location: start, length: index - start)
        if !ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append(range) }
        start = index
      }
    }
    if start < ns.length {
      let range: NSRange = NSRange(location: start, length: ns.length - start)
      if !ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append(range) }
    }
    return result
  }

  private var rate: Float {
    switch speed {
    case ..<0.8: 0.44
    case ..<1.1: AVSpeechUtteranceDefaultSpeechRate
    case ..<1.3: 0.54
    case ..<1.6: 0.58
    default: 0.64
    }
  }

  private var remoteRate: Float { Float(min(2.0, max(0.5, speed))) }
  private var isRemotePlayback: Bool { remoteRequested }

  func configureSpeechModel(configuration: NovelTranslationConfiguration?, requested: Bool, key: String, authorizationHeader: String, revision: String) {
    guard remoteConfiguration != configuration || remoteRequested != requested || remoteKey != key || remoteAuthorizationHeader != authorizationHeader || remoteRevision != revision else { return }
    remoteConfiguration = configuration
    remoteRequested = requested
    remoteKey = key
    remoteAuthorizationHeader = authorizationHeader
    remoteRevision = revision
    clearAudioCache()
  }

  func start(chapter index: Int, text nextText: String, from offset: Int, startPaused: Bool = false) {
    generation += 1
    cancelRemoteWork()
    sentenceTimer?.invalidate()
    sentenceTimer = nil
    audioPlayer?.stop()
    audioPlayer = nil
    synth.stopSpeaking(at: .immediate)
    localQueuePending = false
    chapter = index
    text = nextText
    speechError = nil
    isPreparing = false
    AppAudioArbiter.shared.claim(.novelTTS)
    let session: AVAudioSession = AVAudioSession.sharedInstance()
    try? session.setCategory(.playback, mode: .spokenAudio)
    try? session.setActive(true)
    let ns: NSString = nextText as NSString
    if remoteRequested {
      remoteSegments = NovelSpeechSegments.make(nextText, from: offset)
      remoteIndex = remoteSegments.firstIndex(where: { NSMaxRange($0.range) > offset }) ?? remoteSegments.count
      queue = []
      active = true
      paused = startPaused
      sentence = remoteSegments.indices.contains(remoteIndex) ? remoteSegments[remoteIndex].sentenceRanges.first : nil
      registerRemote()
      publish()
      guard remoteConfiguration != nil else {
        failRemotePlayback("所选语音模型不可用，请检查模型配置。")
        return
      }
      guard remoteIndex < remoteSegments.count else { finishChapter(); return }
      isPreparing = true
      let token: Int = remoteGeneration
      Task { await playRemoteSegment(remoteIndex, generation: token) }
      return
    }
    let voice: AVSpeechSynthesisVoice? = voiceID.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? AVSpeechSynthesisVoice(language: "zh-CN")
    queue = Self.sentences(nextText, from: offset).map { range in
      let utterance: AVSpeechUtterance = AVSpeechUtterance(string: ns.substring(with: range))
      utterance.voice = voice
      utterance.rate = rate
      utterance.postUtteranceDelay = 0.02
      return (range, utterance)
    }
    active = true
    paused = startPaused
    sentence = queue.first?.0
    registerRemote()
    publish()
    localQueuePending = true
    if !paused { startLocalQueue() }
  }

  private func startLocalQueue() {
    guard localQueuePending else { return }
    localQueuePending = false
    guard !queue.isEmpty else { finishChapter(); return }
    queue.forEach { synth.speak($0.1) }
  }

  func replaceText(_ nextText: String, sourceText: String) {
    guard active, nextText != text else { return }
    let currentOffset: Int = sentence?.location ?? 0
    let nextOffset: Int = NovelTranslationText.mapOffset(currentOffset, from: text, through: sourceText, to: nextText)
    start(chapter: chapter, text: nextText, from: nextOffset, startPaused: paused)
  }

  func pause() {
    guard active, !paused else { return }
    if isRemotePlayback { audioPlayer?.pause() } else { synth.pauseSpeaking(at: .word) }
    sentenceTimer?.invalidate()
    sentenceTimer = nil
    paused = true
    publish()
  }

  func resume() {
    guard active, paused else { return }
    if isRemotePlayback {
      if let player: AVAudioPlayer = audioPlayer {
        player.rate = remoteRate
        guard player.play() else { return }
      }
      paused = false
      startSentenceTimer()
    } else {
      paused = false
      if synth.isPaused { synth.continueSpeaking() }
      else if !synth.isSpeaking { startLocalQueue() }
    }
    if active { publish() }
  }

  func toggle() { paused ? resume() : pause() }

  func stop() { endPlayback(resetSleep: true) }

  func suspendForReconfiguration(keepChapterActive: Bool = false) {
    let wasActive: Bool = active
    generation += 1
    cancelRemoteWork()
    sentenceTimer?.invalidate()
    sentenceTimer = nil
    audioPlayer?.stop()
    audioPlayer = nil
    isPreparing = false
    active = keepChapterActive && wasActive
    paused = active
    sentence = nil
    queue = []
    remoteSegments = []
    synth.stopSpeaking(at: .immediate)
    speechError = nil
    if active {
      publish()
    } else {
      unregisterRemote()
      if wasActive && AppAudioArbiter.shared.canClearNowPlaying(for: .novelTTS) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
      }
      if wasActive { AppAudioArbiter.shared.release(.novelTTS) }
    }
  }

  private func endPlayback(resetSleep: Bool) {
    let wasActive: Bool = active
    generation += 1
    cancelRemoteWork()
    sentenceTimer?.invalidate()
    sentenceTimer = nil
    audioPlayer?.stop()
    audioPlayer = nil
    isPreparing = false
    active = false
    paused = false
    sentence = nil
    queue = []
    remoteSegments = []
    synth.stopSpeaking(at: .immediate)
    speechError = nil
    if resetSleep { sleep = .off }
    unregisterRemote()
    if wasActive && AppAudioArbiter.shared.canClearNowPlaying(for: .novelTTS) {
      MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
    if wasActive { AppAudioArbiter.shared.release(.novelTTS) }
  }

  func skip(_ direction: Int) {
    guard active, direction != 0, let currentSentence: NSRange = sentence else { return }
    if isRemotePlayback {
      skipRemoteSentence(direction, from: currentSentence)
      return
    }
    guard let index: Int = queue.firstIndex(where: { $0.0 == currentSentence }) else { return }
    let nextIndex: Int = max(0, min(queue.count - 1, index + direction))
    start(chapter: chapter, text: text, from: queue[nextIndex].0.location, startPaused: paused)
  }

  private func skipRemoteSentence(_ direction: Int, from current: NSRange) {
    let locations: [(segment: Int, sentence: NSRange)] = remoteSegments.enumerated().flatMap { index, segment in
      segment.sentenceRanges.map { (segment: index, sentence: $0) }
    }
    guard let index: Int = locations.firstIndex(where: { $0.sentence == current }) else { return }
    let targetIndex: Int = max(0, min(locations.count - 1, index + direction))
    let target: (segment: Int, sentence: NSRange) = locations[targetIndex]
    if target.segment == remoteIndex, let player: AVAudioPlayer = audioPlayer, player.duration > 0 {
      let segment: NovelSpeechSegment = remoteSegments[target.segment]
      let preceding: Int = segment.sentenceRanges.prefix(while: { $0 != target.sentence }).reduce(0) { $0 + $1.length }
      player.currentTime = player.duration * Double(preceding) / Double(max(1, segment.range.length))
      sentence = target.sentence
      startSentenceTimer()
    } else {
      audioPlayer?.stop()
      audioPlayer = nil
      sentenceTimer?.invalidate()
      sentenceTimer = nil
      cancelRemoteWork()
      remoteIndex = target.segment
      isPreparing = true
      let token: Int = remoteGeneration
      Task { await playRemoteSegment(target.segment, generation: token) }
    }
  }

  private func restartAtSentence() {
    guard active, let current: NSRange = sentence else { return }
    start(chapter: chapter, text: text, from: current.location, startPaused: paused)
  }

  private func finishChapter() {
    if sleep == .chapterEnd { stop(); return }
    onChapterEnd?(chapter)
  }

  private func playRemoteSegment(_ index: Int, generation token: Int) async {
    guard active, remoteRequested, token == remoteGeneration, remoteSegments.indices.contains(index) else { return }
    remoteIndex = index
    isPreparing = true
    sentence = remoteSegments[index].sentenceRanges.first
    do {
      let audio: NovelTranslationSpeechAudio = try await remoteAudio(for: index, generation: token)
      guard active, token == remoteGeneration, remoteIndex == index else { return }
      let player: AVAudioPlayer = try AVAudioPlayer(data: audio.data)
      player.delegate = self
      player.enableRate = true
      player.rate = remoteRate
      guard player.prepareToPlay() else { throw NovelTranslationSpeechError.invalidResponse }
      audioPlayer = player
      if !paused {
        guard player.play() else { throw NovelTranslationSpeechError.invalidResponse }
        startSentenceTimer()
      }
      isPreparing = false
      sentence = remoteSegments[index].sentenceRanges.first
      publish()
      if index + 1 < remoteSegments.count { prefetchRemoteSegment(index + 1, generation: token) }
    } catch is CancellationError {
    } catch {
      guard token == remoteGeneration else { return }
      failRemotePlayback(error.localizedDescription)
    }
  }

  private func prefetchRemoteSegment(_ index: Int, generation token: Int) {
    guard remoteSegments.indices.contains(index), remoteAudioTasks.count < 2, remoteFailures[index] == nil else { return }
    Task {
      do { _ = try await remoteAudio(for: index, generation: token) }
      catch { }
    }
  }

  private func remoteAudio(for index: Int, generation token: Int) async throws -> NovelTranslationSpeechAudio {
    guard token == remoteGeneration, remoteSegments.indices.contains(index), let configuration: NovelTranslationConfiguration = remoteConfiguration else { throw CancellationError() }
    let segment: NovelSpeechSegment = remoteSegments[index]
    let segmentText: String = (text as NSString).substring(with: segment.range)
    let cacheKey: String = Self.audioCacheKey(text: segmentText, model: configuration.model, voice: configuration.speechVoice, endpoint: configuration.endpoint, revision: remoteRevision)
    if let cached: NSData = audioCache.object(forKey: cacheKey as NSString) {
      return NovelTranslationSpeechAudio(data: cached as Data, mimeType: "audio/mpeg", format: .mp3)
    }
    if let message: String = remoteFailures[index] { throw NovelSpeechPlaybackError(message: message) }
    let task: Task<NovelTranslationSpeechAudio, Error>
    if let existing: Task<NovelTranslationSpeechAudio, Error> = remoteAudioTasks[index] {
      task = existing
    } else {
      guard remoteAudioTasks.count < 2 else { throw NovelSpeechPlaybackError(message: "语音请求队列已满，请稍后再试。") }
      let client: NovelTranslationSpeechClient = NovelTranslationSpeechClient(config: configuration, key: remoteKey, authorizationHeader: remoteAuthorizationHeader)
      task = Task { try await client.synthesize(text: segmentText, voice: configuration.speechVoice, format: .mp3) }
      remoteAudioTasks[index] = task
    }
    do {
      let audio: NovelTranslationSpeechAudio = try await task.value
      guard token == remoteGeneration else { throw CancellationError() }
      if audio.data.count <= remoteCacheLimit {
        audioCache.setObject(audio.data as NSData, forKey: cacheKey as NSString, cost: audio.data.count)
        remoteCacheBytes = min(remoteCacheLimit, remoteCacheBytes + audio.data.count)
      }
      remoteAudioTasks[index] = nil
      remoteFailures[index] = nil
      return audio
    } catch {
      if token == remoteGeneration {
        remoteAudioTasks[index] = nil
        if !(error is CancellationError) { remoteFailures[index] = error.localizedDescription }
      }
      throw error
    }
  }

  private func startSentenceTimer() {
    sentenceTimer?.invalidate()
    guard let player: AVAudioPlayer = audioPlayer, player.duration > 0, !paused else { return }
    sentenceTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self, weak player] _ in
      guard let self, let player else { return }
      Task { @MainActor in self.updateRemoteSentence(player) }
    }
  }

  private func updateRemoteSentence(_ player: AVAudioPlayer) {
    guard player === audioPlayer, remoteSegments.indices.contains(remoteIndex), player.duration > 0 else { return }
    if let until: Date = sleepUntil, Date() >= until { stop(); return }
    let segment: NovelSpeechSegment = remoteSegments[remoteIndex]
    let ranges: [NSRange] = segment.sentenceRanges
    guard !ranges.isEmpty else { return }
    let ratio: Double = min(1, max(0, player.currentTime / player.duration))
    let total: Int = max(1, ranges.reduce(0) { $0 + $1.length })
    let position: Int = Int(Double(total) * ratio)
    var accumulated: Int = 0
    for range in ranges {
      accumulated += range.length
      if position < accumulated { sentence = range; return }
    }
    sentence = ranges.last
  }

  private func failRemotePlayback(_ message: String) {
    speechError = message
    isPreparing = false
    active = false
    paused = false
    sentence = nil
    sentenceTimer?.invalidate()
    sentenceTimer = nil
    audioPlayer?.stop()
    audioPlayer = nil
    cancelRemoteWork()
    queue = []
    if AppAudioArbiter.shared.canClearNowPlaying(for: .novelTTS) { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
    unregisterRemote()
    AppAudioArbiter.shared.release(.novelTTS)
  }

  private func cancelRemoteWork() {
    remoteGeneration += 1
    for task in remoteAudioTasks.values { task.cancel() }
    remoteAudioTasks.removeAll()
    remoteFailures.removeAll()
    isPreparing = false
  }

  private func clearAudioCache() {
    audioCache.removeAllObjects()
    remoteCacheBytes = 0
    remoteFailures.removeAll()
  }

  private static func audioCacheKey(text: String, model: String, voice: String, endpoint: String, revision: String) -> String {
    [text, model, voice, endpoint, revision].joined(separator: "\u{1f}")
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
    MainActor.assumeIsolated {
      guard let range: NSRange = queue.first(where: { $0.1 === utterance })?.0 else { return }
      sentence = range
      if let until: Date = sleepUntil, Date() >= until { stop() }
    }
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    MainActor.assumeIsolated {
      guard active, queue.last?.1 === utterance else { return }
      let token: Int = generation
      DispatchQueue.main.async { [weak self] in
        guard let self, self.generation == token, self.active else { return }
        self.finishChapter()
      }
    }
  }

  func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    guard player === audioPlayer, active, isRemotePlayback else { return }
    sentenceTimer?.invalidate()
    sentenceTimer = nil
    audioPlayer = nil
    if !flag { failRemotePlayback("语音模型生成的音频无法播放。"); return }
    if let until: Date = sleepUntil, Date() >= until { stop(); return }
    let next: Int = remoteIndex + 1
    if remoteSegments.indices.contains(next) {
      isPreparing = true
      let token: Int = remoteGeneration
      Task { await playRemoteSegment(next, generation: token) }
    } else {
      isPreparing = false
      finishChapter()
    }
  }

  func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
    guard player === audioPlayer else { return }
    failRemotePlayback(error?.localizedDescription ?? "语音音频解码失败。")
  }

  private var remoteTargets: [Any] = []

  private func registerRemote() {
    guard remoteTargets.isEmpty else { return }
    let center: MPRemoteCommandCenter = MPRemoteCommandCenter.shared()
    remoteTargets = [
      center.playCommand.addTarget { [weak self] _ in self?.resume(); return .success },
      center.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success },
      center.togglePlayPauseCommand.addTarget { [weak self] _ in self?.toggle(); return .success },
    ]
  }

  private func unregisterRemote() {
    let center: MPRemoteCommandCenter = MPRemoteCommandCenter.shared()
    for target in remoteTargets {
      center.playCommand.removeTarget(target)
      center.pauseCommand.removeTarget(target)
      center.togglePlayPauseCommand.removeTarget(target)
    }
    remoteTargets = []
  }

  private func publish() {
    MPNowPlayingInfoCenter.default().nowPlayingInfo = [
      MPMediaItemPropertyTitle: nowPlaying.chapter,
      MPMediaItemPropertyArtist: nowPlaying.title,
      MPNowPlayingInfoPropertyPlaybackRate: paused ? 0.0 : isRemotePlayback ? Double(remoteRate) : 1.0,
    ]
  }
}

private struct NovelSpeechPlaybackError: LocalizedError {
  let message: String
  var errorDescription: String? { message }
}
