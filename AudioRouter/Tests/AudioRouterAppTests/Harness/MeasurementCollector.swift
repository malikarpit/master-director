import Foundation
import Darwin
import MachO

public struct ResourceSnapshot: Sendable {
    public let timestamp: Date
    public let elapsedSeconds: Double
    public let residentSizeKB: Double
    public let threadCount: Int
    public let machPortCount: Int
    public let fileDescriptorCount: Int
    public let activeTaps: Int
    public let activeAggregates: Int
}

public struct StatisticalSummary: Sendable {
    public let sampleCount: Int
    public let minRSSKB: Double
    public let medianRSSKB: Double
    public let p95RSSKB: Double
    public let maxRSSKB: Double
    public let linearRegressionSlopeKBPerSec: Double
    public let baselineMachPorts: Int
    public let finalMachPorts: Int
    public let baselineFDs: Int
    public let finalFDs: Int
}

/// Collects Mach task info, open file descriptors, and computes OLS slope trends
public final class MeasurementCollector: @unchecked Sendable {

    private let lock = NSLock()
    private let startTime: Date
    private var snapshots: [ResourceSnapshot] = []

    public init() {
        self.startTime = Date()
    }

    /// Captures a live resource snapshot of the current process
    public func sample(simulatedElapsedSeconds: Double? = nil, activeTaps: Int = 0, activeAggregates: Int = 0) -> ResourceSnapshot {
        let now = Date()
        let elapsed = simulatedElapsedSeconds ?? now.timeIntervalSince(startTime)

        // 1. Query Mach task basic info for RSS and Mach ports
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / 4)
        let kerr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }

        let rssKB = kerr == KERN_SUCCESS ? Double(info.resident_size) / 1024.0 : 0.0

        // 2. Query thread count
        var threadList: thread_act_array_t?
        var threadCount: mach_msg_type_number_t = 0
        let threadErr = task_threads(mach_task_self_, &threadList, &threadCount)
        if threadErr == KERN_SUCCESS, let threadList = threadList {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: threadList), vm_size_t(threadCount * UInt32(MemoryLayout<thread_t>.size)))
        }

        // 3. Query Mach port count
        var portNames: mach_port_name_array_t?
        var portCount: mach_msg_type_number_t = 0
        var portTypes: mach_port_type_array_t?
        var portTypeCount: mach_msg_type_number_t = 0
        let portErr = mach_port_names(mach_task_self_, &portNames, &portCount, &portTypes, &portTypeCount)
        if portErr == KERN_SUCCESS {
            if let portNames = portNames {
                vm_deallocate(mach_task_self_, vm_address_t(bitPattern: portNames), vm_size_t(portCount * UInt32(MemoryLayout<mach_port_name_t>.size)))
            }
            if let portTypes = portTypes {
                vm_deallocate(mach_task_self_, vm_address_t(bitPattern: portTypes), vm_size_t(portTypeCount * UInt32(MemoryLayout<mach_port_type_t>.size)))
            }
        }

        // 4. Query Open File Descriptors
        let fdCount = getOpenFileDescriptorCount()

        let snapshot = ResourceSnapshot(
            timestamp: now,
            elapsedSeconds: elapsed,
            residentSizeKB: rssKB,
            threadCount: Int(threadCount),
            machPortCount: Int(portCount),
            fileDescriptorCount: fdCount,
            activeTaps: activeTaps,
            activeAggregates: activeAggregates
        )

        lock.lock()
        snapshots.append(snapshot)
        lock.unlock()

        return snapshot
    }

    /// Computes summary statistics and Ordinary Least Squares linear regression slope
    public func computeSummary() -> StatisticalSummary {
        lock.lock()
        defer { lock.unlock() }

        guard !snapshots.isEmpty else {
            return StatisticalSummary(
                sampleCount: 0, minRSSKB: 0, medianRSSKB: 0, p95RSSKB: 0, maxRSSKB: 0,
                linearRegressionSlopeKBPerSec: 0, baselineMachPorts: 0, finalMachPorts: 0, baselineFDs: 0, finalFDs: 0
            )
        }

        let sortedRSS = snapshots.map { $0.residentSizeKB }.sorted()
        let count = sortedRSS.count
        let minRSS = sortedRSS.first ?? 0
        let maxRSS = sortedRSS.last ?? 0
        let medianRSS = sortedRSS[count / 2]
        let p95Index = min(count - 1, Int(Double(count) * 0.95))
        let p95RSS = sortedRSS[p95Index]

        // Calculate OLS slope: beta1 = sum((t_i - mean_t) * (y_i - mean_y)) / sum((t_i - mean_t)^2)
        var meanT: Double = 0
        var meanY: Double = 0
        for s in snapshots {
            meanT += s.elapsedSeconds
            meanY += s.residentSizeKB
        }
        meanT /= Double(count)
        meanY /= Double(count)

        var numerator: Double = 0
        var denominator: Double = 0
        for s in snapshots {
            let dt = s.elapsedSeconds - meanT
            let dy = s.residentSizeKB - meanY
            numerator += dt * dy
            denominator += dt * dt
        }

        let slope = denominator > 0.0001 ? (numerator / denominator) : 0.0

        return StatisticalSummary(
            sampleCount: count,
            minRSSKB: minRSS,
            medianRSSKB: medianRSS,
            p95RSSKB: p95RSS,
            maxRSSKB: maxRSS,
            linearRegressionSlopeKBPerSec: slope,
            baselineMachPorts: snapshots.first?.machPortCount ?? 0,
            finalMachPorts: snapshots.last?.machPortCount ?? 0,
            baselineFDs: snapshots.first?.fileDescriptorCount ?? 0,
            finalFDs: snapshots.last?.fileDescriptorCount ?? 0
        )
    }

    private func getOpenFileDescriptorCount() -> Int {
        // Fallback or proc_pidinfo
        var count = 0
        for fd in 0..<1024 {
            var flags: Int32 = 0
            if fcntl(Int32(fd), F_GETFD, &flags) != -1 {
                count += 1
            }
        }
        return count
    }
}
