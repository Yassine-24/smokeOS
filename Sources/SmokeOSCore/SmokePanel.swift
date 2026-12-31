import Foundation

/// The only data shared with Berry. Keep the JSON inside the CLI and clock limits.
public struct SmokePanel: Codable, Sendable {
    public enum Mode: String, Codable, Sendable { case idle, listening, thinking, reply, error }
    public private(set) var state: Mode = .idle
    public private(set) var text = ""
    public private(set) var seq = Int.random(in: 1...1_000_000_000)
    public private(set) var unread = 0
    public private(set) var notice = ""
    public private(set) var turn = ""

    public init() {}

    public mutating func show(_ mode: Mode, _ value: String = "", turn: String = "") {
        seq += 1
        state = mode
        text = Self.compact(value, limit: 1000)
        self.turn = turn
    }

    public mutating func update(unread: Int, notice: String) {
        self.unread = unread
        self.notice = unread > 0 ? Self.compact(notice, limit: 160) : ""
    }

    private static func compact(_ value: String, limit: Int) -> String {
        let clean = Redaction.scrub(value).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard clean.utf8.count > limit else { return clean }
        return String(decoding: clean.utf8.prefix(limit - 14), as: UTF8.self) + "... SEE MAC"
    }
}

/// TC002 VoiceCapture writes a canonical PCM16, mono, 16 kHz RIFF file.
/// Allow one extra 30 ms frame at the end of the 20 s recording.
public enum ClockAudio {
    public static let maxBytes = 44 + 20_030 * 32

    public static func valid(_ data: Data) -> Bool {
        guard (46...maxBytes).contains(data.count), data.count.isMultiple(of: 2) else { return false }
        let header = Array(data.prefix(44))
        func size(_ offset: Int) -> Int {
            header[offset..<(offset + 4)].reversed().reduce(0) { $0 * 256 + Int($1) }
        }
        return header[0..<4].elementsEqual("RIFF".utf8) && size(4) == data.count - 8 &&
            header[8..<16].elementsEqual("WAVEfmt ".utf8) && size(16) == 16 &&
            size(20) == 0x00010001 && size(24) == 16_000 && size(28) == 32_000 &&
            size(32) == 0x00100002 && header[36..<40].elementsEqual("data".utf8) &&
            size(40) == data.count - 44
    }
}

/// Only accept one authenticated request per connection. Never interpret text as a command.
public enum ClockRequest: Equatable, Sendable {
    case state, audio(Data), more, reject(Int)
    case homeState(live: Bool), homeAudio(Data, live: Bool)

    public static func parse(_ bytes: Data, key: String) -> Self {
        guard let end = bytes.range(of: Data("\r\n\r\n".utf8)) else {
            return bytes.count > 4096 ? .reject(400) : .more
        }
        guard end.lowerBound <= 4096, let head = String(data: bytes[..<end.lowerBound], encoding: .ascii)
        else { return .reject(400) }
        let lines = head.components(separatedBy: "\r\n")
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return .reject(400) }
            let name = line[..<colon].lowercased()
            guard headers[name] == nil, name != "transfer-encoding", name != "origin" else { return .reject(400) }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard !key.isEmpty, let auth = headers["authorization"] else { return .reject(401) }
        let expected = "Bearer " + key
        guard auth.utf8.count == expected.utf8.count,
              zip(auth.utf8, expected.utf8).reduce(UInt8(0), { $0 | ($1.0 ^ $1.1) }) == 0
        else { return .reject(401) }
        let mode = headers["x-smokeos-mode"]
        guard mode == nil || mode == "live" || mode == "demo" else { return .reject(400) }
        let body = bytes[end.upperBound...]
        switch lines.first {
        case "GET /smokeos/state HTTP/1.1":
            guard body.isEmpty, (headers["content-length"] ?? "0") == "0" else { return .reject(400) }
            return mode.map { .homeState(live: $0 == "live") } ?? .state
        case "POST /smokeos/audio HTTP/1.1":
            guard headers["content-type"] == "audio/wav" else { return .reject(415) }
            guard let length = Int(headers["content-length"] ?? ""), (46...ClockAudio.maxBytes).contains(length)
            else { return .reject(413) }
            if body.count < length { return .more }
            guard body.count == length, ClockAudio.valid(body) else { return .reject(400) }
            return mode.map { .homeAudio(Data(body), live: $0 == "live") } ?? .audio(Data(body))
        default: return .reject(404)
        }
    }
}
