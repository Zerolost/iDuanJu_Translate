import Foundation

enum MangaTranslationGeometry {
  static func recognitionTiles(in size: CGSize, maximumHeight: CGFloat = 1600, overlap: CGFloat = 256) -> [CGRect] {
    guard size.width > 0, size.height > 0, maximumHeight > overlap, overlap >= 0 else { return [] }
    var tiles: [CGRect] = []
    var top: CGFloat = 0
    while top < size.height {
      let height: CGFloat = min(maximumHeight, size.height - top)
      tiles.append(CGRect(x: 0, y: top, width: size.width, height: height))
      if top + height >= size.height { break }
      top += maximumHeight - overlap
    }
    return tiles
  }

  static func globalRect(_ local: CGRect, tile: CGRect, pageSize: CGSize) -> CGRect {
    guard pageSize.width > 0, pageSize.height > 0 else { return .zero }
    return CGRect(
      x: (tile.minX + local.minX * tile.width) / pageSize.width,
      y: (tile.minY + local.minY * tile.height) / pageSize.height,
      width: local.width * tile.width / pageSize.width,
      height: local.height * tile.height / pageSize.height
    ).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
  }

  static func readingOrder(_ rects: [CGRect]) -> [Int] {
    rects.indices.sorted { (left: Int, right: Int) -> Bool in
      let a: CGRect = rects[left]
      let b: CGRect = rects[right]
      let sameLine: Bool = abs(a.midY - b.midY) <= min(a.height, b.height) * 0.45
      return sameLine ? a.minX < b.minX : a.minY < b.minY
    }
  }

  static func groupedTextRects(_ rects: [CGRect], pageSize: CGSize? = nil, evidence: [MangaTextEvidence]? = nil) -> [[Int]] {
    let pixels: [CGRect] = rects.map { (rect: CGRect) -> CGRect in
      guard let size: CGSize = pageSize else { return rect }
      return CGRect(x: rect.minX * size.width, y: rect.minY * size.height, width: rect.width * size.width, height: rect.height * size.height)
    }
    var remaining: Set<Int> = Set(rects.indices)
    var groups: [[Int]] = []
    let order: [Int] = readingOrder(pixels)
    for first: Int in order where remaining.contains(first) {
      remaining.remove(first)
      var group: [Int] = [first]
      var changed: Bool = true
      while changed {
        changed = false
        for next: Int in order where remaining.contains(next) {
          let joins: Bool = group.contains { (index: Int) -> Bool in
            if let evidence: [MangaTextEvidence] = evidence, evidence.count == rects.count {
              let a: MangaTextEvidence = evidence[index]
              let b: MangaTextEvidence = evidence[next]
              guard a.role.shouldTranslate && b.role.shouldTranslate else { return false }
              if a.component != b.component && !(a.role == .emotion && b.role == .emotion) { return false }
            }
            return canGroup(pixels[index], pixels[next])
          }
          guard joins else { continue }
          let combined: CGRect = group.reduce(pixels[next]) { (result: CGRect, index: Int) -> CGRect in result.union(pixels[index]) }
          let tallest: CGFloat = max(pixels[next].height, group.map { (index: Int) -> CGFloat in pixels[index].height }.max() ?? 0)
          let widest: CGFloat = max(pixels[next].width, group.map { (index: Int) -> CGFloat in pixels[index].width }.max() ?? 0)
          guard combined.height <= max(tallest * 9, widest * 3), combined.width <= max(widest * 2.2, tallest * 5.5) else { continue }
          remaining.remove(next)
          group.append(next)
          changed = true
        }
      }
      let vertical: Bool = group.filter { (index: Int) -> Bool in pixels[index].height > pixels[index].width * 2 }.count * 2 > group.count
      let sorted: [Int] = vertical ? group.sorted { (a: Int, b: Int) -> Bool in pixels[a].midX > pixels[b].midX } : readingOrder(group.map { (index: Int) -> CGRect in pixels[index] }).map { (index: Int) -> Int in group[index] }
      groups.append(sorted)
    }
    return groups
  }

  static func canGroup(_ a: CGRect, _ b: CGRect) -> Bool {
    guard a.width > 0, a.height > 0, b.width > 0, b.height > 0 else { return false }
    let horizontalOverlap: CGFloat = max(0, min(a.maxX, b.maxX) - max(a.minX, b.minX))
    let verticalOverlap: CGFloat = max(0, min(a.maxY, b.maxY) - max(a.minY, b.minY))
    let horizontalGap: CGFloat = max(0, max(a.minX, b.minX) - min(a.maxX, b.maxX))
    let verticalGap: CGFloat = max(0, max(a.minY, b.minY) - min(a.maxY, b.maxY))
    let scale: CGFloat = max(a.height, b.height)
    let comparable: Bool = min(a.height, b.height) >= scale * 0.38
    let sameLine: Bool = comparable && verticalOverlap >= min(a.height, b.height) * 0.38 && horizontalGap <= scale * 1.1
    let adjacentLines: Bool = comparable && horizontalOverlap >= min(a.width, b.width) * 0.28 && verticalGap <= scale * 1.15
    let vertical: Bool = a.height > a.width * 2 && b.height > b.width * 2
    if vertical { return verticalOverlap >= min(a.height, b.height) * 0.4 && horizontalGap <= max(a.width, b.width) * 1.2 }
    return sameLine || adjacentLines
  }

  static func recoveryTiles(in size: CGSize, side: CGFloat = 480, overlap: CGFloat = 120) -> [CGRect] {
    guard size.width > 0, size.height > 0, side > overlap, overlap >= 0 else { return [] }
    var result: [CGRect] = []
    var top: CGFloat = 0
    while top < size.height {
      var left: CGFloat = 0
      while left < size.width {
        result.append(CGRect(x: left, y: top, width: min(side, size.width - left), height: min(side, size.height - top)))
        if left + side >= size.width { break }
        left += side - overlap
      }
      if top + side >= size.height { break }
      top += side - overlap
    }
    return result
  }

  static func contains(_ point: CGPoint, in polygon: [CGPoint], padding: CGFloat = 0) -> Bool {
    guard polygon.count >= 3 else { return false }
    var positive: Bool = false
    var negative: Bool = false
    for index: Int in polygon.indices {
      let a: CGPoint = polygon[index]
      let b: CGPoint = polygon[(index + 1) % polygon.count]
      let dx: CGFloat = b.x - a.x
      let dy: CGFloat = b.y - a.y
      let cross: CGFloat = dx * (point.y - a.y) - dy * (point.x - a.x)
      let tolerance: CGFloat = padding * sqrt(dx * dx + dy * dy)
      if cross > tolerance { positive = true }
      if cross < -tolerance { negative = true }
      if positive && negative { return false }
    }
    return true
  }

  static func inverseRotatedPoint(_ point: CGPoint, sourceSize: CGSize, canvasSize: CGSize, angle: CGFloat, scale: CGFloat) -> CGPoint {
    let x: CGFloat = (point.x - canvasSize.width / 2) / scale
    let y: CGFloat = (point.y - canvasSize.height / 2) / scale
    return CGPoint(x: cos(angle) * x + sin(angle) * y + sourceSize.width / 2, y: -sin(angle) * x + cos(angle) * y + sourceSize.height / 2)
  }
}
