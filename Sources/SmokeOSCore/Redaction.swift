import Foundation

/// Helpers that keep tokens and OAuth material out of logs and UI error strings.
public enum Redaction: Sendable {
    private static let tokenPattern = try! NSRegularExpression(
        pattern: #"(xox[abepors]-|xoxe\.xox[abep]-|xoxe-1-)[A-Za-z0-9._\-]+"#,
        options: []
    )

    public static func scrub(_ text: String) -> String {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return tokenPattern.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "[redacted]")
    }

    public static func looksLikeSecret(_ text: String) -> Bool {
        let lowered = text.lowercased()
        if lowered.contains("xoxp-") || lowered.contains("xoxe.") || lowered.contains("xoxe-1-") {
            return true
        }
        if lowered.contains("refresh_token") || lowered.contains("access_token") {
            return true
        }
        return false
    }
}
