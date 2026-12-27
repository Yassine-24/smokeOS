import Foundation

public enum CLICommand: Equatable, Sendable {
    case face(FaceExpression)
    case panel
    case statusQuery
    case statusSet(DeviceStatus)
    case speak(String)
    case display(String)
    case timer(Int)
    case notify(String)
    case help
}

public enum CLIParseError: Error, Equatable, Sendable {
    case missingCommand
    case unknownCommand(String)
    case missingArgument(String)
    case invalidFace(String)
    case invalidStatus(String)
    case invalidTimer(String)
    case textTooLong(Int)
    case emptyText
    case rejectedCharacters
}

public enum CLIParser: Sendable {
    public static let usage = """
    smoke face happy|neutral|thinking|listening|speaking|error|sleeping|focus|attention
    smoke panel
    smoke status [idle|listening|processing|working|speaking|attention|completed|error|sleeping|focus]
    smoke speak "..."
    smoke display "..."
    smoke timer <minutes>
    smoke notify "..."
    smoke help
    """

    public static func parse(_ arguments: [String]) throws -> CLICommand {
        var args = arguments
        if args.first == SmokeConfig.cliName || args.first?.hasSuffix("/smoke") == true {
            args.removeFirst()
        }
        guard let command = args.first?.lowercased() else {
            throw CLIParseError.missingCommand
        }
        let rest = Array(args.dropFirst())

        switch command {
        case "help", "--help", "-h":
            return .help
        case "face":
            guard let raw = rest.first else { throw CLIParseError.missingArgument("face") }
            guard rest.count == 1 else { throw CLIParseError.rejectedCharacters }
            guard let face = FaceExpression(rawValue: raw.lowercased()) else {
                throw CLIParseError.invalidFace(raw)
            }
            return .face(face)
        case "panel" where rest.isEmpty: return .panel
        case "status":
            if rest.isEmpty { return .statusQuery }
            guard rest.count == 1, let status = DeviceStatus.parse(rest[0]) else {
                throw CLIParseError.invalidStatus(rest.joined(separator: " "))
            }
            return .statusSet(status)
        case "speak":
            return .speak(try validatedText(rest, limit: SmokeConfig.speakTextMaxLength))
        case "display":
            return .display(try validatedText(rest, limit: SmokeConfig.displayTextMaxLength))
        case "notify":
            return .notify(try validatedText(rest, limit: SmokeConfig.notifyTextMaxLength))
        case "timer":
            guard let raw = rest.first, rest.count == 1 else { throw CLIParseError.missingArgument("minutes") }
            guard let minutes = Int(raw),
                  minutes >= SmokeConfig.timerMinMinutes,
                  minutes <= SmokeConfig.timerMaxMinutes else {
                throw CLIParseError.invalidTimer(raw)
            }
            return .timer(minutes)
        default:
            throw CLIParseError.unknownCommand(command)
        }
    }

    public static func describe(_ error: CLIParseError) -> String {
        switch error {
        case .missingCommand:
            return "Missing command.\n\(usage)"
        case .unknownCommand(let command):
            return "Unknown command '\(command)'.\n\(usage)"
        case .missingArgument(let name):
            return "Missing \(name)."
        case .invalidFace(let value):
            return "Invalid face '\(value)'."
        case .invalidStatus(let value):
            return "Invalid status '\(value)'."
        case .invalidTimer(let value):
            return "Timer must be an integer from \(SmokeConfig.timerMinMinutes) to \(SmokeConfig.timerMaxMinutes) minutes, not '\(value)'."
        case .textTooLong(let limit):
            return "Text is longer than \(limit) characters."
        case .emptyText:
            return "Text cannot be empty."
        case .rejectedCharacters:
            return "Unexpected extra arguments."
        }
    }

    private static func validatedText(_ parts: [String], limit: Int) throws -> String {
        let text = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { throw CLIParseError.emptyText }
        if text.count > limit { throw CLIParseError.textTooLong(limit) }
        if text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) && $0 != "\n" && $0 != "\t" }) {
            throw CLIParseError.rejectedCharacters
        }
        return text
    }
}
