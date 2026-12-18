import Foundation
import Darwin

/// A single point-in-time resource consumption sample.
public struct ResourceSample: Sendable, Codable {
    public let timestamp: Date
    public let cpuPercent: Double
    public let residentMemoryMB: Double
    public let virtualMemoryMB: Double
    public let threadCount: Int

    public init(
        timestamp: Date = Date(),
        cpuPercent: Double,
        residentMemoryMB: Double,
        virtualMemoryMB: Double,
        threadCount: Int
    ) {
        self.timestamp = timestamp
        self.cpuPercent = cpuPercent
        self.residentMemoryMB = residentMemoryMB
        self.virtualMemoryMB = virtualMemoryMB
        self.threadCount = threadCount
    }
}

/// Aggregate performance benchmark summary.
public struct ResourceBenchmarkReport: Sendable, Codable, CustomStringConvertible {
    public let profileName: String
    public let sampleCount: Int
    public let durationSeconds: Double
    public let minCPU: Double
    public let avgCPU: Double
    public let maxCPU: Double
    public let p95CPU: Double
    public let p99CPU: Double
    public let initialMemoryMB: Double
    public let finalMemoryMB: Double
    public let maxMemoryMB: Double
    public let memoryDeltaMB: Double
    public let maxThreadCount: Int
    public let passedThresholds: Bool

    public var description: String {
        let status = passedThresholds ? "PASSED" : "FAILED"
        return """
        ================================================================================
        Benchmark Profile: \(profileName) [\(status)]
        --------------------------------------------------------------------------------
        Duration:           \(String(format: "%.1f", durationSeconds))s (\(sampleCount) samples)
        CPU Usage:          Avg: \(String(format: "%.2f", avgCPU))% | p95: \(String(format: "%.2f", p95CPU))% | Max: \(String(format: "%.2f", maxCPU))%
        Resident RAM (RSS): Initial: \(String(format: "%.1f", initialMemoryMB)) MB | Max: \(String(format: "%.1f", maxMemoryMB)) MB | Delta: \(String(format: "%+.2f", memoryDeltaMB)) MB
        Thread Count:       Max: \(maxThreadCount)
        ================================================================================
        """
    }
}

/// Real-time Mach task resource profiler for CPU, memory, and thread metrics.
public final class ResourceProfiler: @unchecked Sendable {
    public init() {}

    /// Samples current process resource utilization.
    public func sample() -> ResourceSample {
        let (residentMB, virtualMB) = sampleMemory()
        let (cpu, threads) = sampleCPUAndThreads()
        return ResourceSample(
            cpuPercent: cpu,
            residentMemoryMB: residentMB,
            virtualMemoryMB: virtualMB,
            threadCount: threads
        )
    }

    /// Collects samples over a given duration at a specified interval,
    /// then computes statistical percentiles and pass/fail thresholds.
    public func runBenchmark(
        profileName: String,
        durationSeconds: Double,
        warmupSeconds: Double = 0.5,
        intervalSeconds: Double = 0.5,
        targetMaxCPU: Double,
        targetMaxMemoryMB: Double,
        targetMaxThreads: Int
    ) async -> ResourceBenchmarkReport {
        if warmupSeconds > 0 {
            try? await Task.sleep(nanoseconds: UInt64(warmupSeconds * 1_000_000_000))
        }

        var samples: [ResourceSample] = []
        let startTime = Date()
        let endTime = startTime.addingTimeInterval(durationSeconds)

        while Date() < endTime {
            samples.append(sample())
            try? await Task.sleep(nanoseconds: UInt64(intervalSeconds * 1_000_000_000))
        }

        if samples.isEmpty {
            samples.append(sample())
        }

        let actualDuration = Date().timeIntervalSince(startTime)
        let cpus = samples.map(\.cpuPercent).sorted()
        let rams = samples.map(\.residentMemoryMB)
        let threads = samples.map(\.threadCount)

        let minCPU = cpus.first ?? 0.0
        let maxCPU = cpus.last ?? 0.0
        let avgCPU = cpus.reduce(0.0, +) / Double(cpus.count)
        let p95CPU = percentile(cpus, p: 0.95)
        let p99CPU = percentile(cpus, p: 0.99)

        let initialRAM = rams.first ?? 0.0
        let finalRAM = rams.last ?? 0.0
        let maxRAM = rams.max() ?? 0.0
        let deltaRAM = finalRAM - initialRAM
        let maxThreads = threads.max() ?? 1

        let passed = avgCPU <= targetMaxCPU && maxRAM <= targetMaxMemoryMB && maxThreads <= targetMaxThreads

        return ResourceBenchmarkReport(
            profileName: profileName,
            sampleCount: samples.count,
            durationSeconds: actualDuration,
            minCPU: minCPU,
            avgCPU: avgCPU,
            maxCPU: maxCPU,
            p95CPU: p95CPU,
            p99CPU: p99CPU,
            initialMemoryMB: initialRAM,
            finalMemoryMB: finalRAM,
            maxMemoryMB: maxRAM,
            memoryDeltaMB: deltaRAM,
            maxThreadCount: maxThreads,
            passedThresholds: passed
        )
    }

    private func sampleMemory() -> (residentMB: Double, virtualMB: Double) {
        var taskInfo = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / 4)
        let kerr = withUnsafeMutablePointer(to: &taskInfo) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }

        guard kerr == KERN_SUCCESS else {
            return (0.0, 0.0)
        }

        let residentMB = Double(taskInfo.resident_size) / (1024.0 * 1024.0)
        let virtualMB = Double(taskInfo.virtual_size) / (1024.0 * 1024.0)
        return (residentMB, virtualMB)
    }

    private func sampleCPUAndThreads() -> (cpuPercent: Double, threadCount: Int) {
        var threadList: thread_act_array_t?
        var threadCount: mach_msg_type_number_t = 0
        let kerr = task_threads(mach_task_self_, &threadList, &threadCount)

        guard kerr == KERN_SUCCESS, let threadList else {
            return (0.0, 1)
        }

        var totalCPU: Double = 0.0
        let count = Int(threadCount)

        for i in 0..<count {
            let thread = threadList[i]
            var threadInfo = thread_basic_info()
            var infoCount = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<natural_t>.size)

            let infoKerr = withUnsafeMutablePointer(to: &threadInfo) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(infoCount)) {
                    Darwin.thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &infoCount)
                }
            }

            if infoKerr == KERN_SUCCESS {
                if (threadInfo.flags & TH_FLAGS_IDLE) == 0 {
                    totalCPU += Double(threadInfo.cpu_usage) / Double(TH_USAGE_SCALE) * 100.0
                }
            }
            mach_port_deallocate(mach_task_self_, thread)
        }

        vm_deallocate(
            mach_task_self_,
            vm_address_t(UInt(bitPattern: threadList)),
            vm_size_t(count * MemoryLayout<thread_act_t>.size)
        )

        return (totalCPU, count)
    }

    /// Returns the number of open file descriptors currently held by the process.
    public func openFileDescriptorCount() -> Int {
        var count = 0
        let maxFds = min(getdtablesize(), 1024)
        for fd in 0..<maxFds {
            if fcntl(fd, F_GETFD) != -1 {
                count += 1
            }
        }
        return count
    }

    /// Returns the number of active Mach ports held by the task.
    public func machPortCount() -> Int {
        var portNames: mach_port_name_array_t?
        var portCount: mach_msg_type_number_t = 0
        var portTypes: mach_port_type_array_t?
        var typeCount: mach_msg_type_number_t = 0
        let kerr = mach_port_names(mach_task_self_, &portNames, &portCount, &portTypes, &typeCount)
        guard kerr == KERN_SUCCESS, let portNames else { return 0 }

        let count = Int(portCount)
        vm_deallocate(
            mach_task_self_,
            vm_address_t(UInt(bitPattern: portNames)),
            vm_size_t(count * MemoryLayout<mach_port_name_t>.size)
        )
        if let portTypes {
            vm_deallocate(
                mach_task_self_,
                vm_address_t(UInt(bitPattern: portTypes)),
                vm_size_t(Int(typeCount) * MemoryLayout<mach_port_type_t>.size)
            )
        }
        return count
    }

    private func percentile(_ sorted: [Double], p: Double) -> Double {
        guard !sorted.isEmpty else { return 0.0 }
        let idx = Int(Double(sorted.count - 1) * p)
        return sorted[max(0, min(sorted.count - 1, idx))]
    }
}
