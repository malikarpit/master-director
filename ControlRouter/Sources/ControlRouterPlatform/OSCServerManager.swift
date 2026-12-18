import Foundation
import Network
import ControlRouterCore

/// Low-latency Open Sound Control (OSC) UDP network server and client engine.
public final class OSCServerManager: @unchecked Sendable {
    public var onSignal: ((ControlPortID, ControlSignal) -> Void)?

    private var listener: NWListener?
    private let port: NWEndpoint.Port
    private let queue = DispatchQueue(label: "com.audiorouter.control.osc", qos: .userInteractive)
    private let lock = NSLock()
    private var isRunning: Bool = false

    public init(port: UInt16 = 8000) {
        self.port = NWEndpoint.Port(rawValue: port) ?? .init(integerLiteral: 8000)
    }

    deinit {
        stop()
    }

    /// Starts the UDP listener socket for receiving OSC packets.
    public func start() {
        lock.lock()
        defer { lock.unlock() }

        guard !isRunning else { return }

        do {
            let params = NWParameters.udp
            params.allowLocalEndpointReuse = true
            let listener = try NWListener(using: params, on: port)

            listener.newConnectionHandler = { [weak self] connection in
                self?.handleNewConnection(connection)
            }

            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    break
                default:
                    break
                }
            }

            listener.start(queue: queue)
            self.listener = listener
            self.isRunning = true
        } catch {
            print("Failed to start OSC UDP listener: \(error)")
        }
    }

    public func stop() {
        lock.lock()
        defer { lock.unlock() }

        guard isRunning else { return }
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    // MARK: - Internal Packet Handling

    private func handleNewConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveNextPacket(from: connection)
    }

    private func receiveNextPacket(from connection: NWConnection) {
        connection.receiveMessage { [weak self] content, context, isComplete, error in
            if let data = content, !data.isEmpty {
                self?.parseOSCPacket(data)
            }
            if error == nil {
                self?.receiveNextPacket(from: connection)
            }
        }
    }

    /// Parses an incoming binary OSC datagram.
    public func parseOSCPacket(_ data: Data) {
        guard let addressEnd = data.firstIndex(of: 0) else { return }
        guard let address = String(data: data.subdata(in: 0..<addressEnd), encoding: .utf8) else { return }

        // Align to 4-byte boundary
        var offset = (addressEnd + 4) & ~0x03
        guard offset < data.count else { return }

        // Read Type Tag String (starts with ',')
        guard data[offset] == 0x2C else { return } // ','
        guard let tagEnd = data[offset...].firstIndex(of: 0) else { return }
        guard let typeTags = String(data: data.subdata(in: offset..<tagEnd), encoding: .utf8) else { return }

        offset = (tagEnd + 4) & ~0x03

        // Parse arguments based on type tags
        let portId = ControlPortID("osc-\(address.replacingOccurrences(of: "/", with: "."))")

        for tag in typeTags.dropFirst() {
            switch tag {
            case "f": // 32-bit Float
                guard offset + 4 <= data.count else { return }
                let rawBits = data.subdata(in: offset..<offset + 4).withUnsafeBytes { $0.load(as: UInt32.self) }
                let floatVal = Float(bitPattern: UInt32(bigEndian: rawBits))
                onSignal?(portId, .continuous(floatVal))
                offset += 4

            case "i": // 32-bit Integer
                guard offset + 4 <= data.count else { return }
                let rawBits = data.subdata(in: offset..<offset + 4).withUnsafeBytes { $0.load(as: Int32.self) }
                let intVal = Int32(bigEndian: rawBits)
                onSignal?(portId, .digital(intVal != 0))
                offset += 4

            default:
                break
            }
        }
    }
}
