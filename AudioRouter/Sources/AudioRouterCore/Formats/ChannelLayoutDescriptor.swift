import Foundation

/// Semantic speaker and channel position labels according to Core Audio and ITU-R standards.
public enum ChannelLabel: String, Codable, Hashable, Sendable, CaseIterable {
    case left = "L"
    case right = "R"
    case center = "C"
    case lfe = "LFE"
    case leftSurround = "Ls"
    case rightSurround = "Rs"
    case centerSurround = "Cs"
    case leftRearSurround = "Rls"
    case rightRearSurround = "Rrs"
    case topFrontLeft = "Tfl"
    case topFrontRight = "Tfr"
    case discrete = "Discrete"
}

/// Explicit semantic channel layout topology descriptor.
public struct ChannelLayoutDescriptor: Codable, Hashable, Sendable, CustomStringConvertible {
    public let channels: [ChannelLabel]

    public var channelCount: Int { channels.count }

    public init(channels: [ChannelLabel]) {
        self.channels = channels
    }

    public static let mono = ChannelLayoutDescriptor(channels: [.center])
    public static let stereo = ChannelLayoutDescriptor(channels: [.left, .right])
    public static let quad = ChannelLayoutDescriptor(channels: [.left, .right, .leftSurround, .rightSurround])
    public static let surround51 = ChannelLayoutDescriptor(channels: [.left, .right, .center, .lfe, .leftSurround, .rightSurround])
    public static let surround5_1 = surround51
    public static let surround71 = ChannelLayoutDescriptor(channels: [.left, .right, .center, .lfe, .leftRearSurround, .rightRearSurround, .leftSurround, .rightSurround])

    /// Derives the canonical default layout matching the given channel count.
    public static func defaultLayout(for count: Int) -> ChannelLayoutDescriptor {
        switch count {
        case 1:
            return .mono
        case 2:
            return .stereo
        case 4:
            return .quad
        case 6:
            return .surround51
        case 8:
            return .surround71
        default:
            return ChannelLayoutDescriptor(channels: Array(repeating: .discrete, count: count))
        }
    }

    public var description: String {
        channels.map(\.rawValue).joined(separator: "-")
    }
}
