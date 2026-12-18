import Foundation

/// Public domain model representing an audio source.
public struct Source: Identifiable, Hashable, Codable, Sendable {
    public let id: SourceID
    public let displayName: String
    public let kind: SourceKind
    public let identity: SourceIdentity
    public let capabilities: SourceCapabilities
    public let format: AudioFormatDescriptor?
    public var availability: Availability

    public init(
        id: SourceID = SourceID(),
        displayName: String,
        kind: SourceKind,
        identity: SourceIdentity,
        capabilities: SourceCapabilities = SourceCapabilities(),
        format: AudioFormatDescriptor? = nil,
        availability: Availability = .available
    ) {
        self.id = id
        self.displayName = displayName
        self.kind = kind
        self.identity = identity
        self.capabilities = capabilities
        self.format = format
        self.availability = availability
    }
}

public enum SourceKind: String, Codable, Sendable {
    case application
    case process
    case deviceInput
    case virtual
    case bus
}

public enum BrowserKind: String, Codable, Sendable {
    case safari
    case chrome
    case arc
    case edge
    case other
}

public struct BrowserSourceIdentity: Hashable, Codable, Sendable {
    public let browser: BrowserKind
    public let windowID: String?
    public let tabID: String
    public let origin: String?
    public let title: String?
    public let url: String?
    public let isAudible: Bool

    public init(
        browser: BrowserKind = .safari,
        windowID: String? = nil,
        tabID: String,
        origin: String? = nil,
        title: String? = nil,
        url: String? = nil,
        isAudible: Bool = false
    ) {
        self.browser = browser
        self.windowID = windowID
        self.tabID = tabID
        self.origin = origin
        self.title = title
        self.url = url
        self.isAudible = isAudible
    }
}

public struct SourceIdentity: Hashable, Codable, Sendable {
    public let bundleIdentifier: String?
    public let processIdentifier: Int32?
    public let stablePlatformIdentifier: String?
    public let identityScope: IdentityScope
    public let browserIdentity: BrowserSourceIdentity?

    public init(
        bundleIdentifier: String? = nil,
        processIdentifier: Int32? = nil,
        stablePlatformIdentifier: String? = nil,
        identityScope: IdentityScope = .unknown,
        browserIdentity: BrowserSourceIdentity? = nil
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.processIdentifier = processIdentifier
        self.stablePlatformIdentifier = stablePlatformIdentifier
        self.identityScope = identityScope
        self.browserIdentity = browserIdentity
    }
}

public enum IdentityScope: String, Codable, Sendable {
    case application
    case process
    case stream
    case browserTab
    case unknown
}

public struct SourceCapabilities: Hashable, Codable, Sendable {
    public let identified: Bool
    public let independentlyRoutable: Bool
    public let supportsVolumeControl: Bool
    public let channelCount: Int?

    public init(
        identified: Bool = true,
        independentlyRoutable: Bool = true,
        supportsVolumeControl: Bool = true,
        channelCount: Int? = nil
    ) {
        self.identified = identified
        self.independentlyRoutable = independentlyRoutable
        self.supportsVolumeControl = supportsVolumeControl
        self.channelCount = channelCount
    }
}
