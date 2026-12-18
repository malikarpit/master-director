import Foundation

/// Groups one or more Core Audio process objects under a single application identity.
/// The `bundleID` is the grouping key; individual processes are runtime instances.
public struct ApplicationIdentity: Identifiable, Hashable, Sendable {
    public let bundleID: BundleID
    public var displayName: String
    public var processInstances: [ProcessRecord]
    public var id: BundleID { bundleID }

    /// True if any process instance has `isRunning == true`.
    public var isAudioActive: Bool {
        processInstances.contains { $0.isRunning }
    }

    /// Current operational audio state aggregated across all process instances.
    public var state: ProcessAudioState {
        if processInstances.isEmpty {
            return .unavailable
        }
        if processInstances.contains(where: { $0.isRunning }) {
            return .active
        }
        return .dormant
    }

    /// Whether any process instance currently exists that can be tapped.
    public var isCapturable: Bool {
        !processInstances.isEmpty
    }

    public init(
        bundleID: BundleID,
        displayName: String,
        processInstances: [ProcessRecord] = []
    ) {
        self.bundleID = bundleID
        self.displayName = displayName
        self.processInstances = processInstances
    }
}
