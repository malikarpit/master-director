import SwiftUI
import AppKit
import AudioRouterCore
import AudioRouterAudio
import AudioRouterUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var menuBarController: MenuBarController?
    var environment: AppEnvironment?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Invariant: Closing the main mixer window must NOT quit AudioRouter or interrupt audio streaming.
        return false
    }
}

struct MainAppContainerView: View {
    @ObservedObject var environment: AppEnvironment

    var body: some View {
        MixerView(
            viewModel: environment.viewModel,
            graphViewModel: environment.graphViewModel
        )
    }
}

@main
struct AudioRouterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var environment = AppEnvironment()
    @Environment(\.openWindow) private var openWindow

    init() {}

    var body: some Scene {
        WindowGroup("AudioRouter", id: "main-window") {
            MainAppContainerView(environment: environment)
                .onAppear {
                    if appDelegate.menuBarController == nil {
                        appDelegate.environment = environment
                        appDelegate.menuBarController = MenuBarController(
                            engine: environment.engine,
                            onOpenMixer: {
                                NSApp.activate(ignoringOtherApps: true)
                                if let window = NSApp.windows.first(where: { $0.title.contains("AudioRouter") }) {
                                    window.makeKeyAndOrderFront(nil)
                                } else {
                                    openWindow(id: "main-window")
                                }
                            }
                        )
                    }
                    Task {
                        await environment.start()
                    }
                }
        }
        .windowResizability(.contentMinSize)
        .commands {
            SidebarCommands()
            CommandGroup(replacing: .appInfo) {
                Button("About AudioRouter") {
                    NSApp.orderFrontStandardAboutPanel(nil)
                }
            }
        }
    }
}
