import AppKit
import SwiftUI

/// Load artwork once instead of decoding a full-size PNG on every display tick.
@MainActor
enum SmokeIcon {
    static let menuBar: NSImage = {
        let icon = image(named: "menubar-36") ?? image(named: "smoke-icon") ?? fallback
        icon.size = NSSize(width: 18, height: 18)
        return icon
    }()

    static let app = image(named: "smoke-icon") ?? image(named: "icon-256") ?? fallback
    static let swiftUIApp = Image(nsImage: image(named: "icon-128") ?? app)

    private static var fallback: NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18))
        image.lockFocus()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: NSRect(x: 3, y: 3, width: 12, height: 12)).fill()
        image.unlockFocus()
        return image
    }

    private static func image(named name: String) -> NSImage? {
        for directory in searchDirectories() {
            let url = directory.appendingPathComponent("\(name).png")
            if let image = NSImage(contentsOf: url) {
                image.isTemplate = false
                return image
            }
        }
        if let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "SmokeIcon"),
           let image = NSImage(contentsOf: url) {
            image.isTemplate = false
            return image
        }
        return nil
    }

    private static func searchDirectories() -> [URL] {
        var urls: [URL] = []
        if let resource = Bundle.main.resourceURL {
            urls.append(resource.appendingPathComponent("SmokeIcon", isDirectory: true))
            urls.append(resource)
        }
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        var cursor = executable.deletingLastPathComponent()
        for _ in 0..<6 {
            urls.append(cursor.appendingPathComponent("Resources/SmokeIcon", isDirectory: true))
            urls.append(cursor.appendingPathComponent("SmokeIcon", isDirectory: true))
            cursor.deleteLastPathComponent()
        }
        return urls
    }
}

struct SmokeIconView: View {
    var size: CGFloat = 56

    var body: some View {
        SmokeIcon.swiftUIApp
            .renderingMode(.original)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityLabel("Smoke")
    }
}
