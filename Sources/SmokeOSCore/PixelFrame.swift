import Foundation

public struct PixelRGB: Equatable, Hashable, Sendable {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8

    public init(_ r: UInt8, _ g: UInt8, _ b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }

    public static let off = PixelRGB(0, 0, 0)
    public static let white = PixelRGB(255, 255, 255)
    public static let amber = PixelRGB(255, 176, 32)
    public static let cyan = PixelRGB(48, 220, 255)
    public static let green = PixelRGB(64, 220, 96)
    public static let red = PixelRGB(255, 64, 64)
    public static let blue = PixelRGB(64, 128, 255)
    public static let dim = PixelRGB(24, 24, 28)
    public static let face = PixelRGB(255, 214, 96)
    public static let eye = PixelRGB(20, 16, 8)
    public static let mouth = PixelRGB(180, 64, 48)
    // The Berry script and the preview share the same six sprite colors.
    public static let cloud = PixelRGB(238, 241, 255)
    public static let cloudShade = PixelRGB(187, 199, 231)
    public static let headphone = PixelRGB(255, 145, 113)
    public static let headphoneBand = PixelRGB(249, 132, 99)
    public static let headphoneShade = PixelRGB(217, 94, 70)
    public static let eyeHighlight = PixelRGB.white
    public static let smokeEye = PixelRGB(18, 18, 27)
    public static let eyeCorner = PixelRGB(86, 85, 104)

    public var isLit: Bool { r > 0 || g > 0 || b > 0 }
}

public struct PixelFrame: Equatable, Sendable {
    public static let width = SmokeConfig.displayWidth
    public static let height = SmokeConfig.displayHeight

    public private(set) var pixels: [PixelRGB]

    public init(fill: PixelRGB = .off) {
        pixels = Array(repeating: fill, count: Self.width * Self.height)
    }

    public subscript(x: Int, y: Int) -> PixelRGB {
        get {
            guard isInside(x, y) else { return .off }
            return pixels[y * Self.width + x]
        }
        set {
            guard isInside(x, y) else { return }
            pixels[y * Self.width + x] = newValue
        }
    }

    public mutating func fill(_ color: PixelRGB) {
        pixels = Array(repeating: color, count: Self.width * Self.height)
    }

    public mutating func set(_ x: Int, _ y: Int, _ color: PixelRGB) {
        self[x, y] = color
    }

    mutating func fillRect(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ color: PixelRGB) {
        for dy in 0..<height {
            for dx in 0..<width { self[x + dx, y + dy] = color }
        }
    }

    public func litCount() -> Int {
        pixels.filter(\.isLit).count
    }

    public func checksum() -> UInt64 {
        var hash: UInt64 = 1469598103934665603
        for pixel in pixels {
            hash ^= UInt64(pixel.r)
            hash = hash &* 1099511628211
            hash ^= UInt64(pixel.g)
            hash = hash &* 1099511628211
            hash ^= UInt64(pixel.b)
            hash = hash &* 1099511628211
        }
        return hash
    }

    public func asciiPreview() -> String {
        var lines: [String] = []
        for y in 0..<Self.height {
            var line = ""
            for x in 0..<Self.width {
                line.append(self[x, y].isLit ? "#" : ".")
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    private func isInside(_ x: Int, _ y: Int) -> Bool {
        x >= 0 && y >= 0 && x < Self.width && y < Self.height
    }
}
