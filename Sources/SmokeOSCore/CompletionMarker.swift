import Foundation

public struct CompletionMarker: Equatable, Hashable, Sendable {
    public let hex: String

    public init(hex: String) {
        self.hex = hex.lowercased()
    }

    public var text: String { "DONE \(hex)" }

    public static func fresh() -> CompletionMarker {
        var bytes = [UInt8](repeating: 0, count: 4)
        for i in bytes.indices {
            bytes[i] = UInt8.random(in: 0...255)
        }
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        return CompletionMarker(hex: hex)
    }

    public static func isValidHex(_ value: String) -> Bool {
        value.count == 8 && value.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "0123456789abcdefABCDEF").contains($0) }
    }

    /// True when text contains `DONE` followed by 8 hex characters, from this app or any other bridge.
    public static func containsCompletionMarker(in text: String) -> Bool {
        text.range(of: #"\bDONE\s+[0-9A-Fa-f]{8}\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

public enum OutboundMessage: Sendable {
    /// Builds the root-channel payload: mention, question, and unique DONE marker.
    public static func slackText(question: String, smokeUserID: String, marker: CompletionMarker) -> String {
        "<@\(smokeUserID)> \(question) End your reply with \(marker.text)"
    }
}
