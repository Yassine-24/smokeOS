import Foundation

enum HubRenderer: Sendable {
    static func draw(_ app: AwtrixHubApp, shell: AwtrixShell, now: Date, tick: Int, on frame: inout PixelFrame) {
        switch app {
        case .upNext:
            drawUpNext(shell, now: now, tick: tick, on: &frame)
        case .spectrum:
            drawSpectrum(shell, tick: tick, on: &frame)
        case .aquarium:
            drawAquarium(shell, now: now, tick: tick, on: &frame)
        }
    }

    static func drawIcon(_ app: AwtrixHubApp, originX: Int, on frame: inout PixelFrame) {
        switch app {
        case .upNext:
            drawCalendarIcon(originX: originX + 1, originY: 3, on: &frame)
        case .spectrum:
            drawSpectrumIcon(originX: originX + 1, originY: 4, on: &frame)
        case .aquarium:
            drawFishIcon(originX: originX, originY: 5, on: &frame)
        }
    }

    private static func drawUpNext(_ shell: AwtrixShell, now: Date, tick: Int, on frame: inout PixelFrame) {
        let snapshot = shell.hub.upNextSnapshot(now: now, tick: tick)
        let shake = snapshot.shaking ? ((tick % 2 == 0) ? 1 : -1) : 0
        var drop = 0
        if let started = shell.hub.upNextDropAt {
            let progress = now.timeIntervalSince(started) / 0.28
            if progress < 1 {
                drop = Int(((1 - max(0, progress)) * 8).rounded())
            }
        }

        let maybe = snapshot.event.maybe || shell.hub.upNextPreview == .maybe
        let header = maybe ? PixelRGB(120, 122, 130) : snapshot.event.color
        let ink = maybe ? PixelRGB(170, 172, 180) : snapshot.event.color
        let digitColor: PixelRGB
        if maybe {
            digitColor = PixelRGB(168, 170, 178)
        } else if snapshot.phase == .inProgress {
            digitColor = PixelRGB(48, 220, 96)
        } else if snapshot.phase == .imminent {
            digitColor = .amber
        } else {
            digitColor = .white
        }

        let pageX = 1 + shake
        let pageY = 1 - drop
        let pageHeight = 4 + max(1, Int((snapshot.pageFill * 10).rounded()))
        fillRect(x: pageX, y: pageY, w: 14, h: min(14, pageHeight), color: PixelRGB(22, 24, 32), on: &frame)
        fillRect(x: pageX, y: pageY, w: 14, h: 5, color: header, on: &frame)
        drawWeekday(snapshot.event.weekday, x: pageX + 1, y: pageY, color: maybe ? PixelRGB(48, 48, 54) : .white, on: &frame)

        if pageHeight >= 12 {
            if maybe {
                drawBigDigits("?", x: pageX + 4, y: pageY + 6, color: ink, on: &frame)
            } else {
                let day = String(snapshot.event.day)
                let dayX = pageX + (day.count == 1 ? 5 : 2)
                drawBigDigits(day, x: dayX, y: pageY + 6, color: .white, on: &frame)
            }
        }

        let titleColor: PixelRGB = maybe ? PixelRGB(168, 170, 178) : .white
        drawTitle(snapshot.event.title, x: 17, y: 1, width: 34, color: titleColor, tick: tick, on: &frame)

        let value = snapshot.showingCountdown ? snapshot.countdownLabel : snapshot.startLabel
        let digitWidth = bigTextWidth(value)
        let digitX = 17 + max(0, (34 - digitWidth) / 2)
        let rise = riseOffset(tick: tick, showingCountdown: snapshot.showingCountdown)
        drawBigDigits(value, x: digitX, y: 7 + rise, color: digitColor, on: &frame)

        applyShine(tick: tick, on: &frame)

        if let flash = shell.hub.upNextFlashUntil, now < flash {
            drawTiny(shell.hub.upNextPreview.label, x: 36, y: 1, color: .amber, on: &frame)
        } else if snapshot.chiming {
            drawTiny("CHIME", x: 32, y: 1, color: .amber, on: &frame)
        }
    }

    private static func drawAquarium(_ shell: AwtrixShell, now: Date, tick: Int, on frame: inout PixelFrame) {
        let biome = shell.hub.aquariumBiome
        let water: PixelRGB
        let deep: PixelRGB
        let sand: PixelRGB
        switch biome {
        case 1:
            water = PixelRGB(8, 48, 42)
            deep = PixelRGB(4, 28, 36)
            sand = PixelRGB(46, 78, 52)
        case 2:
            water = PixelRGB(10, 24, 48)
            deep = PixelRGB(18, 8, 36)
            sand = PixelRGB(54, 48, 72)
        case 3:
            water = PixelRGB(12, 36, 58)
            deep = PixelRGB(8, 20, 32)
            sand = PixelRGB(72, 62, 40)
        default:
            water = PixelRGB(8, 42, 92)
            deep = PixelRGB(4, 24, 64)
            sand = PixelRGB(196, 154, 64)
        }
        for y in 0..<14 {
            let color = y < 8 ? water : deep
            for x in 0..<PixelFrame.width {
                frame.set(x, y, color)
            }
        }
        for x in 0..<PixelFrame.width {
            frame.set(x, 14, sand)
            frame.set(x, 15, sand)
        }

        let weedColor = biome == 2 ? PixelRGB(40, 220, 180) : PixelRGB(32, 180, 72)
        for (index, base) in [3, 8, 43, 48].enumerated() {
            let sway = ((tick / 3) + index) % 3 - 1
            let height = biome == 1 ? 10 : 6
            for y in (14 - height)..<14 {
                frame.set(base + ((14 - y) % 2 == 0 ? sway : 0), y, weedColor)
                frame.set(base + 1, y, weedColor)
            }
        }

        if biome == 0 {
            for x in [16, 22, 28] {
                frame.set(x, 2, PixelRGB(180, 220, 255))
                frame.set(x + 1, 5, PixelRGB(120, 180, 230))
                frame.set(x + 2, 8, PixelRGB(70, 130, 190))
            }
            frame.set(14, 13, PixelRGB(220, 64, 72))
            frame.set(15, 12, PixelRGB(220, 64, 72))
            frame.set(15, 13, PixelRGB(255, 96, 80))
            frame.set(36, 13, PixelRGB(255, 120, 48))
            frame.set(37, 13, PixelRGB(255, 160, 64))
        }
        if biome == 2 {
            frame.set(26, 3, (tick % 8 < 4) ? PixelRGB(80, 255, 255) : PixelRGB(220, 80, 255))
            frame.set(30, 6, PixelRGB(255, 220, 80))
            frame.set(18, 1, PixelRGB(180, 180, 200))
            frame.set(19, 2, PixelRGB(150, 150, 176))
            frame.set(34, 1, PixelRGB(180, 180, 200))
        }
        if biome == 3 {
            for x in 18..<36 {
                frame.set(x, 12, PixelRGB(92, 64, 40))
                frame.set(x, 13, PixelRGB(72, 48, 32))
            }
            frame.set(20, 11, PixelRGB(120, 80, 48))
            frame.set(33, 10, PixelRGB(120, 80, 48))
            frame.set(26, 8, PixelRGB(120, 80, 48))
            frame.set(26, 9, PixelRGB(120, 80, 48))
            let open = (tick / 20) % 2 == 0
            frame.set(27, open ? 10 : 11, PixelRGB(220, 180, 48))
            frame.set(28, open ? 10 : 11, PixelRGB(220, 180, 48))
        }

        let fishColors: [PixelRGB]
        switch biome {
        case 1:
            fishColors = [PixelRGB(180, 220, 120), PixelRGB(220, 220, 230), PixelRGB(80, 200, 160), PixelRGB(240, 180, 64)]
        case 2:
            fishColors = [PixelRGB(180, 160, 255), PixelRGB(80, 220, 255), PixelRGB(240, 240, 255), PixelRGB(255, 210, 80)]
        case 3:
            fishColors = [PixelRGB(80, 140, 90), PixelRGB(70, 110, 80), PixelRGB(160, 160, 180), PixelRGB(120, 90, 60)]
        default:
            fishColors = [PixelRGB(255, 140, 32), PixelRGB(48, 120, 255), PixelRGB(255, 210, 48), PixelRGB(255, 96, 140)]
        }
        for (index, color) in fishColors.enumerated() {
            let speed = 1 + index % 3
            let travel = (tick * speed + index * 13) % 64
            let facingRight = ((tick / 28) + index) % 2 == 0
            let x = facingRight ? travel - 6 : 54 - travel
            let y = 2 + (index * 3 + tick / 7) % 8
            drawFish(x: x, y: y, color: color, facingRight: facingRight, on: &frame)
        }

        let bubbleY = 13 - (tick % 12)
        frame.set(16, bubbleY, PixelRGB(180, 220, 255))
        frame.set(36, (bubbleY + 5) % 13, PixelRGB(180, 220, 255))

        if let until = shell.hub.aquariumFoodUntil, now < until {
            frame.set(24, 6 + tick % 4, .amber)
            frame.set(27, 8 + tick % 3, .amber)
            frame.set(22, 9, .amber)
        }
    }

    private static func drawSpectrum(_ shell: AwtrixShell, tick: Int, on frame: inout PixelFrame) {
        frame.fill(PixelRGB(4, 6, 10))
        let bars = 16
        for index in 0..<bars {
            let phase = shell.hub.spectrumPlaying ? tick : 0
            let wave = sine((index * 7 + phase * 5) % 64)
            let pulse = sine((index * 3 - phase * 4) % 64)
            var height = 2 + (wave + pulse) / 28
            if shell.hub.spectrumStyle == 1 {
                height = 2 + abs(index - 8) / 2 + wave / 40
            } else if shell.hub.spectrumStyle == 2 {
                height = 3 + (index % 4) + pulse / 36
            }
            height = max(1, min(13, height))
            let x = 2 + index * 3
            for y in 0..<height {
                let row = 14 - y
                frame.set(x, row, spectrumColor(y))
                frame.set(x + 1, row, spectrumColor(y))
            }
        }
        drawTiny(shell.hub.spectrumPlaying ? "SIM" : "HOLD", x: 1, y: 0, color: PixelRGB(90, 96, 110), on: &frame)
    }

    private static func drawCalendarIcon(originX: Int, originY: Int, on frame: inout PixelFrame) {
        fillRect(x: originX, y: originY, w: 10, h: 10, color: PixelRGB(36, 40, 52), on: &frame)
        fillRect(x: originX, y: originY, w: 10, h: 3, color: PixelRGB(51, 182, 121), on: &frame)
        frame.set(originX + 2, originY + 5, .white)
        frame.set(originX + 3, originY + 5, .white)
        frame.set(originX + 2, originY + 6, .white)
        frame.set(originX + 3, originY + 7, .white)
        frame.set(originX + 2, originY + 8, .white)
        frame.set(originX + 3, originY + 8, .white)
        frame.set(originX + 6, originY + 5, .white)
        frame.set(originX + 6, originY + 6, .white)
        frame.set(originX + 6, originY + 7, .white)
        frame.set(originX + 6, originY + 8, .white)
    }

    private static func drawFishIcon(originX: Int, originY: Int, on frame: inout PixelFrame) {
        drawFish(x: originX + 1, y: originY, color: PixelRGB(255, 150, 40), facingRight: true, on: &frame)
        frame.set(originX + 2, originY + 4, PixelRGB(32, 120, 200))
        frame.set(originX + 8, originY + 5, PixelRGB(32, 120, 200))
    }

    private static func drawSpectrumIcon(originX: Int, originY: Int, on frame: inout PixelFrame) {
        let heights = [3, 6, 9, 5, 8, 4]
        for (index, height) in heights.enumerated() {
            for y in 0..<height {
                frame.set(originX + index, originY + 9 - y, spectrumColor(y))
            }
        }
    }

    private static func drawFish(x: Int, y: Int, color: PixelRGB, facingRight: Bool, on frame: inout PixelFrame) {
        let body = facingRight
            ? [(1, 1), (2, 0), (2, 1), (2, 2), (3, 0), (3, 1), (3, 2), (4, 0), (4, 1), (4, 2), (5, 1), (0, 0), (0, 2)]
            : [(4, 1), (3, 0), (3, 1), (3, 2), (2, 0), (2, 1), (2, 2), (1, 0), (1, 1), (1, 2), (0, 1), (5, 0), (5, 2)]
        for (dx, dy) in body {
            frame.set(x + dx, y + dy, color)
        }
        frame.set(x + (facingRight ? 4 : 1), y + 1, .white)
    }

    private static func drawWeekday(_ text: String, x: Int, y: Int, color: PixelRGB, on frame: inout PixelFrame) {
        var cursor = x
        for character in text {
            let rows = weekdayGlyph(character)
            for (row, bits) in rows.enumerated() {
                for (column, bit) in bits.enumerated() where bit == "#" {
                    frame.set(cursor + column, y + row, color)
                }
            }
            cursor += 4
        }
    }

    private static func weekdayGlyph(_ character: Character) -> [String] {
        switch character {
        case "S": return ["###", "#..", "###", "..#", "###"]
        case "A": return [".#.", "#.#", "###", "#.#", "#.#"]
        case "T": return ["###", ".#.", ".#.", ".#.", ".#."]
        case "M": return ["#.#", "###", "#.#", "#.#", "#.#"]
        case "W": return ["#.#", "#.#", "#.#", "###", "#.#"]
        case "F": return ["###", "#..", "##.", "#..", "#.."]
        case "U": return ["#.#", "#.#", "#.#", "#.#", "###"]
        case "N": return ["#.#", "###", "###", "#.#", "#.#"]
        case "O": return ["###", "#.#", "#.#", "#.#", "###"]
        case "H": return ["#.#", "#.#", "###", "#.#", "#.#"]
        case "E": return ["###", "#..", "##.", "#..", "###"]
        default: return ["...", "...", "...", "...", "..."]
        }
    }

    private static func drawTitle(_ text: String, x: Int, y: Int, width: Int, color: PixelRGB, tick: Int, on frame: inout PixelFrame) {
        let cleaned = SimulatorRenderer.sanitize(text)
        let textWidth = PixelFontCompact.textWidth(cleaned, spacing: 1)
        if textWidth <= width {
            PixelFontCompact.draw(cleaned, on: &frame, x: x, y: y, color: color, spacing: 1, clipMinX: x, clipMaxX: x + width - 1)
            return
        }
        let span = textWidth + 8
        let offset = tick % span
        PixelFontCompact.draw(cleaned, on: &frame, x: x - offset, y: y, color: color, spacing: 1, clipMinX: x, clipMaxX: x + width - 1)
        PixelFontCompact.draw(cleaned, on: &frame, x: x - offset + span, y: y, color: color, spacing: 1, clipMinX: x, clipMaxX: x + width - 1)
    }

    private static func drawTiny(_ text: String, x: Int, y: Int, color: PixelRGB, on frame: inout PixelFrame) {
        PixelFontCompact.draw(text, on: &frame, x: x, y: y, color: color, spacing: 1)
    }

    private static func drawBigDigits(_ text: String, x: Int, y: Int, color: PixelRGB, on frame: inout PixelFrame) {
        var cursor = x
        for character in text {
            let glyph = bigGlyph(character)
            for (row, bits) in glyph.enumerated() {
                for column in 0..<bits.count where bits[bits.index(bits.startIndex, offsetBy: column)] == "#" {
                    frame.set(cursor + column, y + row, color)
                }
            }
            cursor += (glyph.first?.count ?? 3) + 1
        }
    }

    private static func bigTextWidth(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        let widths = text.map { bigGlyph($0).first?.count ?? 3 }
        return widths.reduce(0, +) + max(0, text.count - 1)
    }

    private static func bigGlyph(_ character: Character) -> [String] {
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
        case "m", "M": return ["#...#", "##.##", "#.#.#", "#...#", "#...#", "#...#", "#...#"]
        case "h", "H": return ["#...#", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"]
        case "?": return [".###.", "#...#", "....#", "..##.", "..#..", ".....", "..#.."]
        default: return ["...", "...", "...", "...", "...", "...", "..."]
        }
    }

    private static func riseOffset(tick: Int, showingCountdown: Bool) -> Int {
        let phase = tick % 33
        guard phase < 4 else { return 0 }
        _ = showingCountdown
        return 3 - phase
    }

    private static func applyShine(tick: Int, on frame: inout PixelFrame) {
        let sweep = (tick % 40) - 8
        for y in 0..<PixelFrame.height {
            let x = sweep + y
            guard x >= 0, x < PixelFrame.width else { continue }
            let pixel = frame[x, y]
            guard Int(pixel.r) + Int(pixel.g) + Int(pixel.b) > 180 else { continue }
            frame.set(x, y, PixelRGB(
                UInt8(min(255, Int(pixel.r) + 36)),
                UInt8(min(255, Int(pixel.g) + 36)),
                UInt8(min(255, Int(pixel.b) + 36))
            ))
        }
    }

    private static func fillRect(x: Int, y: Int, w: Int, h: Int, color: PixelRGB, on frame: inout PixelFrame) {
        for yy in y..<(y + h) {
            for xx in x..<(x + w) {
                frame.set(xx, yy, color)
            }
        }
    }

    private static func sine(_ step: Int) -> Int {
        let table = [0, 24, 48, 70, 90, 106, 117, 125, 127, 125, 117, 106, 90, 70, 48, 24, 0, -24, -48, -70, -90, -106, -117, -125, -127, -125, -117, -106, -90, -70, -48, -24]
        let index = ((step % 32) + 32) % 32
        return table[index] + 128
    }

    private static func spectrumColor(_ height: Int) -> PixelRGB {
        if height > 10 { return PixelRGB(255, 48, 48) }
        if height > 7 { return PixelRGB(255, 196, 32) }
        return PixelRGB(48, 220, 72)
    }
}
