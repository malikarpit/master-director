import Foundation
/// Opaque handle to an active process audio tap.
public struct TapHandle: Sendable, Hashable {
    public let tapObjectID: PlatformObjectHandle
    public let tapUID: String

    public init(tapObjectID: PlatformObjectHandle, tapUID: String) {
        self.tapObjectID = tapObjectID
        self.tapUID = tapUID
    }
}

/// Abstracts process audio capture (tap creation/destruction).
public protocol CaptureProviding: Sendable {
    /// Creates a process tap for the specified HAL process object.
    func createTap(
        processObjectID: PlatformObjectHandle,
        name: String,
        muteSource: Bool
    ) async throws -> TapHandle

    /// Destroys a previously created tap handle.
    func destroyTap(_ handle: TapHandle) async throws
}
