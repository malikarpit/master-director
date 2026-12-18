import Foundation

/// Wire protocol payload describing a browser tab state change emitted by the companion extension.
public struct BrowserTabPayload: Codable, Sendable, Equatable {
    public let tabID: String
    public let windowID: String?
    public let url: String?
    public let origin: String?
    public let title: String?
    public let isAudible: Bool

    public init(
        tabID: String,
        windowID: String? = nil,
        url: String? = nil,
        origin: String? = nil,
        title: String? = nil,
        isAudible: Bool = false
    ) {
        self.tabID = tabID
        self.windowID = windowID
        self.url = url
        self.origin = origin
        self.title = title
        self.isAudible = isAudible
    }
}

/// JSON-RPC 2.0 compatible notification methods for browser tab events.
public enum BrowserIPCMessageType: String, Codable, Sendable {
    case handshake = "session_handshake"
    case tabOpened = "tab_opened"
    case tabUpdated = "tab_updated"
    case tabAudibleChanged = "tab_audible_changed"
    case tabClosed = "tab_closed"
    case heartbeat = "heartbeat"
}

/// Local IPC envelope message exchanged between the browser extension and AudioRouter host.
public struct BrowserIPCMessage: Codable, Sendable, Equatable {
    public let jsonrpc: String
    public let method: BrowserIPCMessageType
    public let tab: BrowserTabPayload?
    public let timestamp: Double

    public init(
        method: BrowserIPCMessageType,
        tab: BrowserTabPayload? = nil,
        timestamp: Double = Date().timeIntervalSince1970
    ) {
        self.jsonrpc = "2.0"
        self.method = method
        self.tab = tab
        self.timestamp = timestamp
    }

    /// Serializes message to UTF-8 JSON data.
    public func serialize() throws -> Data {
        let encoder = JSONEncoder()
        return try encoder.encode(self)
    }

    /// Deserializes JSON data into a `BrowserIPCMessage`.
    public static func deserialize(from data: Data) throws -> BrowserIPCMessage {
        let decoder = JSONDecoder()
        return try decoder.decode(BrowserIPCMessage.self, from: data)
    }
}

/// Protocol governing browser integration services.
public protocol BrowserIntegrationProviding: Sendable {
    func activeIdentities() async -> [BrowserSourceIdentity]
    func events() -> AsyncStream<BrowserIPCMessage>
}
