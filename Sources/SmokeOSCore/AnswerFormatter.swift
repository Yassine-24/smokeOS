import Foundation

public enum AnswerFormatter: Sendable {
    /// Removes the completion marker and Slack mention wrappers for display.
    public static func displayAnswer(from raw: String, marker: String) -> String {
        var text = raw
        if let range = text.range(of: marker) {
            text.removeSubrange(range)
        }
        text = text.replacingOccurrences(of: "<@\(SmokeConfig.smokeUserID)>", with: "")
        text = text.replacingOccurrences(of: "\u{00a0}", with: " ")
        while text.contains("  ") {
            text = text.replacingOccurrences(of: "  ", with: " ")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func latencyLabel(milliseconds: Double) -> String {
        if milliseconds < 1000 {
            return String(format: "%.0f ms", milliseconds)
        }
        return String(format: "%.1f s", milliseconds / 1000)
    }
}
