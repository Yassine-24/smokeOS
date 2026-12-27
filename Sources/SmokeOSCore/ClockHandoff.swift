import Foundation

/// In-memory reference for a single clock, driven by simulated, authenticated links.
/// No networking or credentials. Only the clock can start or abandon a turn.
public actor ClockHandoff {
    public enum Host: String, Codable, CaseIterable, Sendable { case mac, windows }

    /// Ready implies awake, in range, paired, running and able to transcribe.
    /// Only a live-ready host also has a usable Slack connection.
    public enum Readiness: String, Codable, Sendable { case unavailable, local, online }

    public struct Link: Equatable, Sendable {
        public let host: Host
        public let id: UUID
    }

    public enum ChunkResult: Equatable, Sendable {
        case rejected
        case nextOffset(Int)
        case transcribe(Data)
    }

    public struct Lookup: Equatable, Sendable {
        public let turn: UUID
        public let marker: CompletionMarker
        public fileprivate(set) var sentTS: String?
    }

    private enum Stage {
        case idle
        case receiving(UUID, Int)
        case transcribing(UUID)
        case lookup(Lookup)
    }

    private let mode: TransportMode
    private var stage = Stage.idle
    private var audio = Data()
    private var questions: [String] = []
    private var notices: [String] = []
    public private(set) var active: Link?
    public private(set) var panel = SmokePanel()

    public init(mode: TransportMode = .demo) {
        self.mode = mode
    }

    /// A complete discovery snapshot. Retain a healthy owner and break ties only on election.
    @discardableResult
    public func update(mac: Readiness, windows: Readiness) -> Link? {
        func ready(_ state: Readiness) -> Bool {
            state == .online || (state == .local && mode == .demo)
        }
        if let active, ready(active.host == .mac ? mac : windows) { return active }
        let winner: Host? = ready(mac) ? .mac : (ready(windows) ? .windows : nil)
        active = winner.map { Link(host: $0, id: UUID()) }
        switch stage {
        case .receiving, .transcribing:
            audio = Data()
            stage = .idle
            panel.show(.error, active == nil ? "NO HOST" : "ASK AGAIN")
        case .idle:
            if active != nil && panel.state == .error && panel.text == "NO HOST" { panel.show(.idle) }
        case .lookup:
            break
        }
        return active
    }

    public func begin(byteCount: Int) -> UUID? {
        guard case .idle = stage else { return nil }
        guard active != nil else {
            panel.show(.error, "NO HOST")
            return nil
        }
        guard (46...ClockAudio.maxBytes).contains(byteCount), byteCount.isMultiple(of: 2) else {
            panel.show(.error, "BAD AUDIO")
            return nil
        }
        let turn = UUID()
        stage = .receiving(turn, byteCount)
        panel.show(.listening, turn: turn.uuidString)
        return turn
    }

    /// Simulate the receiver. A lost acknowledgement permits replay of identical bytes,
    /// never a gap, conflicting data or a second transcription.
    public func receive(_ bytes: Data, offset: Int, turn: UUID, from link: Link) -> ChunkResult {
        guard active == link, case let .receiving(id, size) = stage, id == turn,
              !bytes.isEmpty, offset >= 0, offset <= audio.count,
              bytes.count <= size - offset else { return .rejected }
        if offset < audio.count {
            let end = offset + bytes.count
            guard end <= audio.count, audio[offset..<end] == bytes else { return .rejected }
            return .nextOffset(audio.count)
        }
        audio.append(bytes)
        guard audio.count == size else { return .nextOffset(audio.count) }
        defer { audio = Data() }
        guard ClockAudio.valid(audio) else {
            stage = .idle
            panel.show(.error, "BAD AUDIO", turn: turn.uuidString)
            return .rejected
        }
        stage = .transcribing(turn)
        panel.show(.thinking, turn: turn.uuidString)
        return .transcribe(audio)
    }

    /// Only a true result grants one send. Reserve the marker before the host starts
    /// the post. Even a lost grant or a missing Slack response leaves only read access.
    public func authorize(_ marker: CompletionMarker, turn: UUID, from link: Link) -> Bool {
        guard active == link, case let .transcribing(id) = stage, id == turn,
              CompletionMarker.isValidHex(marker.hex) else { return false }
        stage = .lookup(Lookup(turn: turn, marker: marker, sentTS: nil))
        return true
    }

    public func lookup(from link: Link) -> Lookup? {
        guard active == link, case let .lookup(item) = stage else { return nil }
        return item
    }

    /// Accept the original Slack receipt or recover it by reading the owner's root
    /// post in #smokeos-test. Never use a reply, an echo from another user or a guess.
    @discardableResult
    public func recordRoot(_ message: SlackMessage, turn: UUID, from link: Link) -> Bool {
        guard var item = lookup(from: link), item.turn == turn,
              let ts = message.ts, Self.validTimestamp(ts),
              item.sentTS == nil ? !questions.contains(ts) : item.sentTS == ts,
              message.user == SmokeConfig.ownerUserID,
              message.threadTS == nil || message.threadTS == ts,
              let text = message.text, text.hasPrefix("<@\(SmokeConfig.smokeUserID)> "),
              text.hasSuffix(" End your reply with \(item.marker.text)") else { return false }
        if item.sentTS == nil {
            item.sentTS = ts
            stage = .lookup(item)
            questions = Array(questions.suffix(79)) + [ts]
        }
        return true
    }

    @discardableResult
    public func acceptReply(_ messages: [SlackMessage], turn: UUID, from link: Link) -> Bool {
        guard let item = lookup(from: link), item.turn == turn, let ts = item.sentTS else { return false }
        // The marker is validated hex. Reject a prefix of a longer marker before
        // applying the shared author, timestamp and earliest-reply rules.
        let pattern = "\\b" + item.marker.text + "\\b"
        let candidates = messages.filter {
            ($0.threadTS == nil || $0.threadTS == ts || $0.threadTS == $0.ts) &&
            Self.validTimestamp($0.ts ?? "") &&
            $0.text?.range(of: pattern, options: .regularExpression) != nil
        }
        guard let match = SlackReplyMatcher.findMatchingReply(
            messages: candidates, smokeUserID: SmokeConfig.smokeUserID, sentTS: ts, marker: item.marker.text
        ), let raw = match.text else { return false }
        let answer = AnswerFormatter.displayAnswer(from: raw, marker: item.marker.text)
        guard !answer.isEmpty else { return false }
        stage = .idle
        panel.show(.reply, answer, turn: turn.uuidString)
        return true
    }

    /// Deliver only new unsolicited content. The clock keeps its recent IDs across links.
    public func banner(_ message: SlackMessage, from link: Link) -> SmokeNotification? {
        guard active == link, let ts = message.ts, Self.validTimestamp(ts),
              !notices.contains(ts),
              let text = message.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              UnsolicitedUpdateMatcher.isUnsolicitedUpdate(
                message, questionTS: Set(questions), questionMarkers: []
              ) else { return nil }
        notices = Array(notices.suffix(63)) + [ts]
        panel.update(unread: panel.unread + 1, notice: text)
        return SmokeNotification(ts: ts, text: panel.notice, receivedAt: Date())
    }

    /// A timeout or explicit cancellation frees the clock. No retry is implied.
    public func abandon(turn: UUID) {
        guard panel.turn == turn.uuidString, panel.state == .listening || panel.state == .thinking else { return }
        stage = .idle
        audio = Data()
        panel.show(.error, "CHECK HOST", turn: turn.uuidString)
    }

    private static func validTimestamp(_ value: String) -> Bool {
        guard let number = Double(value) else { return false }
        return number.isFinite && number > 0
    }
}
