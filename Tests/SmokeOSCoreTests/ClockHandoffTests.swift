import Foundation
import XCTest
@testable import SmokeOSCore

private struct Cases: Decodable {
    struct Snapshot: Decodable {
        let mac, windows: ClockHandoff.Readiness
        let owner: ClockHandoff.Host?
    }
    struct Cut: Decodable {
        let after, result: String
        let posts: Int
    }
    struct Chunk: Decodable {
        let offset, length: Int
        let result: String
    }
    struct Permission: Decodable {
        let link, turn: String
        let allowed: Bool
    }
    let permissions: [Permission]
    let readiness: [Snapshot]
    let chunks: [Chunk]
    let disconnects: [Cut]
    let notification: SlackMessage
    let wavBase64, question, marker, answer: String

    static func load() throws -> Self {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/HandoffCases.json")
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
    }
}

// Eager arguments let the test await actor calls outside XCTest's synchronous autoclosures.
private func check(_ value: Bool, _ context: String = "", file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(value, context, file: file, line: line)
}

private func require<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) throws -> T {
    try XCTUnwrap(value, file: file, line: line)
}

final class ClockHandoffTests: XCTestCase {
    func testStickyHostAndReadiness() async throws {
        let fixture = try Cases.load()
        let clock = ClockHandoff(mode: .live)
        var previous: ClockHandoff.Link?
        for row in fixture.readiness {
            let link = await clock.update(mac: row.mac, windows: row.windows)
            XCTAssertEqual(link?.host, row.owner)
            if previous?.host == row.owner { XCTAssertEqual(previous, link) }
            if link == nil {
                check(await clock.begin(byteCount: 64) == nil)
                check(await clock.panel.text == "NO HOST")
            }
            previous = link
        }
        let demo = ClockHandoff()
        check(await demo.update(mac: .local, windows: .unavailable)?.host == .mac)
    }

    func testChunkVectorsAndInvalidAudio() async throws {
        let fixture = try Cases.load()
        let wav = try require(Data(base64Encoded: fixture.wavBase64))
        let clock = ClockHandoff()
        let link = try require(await clock.update(mac: .local, windows: .local))
        for count in [-1, 44, 47, ClockAudio.maxBytes + 2, Int.max] {
            check(await clock.begin(byteCount: count) == nil)
        }
        let bad = try require(await clock.begin(byteCount: wav.count))
        let noise = Data(repeating: 0, count: wav.count)
        check(await clock.receive(noise, offset: 0, turn: bad, from: link) == .rejected)
        check(await clock.panel.text == "BAD AUDIO")
        let turn = try require(await clock.begin(byteCount: wav.count))
        XCTAssertNotEqual(turn, bad)
        for offset in [-1, Int.max] {
            check(await clock.receive(wav, offset: offset, turn: turn, from: link) == .rejected)
        }
        for chunk in fixture.chunks {
            let bytes = wav[chunk.offset..<(chunk.offset + chunk.length)]
            let actual = await clock.receive(bytes, offset: chunk.offset, turn: turn, from: link)
            switch actual {
            case .nextOffset(let end): XCTAssertEqual(chunk.result, "next:\(end)")
            case .rejected: XCTAssertEqual(chunk.result, "rejected")
            case .transcribe(let audio):
                XCTAssertEqual(chunk.result, "transcribe")
                XCTAssertEqual(audio, wav)
            }
        }
    }

    func testAuthorizationVectorsAfterSameComputerReconnects() async throws {
        let fixture = try Cases.load()
        let wav = try require(Data(base64Encoded: fixture.wavBase64))
        for host in ClockHandoff.Host.allCases {
            let clock = ClockHandoff()
            let ready: ClockHandoff.Readiness = host == .mac ? .local : .unavailable
            let former = try require(await clock.update(mac: ready, windows: .local))
            let oldID = try require(await clock.begin(byteCount: wav.count))
            await clock.update(mac: .unavailable, windows: .unavailable)
            let current = try require(await clock.update(mac: ready, windows: .local))
            let newID = try require(await clock.begin(byteCount: wav.count))
            XCTAssertNotEqual(former.id, current.id)
            XCTAssertNotEqual(oldID, newID)
            let marker = CompletionMarker(hex: String(fixture.marker.suffix(8)))
            check(await !clock.authorize(marker, turn: newID, from: current))
            check(await clock.receive(wav, offset: 0, turn: newID, from: current) == .transcribe(wav))
            for example in fixture.permissions {
                let link = try require(["current": current, "former": former][example.link])
                let id = try require(["current": newID, "former": oldID][example.turn])
                let grant = await clock.authorize(marker, turn: id, from: link)
                XCTAssertEqual(grant, example.allowed)
            }
        }
    }

    func testEveryDisconnectInBothDirections() async throws {
        let fixture = try Cases.load()
        for first in ClockHandoff.Host.allCases {
            for cut in fixture.disconnects {
                try await simulate(fixture, first: first, cut: cut)
            }
        }
    }

    private func simulate(_ fixture: Cases, first: ClockHandoff.Host, cut: Cases.Cut) async throws {
        let clock = ClockHandoff()
        let slack = DemoTransport(pollsBeforeReply: 0)
        let wav = try require(Data(base64Encoded: fixture.wavBase64))
        let marker = CompletionMarker(hex: String(fixture.marker.suffix(8)))
        let sender = try require(await clock.update(mac: first == .mac ? .local : .unavailable, windows: .local))
        XCTAssertEqual(sender.host, first)
        let turn = try require(await clock.begin(byteCount: wav.count))
        let context = "\(first) disconnect after \(cut.after)"
        var notice = fixture.notification
        notice.user = SmokeConfig.smokeUserID
        var banners = [SmokeNotification]()
        if let firstNotice = await clock.banner(notice, from: sender) { banners.append(firstNotice) }

        // Stop exactly at the requested boundary. The other host sees only clock
        // metadata and mock channel history, never the previous host's API response.
        send: do {
            if cut.after == "begin" { break send }
            check(await clock.receive(wav.prefix(16), offset: 0, turn: turn, from: sender) == .nextOffset(16))
            if cut.after == "partial" { break send }
            check(await clock.receive(wav.dropFirst(16), offset: 16, turn: turn, from: sender) == .transcribe(wav))
            if cut.after == "transcribe" { break send }
            check(await clock.authorize(marker, turn: turn, from: sender))
            if cut.after == "grant" { break send }
            let text = OutboundMessage.slackText(question: fixture.question, smokeUserID: SmokeConfig.smokeUserID, marker: marker)
            let post = try await slack.postMessage(channel: SmokeConfig.channelID, text: text)
            if cut.after == "post" { break send }
            check(await clock.recordRoot(try require(post.message), turn: turn, from: sender))
            if cut.after == "receipt" { break send }
            XCTAssertEqual(cut.after, "reply")
            let messages = try await slack.conversationsReplies(channel: SmokeConfig.channelID, ts: try require(post.ts), oldest: "0", limit: 10)
            check(await clock.acceptReply(messages.messages, turn: turn, from: sender))
        }

        let next = try require(await clock.update(mac: first == .mac ? .unavailable : .local,
                                                  windows: first == .mac ? .local : .unavailable))
        XCTAssertNotEqual(sender.host, next.host)
        check(await clock.lookup(from: sender) == nil)
        check(await clock.receive(wav, offset: 0, turn: turn, from: sender) == .rejected)
        for contender in [sender, next] {
            if await clock.authorize(marker, turn: turn, from: contender) {
                XCTFail("A second sender was authorized: \(context)")
            }
            if let duplicate = await clock.banner(notice, from: contender) { banners.append(duplicate) }
        }

        if var lookup = await clock.lookup(from: next) {
            XCTAssertEqual(lookup.marker.text, fixture.marker)
            XCTAssertEqual(lookup.turn, turn)
            check(await clock.begin(byteCount: wav.count) == nil)
            if lookup.sentTS == nil {
                let history = try await slack.conversationsHistory(channel: SmokeConfig.channelID, oldest: "0", limit: 10)
                for root in history.messages {
                    await clock.recordRoot(root, turn: lookup.turn, from: next)
                }
                lookup = try require(await clock.lookup(from: next))
            }
            if let ts = lookup.sentTS {
                let replies = try await slack.conversationsReplies(channel: SmokeConfig.channelID, ts: ts, oldest: "0", limit: 10)
                check(await clock.acceptReply(replies.messages, turn: lookup.turn, from: next))
                check(await !clock.acceptReply(replies.messages, turn: lookup.turn, from: next))
                for reply in replies.messages { check(await clock.banner(reply, from: next) == nil) }
            }
        }
        let panel = await clock.panel
        let pending = await clock.lookup(from: next)
        XCTAssertEqual(pending == nil ? panel.text : "LOOKUP", cut.result, context)
        if cut.posts > 0 {
            XCTAssertEqual(panel.state, .reply)
            XCTAssertEqual(panel.turn, turn.uuidString)
            XCTAssertEqual(panel.text, fixture.answer)
        }
        let posts = await slack.postedTexts
        XCTAssertEqual(posts.count, cut.posts, context)
        XCTAssertEqual(banners.map(\.ts), [try require(notice.ts)], context)
        XCTAssertEqual(panel.unread, 1)
    }

    func testCompetingGrantsAndRecoveryAfterBothHostsSleep() async throws {
        let clock = ClockHandoff()
        let fixture = try Cases.load()
        let wav = try require(Data(base64Encoded: fixture.wavBase64))
        let stale = try require(await clock.update(mac: .unavailable, windows: .local))
        let interrupted = try require(await clock.begin(byteCount: wav.count))
        check(await clock.receive(wav.prefix(8), offset: 0, turn: interrupted, from: stale) == .nextOffset(8))
        let corrupt = Data(repeating: 0, count: 8)
        check(await clock.receive(corrupt, offset: 0, turn: interrupted, from: stale) == .rejected)
        let mac = try require(await clock.update(mac: .local, windows: .unavailable))
        let turn = try require(await clock.begin(byteCount: wav.count))
        check(await clock.receive(wav, offset: 0, turn: interrupted, from: mac) == .rejected)
        check(await clock.receive(wav, offset: 0, turn: turn, from: mac) == .transcribe(wav))
        check(await !clock.authorize(CompletionMarker(hex: "invalid"), turn: turn, from: mac))
        let marker = CompletionMarker(hex: "aabbccdd")
        let granted = await withTaskGroup(of: ClockHandoff.Host?.self) { group in
            for link in [stale, mac, mac, stale] {
                group.addTask {
                    await clock.authorize(marker, turn: turn, from: link) ? link.host : nil
                }
            }
            var winners: [ClockHandoff.Host] = []
            for await host in group { if let host { winners.append(host) } }
            return winners
        }
        XCTAssertEqual(granted, [.mac])
        await clock.update(mac: .unavailable, windows: .unavailable)
        let pc = try require(await clock.update(mac: .unavailable, windows: .local))
        XCTAssertNotEqual(pc, stale)
        check(await clock.lookup(from: pc)?.marker == marker)
        check(await clock.lookup(from: stale) == nil)

        let text = OutboundMessage.slackText(question: fixture.question, smokeUserID: SmokeConfig.smokeUserID, marker: marker)
        var root = SlackMessage(user: SmokeConfig.ownerUserID, ts: "2000.000001", text: text)
        check(await !clock.recordRoot(root, turn: turn, from: mac))
        root.threadTS = "1800.000002"
        check(await !clock.recordRoot(root, turn: turn, from: pc))
        root.threadTS = nil
        check(await clock.recordRoot(root, turn: turn, from: pc))
        root.ts = "2000.000002"
        check(await !clock.recordRoot(root, turn: turn, from: pc))

        let smoke = SmokeConfig.smokeUserID
        let invalid = [
            SlackMessage(user: smoke, ts: "2005.000001", text: "Prefix. DONE aabbccdde"),
            SlackMessage(user: smoke, ts: "1999.000001", text: "Too early. DONE aabbccdd"),
            SlackMessage(user: smoke, ts: "2001.000001", text: "Wrong. DONE deadbeef"),
            SlackMessage(user: SmokeConfig.ownerUserID, ts: "2002.000001", text: "Wrong author. DONE aabbccdd"),
            SlackMessage(user: smoke, ts: "2003.000001", text: "Other thread. DONE aabbccdd", threadTS: "1800.000002")
        ]
        check(await !clock.acceptReply(invalid, turn: turn, from: pc))
        let answer = SlackMessage(user: smoke, ts: "2004.000001", text: "Neptune. DONE aabbccdd", threadTS: "2000.000001")
        for old in [mac, stale] {
            check(await !clock.acceptReply([answer], turn: turn, from: old))
        }
        check(await !clock.acceptReply([answer], turn: interrupted, from: pc))
        check(await clock.acceptReply([answer], turn: turn, from: pc))
        check(await clock.panel.text == "Neptune.")
        let followup = SlackMessage(user: smoke, ts: "2004.000002", text: "More details", threadTS: answer.threadTS)
        check(await clock.banner(followup, from: pc) == nil)
    }

    func testLostGrantCanTimeOutWithoutReopeningThePreviousTurn() async throws {
        let clock = ClockHandoff()
        let fixture = try Cases.load()
        let wav = try require(Data(base64Encoded: fixture.wavBase64))
        let link = try require(await clock.update(mac: .local, windows: .unavailable))
        let first = try require(await clock.begin(byteCount: wav.count))
        check(await clock.receive(wav, offset: 0, turn: first, from: link) == .transcribe(wav))
        check(await clock.authorize(.fresh(), turn: first, from: link))
        await clock.abandon(turn: first)
        let next = try require(await clock.begin(byteCount: wav.count))
        await clock.abandon(turn: first)
        check(await clock.receive(wav, offset: 0, turn: next, from: link) == .transcribe(wav))
        check(await !clock.authorize(.fresh(), turn: first, from: link))
        check(await clock.authorize(.fresh(), turn: next, from: link))
    }
}
