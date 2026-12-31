import Foundation
import Network
import SmokeOSCore

/// Off until paired. The Wi-Fi listener only accepts the configured clock's address.
@MainActor
final class ClockServer {
    typealias Handler = @MainActor (ClockRequest) -> (Int, Data)
    private let listener: NWListener
    private let key: String
    private let handler: Handler
    private var active = true
    private var connections = [ObjectIdentifier: NWConnection]()

    init(peer: IPv4Address, key: String, handler: @escaping Handler,
         status: @escaping @MainActor (String) -> Void) throws {
        self.key = key
        self.handler = handler
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = peer == .loopback ? .loopback : .wifi
        listener = try NWListener(using: parameters, on: 8767)
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard self?.active == true else { return }
                switch state {
                case .ready: status("Ready for \(peer) on Wi-Fi port 8767")
                case .waiting: status("Waiting for Wi-Fi")
                case .failed: status("Cannot listen on Wi-Fi. Check permissions and apply again.")
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor [weak self, connection] in
                guard let self, active, connections.count < 4,
                      case .hostPort(.ipv4(let address), _) = connection.endpoint,
                      address.rawValue == peer.rawValue else { connection.cancel(); return }
                connections[ObjectIdentifier(connection)] = connection
                connection.start(queue: .main)
                receive(connection, Data())
                Task { [weak self, weak connection] in
                    try? await Task.sleep(for: .seconds(12))
                    if let connection { self?.close(connection) }
                }
            }
        }
        listener.start(queue: .main)
    }

    func stop() {
        active = false
        listener.cancel()
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
    }

    private func close(_ connection: NWConnection) {
        connections.removeValue(forKey: ObjectIdentifier(connection))
        connection.cancel()
    }

    private func receive(_ connection: NWConnection, _ previous: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] chunk, _, done, error in
            Task { @MainActor [weak self, connection] in
                guard let self, active, connections[ObjectIdentifier(connection)] != nil else { return }
                guard let chunk, error == nil else { close(connection); return }
                let data = previous + chunk
                let request = ClockRequest.parse(data, key: key)
                let code: Int, body: Data
                switch request {
                case .more:
                    if done { close(connection) } else { receive(connection, data) }
                    return
                case .reject(let reason): (code, body) = (reason, Data())
                case .state, .audio, .homeState, .homeAudio: (code, body) = handler(request)
                }
                let header = "HTTP/1.1 \(code) \(code < 300 ? "OK" : "Error")\r\n" +
                    "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n" +
                    "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(header.utf8) + body, completion: .contentProcessed { [weak self] _ in
                    Task { @MainActor [weak self] in self?.close(connection) }
                })
            }
        }
    }

    static func privateAddress(_ value: String) -> IPv4Address? {
        guard let ip = IPv4Address(value) else { return nil }
        let octets = Array(ip.rawValue)
        guard octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1])) ||
              (octets[0] == 192 && octets[1] == 168) else { return nil }
        return ip
    }
}
