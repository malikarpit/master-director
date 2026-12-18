import Foundation

/// User-controlled parameters on a route edge.
public struct RouteConfiguration: Hashable, Codable, Sendable {
    public var gain: Float = 1.0                     // Linear gain (0.0 = silence, 1.0 = unity)
    public var isMuted: Bool = false
    public var pan: Float = 0.0                      // -1.0 (left) to 1.0 (right), 0.0 = center
    public var isEnabled: Bool = true
    public var muteSource: Bool = true               // CATap muteBehavior (silence original output)
    public var channelMapping: ChannelMapping = .stereoDirect

    public init(
        gain: Float = 1.0,
        isMuted: Bool = false,
        pan: Float = 0.0,
        isEnabled: Bool = true,
        muteSource: Bool = true,
        channelMapping: ChannelMapping = .stereoDirect
    ) {
        self.gain = gain
        self.isMuted = isMuted
        self.pan = pan
        self.isEnabled = isEnabled
        self.muteSource = muteSource
        self.channelMapping = channelMapping
    }
}
