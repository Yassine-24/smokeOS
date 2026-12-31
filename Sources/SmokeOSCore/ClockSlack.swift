import Foundation

/// Only an authenticated clock grant may supply a question. A takeover sends
/// nil and follows exactly the same read-only path as a lost Slack receipt.
public enum ClockSlack {
    public static func answer(
        client: any SlackAPIClient, id: String, question: String?, root: String?,
        accepted: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        guard id.count == 16, id.allSatisfy({ $0.isHexDigit }) else { throw SlackTransportError.decoding }
        let marker = CompletionMarker(hex: String(id.prefix(8)))
        let channel = SmokeConfig.channelID
        let oldest = SlackTimestamp.string(from: Date().addingTimeInterval(-600))
        var ts = root
        if let question {
            guard ts == nil, !question.isEmpty, question.count <= SmokeConfig.questionMaxLength,
                  !Redaction.looksLikeSecret(question) else { throw SlackTransportError.emptyQuestion }
            try Task.checkCancellation()
            let text = OutboundMessage.slackText(question: question, smokeUserID: SmokeConfig.smokeUserID, marker: marker)
            // No automatic retry. Lost receipts go through history just like a takeover.
            if let result = try? await client.postMessage(channel: channel, text: text),
               result.ok, result.channel == channel, let sent = result.ts, Double(sent) != nil {
                ts = sent
            }
        }
        for _ in 0..<30 {
            try Task.checkCancellation()
            if let ts, Double(ts) != nil {
                await accepted(ts)
                let pending = PendingAsk(question: "", marker: marker, sentTS: ts,
                                         channelID: channel, smokeUserID: SmokeConfig.smokeUserID)
                let result = await ReplyWaiter().wait(client: client, pending: pending, isCancelled: { Task.isCancelled })
                guard let reply = result.reply?.text else { throw SlackTransportError.timeout }
                return Redaction.scrub(AnswerFormatter.displayAnswer(from: reply, marker: marker.text))
            }
            let history = try await client.conversationsHistory(channel: channel, oldest: oldest, limit: 100)
            if let root = history.messages.first(where: { m in
                m.user == SmokeConfig.ownerUserID && m.ts != nil && (m.threadTS == nil || m.threadTS == m.ts) &&
                m.text?.hasPrefix("<@\(SmokeConfig.smokeUserID)> ") == true &&
                m.text?.hasSuffix(" End your reply with " + marker.text) == true
            }) {
                ts = root.ts
            } else { try await Task.sleep(for: .seconds(3)) }
        }
        throw SlackTransportError.timeout
    }
}
