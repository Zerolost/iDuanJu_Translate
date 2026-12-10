import Foundation

enum MangaTranslationInpainting {
  static func cleanedPixels(_ source: [UInt8], width: Int, height: Int, background: [UInt8], dilation: Int = 2) -> [UInt8]? {
    guard width > 0, height > 0, source.count == width * height * 4, background.count >= 3, dilation >= 0 else { return nil }
    let count: Int = width * height
    var glyphMask: [Bool] = Array(repeating: false, count: count)
    var covered: Int = 0
    for index: Int in 0..<count {
      let offset: Int = index * 4
      let contrast: Int = max(abs(Int(source[offset]) - Int(background[0])), max(abs(Int(source[offset + 1]) - Int(background[1])), abs(Int(source[offset + 2]) - Int(background[2]))))
      if contrast > 18 {
        glyphMask[index] = true
        covered += 1
      }
    }
    guard covered > 0, Double(covered) / Double(count) < 0.72 else { return nil }
    var mask: [Bool] = glyphMask
    for y: Int in 0..<height {
      for x: Int in 0..<width where glyphMask[y * width + x] {
        for dy: Int in -dilation...dilation {
          for dx: Int in -dilation...dilation where dx * dx + dy * dy <= dilation * dilation + 1 {
            let nx: Int = x + dx
            let ny: Int = y + dy
            if nx >= 0, nx < width, ny >= 0, ny < height { mask[ny * width + nx] = true }
          }
        }
      }
    }
    var left: [Int] = Array(repeating: -1, count: count)
    var right: [Int] = left
    var top: [Int] = left
    var bottom: [Int] = left
    for y: Int in 0..<height {
      var last: Int = -1
      for x: Int in 0..<width {
        let index: Int = y * width + x
        if !mask[index] { last = index }
        left[index] = last
      }
      last = -1
      for x: Int in stride(from: width - 1, through: 0, by: -1) {
        let index: Int = y * width + x
        if !mask[index] { last = index }
        right[index] = last
      }
    }
    for x: Int in 0..<width {
      var last: Int = -1
      for y: Int in 0..<height {
        let index: Int = y * width + x
        if !mask[index] { last = index }
        top[index] = last
      }
      last = -1
      for y: Int in stride(from: height - 1, through: 0, by: -1) {
        let index: Int = y * width + x
        if !mask[index] { last = index }
        bottom[index] = last
      }
    }
    var output: [UInt8] = source
    for index: Int in 0..<count where mask[index] {
      let x: Int = index % width
      let y: Int = index / width
      let samples: [Int] = [left[index], right[index], top[index], bottom[index]].filter { (value: Int) -> Bool in value >= 0 }
      var sums: [Double] = [0, 0, 0]
      var weights: Double = 0
      for sample: Int in samples {
        let distance: Int = abs(sample % width - x) + abs(sample / width - y)
        let weight: Double = 1 / Double(max(1, distance))
        for channel: Int in 0..<3 { sums[channel] += Double(source[sample * 4 + channel]) * weight }
        weights += weight
      }
      for channel: Int in 0..<3 {
        let value: Double = weights > 0 ? sums[channel] / weights : Double(background[channel])
        output[index * 4 + channel] = UInt8(min(255, max(0, value.rounded())))
      }
      output[index * 4 + 3] = 255
    }
    return output
  }
}
