import Foundation
import SmokeOSCore

@main
enum SmokeCLI {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.first != "panel" { LegacyDataMigration.migrateIfNeeded() }
        do {
            let command = try CLIParser.parse(args)
            if case .help = command {
                print(CLIParser.usage)
                return
            }
            let request = IPCRequest.from(command: command)
            _ = try IPCCodec.validate(request)
            let response = try send(request)
            if response.ok {
                print(response.message)
            } else {
                FileHandle.standardError.write(Data("\(response.message)\n".utf8))
                exit(1)
            }
        } catch let error as CLIParseError {
            FileHandle.standardError.write(Data("\(CLIParser.describe(error))\n".utf8))
            exit(2)
        } catch {
            FileHandle.standardError.write(Data("Could not reach smokeOS. Launch the menu-bar app first.\n".utf8))
            exit(1)
        }
    }

    static func send(_ request: IPCRequest) throws -> IPCResponse {
        let path = SmokeConfig.ipcSocketURL.path
        let fd = try UnixSocket.connect(path: path)
        defer { UnixSocket.closeQuietly(fd) }
        try UnixSocket.assertCurrentUser(fd)
        try UnixSocket.writeAll(fd, data: try IPCCodec.encode(request))
        let data = try UnixSocket.readLine(fd, limit: 16384)
        return try IPCCodec.decodeResponse(data)
    }
}
