import Foundation
import StreamRouterCore
import StreamRouterTransport
import ControlRouterCore

/// Bidirectional Tally feedback bridge linking NDI and broadcast session tally states
/// to physical Stream Deck key LEDs and MIDI control surface feedback indicators.
public final class HardwareTallyFeedbackBridge: @unchecked Sendable {
    public enum TallyMode: String, Sendable {
        case program = "Program (On-Air)"
        case preview = "Preview (Cued)"
        case inactive = "Inactive"
    }

    public struct TallyLEDColor: Sendable, Equatable {
        public let red: UInt8
        public let green: UInt8
        public let blue: UInt8

        public static let programRed = TallyLEDColor(red: 255, green: 0, blue: 0)
        public static let previewGreen = TallyLEDColor(red: 0, green: 255, blue: 0)
        public static let inactiveGray = TallyLEDColor(red: 40, green: 40, blue: 40)
    }

    public var onLEDColorChanged: ((TallyLEDColor, TallyMode) -> Void)?

    private let lock = NSLock()
    private var currentMode: TallyMode = .inactive
    private var currentColor: TallyLEDColor = .inactiveGray

    public init() {}

    /// Ingests updated Program & Preview tally flags from StreamRouter / NDI.
    public func updateTally(isProgram: Bool, isPreview: Bool) {
        lock.lock()
        let mode: TallyMode
        let color: TallyLEDColor

        if isProgram {
            mode = .program
            color = .programRed
        } else if isPreview {
            mode = .preview
            color = .previewGreen
        } else {
            mode = .inactive
            color = .inactiveGray
        }

        let changed = (mode != currentMode)
        currentMode = mode
        currentColor = color
        lock.unlock()

        if changed {
            onLEDColorChanged?(color, mode)
        }
    }

    public var activeMode: TallyMode {
        lock.lock()
        defer { lock.unlock() }
        return currentMode
    }

    public var activeColor: TallyLEDColor {
        lock.lock()
        defer { lock.unlock() }
        return currentColor
    }
}
