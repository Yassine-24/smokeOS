import Foundation

public struct PKCEPair: Equatable, Sendable {
    public let verifier: String
    public let challenge: String
    public let method: String

    public init(verifier: String, challenge: String, method: String = "S256") {
        self.verifier = verifier
        self.challenge = challenge
        self.method = method
    }
}

public enum PKCE: Sendable {
    /// RFC 7636 unreserved characters, length 43...128.
    public static func makeVerifier(byteCount: Int = 64) -> String {
        var bytes = [UInt8](repeating: 0, count: max(32, min(byteCount, 96)))
        for i in bytes.indices {
            bytes[i] = UInt8.random(in: 0...255)
        }
        let raw = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        if raw.count >= 43 {
            return String(raw.prefix(96))
        }
        return raw + String(repeating: "A", count: 43 - raw.count)
    }

    public static func challengeS256(for verifier: String) -> String {
        let digest = SHA256Digest.hash(Data(verifier.utf8))
        return digest.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func makePair() -> PKCEPair {
        let verifier = makeVerifier()
        return PKCEPair(verifier: verifier, challenge: challengeS256(for: verifier))
    }

    public static func makeState() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        for i in bytes.indices {
            bytes[i] = UInt8.random(in: 0...255)
        }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
