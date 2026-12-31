import Foundation
import CryptoKit

// Pairing secrets never cross GATT. A fresh challenge from each side and a
// direction-specific monotonic nonce separate every connection and record.
struct ClockCipher {
    private let pairing: SymmetricKey
    private var session: SymmetricKey?
    let hello: Data
    private var sent: UInt32 = 0
    private var received: UInt32 = 0

    init(_ secret: Data) {
        pairing = SymmetricKey(data: secret)
        hello = Data("?M".utf8) + Data((0..<16).map { _ in UInt8.random(in: 0...255) })
    }

    mutating func challenge(_ packet: Data) -> Bool {
        guard session == nil, packet.count == 18, packet.starts(with: "!M".utf8) else { return false }
        let input = Data("smokeOS/1".utf8) + hello + packet
        session = SymmetricKey(data: HMAC<SHA256>.authenticationCode(for: input, using: pairing))
        return true
    }

    static func number(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).bigEndian) { Data($0) } }
    static func value(_ data: Data) -> Int { data.reduce(0) { ($0 << 8) | Int($1) } }

    mutating func seal(_ text: Data) -> Data? {
        guard let session, sent < UInt32.max, text.count <= 161 else { return nil }
        sent += 1
        let n = Self.number(Int(sent))
        guard let nonce = try? AES.GCM.Nonce(data: Data("toTC002!".utf8) + n),
              let box = try? AES.GCM.seal(text, using: session, nonce: nonce) else { return nil }
        return Data("M".utf8) + n + box.ciphertext + box.tag
    }

    mutating func open(_ message: Data) -> Data? {
        guard let session, (22...182).contains(message.count), message.first == 77 else { return nil }
        let n = message[1..<5]
        let counter = Self.value(n)
        guard counter > received,
              let nonce = try? AES.GCM.Nonce(data: Data("fromTC02".utf8) + n),
              let box = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: message[5..<(message.count-16)], tag: message.suffix(16)),
              let text = try? AES.GCM.open(box, using: session) else { return nil }
        received = UInt32(counter)
        return text
    }
}
