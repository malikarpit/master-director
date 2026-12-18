import Foundation
import AudioRouterCore

/// Actor managing local IPC communication with the companion Safari Web Extension.
/// Normalizes raw JSON-RPC notifications into structured `BrowserSourceIdentity` domain entries.
public actor SafariIntegrationService: BrowserIntegrationProviding {

    private var activeTabs: [String: BrowserSourceIdentity] = [:]
    private var isConnected: Bool = false
    private var lastHeartbeat: Date?

    private let broadcaster = BroadcastStream<BrowserIPCMessage>()

    public init() {}

    /// Current snapshot of all discovered browser tab identities.
    public func activeIdentities() -> [BrowserSourceIdentity] {
        Array(activeTabs.values)
    }

    /// Asynchronous stream of browser tab identity and audible state mutations.
    public nonisolated func events() -> AsyncStream<BrowserIPCMessage> {
        broadcaster.subscribe()
    }

    /// Processes an incoming raw JSON-RPC payload from the browser extension.
    public func processIncomingMessage(_ message: BrowserIPCMessage) {
        lastHeartbeat = Date()
        isConnected = true

        switch message.method {
        case .handshake:
            break

        case .tabOpened, .tabUpdated, .tabAudibleChanged:
            if let payload = message.tab {
                let identity = BrowserSourceIdentity(
                    browser: .safari,
                    windowID: payload.windowID,
                    tabID: payload.tabID,
                    origin: payload.origin,
                    title: payload.title,
                    url: payload.url,
                    isAudible: payload.isAudible
                )
                activeTabs[payload.tabID] = identity
            }

        case .tabClosed:
            if let payload = message.tab {
                activeTabs.removeValue(forKey: payload.tabID)
            }

        case .heartbeat:
            break
        }

        broadcaster.yield(message)
    }

    /// Marks the extension connection as closed (e.g. browser exited).
    public func handleConnectionClosed() {
        isConnected = false
        activeTabs.removeAll()
        broadcaster.yield(BrowserIPCMessage(method: .tabClosed, tab: nil))
    }
}
