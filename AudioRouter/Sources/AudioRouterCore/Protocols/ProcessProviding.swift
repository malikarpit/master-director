import Foundation

/// Abstracts process discovery and application grouping.
public protocol ProcessProviding: Sendable {
    /// Stream of process snapshots — emits on initial subscription and every HAL notification.
    func observeProcesses() async -> AsyncStream<[ProcessRecord]>

    /// Current snapshot of all audio process records.
    func currentProcesses() async -> [ProcessRecord]

    /// Lookup a process record by OS PID.
    func process(for pid: pid_t) async -> ProcessRecord?

    /// Snapshot of all grouped applications.
    func applications() async -> [ApplicationIdentity]
}
