import Foundation

/// Proportional 5-row pixel font. W and M are wider than I.
public enum PixelFontCompact: Sendable {
    public static let glyphHeight = 5
    public static let defaultSpacing = 1

    public static func glyph(for character: Character) -> [String] {
        let key = String(character).uppercased().first ?? " "
        return table[key] ?? table[" "]!
    }

    public static func glyphWidth(for character: Character) -> Int {
        glyph(for: character).first?.count ?? 1
    }

    public static func textWidth(_ text: String, spacing: Int = defaultSpacing) -> Int {
        guard !text.isEmpty else { return 0 }
        let glyphs = text.map { glyphWidth(for: $0) }.reduce(0, +)
        return glyphs + max(0, text.count - 1) * max(0, spacing)
    }

    /// Use wider gaps when the line is short enough to spread across the panel.
    public static func spacing(for text: String, in width: Int) -> Int {
        guard text.count > 1 else { return defaultSpacing }
        for spacing in [3, 2, 1] {
            if textWidth(text, spacing: spacing) <= width {
                return spacing
            }
        }
        return 1
    }

    public static func charsThatFit(in width: Int) -> Int {
        max(1, width / 4)
    }

    public static func draw(
        _ text: String,
        on frame: inout PixelFrame,
        x originX: Int,
        y originY: Int,
        color: PixelRGB,
        spacing: Int = defaultSpacing,
        clipMinX: Int = 0,
        clipMaxX: Int = PixelFrame.width - 1
    ) {
        var x = originX
        for character in text {
            let rows = glyph(for: character)
            drawGlyph(rows, on: &frame, x: x, y: originY, color: color, clipMinX: clipMinX, clipMaxX: clipMaxX)
            x += (rows.first?.count ?? 1) + max(0, spacing)
        }
    }

    private static func drawGlyph(
        _ rows: [String],
        on frame: inout PixelFrame,
        x: Int,
        y: Int,
        color: PixelRGB,
        clipMinX: Int,
        clipMaxX: Int
    ) {
        for (rowIndex, row) in rows.enumerated() {
            for (column, bit) in row.enumerated() where bit == "#" {
                let px = x + column
                if px >= clipMinX && px <= clipMaxX {
                    frame.set(px, y + rowIndex, color)
                }
            }
        }
    }

    private static let table: [Character: [String]] = [
        " ": ["..", "..", "..", "..", ".."],
        "A": [".#.", "#.#", "###", "#.#", "#.#"],
        "B": ["##.", "#.#", "##.", "#.#", "##."],
        "C": [".##", "#..", "#..", "#..", ".##"],
        "D": ["##.", "#.#", "#.#", "#.#", "##."],
        "E": ["###", "#..", "##.", "#..", "###"],
        "F": ["###", "#..", "##.", "#..", "#.."],
        "G": [".##", "#..", "#.#", "#.#", ".##"],
        "H": ["#.#", "#.#", "###", "#.#", "#.#"],
        "I": ["###", ".#.", ".#.", ".#.", "###"],
        "J": ["..#", "..#", "..#", "#.#", ".#."],
        "K": ["#.#", "#.#", "##.", "#.#", "#.#"],
        "L": ["#..", "#..", "#..", "#..", "###"],
        "M": ["#...#", "##.##", "#.#.#", "#...#", "#...#"],
        "N": ["#..#", "##.#", "#.##", "#..#", "#..#"],
        "O": [".#.", "#.#", "#.#", "#.#", ".#."],
        "P": ["##.", "#.#", "##.", "#..", "#.."],
        "Q": [".#.", "#.#", "#.#", ".#.", "..#"],
        "R": ["##.", "#.#", "##.", "#.#", "#.#"],
        "S": [".##", "#..", ".#.", "..#", "##."],
        "T": ["###", ".#.", ".#.", ".#.", ".#."],
        "U": ["#.#", "#.#", "#.#", "#.#", "###"],
        "V": ["#.#", "#.#", "#.#", "#.#", ".#."],
        "W": ["#...#", "#...#", "#.#.#", "##.##", ".#.#."],
        "X": ["#.#", "#.#", ".#.", "#.#", "#.#"],
        "Y": ["#.#", "#.#", ".#.", ".#.", ".#."],
        "Z": ["###", "..#", ".#.", "#..", "###"],
        "0": ["###", "#.#", "#.#", "#.#", "###"],
        "1": [".#.", "##.", ".#.", ".#.", "###"],
        "2": ["##.", "..#", ".#.", "#..", "###"],
        "3": ["##.", "..#", ".#.", "..#", "##."],
        "4": ["#.#", "#.#", "###", "..#", "..#"],
        "5": ["###", "#..", "##.", "..#", "##."],
        "6": [".##", "#..", "###", "#.#", "###"],
        "7": ["###", "..#", ".#.", ".#.", ".#."],
        "8": ["###", "#.#", "###", "#.#", "###"],
        "9": ["###", "#.#", "###", "..#", "##."],
        ".": [".", ".", ".", ".", "#"],
        ",": [".", ".", ".", "#", "#"],
        ":": [".", "#", ".", "#", "."],
        "!": ["#", "#", "#", ".", "#"],
        "?": ["##.", "..#", ".#.", "...", ".#."],
        "-": ["...", "...", "###", "...", "..."],
        "/": ["..#", "..#", ".#.", "#..", "#.."],
        "'": ["#", "#", ".", ".", "."],
        "+": ["...", ".#.", "###", ".#.", "..."],
        "#": ["#.#", "###", "#.#", "###", "#.#"],
    ]
}
