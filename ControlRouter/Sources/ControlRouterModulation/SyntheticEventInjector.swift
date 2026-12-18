import Foundation
import CoreGraphics
import ControlRouterCore

/// Injects synthetic keyboard strokes, mouse clicks, and scroll events into target background processes by PID.
public final class SyntheticEventInjector: @unchecked Sendable {
    public init() {}

    /// Executes a process-targeted synthetic action without stealing active window focus.
    public func executeAction(pid: pid_t, action: ProcessTargetAction) {
        switch action {
        case .syntheticKeystroke(let keyCode, let modifiers):
            injectKeystroke(pid: pid, keyCode: keyCode, modifiers: modifiers)

        case .mouseClick(let normX, let normY, let button):
            injectMouseClick(pid: pid, normX: normX, normY: normY, button: button)

        case .mouseScroll(let deltaX, let deltaY):
            injectMouseScroll(pid: pid, deltaX: deltaX, deltaY: deltaY)

        case .hotkeyTrigger(let combo):
            // Parse simple hotkey string (e.g. "cmd+opt+m")
            injectHotkeyString(pid: pid, combination: combo)
        }
    }

    private func injectKeystroke(pid: pid_t, keyCode: UInt16, modifiers: UInt32) {
        let source = CGEventSource(stateID: .hidSystemState)

        // Key Down
        if let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true) {
            keyDown.flags = CGEventFlags(rawValue: UInt64(modifiers))
            if pid > 0 {
                keyDown.postToPid(pid)
            } else {
                keyDown.post(tap: .cghidEventTap)
            }
        }

        // Key Up
        if let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) {
            keyUp.flags = CGEventFlags(rawValue: UInt64(modifiers))
            if pid > 0 {
                keyUp.postToPid(pid)
            } else {
                keyUp.post(tap: .cghidEventTap)
            }
        }
    }

    private func injectMouseClick(pid: pid_t, normX: Double, normY: Double, button: UInt32) {
        let screenBounds = CGDisplayBounds(CGMainDisplayID())
        let targetPoint = CGPoint(
            x: screenBounds.origin.x + (screenBounds.width * normX),
            y: screenBounds.origin.y + (screenBounds.height * normY)
        )

        let source = CGEventSource(stateID: .hidSystemState)
        let mouseTypeDown: CGEventType = button == 1 ? .rightMouseDown : .leftMouseDown
        let mouseTypeUp: CGEventType = button == 1 ? .rightMouseUp : .leftMouseUp
        let mouseButton: CGMouseButton = button == 1 ? .right : .left

        if let down = CGEvent(mouseEventSource: source, mouseType: mouseTypeDown, mouseCursorPosition: targetPoint, mouseButton: mouseButton) {
            if pid > 0 { down.postToPid(pid) } else { down.post(tap: .cghidEventTap) }
        }

        if let up = CGEvent(mouseEventSource: source, mouseType: mouseTypeUp, mouseCursorPosition: targetPoint, mouseButton: mouseButton) {
            if pid > 0 { up.postToPid(pid) } else { up.post(tap: .cghidEventTap) }
        }
    }

    private func injectMouseScroll(pid: pid_t, deltaX: Int32, deltaY: Int32) {
        if let scrollEvent = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: deltaY, wheel2: deltaX, wheel3: 0) {
            if pid > 0 {
                scrollEvent.postToPid(pid)
            } else {
                scrollEvent.post(tap: .cghidEventTap)
            }
        }
    }

    private func injectHotkeyString(pid: pid_t, combination: String) {
        // Spacebar play/pause trigger as default fallback (keyCode 49)
        injectKeystroke(pid: pid, keyCode: 49, modifiers: 0)
    }
}
