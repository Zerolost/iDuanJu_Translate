import Foundation
import UIKit

struct MangaTextLayout: Equatable {
  let lines: [String]
  let fontSize: CGFloat

  static func fit(_ text: String, in bounds: CGSize, maximumFontSize: CGFloat = 64, minimumFontSize: CGFloat = 2) -> MangaTextLayout? {
    guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 2, bounds.height > 2,
          maximumFontSize.isFinite, minimumFontSize.isFinite, maximumFontSize >= minimumFontSize, minimumFontSize > 0 else { return nil }
    let source: [Character] = Array(text.trimmingCharacters(in: .whitespacesAndNewlines))
    guard !source.isEmpty else { return nil }
    var low: CGFloat = minimumFontSize
    var high: CGFloat = maximumFontSize
    var best: MangaTextLayout?
    for _ in 0..<12 {
      let candidate: CGFloat = (low + high) / 2
      if let lines: [String] = wrap(source, width: bounds.width, fontSize: candidate),
         CGFloat(lines.count) * candidate * 1.2 <= bounds.height {
        best = MangaTextLayout(lines: lines, fontSize: candidate)
        low = candidate
      } else {
        high = candidate
      }
    }
    if best == nil, let lines: [String] = wrap(source, width: bounds.width, fontSize: minimumFontSize), CGFloat(lines.count) * minimumFontSize * 1.2 <= bounds.height {
      best = MangaTextLayout(lines: lines, fontSize: minimumFontSize)
    }
    return best
  }

  private static let closing: Set<Character> = Set("，。！？；：、）》】〕〉」』’”％…,.!?;:)]}%")
  private static let opening: Set<Character> = Set("（《【〔〈「『‘“([{\"")

  private static func wrap(_ characters: [Character], width: CGFloat, fontSize: CGFloat) -> [String]? {
    let font: UIFont = UIFont.systemFont(ofSize: fontSize, weight: .medium)
    var lines: [String] = []
    var line: [Character] = []
    var measured: CGFloat = 0
    for character: Character in characters {
      let characterWidth: CGFloat = (String(character) as NSString).size(withAttributes: [.font: font]).width
      guard characterWidth.isFinite, characterWidth <= width else { return nil }
      if measured + characterWidth > width + 0.01 {
        if line.isEmpty { return nil }
        if closing.contains(character) {
          guard measured + characterWidth <= width + 0.01 else { return nil }
          line.append(character)
          measured += characterWidth
          continue
        }
        if opening.contains(line.last ?? " ") {
          guard measured + characterWidth <= width + 0.01 else { return nil }
          line.append(character)
          measured += characterWidth
          continue
        }
        lines.append(String(line))
        line = []
        measured = 0
      }
      line.append(character)
      measured += characterWidth
    }
    if !line.isEmpty { lines.append(String(line)) }
    guard lines.allSatisfy({ !$0.isEmpty && !closing.contains($0.first!) && !opening.contains($0.last!) }) else { return nil }
    return lines
  }
}
