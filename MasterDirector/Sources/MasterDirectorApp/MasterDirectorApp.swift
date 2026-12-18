import SwiftUI
import AppKit
import MasterDirectorUI
import MasterDirectorEngine

/// Carrier-grade native macOS Broadcast Studio Application integrating AudioRouter,
/// VisualRouter, ControlRouter, and StreamRouter with live MenuBarExtra tally and 120Hz ProMotion cockpit.
@main
struct MasterDirectorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var isLiveOnAir: Bool = true

    var body: some Scene {
        // Main Broadcast Studio Cockpit Window
        WindowGroup("Master Director — Broadcast Studio", id: "studio-main") {
            MasterStudioCockpitView(engine: appDelegate.engine)
                .frame(minWidth: 1080, minHeight: 720)
                .background(VisualEffectBackground())
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Master Director Studio") {
                    NSApp.orderFrontStandardAboutPanel()
                }
            }

            CommandMenu("Broadcast") {
                Button("Cut / Take (PGM)") {
                    Task {
                        try? await appDelegate.engine.dispatchMacro(macroId: "cut_transition")
                    }
                }
                .keyboardShortcut(.space, modifiers: [])

                Button("Toggle Program On-Air") {
                    isLiveOnAir.toggle()
                }
                .keyboardShortcut("b", modifiers: [.command])

                Divider()

                Button("Emergency Studio Panic") {
                    Task {
                        await appDelegate.engine.triggerEmergencyPanic()
                    }
                }
                .keyboardShortcut(.escape, modifiers: [])
            }
        }

        // macOS Native System Menu Bar Accessory (Tally & Quick Controls)
        MenuBarExtra("Master Director", systemImage: isLiveOnAir ? "record.circle.fill" : "circle.inset.filled") {
            VStack(alignment: .leading) {
                Text(isLiveOnAir ? "● PROGRAM ON-AIR" : "○ PREVIEW STANDBY")
                    .font(.system(size: 12, weight: .black, design: .monospaced))

                Divider()

                Button(isLiveOnAir ? "Stop Broadcasting" : "Go Live (On-Air)") {
                    isLiveOnAir.toggle()
                }

                Button("Cut / Take Transition") {
                    Task {
                        try? await appDelegate.engine.dispatchMacro(macroId: "cut_transition")
                    }
                }

                Button("Emergency Panic Mute") {
                    Task {
                        await appDelegate.engine.triggerEmergencyPanic()
                    }
                }

                Divider()

                Button("Open iPad Web Remote...") {
                    if let url = URL(string: "http://localhost:8088/") {
                        NSWorkspace.shared.open(url)
                    }
                }

                Divider()

                Button("Quit Master Director") {
                    NSApp.terminate(nil)
                }
                .keyboardShortcut("q", modifiers: [.command])
            }
        }
    }
}

/// Helper NSVisualEffectView providing native macOS dark vibrancy to the studio console
struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
