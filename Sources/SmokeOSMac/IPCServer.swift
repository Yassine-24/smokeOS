import Darwin
import Foundation
import SmokeOSCore

/// Local Unix-socket server. Accepts only the current user and only documented operations.
final class IPCServer: @unchecked Sendable {
    private let handler: @Sendable (CLICommand) async -> IPCResponse
    private let stateLock = NSLock()
    private var listener: Int32 = -1
    private var running = false
    private var thread: Thread?

    init(handler: @escaping @Sendable (CLICommand) async -> IPCResponse) {
        self.handler = handler
    }

    func start() throws {
        try UnixSocket.prepareDirectory(for: SmokeConfig.ipcSocketURL)
        let fd = try UnixSocket.bindListener(path: SmokeConfig.ipcSocketURL.path)
        stateLock.withLock {
            listener = fd
            running = true
        }

        let thread = Thread { [weak self] in
            self?.acceptLoop()
        }
        thread.name = "smokeOS.IPC"
        thread.start()
        self.thread = thread
    }

    func stop() {
        let fd = stateLock.withLock { () -> Int32 in
            running = false
            let current = listener
            listener = -1
            return current
        }
        if fd >= 0 {
            UnixSocket.closeQuietly(fd)
        }
        unlink(SmokeConfig.ipcSocketURL.path)
    }

    private func acceptLoop() {
        while isRunning() {
            let listener = currentListener()
            guard listener >= 0 else { break }
            do {
                let client = try UnixSocket.acceptClient(listener)
                handle(client)
            } catch {
                if isRunning() {
                    Thread.sleep(forTimeInterval: 0.05)
                }
            }
        }
    }

    private func handle(_ client: Int32) {
        defer { UnixSocket.closeQuietly(client) }
        do {
            try UnixSocket.assertCurrentUser(client)
            let data = try UnixSocket.readLine(client)
            let request = try IPCCodec.decodeRequest(data)
            let command = try IPCCodec.validate(request)
            let response = invokeHandler(command)
            try UnixSocket.writeAll(client, data: try IPCCodec.encode(response))
        } catch let error as UnixSocketError where error == .peerRejected {
            let response = IPCResponse(ok: false, message: "IPC is limited to the current user.")
            try? UnixSocket.writeAll(client, data: (try? IPCCodec.encode(response)) ?? Data())
        } catch let error as CLIParseError {
            let response = IPCResponse(ok: false, message: CLIParser.describe(error))
            try? UnixSocket.writeAll(client, data: (try? IPCCodec.encode(response)) ?? Data())
        } catch {
            let response = IPCResponse(ok: false, message: "Invalid local IPC request.")
            try? UnixSocket.writeAll(client, data: (try? IPCCodec.encode(response)) ?? Data())
        }
    }

    /// Bridges the blocking socket thread to the async handler without capturing mutable locals.
    private func invokeHandler(_ command: CLICommand) -> IPCResponse {
        let handler = self.handler
        let box = IPCResponseBox()
        Task.detached {
            let response = await handler(command)
            box.store(response)
            box.signal()
        }
        box.wait()
        return box.load()
    }

    private func isRunning() -> Bool {
        stateLock.withLock { running && listener >= 0 }
    }

    private func currentListener() -> Int32 {
        stateLock.withLock { listener }
    }
}

/// Lock-protected response slot shared by the socket thread and the detached handler task.
private final class IPCResponseBox: @unchecked Sendable {
    private let lock = NSLock()
    private let finished = DispatchSemaphore(value: 0)
    private var response = IPCResponse(ok: false, message: "IPC handler failed.")

    func store(_ response: IPCResponse) {
        lock.withLock {
            self.response = response
        }
    }

    func load() -> IPCResponse {
        lock.withLock { response }
    }

    func signal() {
        finished.signal()
    }

    func wait() {
        finished.wait()
    }
}
