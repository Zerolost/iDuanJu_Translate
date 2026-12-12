import Foundation

enum MangaTextRole: String, Sendable {
  case speech
  case narration
  case emotion
  case prop
  case unknown
  case editorial
  case soundEffect

  var shouldTranslate: Bool { self == .speech || self == .narration || self == .emotion || self == .editorial || self == .soundEffect }
}

struct MangaTextEvidence: Sendable {
  let component: Int
  let role: MangaTextRole
}

struct MangaTextSurface {
  let width: Int
  let height: Int
  private let labels: [Int32]
  private let bounds: [CGRect]
  private let areas: [Int]
  private let slanted: Set<Int>

  init(pixels: [UInt8], width: Int, height: Int) {
    self.width = width
    self.height = height
    guard width > 0, height > 0, pixels.count == width * height * 4 else {
      labels = []
      bounds = []
      areas = []
      slanted = []
      return
    }
    var labels: [Int32] = Array(repeating: -1, count: width * height)
    for index: Int in labels.indices {
      let offset: Int = index * 4
      if min(pixels[offset], min(pixels[offset + 1], pixels[offset + 2])) >= 232 { labels[index] = 0 }
    }
    var bounds: [CGRect] = [.zero]
    var areas: [Int] = [0]
    var queue: [Int] = []
    for seed: Int in labels.indices where labels[seed] == 0 {
      let identifier: Int32 = Int32(bounds.count)
      queue.removeAll(keepingCapacity: true)
      queue.append(seed)
      labels[seed] = identifier
      var cursor: Int = 0
      var minX: Int = seed % width
      var maxX: Int = minX
      var minY: Int = seed / width
      var maxY: Int = minY
      while cursor < queue.count {
        let index: Int = queue[cursor]
        cursor += 1
        let x: Int = index % width
        let y: Int = index / width
        minX = min(minX, x)
        maxX = max(maxX, x)
        minY = min(minY, y)
        maxY = max(maxY, y)
        if x > 0 && labels[index - 1] == 0 { labels[index - 1] = identifier; queue.append(index - 1) }
        if x + 1 < width && labels[index + 1] == 0 { labels[index + 1] = identifier; queue.append(index + 1) }
        if y > 0 && labels[index - width] == 0 { labels[index - width] = identifier; queue.append(index - width) }
        if y + 1 < height && labels[index + width] == 0 { labels[index + width] = identifier; queue.append(index + width) }
      }
      bounds.append(CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
      areas.append(queue.count)
    }
    self.labels = labels
    self.bounds = bounds
    self.areas = areas
    var slanted: Set<Int> = []
    for identifier: Int in bounds.indices.dropFirst() where areas[identifier] >= 120 {
      let box: CGRect = bounds[identifier]
      var left: [CGFloat] = []
      var right: [CGFloat] = []
      for step: Int in 0..<9 {
        let y: Int = min(height - 1, Int(box.minY + box.height * (0.2 + CGFloat(step) * 0.075)))
        var xs: [Int] = []
        for x: Int in Int(box.minX)..<Int(box.maxX) where labels[y * width + x] == Int32(identifier) { xs.append(x) }
        if let first: Int = xs.first, let last: Int = xs.last { left.append(CGFloat(first)); right.append(CGFloat(last)) }
      }
      if MangaTextPolicy.hasObliqueParallelEdges(left: left, right: right, height: box.height) { slanted.insert(identifier) }
    }
    self.slanted = slanted
  }

  func evidence(for rect: CGRect) -> MangaTextEvidence {
    guard !labels.isEmpty, rect.width > 0, rect.height > 0 else { return MangaTextEvidence(component: 0, role: .unknown) }
    let clipped: CGRect = rect.insetBy(dx: -2, dy: -2).intersection(CGRect(x: 0, y: 0, width: width, height: height))
    guard !clipped.isNull else { return MangaTextEvidence(component: 0, role: .unknown) }
    var votes: [Int: Int] = [:]
    let strideSize: Int = max(1, Int(min(rect.width, rect.height) / 18))
    for y: Int in stride(from: max(0, Int(clipped.minY)), to: min(height, Int(clipped.maxY)), by: strideSize) {
      for x: Int in stride(from: max(0, Int(clipped.minX)), to: min(width, Int(clipped.maxX)), by: strideSize) {
        let identifier: Int = Int(labels[y * width + x])
        if identifier > 0 { votes[identifier, default: 0] += 1 }
      }
    }
    guard let identifier: Int = votes.max(by: { (left: Dictionary<Int, Int>.Element, right: Dictionary<Int, Int>.Element) -> Bool in left.value < right.value })?.key else { return MangaTextEvidence(component: 0, role: .unknown) }
    let box: CGRect = bounds[identifier]
    let enclosed: Bool = box.minX > 0 && box.minY > 0 && box.maxX < CGFloat(width) && box.maxY < CGFloat(height)
    let coverage: CGFloat = CGFloat(areas[identifier]) / max(1, box.width * box.height)
    if slanted.contains(identifier) { return MangaTextEvidence(component: identifier, role: .prop) }
    if enclosed && coverage > 0.55 && box.width >= rect.width && box.height >= rect.height * 1.2 {
      return MangaTextEvidence(component: identifier, role: box.height > rect.height * 2 ? .narration : .speech)
    }
    let localArea: CGFloat = clipped.width * clipped.height
    let whiteVotes: Int = votes.values.reduce(0, +)
    let localWhite: CGFloat = CGFloat(whiteVotes * strideSize * strideSize) / max(1, localArea)
    let compact: Bool = box.width < rect.width * 3.2 && box.height < rect.height * 4.5
    if !enclosed && coverage > 0.33 && box.width * box.height > rect.width * rect.height * 2 && CGFloat(areas[identifier]) < CGFloat(width * height) * 0.7 {
      return MangaTextEvidence(component: identifier, role: .prop)
    }
    if localWhite >= 0.28 && (enclosed || compact || coverage < 0.55 || CGFloat(areas[identifier]) > CGFloat(width * height) * 0.7) {
      return MangaTextEvidence(component: identifier, role: .emotion)
    }
    return MangaTextEvidence(component: identifier, role: .prop)
  }
}

enum MangaTextPolicy {
  static let cacheRevision: String = "speech-surface-selective-v8-side-notes-sfx"

  static func hasObliqueParallelEdges(left: [CGFloat], right: [CGFloat], height: CGFloat) -> Bool {
    guard left.count == right.count, left.count >= 7, height > 0 else { return false }
    let leftDelta: CGFloat = (left.last ?? 0) - (left.first ?? 0)
    let rightDelta: CGFloat = (right.last ?? 0) - (right.first ?? 0)
    guard leftDelta * rightDelta > 0, min(abs(leftDelta), abs(rightDelta)) > height * 0.12 else { return false }
    for values: [CGFloat] in [left, right] {
      let first: CGFloat = values[0]
      let delta: CGFloat = values[values.count - 1] - first
      let error: CGFloat = values.enumerated().reduce(0) { (sum: CGFloat, pair: (offset: Int, element: CGFloat)) -> CGFloat in
        sum + abs(pair.element - first - delta * CGFloat(pair.offset) / CGFloat(values.count - 1))
      } / CGFloat(values.count)
      if error > max(2, abs(delta) * 0.12) { return false }
    }
    return true
  }

  static func joinedText(_ rows: [String]) -> String {
    var output: String = ""
    for row: String in rows {
      let next: String = row.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !next.isEmpty else { continue }
      if output.hasSuffix("-"), let first: Character = next.first, first.isLowercase {
        output += next
      } else {
        output += output.isEmpty ? next : " " + next
      }
    }
    return output
  }

  private static let soundEffects: Set<String> = ["BANG", "BOOM", "CLANG", "CLINK", "CRASH", "DRIP", "DRIPS", "DROPS", "SPLASH", "THUD", "WHOOSH"]

  static func translationRoles(texts: [String], rects: [CGRect], evidence: [MangaTextEvidence]) -> [MangaTextRole] {
    var roles: [MangaTextRole] = texts.indices.map { (index: Int) -> MangaTextRole in
      index < evidence.count ? evidence[index].role : .unknown
    }
    guard texts.count == rects.count, texts.count == evidence.count else { return roles }
    for index: Int in texts.indices where canPromote(evidence[index].role) {
      let token: String = texts[index].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
      if soundEffects.contains(token) { roles[index] = .soundEffect }
    }
    var remaining: Set<Int> = Set(texts.indices.filter { (index: Int) -> Bool in
      roles[index] == evidence[index].role && canPromote(evidence[index].role)
    })
    for first: Int in texts.indices where remaining.contains(first) {
      remaining.remove(first)
      var group: [Int] = [first]
      var changed: Bool = true
      while changed {
        changed = false
        for next: Int in texts.indices where remaining.contains(next) {
          let connected: Bool = group.contains { (index: Int) -> Bool in
            evidence[index].component != 0 && evidence[index].component == evidence[next].component && MangaTranslationGeometry.canGroup(rects[index], rects[next])
          }
          if connected { remaining.remove(next); group.append(next); changed = true }
        }
      }
      let phrase: String = joinedText(group.map { (index: Int) -> String in texts[index] })
      if group.count > 1 && containsLowercaseLetter(phrase) {
        for index: Int in group { roles[index] = .editorial }
      }
    }
    for index: Int in texts.indices where roles[index] == evidence[index].role && canPromote(evidence[index].role) {
      if isEditorialCue(texts[index]) { roles[index] = .editorial }
    }
    return roles
  }

  private static func canPromote(_ role: MangaTextRole) -> Bool {
    role == .prop || role == .unknown
  }

  private static func containsLowercaseLetter(_ text: String) -> Bool {
    text.contains { (character: Character) -> Bool in character.isLetter && character.isLowercase }
  }

  private static func isEditorialCue(_ text: String) -> Bool {
    let trimmed: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let first: Character = trimmed.first, ["—", "–", "“", "‘", "\"", "'"].contains(String(first)) else { return false }
    return containsLowercaseLetter(trimmed)
  }
}

struct MangaRecoveryCandidate {
  let rect: CGRect
  let focus: CGRect
  let score: Double
}

extension MangaTextPolicy {
  static let maximumRecoveryCrops: Int = 8

  static func recoveryCandidates(pixels: [UInt8], width: Int, height: Int, recognizedRects: [CGRect], suspiciousRects: [CGRect] = []) -> [MangaRecoveryCandidate] {
    guard width > 0, height > 0, pixels.count == width * height * 4 else { return [] }
    let count: Int = width * height
    var ink: [Bool] = Array(repeating: false, count: count)
    for index: Int in 0..<count {
      let offset: Int = index * 4
      ink[index] = max(pixels[offset], max(pixels[offset + 1], pixels[offset + 2])) <= 105
    }
    var glyphs: [CGRect] = []
    var queue: [Int] = []
    let known: [CGRect] = recognizedRects.map { (rect: CGRect) -> CGRect in rect.insetBy(dx: -3, dy: -3) }
    for seed: Int in ink.indices where ink[seed] {
      queue.removeAll(keepingCapacity: true)
      queue.append(seed)
      ink[seed] = false
      var cursor: Int = 0
      var minX: Int = seed % width
      var maxX: Int = minX
      var minY: Int = seed / width
      var maxY: Int = minY
      while cursor < queue.count {
        let index: Int = queue[cursor]
        cursor += 1
        let x: Int = index % width
        let y: Int = index / width
        minX = min(minX, x)
        maxX = max(maxX, x)
        minY = min(minY, y)
        maxY = max(maxY, y)
        let neighbors: [Int] = [x > 0 ? index - 1 : -1, x + 1 < width ? index + 1 : -1, y > 0 ? index - width : -1, y + 1 < height ? index + width : -1]
        for next: Int in neighbors where next >= 0 && ink[next] { ink[next] = false; queue.append(next) }
      }
      let box: CGRect = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
      guard box.width >= 4, box.height >= 7, box.width <= 80, box.height <= 96, box.width / box.height >= 0.12, box.width / box.height <= 3, queue.count >= 10, CGFloat(queue.count) <= box.width * box.height * 0.9, !known.contains(where: { (rect: CGRect) -> Bool in rect.contains(box) }) else { continue }
      var pale: Int = 0
      var samples: Int = 0
      for y: Int in max(0, minY - 2)..<min(height, maxY + 3) {
        for x: Int in max(0, minX - 2)..<min(width, maxX + 3) {
          let offset: Int = (y * width + x) * 4
          samples += 1
          if min(pixels[offset], min(pixels[offset + 1], pixels[offset + 2])) >= 232 { pale += 1 }
        }
      }
      if Double(pale) / Double(max(1, samples)) >= 0.22 { glyphs.append(box) }
    }
    var focuses: [(CGRect, Double)] = suspiciousRects.map { (rect: CGRect) -> (CGRect, Double) in (rect, 20) }
    var remaining: Set<Int> = Set(glyphs.indices)
    for first: Int in glyphs.indices where remaining.contains(first) {
      remaining.remove(first)
      var group: [Int] = [first]
      var changed: Bool = true
      while changed {
        changed = false
        for next: Int in glyphs.indices where remaining.contains(next) {
          let b: CGRect = glyphs[next]
          let joins: Bool = group.contains { (index: Int) -> Bool in
            let a: CGRect = glyphs[index]
            let scale: CGFloat = max(a.height, b.height)
            let gap: CGFloat = max(0, max(a.minX, b.minX) - min(a.maxX, b.maxX))
            return min(a.height, b.height) >= scale * 0.5 && abs(a.midY - b.midY) <= scale * 0.65 && gap <= scale * 0.7
          }
          if joins { remaining.remove(next); group.append(next); changed = true }
        }
      }
      if group.count >= 3 {
        let focus: CGRect = group.dropFirst().reduce(glyphs[first]) { (rect: CGRect, index: Int) -> CGRect in rect.union(glyphs[index]) }
        focuses.append((focus, Double(group.count)))
      }
    }
    let windows: [CGRect] = MangaTranslationGeometry.recoveryTiles(in: CGSize(width: width, height: height))
    var result: [MangaRecoveryCandidate] = []
    for (focus, score): (CGRect, Double) in focuses {
      let candidates: [CGRect] = windows.filter { (rect: CGRect) -> Bool in rect.contains(focus) }
      guard let crop: CGRect = candidates.min(by: { (a: CGRect, b: CGRect) -> Bool in abs(a.midX - focus.midX) + abs(a.midY - focus.midY) < abs(b.midX - focus.midX) + abs(b.midY - focus.midY) }) else { continue }
      result.append(MangaRecoveryCandidate(rect: crop, focus: focus, score: score))
    }
    return result
  }

  static func boundedRecoveryIndices(_ candidates: [MangaRecoveryCandidate], maximum: Int = maximumRecoveryCrops) -> [Int] {
    guard maximum > 0 else { return [] }
    let order: [Int] = candidates.indices.sorted { (a: Int, b: Int) -> Bool in candidates[a].score == candidates[b].score ? a < b : candidates[a].score > candidates[b].score }
    var selected: [Int] = []
    for index: Int in order {
      let focus: CGRect = candidates[index].focus
      let duplicate: Bool = selected.contains { (other: Int) -> Bool in
        if candidates[index].rect == candidates[other].rect { return true }
        let previous: CGRect = candidates[other].focus
        let intersection: CGRect = focus.intersection(previous)
        let minimum: CGFloat = min(focus.width * focus.height, previous.width * previous.height)
        return !intersection.isNull && intersection.width * intersection.height >= minimum * 0.5
      }
      if !duplicate { selected.append(index) }
      if selected.count >= maximum { break }
    }
    return selected
  }
}
