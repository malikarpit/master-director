import Foundation
import CoreAudio
import AudioRouterCore

extension PlatformObjectHandle {
    /// Create from a CoreAudio AudioObjectID
    public init(audioObjectID: AudioObjectID) {
        self.init(rawValue: audioObjectID)
    }

    /// Convert back to AudioObjectID for CoreAudio API calls
    public var audioObjectID: AudioObjectID {
        rawValue
    }
}
