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
    public static let startPauseTicks = 10
    public static let endPauseTicks = 12
    public static let ticksPerScrollStep = 8
    public static let staticHoldTicks = 28
    public static let jumpDurationTicks = 10
    public static let faceOriginX = (PixelFrame.width - PixelFace.spriteWidth) / 2
    public static let notificationOriginX = 1
    /// Shared sprite rests with room to float and jump without touching an edge.
    public static let restOriginY = 2
    public static let jumpRestOriginY = restOriginY
    public static let notificationTextOriginX = notificationOriginX + PixelFace.spriteWidth + 2

    public static func render(_ input: SimulatorInput) -> PixelFrame {
        var frame = PixelFrame()
        if !input.connected {
            drawDisconnected(on: &frame, tick: input.tick)
            return dim(frame, brightness: min(input.brightness, 80))
        }

        if !input.overlayText.isEmpty {
            drawReplyLines([input.overlayText], color: .amber, on: &frame)
        } else if input.showingReply {
            let playback = replyPlayback(text: input.text, elapsedTicks: input.replyTick)
            if playback.finished {
                if input.pinReply {
                    let layout = layout(for: input.text)
                    let start = max(0, layout.lines.count - lineCount)
                    drawReplyLines(Array(layout.lines.dropFirst(start).prefix(lineCount)), color: textColor(for: input.status), on: &frame)
                } else {
                    drawIdleOrNotification(input, on: &frame)
                }
            } else {
                drawReplyLines(playback.visibleLines, color: textColor(for: input.status), on: &frame)
            }
        } else if input.unreadCount > 0 && shouldShowFace(for: input) {
            drawNotificationLayout(input, on: &frame)
        } else if shouldShowFace(for: input) {
            drawFace(input, on: &frame)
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

        let pageCount = max(1, Int(ceil(Double(lines.count) / Double(lineCount))))
        let maxPage = max(0, pageCount - 1)
        let scrollTicks = maxPage * ticksPerScrollStep
        if elapsedTicks < startPauseTicks {
            return ReplyPlayback(finished: false, lineOffset: 0, visibleLines: window(lines, offset: 0))
        }
        let scrolled = elapsedTicks - startPauseTicks
        if scrolled < scrollTicks {
            let page = min(maxPage, scrolled / ticksPerScrollStep)
            return ReplyPlayback(finished: false, lineOffset: page * lineCount, visibleLines: window(lines, offset: page * lineCount))
        }
        if elapsedTicks < startPauseTicks + scrollTicks + endPauseTicks {
            return ReplyPlayback(finished: false, lineOffset: maxPage * lineCount, visibleLines: window(lines, offset: maxPage * lineCount))
        }
        return ReplyPlayback(finished: true, lineOffset: maxPage * lineCount, visibleLines: [])
    }

    public static func jumpOffset(tick: Int) -> Int {
        guard tick > 0 && tick <= jumpDurationTicks else { return 0 }
        switch tick {
        case 1, 2: return -1
        case 3, 4, 5: return -2
        case 6, 7: return -1
        default: return 0
        }
    }

    public static func jumpFaceOriginY(tick: Int) -> Int {
        restOriginY + jumpOffset(tick: tick)
    }

    public static func floatOffset(tick: Int, status: DeviceStatus, reduceMotion: Bool) -> Int {
        guard !reduceMotion, status != .sleeping else { return 0 }
        switch (tick / 10) % 4 {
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
        let originY = faceOriginY(
            jumpTick: input.jumpTick,
            tick: input.tick,
            status: input.status,
            reduceMotion: input.reduceMotion
        )
        PixelFace.draw(
            expression: expression,
            tick: input.tick,
            on: &frame,
            originX: faceOriginX,
            originY: originY
        )
        drawIdleEffects(input, originX: faceOriginX, originY: originY, on: &frame)
    }

    private static func drawNotificationLayout(_ input: SimulatorInput, on frame: inout PixelFrame) {
        let expression = PixelFace.expression(for: input.status, override: input.faceOverride)
        let originY = faceOriginY(
            jumpTick: input.jumpTick,
            tick: input.tick,
            status: input.status,
            reduceMotion: input.reduceMotion
        )
        PixelFace.draw(
            expression: expression,
            tick: input.tick,
            on: &frame,
            originX: notificationOriginX,
            originY: originY
        )
        let label = NotificationCopy.panelLabel(count: input.unreadCount)
        let available = PixelFrame.width - notificationTextOriginX - textInset
        let spacing = PixelFontCompact.spacing(for: label, in: available)
        let width = PixelFontCompact.textWidth(label, spacing: spacing)
        let x = notificationTextOriginX + max(0, (available - width) / 2)
        PixelFontCompact.draw(
            label,
            on: &frame,
            x: x,
            y: 5,
            color: .amber,
            spacing: spacing,
            clipMinX: notificationTextOriginX,
            clipMaxX: PixelFrame.width - 1 - textInset
        )
    }

    private static func drawIdleEffects(_ input: SimulatorInput, originX: Int, originY: Int, on frame: inout PixelFrame) {
        guard !input.reduceMotion, input.status != .sleeping else { return }
        let phase = input.tick % 16
        if input.status == .idle || input.status == .listening || input.unreadCount > 0 {
            let noteX = originX + PixelFace.spriteWidth + 1
            let noteY = originY + 2 + (phase < 8 ? 0 : 1)
            if noteX < PixelFrame.width - 1 {
                frame.set(noteX, noteY, .headphone)
                frame.set(noteX, noteY + 1, .headphoneBand)
            }
        }
        if input.status == .idle && input.unreadCount == 0 {
            let puffX = originX - 2
            let puffY = originY + 8 - (phase / 4)
            if puffX >= 0, puffY >= 0, puffY < PixelFrame.height {
                frame.set(puffX, puffY, .cloudShade)
            }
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
