import Foundation

/// Matches Smoke replies using the verified Phase 1 rules.
///
/// Accept only a newer message authored by Smoke that contains the exact fresh marker.
/// Ignore own echoes, old messages, unrelated messages, and later duplicates.
/// Never reject Smoke just because the message also carries bot metadata.
public enum SlackReplyMatcher: Sendable {
    public static func findMatchingReply(
        messages: [SlackMessage],
        smokeUserID: String,
        sentTS: String,
        marker: String
    ) -> SlackMessage? {
        guard let sentValue = Double(sentTS) else { return nil }
        var candidates: [(Double, SlackMessage)] = []

        for message in messages {
            // Authorship is the Slack user id. bot_id / app_id / subtype must not hide Smoke.
            guard message.user == smokeUserID else { continue }
            guard let rawTS = message.ts, let messageTS = Double(rawTS) else { continue }
            guard messageTS > sentValue else { continue }
            let text = message.text ?? ""
            guard text.contains(marker) else { continue }
            candidates.append((messageTS, message))
        }

        guard !candidates.isEmpty else { return nil }
        candidates.sort { $0.0 < $1.0 }
        return candidates[0].1
    }

    public static func isDuplicate(of accepted: SlackMessage, candidate: SlackMessage) -> Bool {
        if let a = accepted.ts, let b = candidate.ts, a == b {
            return true
        }
        return false
    }
}
