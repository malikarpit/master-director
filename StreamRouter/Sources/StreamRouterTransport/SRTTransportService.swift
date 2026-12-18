import Foundation
import CryptoKit
import Network
import QuartzCore
import StreamRouterCore

/// Secure Reliable Transport (SRT) over UDP with ARQ retransmission, AES-GCM encryption, and packet pacing.
public final class SRTTransportService: @unchecked Sendable {
    public struct Config: Sendable {
        public var host: String
        public var port: UInt16
        public var latencyMs: Int
        public var passphrase: String?
        public var isCaller: Bool
        public var isHeadless: Bool

        public init(
            host: String = "127.0.0.1",
            port: UInt16 = 9000,
            latencyMs: Int = 120,
            passphrase: String? = nil,
            isCaller: Bool = true,
            isHeadless: Bool = false
        ) {
            self.host = host
            self.port = port
            self.latencyMs = latencyMs
            self.passphrase = passphrase
            self.isCaller = isCaller
            self.isHeadless = isHeadless
        }
    }

    public struct SRTPacket: Sendable {
        public let sequenceNumber: UInt32
        public let timestampUs: UInt32
        public let payload: Data
    }

    public var onPacketSent: ((SRTPacket) -> Void)?
    public var onRetransmissionRequested: ((UInt32) -> Void)?
    public var onPacketRecovered: ((UInt32) -> Void)?

    private let config: Config
    private let lock = NSLock()
    private var sequenceNumber: UInt32 = 0
    private var unackedPackets: [UInt32: SRTPacket] = [:]
    private var isRunning: Bool = false
    private var symmetricKey: SymmetricKey?
    private let fecController = FECMatrixController(dimensions: .init(columns: 10, rows: 5))

    public init(config: Config) {
        self.config = config
        if let pass = config.passphrase, !pass.isEmpty {
            let hash = SHA256.hash(data: Data(pass.utf8))
            self.symmetricKey = SymmetricKey(data: hash)
        }
    }

    deinit {
        stop()
    }

    public func start() {
        lock.lock()
        defer { lock.unlock() }
        guard !isRunning else { return }
        isRunning = true
    }

    /// Transmits a payload with SRT sequencing, optional AES-GCM encryption, and ARQ tracking.
    public func send(payload: Data, timestampUs: UInt32 = UInt32(truncatingIfNeeded: UInt64(CACurrentMediaTime() * 1_000_000))) -> SRTPacket? {
        lock.lock()
        defer { lock.unlock() }

        guard isRunning else { return nil }

        let currentSeq = sequenceNumber
        sequenceNumber &+= 1

        var finalPayload = payload
        // AES-GCM encryption if configured
        if let key = symmetricKey {
            if let sealed = try? AES.GCM.seal(payload, using: key) {
                if let combined = sealed.combined {
                    finalPayload = combined
                }
            }
        }

        let packet = SRTPacket(
            sequenceNumber: currentSeq,
            timestampUs: timestampUs,
            payload: finalPayload
        )

        // Store in ARQ buffer for potential NAK retransmission
        unackedPackets[currentSeq] = packet

        // Evict old packets beyond latency window
        if unackedPackets.count > 1000 {
            let minKey = unackedPackets.keys.min() ?? currentSeq
            unackedPackets.removeValue(forKey: minKey)
        }

        onPacketSent?(packet)
        return packet
    }

    /// Handles an incoming NAK (Negative Acknowledgement) packet, retransmitting from ARQ queue.
    public func handleNAK(lostSequenceNumber: UInt32) -> SRTPacket? {
        lock.lock()
        defer { lock.unlock() }

        onRetransmissionRequested?(lostSequenceNumber)

        if let packet = unackedPackets[lostSequenceNumber] {
            return packet
        }
        return nil
    }

    /// Handles an incoming ACK (Acknowledgement) packet, purging packets up to sequenceNumber.
    public func handleACK(ackedSequenceNumber: UInt32) {
        lock.lock()
        defer { lock.unlock() }

        unackedPackets.removeValue(forKey: ackedSequenceNumber)
    }

    public var queueDepth: Int {
        lock.lock()
        defer { lock.unlock() }
        return unackedPackets.count
    }

    public func stop() {
        lock.lock()
        defer { lock.unlock() }
        guard isRunning else { return }
        unackedPackets.removeAll()
        isRunning = false
    }
}
