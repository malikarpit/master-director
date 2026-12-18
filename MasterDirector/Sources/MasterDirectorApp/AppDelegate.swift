import AppKit
import MasterDirectorEngine

/// macOS Application Delegate managing background engine lifecycle,
/// hardware permissions, and clean audio/video pipeline teardown.
@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    public let engine = DefaultMasterDirectorEngine(enableHardwareTaps: true, remoteServerPort: 8088)

    public func applicationDidFinishLaunching(_ notification: Notification) {
        print("[APP] MasterDirectorApp initialized. Booting carrier broadcast pipeline...")

        Task {
            do {
                try await engine.startStudio(profile: .cinema4KMaster)
                print("[APP] MasterDirector studio broadcast session started successfully.")
            } catch {
                print("[APP] Studio session startup warning: \(error.localizedDescription)")
            }
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        print("[APP] Terminating MasterDirectorApp. Flushing conduits and closing streams...")
        let sem = DispatchSemaphore(value: 0)
        Task {
            try? await self.engine.stopStudio()
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 2.0)
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in menu bar even if window is closed
        return false
    }
}
