import SwiftUI
import SmokeOSCore

struct PixelCanvas: View {
    let frame: PixelFrame
    var scale: CGFloat = 10

    var body: some View {
        Canvas { context, size in
            let pixelW = size.width / CGFloat(PixelFrame.width)
            let pixelH = size.height / CGFloat(PixelFrame.height)
            for y in 0..<PixelFrame.height {
                for x in 0..<PixelFrame.width {
                    let pixel = frame[x, y]
                    let rect = CGRect(
                        x: CGFloat(x) * pixelW + 0.6,
                        y: CGFloat(y) * pixelH + 0.6,
                        width: max(1, pixelW - 1.2),
                        height: max(1, pixelH - 1.2)
                    )
                    let color = Color(
                        red: Double(pixel.r) / 255,
                        green: Double(pixel.g) / 255,
                        blue: Double(pixel.b) / 255
                    )
                    context.fill(Path(roundedRect: rect, cornerRadius: 1.2), with: .color(pixel.isLit ? color : Color.black.opacity(0.85)))
                }
            }
        }
        .frame(width: CGFloat(PixelFrame.width) * scale, height: CGFloat(PixelFrame.height) * scale)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.15), lineWidth: 1)
        )
        .accessibilityLabel("TC002 52 by 16 pixel simulator")
    }
}
