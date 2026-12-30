import SwiftUI
import SmokeOSCore

enum SmokeStyle {
    static let background = adaptive(0xf7f6f3, 0x1e1e20)
    static let surface = adaptive(0xffffff, 0x2c2c2f)
    static let secondary = adaptive(0x65605d, 0xb9b6b2)
    static let accent = adaptive(0xac4113, 0xffac78)
    static let peach = Color(red: 1, green: 0.65, blue: 0.42)
    static let live = adaptive(0x177653, 0x72dab4)
    static let line = Color.primary.opacity(0.12)

    private static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(value >> 16) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }
}

struct SmokeButton: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let filled = prominent && enabled
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(filled ? .black : enabled ? Color.primary : SmokeStyle.secondary)
            .padding(.horizontal, 11)
            .frame(minWidth: 34, minHeight: 34)
            .background(filled ? SmokeStyle.peach : SmokeStyle.surface, in: shape)
            .background(Color.primary.opacity(0.03), in: shape)
            .overlay(shape.fill(Color.primary.opacity(configuration.isPressed ? 0.12 : hovered && enabled ? 0.05 : 0)))
            .overlay(shape.strokeBorder(contrast == .increased ? Color.primary : SmokeStyle.line))
            .contentShape(shape)
            .onHover { hovered = $0 }
    }
}

struct SmokeDisplay: View {
    let frame: PixelFrame
    let scale: CGFloat

    var body: some View {
        PixelCanvas(frame: frame, scale: scale)
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(Color(white: 0.037))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.13)))
    }
}
