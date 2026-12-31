import Foundation
import Network
import SmokeOSCore
import XCTest
@testable import SmokeOSMac

final class ClockTests: XCTestCase {
    @MainActor
    func testClockToMockSmokeAndBack() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = AppModel(settings: AppSettings(), inbox: NotificationEngine(fileURL: folder.appendingPathComponent("inbox")),
                             answersURL: folder.appendingPathComponent("answers")) { _ in
            TranscriptPreview(text: "Name one planet", engine: "mock")
        }
        let key = UUID().uuidString
        var ready = false
        let server = try ClockServer(peer: .loopback, key: key, handler: model.handleClock) {
            ready = $0.hasPrefix("Ready")
        }
        defer { server.stop() }
        for _ in 0..<100 where !ready { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(ready)
        func request(audio: Data? = nil, authenticated: Bool = true, mode: String? = nil) async throws -> (Data, Int) {
            let route = audio == nil ? "state" : "audio"
            var req = URLRequest(url: URL(string: "http://127.0.0.1:8767/smokeos/" + route)!, timeoutInterval: 3)
            if let mode { req.setValue(mode, forHTTPHeaderField: "X-SmokeOS-Mode") }
            if authenticated { req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
            if let audio {
                req.httpMethod = "POST"
                req.setValue("audio/wav", forHTTPHeaderField: "Content-Type")
                req.httpBody = audio
            }
            let (data, response) = try await URLSession.shared.data(for: req)
            return (data, (response as! HTTPURLResponse).statusCode)
        }
        let denied = try await request(authenticated: false)
        XCTAssertEqual(denied.1, 401)
        let file = try WAVWriter.writeTempWAV(samples: Array(repeating: 0.1, count: 64000), sampleRate: 16000)
        defer { try? FileManager.default.removeItem(at: file) }
        let wav = try Data(contentsOf: file)
        let mismatch = try await request(audio: wav, mode: "live")
        XCTAssertEqual(mismatch.1, 412)
        let state = try await request(mode: "demo")
        let snapshot = try XCTUnwrap(JSONSerialization.jsonObject(with: state.0) as? [String: Any])
        XCTAssertEqual(snapshot["host"] as? String, "mac")
        XCTAssertEqual(snapshot["live"] as? Bool, false)
        let sent = try await request(audio: wav)
        XCTAssertEqual(sent.1, 202)
        let turn = String(decoding: sent.0, as: UTF8.self)
        XCTAssertNotNil(UUID(uuidString: turn))
        for _ in 0..<120 where model.isBusy { try await Task.sleep(for: .milliseconds(100)) }
        let response = try await request()
        let panel = try JSONDecoder().decode(SmokePanel.self, from: response.0)
        XCTAssertEqual(panel.turn, turn)
        XCTAssertEqual(panel.state, .reply)
        XCTAssertEqual(panel.text, "Neptune.")
        XCTAssertEqual(model.answer, panel.text)
        let duplicate = try await request(audio: wav)
        XCTAssertEqual(duplicate.1, 409)
        await model.addLocalTestNotification()
        let cli = await model.applyCLI(.panel)
        let update = try JSONDecoder().decode(SmokePanel.self, from: Data(cli.message.utf8))
        XCTAssertEqual(update.seq, panel.seq)
        XCTAssertEqual(update.unread, 1)
        await model.openNotifications()
        let read = try await request()
        XCTAssertEqual(try JSONDecoder().decode(SmokePanel.self, from: read.0).unread, 0)
    }

    @MainActor
    func testOnlyPrivateClockAddresses() {
        for address in ["127.0.0.1", "172.32.1.1", "8.8.8.8", "example.com", "::1"] {
            XCTAssertNil(ClockServer.privateAddress(address))
        }
        XCTAssertNotNil(ClockServer.privateAddress("192.168.1.9"))
    }
}
