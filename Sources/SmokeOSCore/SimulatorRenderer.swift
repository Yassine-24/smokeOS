import Foundation

public enum TextPresentation: String, Sendable, Codable {
    case scroll
    case page
}

public struct SimulatorInput: Equatable, Sendable {
    public var status: DeviceStatus
    public var faceOverride: FaceExpression?
    public var text: String
    public var connected: Bool
    public var tick: Int
    public var scrollOffset: Int
    public var pageIndex: Int
    public var presentation: TextPresentation
    public var brightness: UInt8
    public var showingReply: Bool
    public var replyTick: Int
    public var unreadCount: Int
    public var jumpTick: Int
    public var reduceMotion: Bool
    public var overlayText: String
    public var pinReply: Bool

    public init(
        status: DeviceStatus = .idle,
        faceOverride: FaceExpression? = nil,
        text: String = "SMOKE",
        connected: Bool = true,
        tick: Int = 0,
        scrollOffset: Int = 0,
        pageIndex: Int = 0,
        presentation: TextPresentation = .scroll,
        brightness: UInt8 = 255,
        showingReply: Bool = false,
        replyTick: Int = 0,
        unreadCount: Int = 0,
        jumpTick: Int = 0,
        reduceMotion: Bool = false,
        overlayText: String = "",
        pinReply: Bool = false
    ) {
        self.status = status
        self.faceOverride = faceOverride
        self.text = text
        self.connected = connected
        self.tick = tick
        self.scrollOffset = scrollOffset
        self.pageIndex = pageIndex
        self.presentation = presentation
        self.brightness = brightness
        self.showingReply = showingReply
        self.replyTick = replyTick
        self.unreadCount = unreadCount
        self.jumpTick = jumpTick
        self.reduceMotion = reduceMotion
        self.overlayText = overlayText
        self.pinReply = pinReply
    }
}

public struct ReplyLayout: Equatable, Sendable {
    public var lines: [String]
    public var fitsWithoutScrolling: Bool

    public init(lines: [String], fitsWithoutScrolling: Bool) {
        self.lines = lines
        self.fitsWithoutScrolling = fitsWithoutScrolling
    }
}

public struct ReplyPlayback: Equatable, Sendable {
    public var finished: Bool
    public var lineOffset: Int
    public var visibleLines: [String]

    public init(finished: Bool, lineOffset: Int, visibleLines: [String]) {
        self.finished = finished
        self.lineOffset = lineOffset
        self.visibleLines = visibleLines
    }
}

public enum SimulatorRenderer: Sendable {
    public static let textInset = 1
    public static let textOriginX = textInset
    public static let textWidth = PixelFrame.width - (textInset * 2)
    public static let charsPerPage = PixelFontCompact.charsThatFit(in: textWidth)
    public static let lineCount = 2
    private static let tickMilliseconds = SmokeConfig.displayTickMilliseconds
    public static let pageMilliseconds = 1_500
    public static let staticHoldTicks = (3_400 + tickMilliseconds - 1) / tickMilliseconds
    public static let jumpDurationTicks = (1_300 + tickMilliseconds - 1) / tickMilliseconds
    public static let faceOriginX = (PixelFrame.width - PixelFace.spriteWidth) / 2
    public static let notificationOriginX = 0
    public static let restOriginY = (PixelFrame.height - PixelFace.spriteHeight) / 2

    public static func render(_ input: SimulatorInput) -> PixelFrame {
        var frame = PixelFrame()
        if !input.connected {
            drawDisconnected(on: &frame, tick: input.reduceMotion ? 0 : input.tick)
            return dim(frame, brightness: min(input.brightness, 80))
        }

        if !input.overlayText.isEmpty {
            drawReplyLines([input.overlayText], color: .amber, on: &frame)
        } else if input.showingReply {
            let playback = replyPlayback(text: input.text, elapsedTicks: input.replyTick)
            if playback.finished {
                if input.pinReply {
                    let lastPage = window(layout(for: input.text).lines, offset: playback.lineOffset)
                    drawReplyLines(lastPage, color: textColor(for: input.status), on: &frame)
                } else {
                    drawIdleOrNotification(input, on: &frame)
                }
            } else {
                drawReplyLines(playback.visibleLines, color: textColor(for: input.status), on: &frame)
            }
        } else if shouldShowFace(for: input) {
            drawIdleOrNotification(input, on: &frame)
        } else {
            let layout = layout(for: input.text)
            let offset = input.presentation == .page ? max(0, input.pageIndex) : max(0, input.scrollOffset)
            let start = min(offset, max(0, layout.lines.count - 1))
            drawReplyLines(Array(layout.lines.dropFirst(start).prefix(lineCount)), color: textColor(for: input.status), on: &frame)
        }

        if input.status == .sleeping || input.status == .focus {
            return dim(frame, brightness: min(input.brightness, input.status == .sleeping ? 70 : 140))
        }
        return applyBrightness(frame, brightness: input.brightness)
    }

    public static func applyBrightness(_ frame: PixelFrame, brightness: UInt8) -> PixelFrame {
        dim(frame, brightness: brightness)
    }

    public static func layout(for text: String) -> ReplyLayout {
        let lines = wrap(sanitize(text))
        return ReplyLayout(lines: lines, fitsWithoutScrolling: lines.count <= lineCount)
    }

    public static func wrap(_ text: String) -> [String] {
        let cleaned = sanitize(text)
        guard !cleaned.isEmpty else { return [""] }
        var lines: [String] = []
        var current = ""
        for word in cleaned.split(separator: " ", omittingEmptySubsequences: true) {
            let piece = String(word)
            let candidate = current.isEmpty ? piece : current + " " + piece
            if PixelFontCompact.textWidth(candidate) <= textWidth {
                current = candidate
            } else {
                if !current.isEmpty {
                    lines.append(current)
                }
                if PixelFontCompact.textWidth(piece) <= textWidth {
                    current = piece
                } else {
                    var remaining = piece
                    while PixelFontCompact.textWidth(remaining) > textWidth, remaining.count > 1 {
                        var cut = remaining.count - 1
                        while cut > 1 && PixelFontCompact.textWidth(String(remaining.prefix(cut))) > textWidth {
                            cut -= 1
                        }
                        lines.append(String(remaining.prefix(cut)))
                        remaining = String(remaining.dropFirst(cut))
                    }
                    current = remaining
                }
            }
        }
        if !current.isEmpty {
            lines.append(current)
        }
        return lines.isEmpty ? [""] : lines
    }

    public static func replyPlayback(text: String, elapsedTicks: Int) -> ReplyPlayback {
        let layout = layout(for: text)
        let lines = layout.lines
        if layout.fitsWithoutScrolling {
            if elapsedTicks >= staticHoldTicks {
                return ReplyPlayback(finished: true, lineOffset: 0, visibleLines: [])
            }
            return ReplyPlayback(finished: false, lineOffset: 0, visibleLines: padded(lines))
        }

        // Measure from the start so the 120 ms display tick never accumulates
        // rounding error across the 1.5 s pages, including the last one.
        let page = max(0, elapsedTicks) * tickMilliseconds / pageMilliseconds
        let lastPage = (lines.count - 1) / lineCount
        let offset = min(page, lastPage) * lineCount
        return ReplyPlayback(
            finished: page > lastPage,
            lineOffset: offset,
            visibleLines: page > lastPage ? [] : window(lines, offset: offset)
        )
    }

    public static func jumpOffset(tick: Int) -> Int {
        guard (1...jumpDurationTicks).contains(tick) else { return 0 }
        return ((tick - 1) * tickMilliseconds) % 500 < 200 ? -1 : 1
    }

    public static func jumpFaceOriginY(tick: Int) -> Int {
        restOriginY + jumpOffset(tick: tick)
    }

    public static func floatOffset(tick: Int, status: DeviceStatus, reduceMotion: Bool) -> Int {
        guard !reduceMotion, status == .idle else { return 0 }
        switch (tick * tickMilliseconds / 1_000) % 4 {
        case 1: return -1
        case 3: return 1
        default: return 0
        }
    }

    public static func faceOriginY(jumpTick: Int, tick: Int, status: DeviceStatus, reduceMotion: Bool) -> Int {
        if jumpTick > 0 && !reduceMotion {
            return jumpFaceOriginY(tick: jumpTick)
        }
        return restOriginY + floatOffset(tick: tick, status: status, reduceMotion: reduceMotion)
    }

    public static func pageCount(for text: String) -> Int {
        max(1, layout(for: text).lines.count)
    }

    public static func page(of text: String, index: Int) -> String {
        let lines = layout(for: text).lines
        let pages = max(1, lines.count)
        let safeIndex = ((index % pages) + pages) % pages
        return lines[safeIndex]
    }

    public static func nextScrollOffset(_ offset: Int, text: String) -> Int {
        let maxOffset = max(0, layout(for: text).lines.count - lineCount)
        if maxOffset == 0 { return 0 }
        return min(maxOffset, offset + 1)
    }

    public static func sanitize(_ text: String) -> String {
        let mapped = text.uppercased().map { character -> Character in
            if character.isLetter || character.isNumber || " .,:!?-/'+#".contains(character) {
                return character
            }
            if character == "\n" || character == "\t" { return " " }
            return " "
        }
        return String(mapped)
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func shouldShowFace(for input: SimulatorInput) -> Bool {
        if input.faceOverride != nil { return true }
        let cleaned = sanitize(input.text)
        if cleaned.isEmpty { return true }
        return ["SMOKE", "LISTEN", "ASKING", "WAITING", "PREVIEW"].contains(cleaned)
    }

    private static func drawIdleOrNotification(_ input: SimulatorInput, on frame: inout PixelFrame) {
        if input.unreadCount > 0 {
            drawNotificationLayout(input, on: &frame)
        } else {
            drawFace(input, on: &frame)
        }
    }

    private static func drawFace(_ input: SimulatorInput, on frame: inout PixelFrame) {
        let expression = PixelFace.expression(for: input.status, override: input.faceOverride)
        let tick = input.reduceMotion ? 0 : max(0, input.tick)
        let ms = tick * tickMilliseconds
        var y = faceOriginY(jumpTick: 0, tick: tick, status: input.status, reduceMotion: input.reduceMotion)
        var look = 0
        var blink: Bool?
        switch expression {
        case .listening, .speaking:
            // A pulse indicates activity. The Mac simulation has no clock microphone level.
            y = 0
            blink = false
            let bar = 2 + 4 * abs(4 - tick % 8)
            let color = expression == .listening ? PixelRGB(72, 214, 255) : .headphone
            frame.fillRect(PixelFrame.width / 2 - bar, 15, bar * 2, 1, color)
        case .thinking:
            for i in 0..<3 {
                let active = input.reduceMotion || i == (ms / 240) % 3
                frame.fillRect(38 + 4 * i, active ? 5 : 6, 2, 2, active ? .headphone : PixelRGB(116, 62, 56))
            }
        case .neutral where input.status == .idle:
            let t = ms % 32_000
            switch t {
            case 4_000..<7_000:
                let beat = (t - 4_000) % 1_500
                y = beat % 500 < 200 ? 0 : 2
                let x = 38 + beat / 340, top = 8 - beat / 210
                frame.fillRect(x + 2, top, 1, 5, .headphone)
                frame.fillRect(x, top + 4, 3, 2, .headphone)
                frame[x + 3, top] = .headphone
                frame[x + 4, top + 1] = .headphone
                look = 1
            case 12_000..<15_000:
                let drift = (t - 12_000) / 300
                let x = 13 - drift, top = 10 - drift / 2
                frame.fillRect(x, top, 3, 2, .cloudShade)
                frame[x + 1, top - 1] = .cloud
                frame[x - 2, top + 2] = PixelRGB(120, 133, 168)
                if drift > 4 { frame[x + 5, top + 3] = .cloudShade }
                look = -1
            case 20_000..<23_000:
                let step = (t - 20_000) / 375
                spark(38 + step, 6, on: &frame)
                if step.isMultiple(of: 2) { frame[41 + step, 9] = .headphone }
                look = 1
            case 27_000..<30_000:
                blink = true
                y = 2
                let top = 7 - ((t - 27_000) / 300) % 5
                let blue = PixelRGB(146, 188, 255)
                frame.fillRect(9, top, 4, 1, blue)
                frame[11, top + 1] = blue
                frame[10, top + 2] = blue
                frame.fillRect(9, top + 3, 4, 1, blue)
            default: break
            }
        default: break
        }
        PixelFace.draw(expression: expression, tick: tick, on: &frame, originX: faceOriginX, originY: y, blink: blink, look: look)
    }

    private static func spark(_ x: Int, _ y: Int, on frame: inout PixelFrame) {
        let yellow = PixelRGB(255, 241, 159)
        frame.fillRect(x - 1, y, 3, 1, yellow)
        frame.fillRect(x, y - 2, 1, 5, yellow)
    }

    private static func drawNotificationLayout(_ input: SimulatorInput, on frame: inout PixelFrame) {
        let expression = PixelFace.expression(for: input.status, override: input.faceOverride)
        let tick = input.reduceMotion ? 0 : input.tick
        let jumping = !input.reduceMotion && (1...jumpDurationTicks).contains(input.jumpTick)
        let y = faceOriginY(jumpTick: input.jumpTick, tick: tick, status: input.status, reduceMotion: input.reduceMotion)
        PixelFace.draw(expression: expression, tick: tick, on: &frame, originX: notificationOriginX,
                       originY: y, blink: jumping ? false : nil, look: jumping ? 1 : 0)
        if jumping {
            drawEnvelope(age: (input.jumpTick - 1) * tickMilliseconds, on: &frame)
            return
        }

        let cream = PixelRGB(255, 243, 200)
        var x = input.unreadCount > 9 ? 20 : 23
        drawMask(digits[min(9, input.unreadCount) - 1], x: x, width: 5, color: cream, on: &frame)
        if input.unreadCount > 9 {
            x += 6
            PixelFont.draw("+", on: &frame, x: x, y: 4, color: cream)
        }
        drawMask(wordNew, x: x + 8, width: 17, color: PixelRGB(255, 181, 79), on: &frame)
    }

    // Keep the 7-row masks identical to the large, two-color count in Berry/smokeOS.be.
    private static let digits = [
        [4, 12, 4, 4, 4, 4, 14],
        [14, 17, 1, 6, 8, 16, 31],
        [14, 17, 1, 6, 1, 17, 14],
        [17, 17, 17, 31, 1, 1, 1],
        [31, 16, 30, 1, 1, 17, 14],
        [14, 16, 16, 30, 17, 17, 14],
        [31, 1, 2, 4, 8, 8, 8],
        [14, 17, 17, 14, 17, 17, 14],
        [14, 17, 17, 15, 1, 1, 14]
    ]
    private static let wordNew = [0x117d1, 0x19411, 0x15411, 0x15795, 0x13415, 0x11415, 0x117ca]

    private static func drawMask(_ rows: [Int], x: Int, width: Int, color: PixelRGB, on frame: inout PixelFrame) {
        for (row, bits) in rows.enumerated() {
            for bit in 0..<width where bits & (1 << bit) != 0 {
                frame[x + width - 1 - bit, 4 + row] = color
            }
        }
    }

    private static func drawEnvelope(age: Int, on frame: inout PixelFrame) {
        let x = max(29, 42 - age / 32)
        let top = age < 620 ? 5 : 7
        let orange = PixelRGB(255, 173, 89)
        frame.fillRect(x, top, 10, 6, orange)
        if age >= 620 {
            for i in 1...4 {
                frame[x + i, top - i] = orange
                frame[x + 9 - i, top - i] = orange
            }
            frame.fillRect(x + 1, top - 2, 8, 4, .cloud)
            frame.fillRect(x + 2, top - 1, 5, 1, PixelRGB(104, 122, 171))
            spark(44, 5, on: &frame)
        } else {
            frame.fillRect(x - 4, 6, 3, 1, .headphoneBand)
            frame[x - 2, 9] = .headphoneBand
        }
        for (i, offset) in [1, 2, 2, 3].enumerated() {
            frame[x + 1 + i, top + offset] = PixelRGB(150, 69, 43)
            frame[x + 8 - i, top + offset] = PixelRGB(150, 69, 43)
        }
    }

    private static func drawReplyLines(_ lines: [String], color: PixelRGB, on frame: inout PixelFrame) {
        let visible = padded(lines)
        let ys = visible[1].isEmpty ? [5, 9] : [2, 9]
        for (index, line) in visible.enumerated() {
            let spacing = PixelFontCompact.spacing(for: line, in: textWidth)
            let width = PixelFontCompact.textWidth(line, spacing: spacing)
            let x = textInset + max(0, (textWidth - width) / 2)
            PixelFontCompact.draw(
                line,
                on: &frame,
                x: x,
                y: ys[index],
                color: color,
                spacing: spacing,
                clipMinX: textInset,
                clipMaxX: PixelFrame.width - 1 - textInset
            )
        }
    }

    private static func window(_ lines: [String], offset: Int) -> [String] {
        let start = min(max(0, offset), max(0, lines.count - 1))
        let slice = Array(lines.dropFirst(start).prefix(lineCount))
        return padded(slice)
    }

    private static func padded(_ lines: [String]) -> [String] {
        var visible = Array(lines.prefix(lineCount))
        while visible.count < lineCount {
            visible.append("")
        }
        return visible
    }

    private static func drawDisconnected(on frame: inout PixelFrame, tick: Int) {
        let color: PixelRGB = tick % 10 < 5 ? .red : .dim
        for i in 0..<10 {
            frame.set(21 + i, 3 + i, color)
            frame.set(30 - i, 3 + i, color)
        }
    }

    private static func textColor(for status: DeviceStatus) -> PixelRGB {
        switch status {
        case .error: return .red
        case .needsAttention: return .amber
        case .completed: return .green
        case .listening: return .cyan
        case .focus: return .blue
        default: return .white
        }
    }

    private static func dim(_ frame: PixelFrame, brightness: UInt8) -> PixelFrame {
        if brightness >= 255 { return frame }
        var output = frame
        let scale = Double(brightness) / 255.0
        for y in 0..<PixelFrame.height {
            for x in 0..<PixelFrame.width {
                let pixel = frame[x, y]
                output[x, y] = PixelRGB(
                    UInt8(Double(pixel.r) * scale),
                    UInt8(Double(pixel.g) * scale),
                    UInt8(Double(pixel.b) * scale)
                )
            }
        }
        return output
    }
}
