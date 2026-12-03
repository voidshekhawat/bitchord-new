import SwiftUI

enum BitChordColors {
    static let accent = Color(red: 250 / 255, green: 45 / 255, blue: 72 / 255)
    static let surface = Color(red: 18 / 255, green: 18 / 255, blue: 22 / 255)
    static let cardSurface = Color.white.opacity(0.08)
    static let secondaryText = Color.white.opacity(0.65)
}

struct BitChordLogoMark: View {
    var size: CGFloat = 26
    var color: Color = .white

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(BitChordColors.accent)
            VStack(spacing: size * 0.08) {
                Capsule().fill(color).frame(width: size * 0.48, height: size * 0.11).rotationEffect(.degrees(-8))
                Capsule().fill(color).frame(width: size * 0.56, height: size * 0.11).rotationEffect(.degrees(-6))
                Capsule().fill(color).frame(width: size * 0.64, height: size * 0.11).rotationEffect(.degrees(-4))
            }
        }
        .frame(width: size, height: size)
    }
}

struct LosslessBadge: View {
    var label: String = "Lossless"
    var isHiRes: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "waveform")
                .font(.system(size: 10, weight: .bold))
            Text(isHiRes ? "Hi-Res Lossless" : label)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(.white.opacity(0.88))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.white.opacity(0.14), in: Capsule())
    }
}
