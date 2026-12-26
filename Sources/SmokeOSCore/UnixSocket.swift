import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum UnixSocketError: Error, Equatable, Sendable {
    case createFailed
    case bindFailed
    case connectFailed
    case permissionDenied
    case pathTooLong
    case ioFailed
    case peerRejected
    case timeout
}

/// Current-user Unix domain socket helpers. No TCP ports are opened for IPC.
public enum UnixSocket: Sendable {
    /// Darwin `sun_path` is 104 bytes including the trailing NUL; Linux is 108.
    public static var maxPathByteCount: Int {
        let address = sockaddr_un()
        return MemoryLayout.size(ofValue: address.sun_path) - 1
    }

    public static func pathFits(_ path: String) -> Bool {
        path.utf8.count <= maxPathByteCount
    }

    public static func currentUID() -> uid_t {
        getuid()
    }

    /// Short socket path for tests. macOS `temporaryDirectory` plus a UUID exceeds `sun_path`.
    public static func shortTemporarySocketURL(prefix: String = "sb") -> URL {
        let name = "\(prefix)-\(UInt32.random(in: .min ... .max)).sock"
        return URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent(name)
    }

    public static func prepareDirectory(for socketURL: URL) throws {
        let directory = socketURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    public static func makeAddress(path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let utf8 = Array(path.utf8)
        let maxLength = MemoryLayout.size(ofValue: address.sun_path) - 1
        guard utf8.count <= maxLength else { throw UnixSocketError.pathTooLong }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            for (index, byte) in utf8.enumerated() {
                buffer[index] = byte
            }
            buffer[utf8.count] = 0
        }
        return address
    }

    public static func bindListener(path: String) throws -> Int32 {
        unlink(path)
        let fd = socket(AF_UNIX, sockStreamType, 0)
        guard fd >= 0 else { throw UnixSocketError.createFailed }
        var address = try makeAddress(path: path)
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPointer in
                bind(fd, sockPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            close(fd)
            throw UnixSocketError.bindFailed
        }
        chmod(path, 0o600)
        guard listen(fd, 8) == 0 else {
            close(fd)
            throw UnixSocketError.bindFailed
        }
        return fd
    }

    public static func connect(path: String) throws -> Int32 {
        let fd = socket(AF_UNIX, sockStreamType, 0)
        guard fd >= 0 else { throw UnixSocketError.createFailed }
        var address = try makeAddress(path: path)
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPointer in
                GlibcOrDarwinConnect(fd, sockPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            close(fd)
            throw UnixSocketError.connectFailed
        }
        return fd
    }

    public static func acceptClient(_ listener: Int32) throws -> Int32 {
        let fd = accept(listener, nil, nil)
        guard fd >= 0 else { throw UnixSocketError.ioFailed }
        return fd
    }

    public static func peerUID(_ fd: Int32) -> uid_t? {
        #if canImport(Darwin)
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0 else { return nil }
        return uid
        #else
        var cred = LinuxUCred()
        var length = socklen_t(MemoryLayout<LinuxUCred>.size)
        let result = withUnsafeMutablePointer(to: &cred) { pointer in
            getsockopt(fd, SOL_SOCKET, linuxPeerCred, pointer, &length)
        }
        guard result == 0 else { return nil }
        return cred.uid
        #endif
    }

    public static func assertCurrentUser(_ fd: Int32) throws {
        guard let uid = peerUID(fd), uid == getuid() else {
            throw UnixSocketError.peerRejected
        }
    }

    public static func writeAll(_ fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { buffer in
            var sent = 0
            let total = buffer.count
            while sent < total {
                let n = write(fd, buffer.baseAddress!.advanced(by: sent), total - sent)
                if n <= 0 { throw UnixSocketError.ioFailed }
                sent += n
            }
        }
    }

    public static func readLine(_ fd: Int32, limit: Int = 4096) throws -> Data {
        var data = Data()
        var byte: UInt8 = 0
        while data.count < limit {
            let n = read(fd, &byte, 1)
            if n == 0 { break }
            if n < 0 { throw UnixSocketError.ioFailed }
            data.append(byte)
            if byte == 0x0A { break }
        }
        return data
    }

    public static func closeQuietly(_ fd: Int32) {
        if fd >= 0 {
            close(fd)
        }
    }
}

private var sockStreamType: Int32 {
    #if canImport(Glibc)
    return Int32(SOCK_STREAM.rawValue)
    #else
    return SOCK_STREAM
    #endif
}

#if canImport(Glibc)
private let linuxPeerCred: Int32 = 17

private struct LinuxUCred {
    var pid: pid_t = 0
    var uid: uid_t = 0
    var gid: gid_t = 0
}
#endif

private func GlibcOrDarwinConnect(_ fd: Int32, _ addr: UnsafePointer<sockaddr>, _ len: socklen_t) -> Int32 {
    connect(fd, addr, len)
}
