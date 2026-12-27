import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Cross-process exclusive lock so Slack refresh tokens, which are single-use, are not redeemed twice.
final class RefreshFileLock: @unchecked Sendable {
    private let fd: Int32

    private init(fd: Int32) {
        self.fd = fd
    }

    static func acquire(at url: URL?) throws -> RefreshFileLock? {
        guard let url else { return nil }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let fd = open(url.path, O_CREAT | O_RDWR, mode_t(0o600))
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX) == 0 else {
            close(fd)
            throw SlackTransportError.refreshTemporarilyUnavailable
        }
        return RefreshFileLock(fd: fd)
    }

    func release() {
        _ = flock(fd, LOCK_UN)
        close(fd)
    }
}
