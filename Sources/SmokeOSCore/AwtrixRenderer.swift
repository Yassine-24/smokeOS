import Foundation

public enum AwtrixRenderer: Sendable {
    public static func render(
        shell: AwtrixShell,
        now: Date = Date(),
        tick: Int = 0,
        calendar: Calendar = .current
    ) -> PixelFrame {
        var frame = PixelFrame()
        if shell.displayOff {
            return frame
        }

        switch shell.screen {
        case .rotation(.clock):
            if shell.clockFace == 2 {
                drawStatus(on: &frame)
            } else if shell.clockFace == 1 {
                drawBigClock(now: now, calendar: calendar, on: &frame)
            } else {
                drawClock(now: now, calendar: calendar, on: &frame)
            }
        case .rotation(.status):
            drawStatus(on: &frame)
        case .menu:
            drawSwitcher(shell, now: now, tick: tick, on: &frame)
        case .onDemand(.busy):
            drawBusy(shell, now: now, on: &frame)
        case .onDemand(.timer):
            drawTimer(shell, now: now, on: &frame)
        case .onDemand(.smokeOS):
            break
        case .onDemand(.hub(let app)):
            HubRenderer.draw(app, shell: shell, now: now, tick: tick, on: &frame)
        }

        if let text = shell.notificationText, !text.isEmpty {
            drawBanner(text, color: .amber, on: &frame)
        } else if let text = shell.answerText, !text.isEmpty {
            drawBanner(text, color: .green, on: &frame)
        }

        if let level = shell.levelText, !shell.switcherOpen {
            drawLevel(level, on: &frame)
        }

        return SimulatorRenderer.applyBrightness(frame, brightness: UInt8(clamping: shell.brightness))
    }

    public static func clockLabel(now: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: now)
        let minute = calendar.component(.minute, from: now)
        return String(format: "%d:%02d", hour, minute)
    }

    public static func dateLabel(now: Date, calendar: Calendar = .current) -> String {
        let weekday = calendar.component(.weekday, from: now)
        let day = calendar.component(.day, from: now)
        let names = ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"]
        let name = names[max(0, min(6, weekday - 1))]
        return "\(name) \(day)"
    }

    private static func drawClock(now: Date, calendar: Calendar, on frame: inout PixelFrame) {
        drawCentered(clockLabel(now: now, calendar: calendar), y: 2, color: .white, on: &frame)
        drawCentered(dateLabel(now: now, calendar: calendar), y: 9, color: .amber, on: &frame)
    }

    private static func drawBigClock(now: Date, calendar: Calendar, on frame: inout PixelFrame) {
        drawCentered(clockLabel(now: now, calendar: calendar), y: 5, color: .white, on: &frame)
    }

    private static func drawStatus(on frame: inout PixelFrame) {
        for x in 1...8 {
            frame.set(x, 2, .green)
            frame.set(x, 3, .green)
        }
        frame.set(9, 2, .green)
        frame.set(9, 3, .green)
        drawText("100", x: 12, y: 1, color: .green, on: &frame)

        let bars = [2, 4, 6, 8]
        for (index, height) in bars.enumerated() {
            let x = 40 + index * 3
            for y in 0..<height {
                frame.set(x, 8 - y, .cyan)
                frame.set(x + 1, 8 - y, .cyan)
            }
        }
        drawCentered("SIM", y: 10, color: .white, on: &frame)
    }

    private static func drawSwitcher(_ shell: AwtrixShell, now: Date, tick: Int, on frame: inout PixelFrame) {
        let progress = shell.menuSlideProgress(now: now)
        if let from = shell.menuSlideFrom, progress < 1 {
            let travel = Int((progress * Double(PixelFrame.width)).rounded())
            let outgoing = shell.switcherEntries[min(max(0, from), shell.switcherEntries.count - 1)]
            drawSwitcherCard(
                outgoing,
                shell: shell,
                now: now,
                tick: tick,
                originX: -shell.menuSlideDirection * travel,
                on: &frame
            )
            drawSwitcherCard(
                shell.selectedSwitcherApp,
                shell: shell,
                now: now,
                tick: tick,
                originX: shell.menuSlideDirection * (PixelFrame.width - travel),
                on: &frame
            )
        } else {
            drawSwitcherCard(shell.selectedSwitcherApp, shell: shell, now: now, tick: tick, originX: 0, on: &frame)
        }
    }

    private static func drawSwitcherCard(
        _ app: AwtrixSwitcherApp,
        shell: AwtrixShell,
        now: Date,
        tick: Int,
        originX: Int,
        on frame: inout PixelFrame
    ) {
        drawIcon(app, shell: shell, tick: tick, originX: originX + 2, on: &frame)
        let indicator = shell.switcherIndicator(for: app, now: now)
        let nameY = indicator.isEmpty ? 5 : 2
        let labelX = app == .smokeOS ? PixelFace.spriteWidth + 3 : 18
        drawSpread(app.title, x: originX + labelX, width: 50 - labelX, y: nameY, color: .white, on: &frame)
        if !indicator.isEmpty {
            drawSpread(indicator, x: originX + labelX, width: 50 - labelX, y: 9, color: .amber, on: &frame)
        }
    }

    private static func drawIcon(
        _ app: AwtrixSwitcherApp,
        shell: AwtrixShell,
        tick: Int,
        originX: Int,
        on frame: inout PixelFrame
    ) {
        switch app {
        case .smokeOS:
            PixelFace.draw(expression: .neutral, tick: tick, on: &frame, originX: originX, originY: SimulatorRenderer.restOriginY, blink: false)
        case .clock:
            drawClockIcon(originX: originX + 1, originY: 3, on: &frame)
        case .status:
            drawStatusIcon(originX: originX + 1, originY: 3, on: &frame)
        case .busy:
            drawBusyIcon(busy: shell.busy, originX: originX + 2, originY: 3, on: &frame)
        case .timer:
            drawTimerIcon(originX: originX + 2, originY: 2, on: &frame)
        case .upNext:
            HubRenderer.drawIcon(.upNext, originX: originX, on: &frame)
        case .spectrum:
            HubRenderer.drawIcon(.spectrum, originX: originX, on: &frame)
        case .aquarium:
            HubRenderer.drawIcon(.aquarium, originX: originX, on: &frame)
        }
    }

    private static func drawClockIcon(originX: Int, originY: Int, on frame: inout PixelFrame) {
        let ring = [
            (3, 0), (4, 0), (5, 0), (6, 0),
            (1, 1), (2, 1), (7, 1), (8, 1),
            (0, 2), (9, 2), (0, 3), (9, 3),
            (0, 4), (9, 4), (0, 5), (9, 5),
            (0, 6), (9, 6), (0, 7), (9, 7),
            (1, 8), (2, 8), (7, 8), (8, 8),
            (3, 9), (4, 9), (5, 9), (6, 9)
        ]
        for (x, y) in ring {
            frame.set(originX + x, originY + y, .cyan)
        }
        frame.set(originX + 4, originY + 4, .white)
        frame.set(originX + 5, originY + 4, .white)
        frame.set(originX + 5, originY + 3, .white)
        frame.set(originX + 5, originY + 2, .amber)
        frame.set(originX + 6, originY + 4, .amber)
        frame.set(originX + 7, originY + 4, .amber)
    }

    private static func drawStatusIcon(originX: Int, originY: Int, on frame: inout PixelFrame) {
        for x in 0...7 {
            frame.set(originX + x, originY + 1, .green)
            frame.set(originX + x, originY + 2, .green)
        }
        frame.set(originX + 8, originY + 1, .green)
        frame.set(originX + 8, originY + 2, .green)
        let heights = [2, 4, 6, 8]
        for (index, height) in heights.enumerated() {
            let x = originX + index * 2
            for y in 0..<height {
                frame.set(x, originY + 9 - y, .cyan)
            }
        }
    }

    private static func drawBusyIcon(busy: Bool, originX: Int, originY: Int, on frame: inout PixelFrame) {
        let color: PixelRGB = busy ? .red : .green
        for y in 0..<10 {
            for x in 0..<10 {
                let edge = x == 0 || y == 0 || x == 9 || y == 9
                if edge || busy {
                    frame.set(originX + x, originY + y, color)
                }
            }
        }
    }

    private static func drawTimerIcon(originX: Int, originY: Int, on frame: inout PixelFrame) {
        for x in 0..<9 {
            frame.set(originX + x, originY, .amber)
            frame.set(originX + x, originY + 11, .amber)
        }
        for y in 1...10 {
            let inset = min(y, 11 - y)
            frame.set(originX + inset, originY + y, .white)
            frame.set(originX + 8 - inset, originY + y, .white)
        }
        frame.set(originX + 4, originY + 5, .cyan)
        frame.set(originX + 4, originY + 6, .cyan)
        frame.set(originX + 3, originY + 8, .amber)
        frame.set(originX + 4, originY + 8, .amber)
        frame.set(originX + 5, originY + 8, .amber)
    }

    private static func drawBusy(_ shell: AwtrixShell, now: Date, on frame: inout PixelFrame) {
        let clock = shell.busyClock
        switch clock.phase {
        case .ready:
            drawBusyReady(clock.interval, on: &frame)
        case .running, .paused:
            drawBusyCountdown(clock, now: now, on: &frame)
            if clock.phase == .running, clock.wipeProgress(now: now) < 1 {
                applyBusyWipe(progress: clock.wipeProgress(now: now), color: busyAccent(clock.interval), on: &frame)
            }
        case .completing:
            drawBusyComplete(clock.completedInterval ?? clock.interval, progress: clock.wipeProgress(now: now), on: &frame)
        }
    }

    private static func drawBusyReady(_ interval: BusyInterval, on frame: inout PixelFrame) {
        let gray = PixelRGB(118, 122, 132)
        drawRoundedOutline(x: 1, y: 2, w: 23, h: 12, color: gray, on: &frame)
        drawText(interval.label, x: interval == .work ? 5 : 5, y: 5, color: gray, on: &frame)
        drawPlay(x: 27, y: 5, color: .green, on: &frame)
        drawText("START", x: 32, y: 5, color: .green, on: &frame)
    }

    private static func drawBusyCountdown(_ clock: BusyClock, now: Date, on frame: inout PixelFrame) {
        let accent = busyAccent(clock.interval)
        let panel = clock.interval == .work ? PixelRGB(196, 28, 40) : PixelRGB(8, 52, 28)
        let label = clock.interval == .work ? PixelRGB.white : accent
        fillRounded(x: 1, y: 1, w: 23, h: 13, color: panel, on: &frame)
        drawText(clock.interval.label, x: 5, y: 5, color: label, on: &frame)
        drawBusyDigits(clock.timeLabel(now: now), x: 26, y: 2, color: clock.interval == .work ? .white : accent, on: &frame)
        let caption = clock.phase == .paused ? "PAUSE" : "LEFT"
        drawText(caption, x: 32, y: 10, color: clock.interval == .work ? PixelRGB(255, 210, 210) : accent, on: &frame)
        drawBusyProgress(clock.progress(now: now), color: accent, on: &frame)
    }

    private static func drawBusyComplete(_ interval: BusyInterval, progress: Double, on frame: inout PixelFrame) {
        let fill = interval == .work ? PixelRGB(196, 28, 40) : PixelRGB(16, 128, 56)
        let reveal = max(1, Int((progress * Double(PixelFrame.width)).rounded()))
        for y in 0..<PixelFrame.height {
            for x in 0..<reveal {
                frame.set(x, y, fill)
            }
        }
        if progress > 0.35 {
            drawCheck(x: 5, y: 3, color: .white, on: &frame)
        }
        if progress > 0.7 {
            drawText(interval.label, x: 22, y: 5, color: .white, on: &frame)
        }
    }

    private static func applyBusyWipe(progress: Double, color: PixelRGB, on frame: inout PixelFrame) {
        let edge = Int((progress * Double(PixelFrame.width)).rounded())
        for y in 0..<PixelFrame.height {
            frame.set(min(PixelFrame.width - 1, edge), y, color)
        }
    }

    private static func drawBusyProgress(_ progress: Double, color: PixelRGB, on frame: inout PixelFrame) {
        let lit = Int((progress * 13).rounded())
        for index in 0..<13 {
            let x = index * 4
            let on = index < lit
            let pixel = on ? color : PixelRGB(42, 44, 52)
            frame.set(x, 15, pixel)
            frame.set(x + 1, 15, pixel)
            frame.set(x + 2, 15, pixel)
        }
    }

    private static func busyAccent(_ interval: BusyInterval) -> PixelRGB {
        interval == .work ? PixelRGB(232, 48, 56) : PixelRGB(48, 220, 96)
    }

    private static func drawRoundedOutline(x: Int, y: Int, w: Int, h: Int, color: PixelRGB, on frame: inout PixelFrame) {
        for column in (x + 1)..<(x + w - 1) {
            frame.set(column, y, color)
            frame.set(column, y + h - 1, color)
        }
        for row in (y + 1)..<(y + h - 1) {
            frame.set(x, row, color)
            frame.set(x + w - 1, row, color)
        }
    }

    private static func fillRounded(x: Int, y: Int, w: Int, h: Int, color: PixelRGB, on frame: inout PixelFrame) {
        for row in 0..<h {
            for column in 0..<w {
                let corner = (row == 0 || row == h - 1) && (column == 0 || column == w - 1)
                if !corner {
                    frame.set(x + column, y + row, color)
                }
            }
        }
    }

    private static func drawPlay(x: Int, y: Int, color: PixelRGB, on frame: inout PixelFrame) {
        let rows = [1, 2, 3, 4, 3, 2, 1]
        for (row, width) in rows.enumerated() {
            for column in 0..<width {
                frame.set(x + column, y + row, color)
            }
        }
    }

    private static func drawCheck(x: Int, y: Int, color: PixelRGB, on frame: inout PixelFrame) {
        let rows = [
            "........##",
            ".......##.",
            "......##..",
            "#....##...",
            "##..##....",
            ".####.....",
            "..##......"
        ]
        for (row, bits) in rows.enumerated() {
            for (column, bit) in bits.enumerated() where bit == "#" {
                frame.set(x + column, y + row, color)
            }
        }
    }

    private static func drawBusyDigits(_ text: String, x: Int, y: Int, color: PixelRGB, on frame: inout PixelFrame) {
        var cursor = x
        for character in text {
            let glyph = busyDigit(character)
            for (row, bits) in glyph.enumerated() {
                for column in 0..<bits.count where bits[bits.index(bits.startIndex, offsetBy: column)] == "#" {
                    frame.set(cursor + column, y + row, color)
                }
            }
            cursor += (glyph.first?.count ?? 3) + 1
        }
    }

    private static func busyDigit(_ character: Character) -> [String] {
        switch character {
        case "0": return [".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."]
        case "1": return ["..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."]
        case "2": return [".###.", "#...#", "....#", "..##.", ".#...", "#....", "#####"]
        case "3": return [".###.", "#...#", "....#", "..##.", "....#", "#...#", ".###."]
        case "4": return ["#...#", "#...#", "#...#", "#####", "....#", "....#", "....#"]
        case "5": return ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."]
        case "6": return [".###.", "#....", "#....", "####.", "#...#", "#...#", ".###."]
        case "7": return ["#####", "....#", "...#.", "..#..", ".#...", ".#...", ".#..."]
        case "8": return [".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."]
        case "9": return [".###.", "#...#", "#...#", ".####", "....#", "....#", ".###."]
        case ":": return [".", "#", ".", ".", ".", "#", "."]
        default: return ["...", "...", "...", "...", "...", "...", "..."]
        }
    }

    private static func drawTimer(_ shell: AwtrixShell, now: Date, on frame: inout PixelFrame) {
        let state = shell.timerStateLabel(now: now)
        let color: PixelRGB = state == "DONE" ? .green : (state == "RUN" ? .cyan : .white)
        drawCentered(shell.timerLabel(now: now), y: 2, color: color, on: &frame)
        drawCentered(state, y: 9, color: .amber, on: &frame)
    }

    private static func drawBanner(_ text: String, color: PixelRGB, on frame: inout PixelFrame) {
        frame.fill(.off)
        let layout = SimulatorRenderer.layout(for: text)
        let lines = Array(layout.lines.prefix(2))
        let visible = lines.count == 1 ? [lines[0], ""] : lines
        let ys = visible[1].isEmpty ? [5, 9] : [2, 9]
        for (index, line) in visible.enumerated() where !line.isEmpty {
            drawCentered(line, y: ys[index], color: color, on: &frame)
        }
    }

    private static func drawLevel(_ text: String, on frame: inout PixelFrame) {
        for x in 0..<PixelFrame.width {
            frame.set(x, 14, .off)
            frame.set(x, 15, .off)
        }
        drawCentered(text, y: 10, color: .cyan, on: &frame)
    }

    private static func drawCentered(_ text: String, y: Int, color: PixelRGB, on frame: inout PixelFrame) {
        drawSpread(text, x: SimulatorRenderer.textInset, width: SimulatorRenderer.textWidth, y: y, color: color, on: &frame)
    }

    private static func drawSpread(
        _ text: String,
        x originX: Int,
        width: Int,
        y: Int,
        color: PixelRGB,
        on frame: inout PixelFrame
    ) {
        let cleaned = SimulatorRenderer.sanitize(text)
        let spacing = PixelFontCompact.spacing(for: cleaned, in: width)
        let textWidth = PixelFontCompact.textWidth(cleaned, spacing: spacing)
        let x = originX + max(0, (width - textWidth) / 2)
        PixelFontCompact.draw(
            cleaned,
            on: &frame,
            x: x,
            y: y,
            color: color,
            spacing: spacing,
            clipMinX: max(0, originX),
            clipMaxX: min(PixelFrame.width - 1, originX + width - 1)
        )
    }

    private static func drawText(_ text: String, x: Int, y: Int, color: PixelRGB, on frame: inout PixelFrame) {
        PixelFontCompact.draw(text, on: &frame, x: x, y: y, color: color)
    }

}
