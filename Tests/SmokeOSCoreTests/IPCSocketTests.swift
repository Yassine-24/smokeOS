import XCTest
@testable import SmokeOSCore

final class IPCSocketTests: XCTestCase {
    func testCurrentUserSocketRoundTripAndRejectsUnknownOps() throws {
        let socketURL = UnixSocket.shortTemporarySocketURL(prefix: "sbipc")
        XCTAssertTrue(
            UnixSocket.pathFits(socketURL.path),
            "Test socket path exceeds sun_path: \(socketURL.path) (\(socketURL.path.utf8.count) bytes)"
        )
        defer { try? FileManager.default.removeItem(at: socketURL) }

        let listener = try UnixSocket.bindListener(path: socketURL.path)
        defer {
            UnixSocket.closeQuietly(listener)
            try? FileManager.default.removeItem(at: socketURL)
        }

        let server = Thread {
            do {
                let client = try UnixSocket.acceptClient(listener)
                defer { UnixSocket.closeQuietly(client) }
                try UnixSocket.assertCurrentUser(client)
                let data = try UnixSocket.readLine(client)
                let request = try IPCCodec.decodeRequest(data)
                let command = try IPCCodec.validate(request)
                let response: IPCResponse
                if case .face(let face) = command {
                    response = IPCResponse(ok: true, message: "Face set to \(face.rawValue).", face: face.rawValue)
                } else {
                    response = IPCResponse(ok: false, message: "unexpected")
                }
                try UnixSocket.writeAll(client, data: try IPCCodec.encode(response))
            } catch {
                XCTFail("server failed: \(error)")
            }
        }
        server.start()

        let client = try UnixSocket.connect(path: socketURL.path)
        defer { UnixSocket.closeQuietly(client) }
        try UnixSocket.assertCurrentUser(client)
        try UnixSocket.writeAll(client, data: try IPCCodec.encode(IPCRequest(op: "face", value: "happy")))
        let response = try IPCCodec.decodeResponse(try UnixSocket.readLine(client))
        XCTAssertTrue(response.ok)
        XCTAssertEqual(response.face, "happy")
        XCTAssertThrowsError(try IPCCodec.validate(IPCRequest(op: "system", value: "reboot")))
    }

    func testAppIPCSocketPathFitsUnixLimit() {
        let path = SmokeConfig.ipcSocketURL.path
        XCTAssertTrue(
            UnixSocket.pathFits(path),
            "App IPC socket path exceeds sun_path: \(path) (\(path.utf8.count) > \(UnixSocket.maxPathByteCount))"
        )
        XCTAssertTrue(path.hasSuffix("ipc.sock"))
        XCTAssertTrue(UnixSocket.pathFits(SmokeConfig.fallbackIPCSocketURL.path))
    }

    func testTypicalMacApplicationSupportSocketPathFits() {
        // Darwin sun_path holds 103 payload bytes. A normal macOS home still fits.
        let typical = "/Users/developer/Library/Application Support/smokeOS/ipc.sock"
        XCTAssertLessThanOrEqual(typical.utf8.count, 103)
        XCTAssertTrue(UnixSocket.pathFits(typical))
        let resolved = SmokeConfig.resolvedIPCSocketURL(preferred: URL(fileURLWithPath: typical))
        XCTAssertEqual(resolved.path, typical)
        XCTAssertTrue(UnixSocket.pathFits(resolved.path))
    }

    func testLongApplicationSupportPathFallsBackToShortSocket() {
        let longPreferred = URL(
            fileURLWithPath: "/Users/" + String(repeating: "n", count: 90)
                + "/Library/Application Support/smokeOS/ipc.sock"
        )
        XCTAssertFalse(UnixSocket.pathFits(longPreferred.path))
        let resolved = SmokeConfig.resolvedIPCSocketURL(preferred: longPreferred)
        XCTAssertEqual(resolved.path, SmokeConfig.fallbackIPCSocketURL.path)
        XCTAssertTrue(UnixSocket.pathFits(resolved.path))
    }

    func testOverlongSocketPathIsRejected() {
        let tooLong = "/tmp/" + String(repeating: "a", count: UnixSocket.maxPathByteCount)
        XCTAssertFalse(UnixSocket.pathFits(tooLong))
        XCTAssertThrowsError(try UnixSocket.makeAddress(path: tooLong)) { error in
            XCTAssertEqual(error as? UnixSocketError, .pathTooLong)
        }
    }
}
