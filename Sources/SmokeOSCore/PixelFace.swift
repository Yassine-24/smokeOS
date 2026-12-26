import Foundation

/// One Smoke sprite for every state: fluffy cloud, oval eyes, coral headphones.
public enum PixelFace: Sendable {
    public static let spriteWidth = 14
    public static let spriteHeight = 12

    /// Shared body. Eyes and highlights are drawn on top and may blink.
    private static let baseRows: [String] = [
        "....BBBBBB....",
        "...B......B...",
        "..B.WWWWWW.B..",
        ".OO.WWWWWW.OO.",
        "OO.WWWWWWWW.OO",
        "OO.WWWWWWWW.OO",
        "OO.WWWWWWWW.OO",
        "OO.WWWWWWWW.OO",
        ".O.WWWWWWWW.O.",
        "..WWWWWWWWWW..",
        "...WWWWWWWW...",
        "....WWWWWW....",
    ]

    public static func draw(
        expression: FaceExpression,
        tick: Int,
        on frame: inout PixelFrame,
        originX: Int = 0,
        originY: Int = 0,
        blink: Bool? = nil
    ) {
        drawSprite(on: &frame, originX: originX, originY: originY)
        let shouldBlink = blink ?? (expression != .sleeping && expression != .error && (tick % 32 == 0 || tick % 32 == 1))
        switch expression {
        case .sleeping:
            drawClosedEyes(on: &frame, originX: originX, originY: originY)
        case .error:
            drawXEyes(on: &frame, originX: originX, originY: originY)
        case .thinking:
            let look = ((tick / 8) % 3) - 1
            drawEyes(on: &frame, originX: originX, originY: originY, blink: shouldBlink, look: look)
        default:
            drawEyes(on: &frame, originX: originX, originY: originY, blink: shouldBlink, look: 0)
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
    public static func sprite(expression: FaceExpression = .neutral, tick: Int = 3, blink: Bool = false) -> PixelFrame {
        var frame = PixelFrame()
        draw(expression: expression, tick: tick, on: &frame, originX: 0, originY: 0, blink: blink)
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

    private static func drawSprite(on frame: inout PixelFrame, originX: Int, originY: Int) {
        for (y, row) in baseRows.enumerated() {
            for (x, character) in row.enumerated() {
                switch character {
                case "W": frame.set(originX + x, originY + y, .cloud)
                case "O": frame.set(originX + x, originY + y, .headphone)
                case "B": frame.set(originX + x, originY + y, .headphoneBand)
                default: break
                }
            }
        }
    }

    private static func drawEyes(
        on frame: inout PixelFrame,
        originX: Int,
        originY: Int,
        blink: Bool,
        look: Int
    ) {
        if blink {
            drawClosedEyes(on: &frame, originX: originX, originY: originY, look: look)
            return
        }
        let left = originX + 4 + look
        let right = originX + 8 + look
        for y in 5...7 {
            frame.set(left, originY + y, .smokeEye)
            frame.set(left + 1, originY + y, .smokeEye)
            frame.set(right, originY + y, .smokeEye)
            frame.set(right + 1, originY + y, .smokeEye)
        }
        frame.set(left + 1, originY + 5, .eyeHighlight)
        frame.set(right + 1, originY + 5, .eyeHighlight)
    }

    private static func drawClosedEyes(on frame: inout PixelFrame, originX: Int, originY: Int, look: Int = 0) {
        let y = originY + 6
        frame.set(originX + 4 + look, y, .smokeEye)
        frame.set(originX + 5 + look, y, .smokeEye)
        frame.set(originX + 8 + look, y, .smokeEye)
        frame.set(originX + 9 + look, y, .smokeEye)
    }

    private static func drawXEyes(on frame: inout PixelFrame, originX: Int, originY: Int) {
        frame.set(originX + 4, originY + 5, .smokeEye)
        frame.set(originX + 5, originY + 6, .smokeEye)
        frame.set(originX + 4, originY + 7, .smokeEye)
        frame.set(originX + 8, originY + 5, .smokeEye)
        frame.set(originX + 9, originY + 6, .smokeEye)
        frame.set(originX + 8, originY + 7, .smokeEye)
    }
}
