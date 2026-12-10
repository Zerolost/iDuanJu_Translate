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

  static func groupedTextRects(_ rects: [CGRect]) -> [[Int]] {
    var remaining: Set<Int> = Set(rects.indices)
    var groups: [[Int]] = []
    for first: Int in readingOrder(rects) where remaining.contains(first) {
      remaining.remove(first)
      var group: [Int] = [first]
      var changed: Bool = true
      while changed {
        changed = false
        for next: Int in readingOrder(rects) where remaining.contains(next) {
          if group.contains(where: { (index: Int) -> Bool in canGroup(rects[index], rects[next]) }) {
            let combined: CGRect = group.reduce(rects[next]) { (result: CGRect, index: Int) -> CGRect in result.union(rects[index]) }
            let tallest: CGFloat = max(rects[next].height, group.map { (index: Int) -> CGFloat in rects[index].height }.max() ?? 0)
            let widest: CGFloat = max(rects[next].width, group.map { (index: Int) -> CGFloat in rects[index].width }.max() ?? 0)
            guard combined.height <= max(tallest * 5.5, widest * 2.3), combined.width <= max(widest * 2.2, tallest * 5.5) else { continue }
            remaining.remove(next)
            group.append(next)
            changed = true
          }
        }
      }
      let order: [Int] = readingOrder(group.map { (index: Int) -> CGRect in rects[index] })
      groups.append(order.map { (index: Int) -> Int in group[index] })
    }
    return groups
  }

  static func canGroup(_ a: CGRect, _ b: CGRect) -> Bool {
    guard a.width > 0, a.height > 0, b.width > 0, b.height > 0 else { return false }
    let horizontalOverlap: CGFloat = max(0, min(a.maxX, b.maxX) - max(a.minX, b.minX))
    let verticalOverlap: CGFloat = max(0, min(a.maxY, b.maxY) - max(a.minY, b.minY))
    let horizontalGap: CGFloat = max(0, max(a.minX, b.minX) - min(a.maxX, b.maxX))
    let verticalGap: CGFloat = max(0, max(a.minY, b.minY) - min(a.maxY, b.maxY))
    let horizontal: Bool = a.width >= a.height && b.width >= b.height
    if horizontal {
      let sameLine: Bool = verticalOverlap >= min(a.height, b.height) * 0.55 && horizontalGap <= max(a.height, b.height) * 0.75
      let adjacentLines: Bool = horizontalOverlap >= min(a.width, b.width) * 0.32 && verticalGap <= max(a.height, b.height) * 0.85
      return sameLine || adjacentLines
    }
    let vertical: Bool = a.height > a.width * 1.2 && b.height > b.width * 1.2
    return vertical && verticalOverlap >= min(a.height, b.height) * 0.4 && horizontalGap <= max(a.width, b.width) * 0.85
  }
}
