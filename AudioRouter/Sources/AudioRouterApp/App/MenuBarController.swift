import Foundation
import AppKit
import AudioRouterCore

/// Manages the system menu bar status item for background engine monitoring and quick access.
@MainActor
public final class MenuBarController: NSObject {
    private var statusItem: NSStatusItem?
    private let engine: any AudioRouterEngine
    private let onOpenMixer: () -> Void

    public init(engine: any AudioRouterEngine, onOpenMixer: @escaping () -> Void) {
        self.engine = engine
        self.onOpenMixer = onOpenMixer
        super.init()
        setupStatusItem()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "AudioRouter")
            button.imagePosition = .imageLeading
        }
        rebuildMenu()
    }

    public func rebuildMenu() {
        let menu = NSMenu()

        let headerItem = NSMenuItem(title: "AudioRouter — Running", action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)

        menu.addItem(NSMenuItem.separator())

        let openItem = NSMenuItem(title: "Open Mixer", action: #selector(openMixerClicked), keyEquivalent: "m")
        openItem.target = self
        menu.addItem(openItem)

        let graphItem = NSMenuItem(title: "Open Graph (M13)", action: nil, keyEquivalent: "g")
        graphItem.isEnabled = false
        menu.addItem(graphItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "Quit AudioRouter", action: #selector(quitClicked), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }

    @objc private func openMixerClicked() {
        onOpenMixer()
    }

    @objc private func quitClicked() {
        NSApplication.shared.terminate(nil)
    }
}
