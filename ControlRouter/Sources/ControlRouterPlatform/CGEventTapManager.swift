import Foundation
import CoreGraphics
import ControlRouterCore

/// Low-level macOS CGEvent tap intercepting global keyboard hotkeys, mouse buttons, and scroll wheel deltas.
public final class CGEventTapManager: @unchecked Sendable {
    public var onSignal: ((ControlPortID, ControlSignal) -> Void)?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let lock = NSLock()
    private var isRunning: Bool = false

    public init() {}

    deinit {
        stop()
    }

    /// Starts global event monitoring. Requires macOS Accessibility permissions.
    public func start() {
        lock.lock()
        defer { lock.unlock() }

        guard !isRunning else { return }

        let eventMask: CGEventMask = (1 << CGEventType.keyDown.rawValue) |
                                     (1 << CGEventType.keyUp.rawValue) |
                                     (1 << CGEventType.scrollWheel.rawValue)

        let context = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: eventMask,
            callback: { proxy, type, event, refcon in
                guard let refcon = refcon else { return Unmanaged.passUnretained(event) }
                let this = Unmanaged<CGEventTapManager>.fromOpaque(refcon).takeUnretainedValue()
                return this.handleEvent(proxy: proxy, type: type, event: event)
            },
            userInfo: context
        ) else {
            print("CGEvent.tapCreate failed. Accessibility permission may be required.")
            return
        }

        self.eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.runLoopSource = source

        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        isRunning = true
    }

    public func stop() {
        lock.lock()
        defer { lock.unlock() }

        guard isRunning else { return }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        isRunning = false
    }

    private func handleEvent(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .keyDown {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let portId = ControlPortID("hotkey-key-\(keyCode)")
            onSignal?(portId, .digital(true))
        } else if type == .keyUp {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let portId = ControlPortID("hotkey-key-\(keyCode)")
            onSignal?(portId, .digital(false))
        } else if type == .scrollWheel {
            let deltaY = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
            if deltaY != 0 {
                let portId = ControlPortID("mouse-scroll-vertical")
                onSignal?(portId, .encoderTick(Int(deltaY)))
            }
        }

        // Pass through by default unless explicitly consumed
        return Unmanaged.passUnretained(event)
    }
}
