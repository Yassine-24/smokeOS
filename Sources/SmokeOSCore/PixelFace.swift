import Foundation

/// One Smoke sprite for every state: fluffy cloud, oval eyes, coral headphones.
public enum PixelFace: Sendable {
    public static let spriteWidth = 18
    public static let spriteHeight = 14

    // Same contour and eye placement as Berry/smokeOS.be.
    private static let baseRows = [
        "......BBBBBB......",
        "....BBWWWW..BB....",
        "...B.WWWWW.WW.B...",
        "..B..WWWWWWWWW.B..",
        ".B.WWWWWWWWWWW..B.",
        ".BBWHWWWWWWWWWWBB.",
        "FOOWWWWWWWWWWWWOOF",
        "FOOWWWWWWWWWWWWOOF",
        "FOOWWWWWWWWWWWWOOF",
        "FOOSWWWWWWWWWWWOOF",
        ".FFSWWWWWWWWWSSFF.",
        "...SWWWWWWWWWS....",
        "....SSS.WWWSS.....",
        "........SSSS......"
    ]

    public static func draw(
        expression: FaceExpression,
        tick: Int,
        on frame: inout PixelFrame,
        originX: Int = 0,
        originY: Int = 0,
        blink: Bool? = nil,
        look: Int = 0
    ) {
        for (y, row) in baseRows.enumerated() {
            for (x, character) in row.enumerated() {
                let color: PixelRGB
                switch character {
                case "W": color = .cloud
                case "H": color = .white
                case "S": color = .cloudShade
                case "B": color = .headphoneBand
                case "O": color = .headphone
                case "F": color = .headphoneShade
                default: continue
                }
                frame[originX + x, originY + y] = color
            }
        }

        let elapsed = tick * SmokeConfig.displayTickMilliseconds
        let closed = expression == .sleeping || (blink ?? (elapsed % 4100 >= 3950))
        for eye in [5, 10] {
            let x = originX + eye + (expression == .thinking ? 1 : look)
            let y = originY + 5
            if expression == .error {
                for i in 0..<3 {
                    frame[x + i, y + 1 + i] = .smokeEye
                    frame[x + i, y + 3 - i] = .smokeEye
                }
            } else if closed {
                frame.fillRect(x, y + 2, 3, 1, .smokeEye)
            } else {
                frame.fillRect(x, y, 3, 4, .smokeEye)
                for row in [y, y + 3] {
                    frame[x, row] = .eyeCorner
                    frame[x + 2, row] = .eyeCorner
                }
                frame[x + 1, y + 1] = .eyeHighlight
            }
        }
    }

    public static func expression(for status: DeviceStatus, override: FaceExpression?) -> FaceExpression {
        if let override { return override }
        switch status {
        case .idle: return .neutral
        case .listening: return .listening
        case .processing, .working: return .thinking
        case .speaking: return .speaking
        case .needsAttention: return .attention
        case .completed: return .happy
        case .error: return .error
        case .sleeping: return .sleeping
        case .focus: return .focus
        }
    }

    /// Complete sprite with open eyes, used to verify nothing is clipped.
    public static func sprite(expression: FaceExpression = .neutral, tick: Int = 3, blink: Bool = false, look: Int = 0) -> PixelFrame {
        var frame = PixelFrame()
        draw(expression: expression, tick: tick, on: &frame, originX: 0, originY: 0, blink: blink, look: look)
        return frame
    }

    public static func hasHeadphonePixels(in frame: PixelFrame, originX: Int = 0, originY: Int = 0) -> Bool {
        for y in 0..<spriteHeight {
            for x in 0..<spriteWidth {
                let pixel = frame[originX + x, originY + y]
                if pixel == .headphone || pixel == .headphoneBand {
                    return true
                }
            }
        }
        return false
    }
}
