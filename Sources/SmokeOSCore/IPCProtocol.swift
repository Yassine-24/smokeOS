import Foundation

public struct IPCRequest: Equatable, Sendable, Codable {
    public var v: Int
    public var op: String
    public var value: String?

    public init(v: Int = 1, op: String, value: String? = nil) {
        self.v = v
        self.op = op
        self.value = value
    }

    public static func from(command: CLICommand) -> IPCRequest {
        switch command {
        case .face(let face):
            return IPCRequest(op: "face", value: face.rawValue)
        case .panel: return IPCRequest(op: "panel")
        case .statusQuery:
            return IPCRequest(op: "status")
        case .statusSet(let status):
            return IPCRequest(op: "status", value: status.rawValue)
        case .speak(let text):
            return IPCRequest(op: "speak", value: text)
        case .display(let text):
            return IPCRequest(op: "display", value: text)
        case .timer(let minutes):
            return IPCRequest(op: "timer", value: String(minutes))
        case .notify(let text):
            return IPCRequest(op: "notify", value: text)
        case .help:
            return IPCRequest(op: "help")
        }
    }
}

public struct IPCResponse: Equatable, Sendable, Codable {
    public var ok: Bool
    public var message: String
    public var status: String?
    public var face: String?

    public init(ok: Bool, message: String, status: String? = nil, face: String? = nil) {
        self.ok = ok
        self.message = message
        self.status = status
        self.face = face
    }
}

public enum IPCCodec: Sendable {
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        var data = try JSONEncoder().encode(value)
        data.append(0x0A)
        return data
    }

    public static func decodeRequest(_ data: Data) throws -> IPCRequest {
        try JSONDecoder().decode(IPCRequest.self, from: stripNewline(data))
    }

    public static func decodeResponse(_ data: Data) throws -> IPCResponse {
        try JSONDecoder().decode(IPCResponse.self, from: stripNewline(data))
    }

    /// Allow only the documented local operations. Slack text never enters this path.
    public static func validate(_ request: IPCRequest) throws -> CLICommand {
        guard request.v == 1 else { throw CLIParseError.unknownCommand("version") }
        switch request.op {
        case "face":
            return try CLIParser.parse(["face", request.value ?? ""])
        case "panel" where request.value == nil: return .panel
        case "status":
            if let value = request.value, !value.isEmpty {
                return try CLIParser.parse(["status", value])
            }
            return .statusQuery
        case "speak":
            return try CLIParser.parse(["speak", request.value ?? ""])
        case "display":
            return try CLIParser.parse(["display", request.value ?? ""])
        case "timer":
            return try CLIParser.parse(["timer", request.value ?? ""])
        case "notify":
            return try CLIParser.parse(["notify", request.value ?? ""])
        case "help":
            return .help
        default:
            throw CLIParseError.unknownCommand(request.op)
        }
    }

    private static func stripNewline(_ data: Data) -> Data {
        if data.last == 0x0A {
            return data.dropLast()
        }
        return data
    }
}
