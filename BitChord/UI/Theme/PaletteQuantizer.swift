import SwiftUI
import UIKit

struct ArtworkColors: Sendable {
    let primary: Color
    let secondary: Color
    let tertiary: Color

    static let `default` = ArtworkColors(
        primary: Color(red: 0.22, green: 0.12, blue: 0.24),
        secondary: Color(red: 0.10, green: 0.14, blue: 0.26),
        tertiary: Color(red: 0.07, green: 0.07, blue: 0.09)
    )
}

enum PaletteQuantizer {
    static func extractColors(from image: UIImage) -> ArtworkColors {
        guard let cg = image.cgImage else { return .default }
        let width = 32
        let height = 32
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return .default }

        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))

        var buckets: [Int: (r: Int, g: Int, b: Int, count: Int)] = [:]
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Int(pixels[i])
            let g = Int(pixels[i + 1])
            let b = Int(pixels[i + 2])
            let lum = (r * 299 + g * 587 + b * 114) / 1000
            if lum < 18 || lum > 240 { continue }
            let key = ((r >> 5) << 6) | ((g >> 5) << 3) | (b >> 5)
            let cur = buckets[key] ?? (0, 0, 0, 0)
            buckets[key] = (cur.r + r, cur.g + g, cur.b + b, cur.count + 1)
        }

        let sorted = buckets.values.sorted { $0.count > $1.count }
        func toColor(_ entry: (r: Int, g: Int, b: Int, count: Int)?) -> Color {
            guard let e = entry, e.count > 0 else { return ArtworkColors.default.primary }
            return Color(
                red: Double(e.r) / Double(e.count * 255),
                green: Double(e.g) / Double(e.count * 255),
                blue: Double(e.b) / Double(e.count * 255)
            )
        }

        guard !sorted.isEmpty else { return .default }
        return ArtworkColors(
            primary: toColor(sorted.first),
            secondary: toColor(sorted.dropFirst().first ?? sorted.first),
            tertiary: toColor(sorted.dropFirst(2).first ?? sorted.last)
        )
    }
}
