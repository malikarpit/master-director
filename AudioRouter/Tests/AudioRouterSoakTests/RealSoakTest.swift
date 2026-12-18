import Testing
import Foundation
import Darwin
import CoreAudio
@testable import AudioRouterCore
@testable import AudioRouterPlatform
@testable import AudioRouterAudio
@testable import AudioRouterDiagnostics

public struct SoakSnapshot: Sendable {
    public let timestamp: Date
    public let elapsedSeconds: Double
    public let residentSizeKB: Double
    public let cpuPercent: Double
    public let threadCount: Int
    public let machPortCount: Int
    public let fileDescriptorCount: Int
    public let activeTaps: Int
    public let activeAggregates: Int
    public let callbackCount: UInt64
    public let framesProcessed: UInt64
}

public struct SoakSummary: Sendable {
    public let sampleCount: Int
    public let totalDurationSeconds: Double
    public let minRSSKB: Double
    public let medianRSSKB: Double
    public let p95RSSKB: Double
    public let maxRSSKB: Double
    public let linearRegressionSlopeKBPerSec: Double
    public let baselineMachPorts: Int
    public let finalMachPorts: Int
    public let baselineFDs: Int
    public let finalFDs: Int
    public let totalFramesProcessed: UInt64
}

@Suite("AudioRouterSoakTests — Real CoreAudio Soak Test", .serialized, .enabled(if: ProcessInfo.processInfo.environment["RUN_HARDWARE_TESTS"] == "1"))
struct RealSoakTests {

    private func checkPreconditions() async -> (CoreAudioDeviceRegistry, CoreAudioProcessRegistry, DeviceRecord, ProcessRecord)? {
        let permManager = CapturePermissionManager()
        guard await permManager.currentState() == .authorized else {
            Issue.record("Screen & System Audio Recording permission not granted. Cannot run real CoreAudio soak test.")
            return nil
        }

        let devReg = CoreAudioDeviceRegistry()
        let devices = await devReg.currentDevices()
        guard let outputDevice = devices.first(where: { $0.direction == .output && $0.isAlive && $0.outputChannelCount >= 2 }) else {
            Issue.record("No live stereo output devices discovered. Cannot run real CoreAudio soak test.")
            return nil
        }

        let procReg = CoreAudioProcessRegistry()
        let processes = await procReg.currentProcesses()
        guard let targetProc = processes.first(where: { $0.isRunning && $0.bundleID != nil }) ?? processes.first(where: { $0.bundleID != nil }) else {
            Issue.record("No target audio processes discovered. Cannot run real CoreAudio soak test.")
            return nil
        }

        return (devReg, procReg, outputDevice, targetProc)
    }

    @Test("Real CoreAudio Route Endurance and Soak Stability")
    func testRealCoreAudioSoakStability() async throws {
        guard let (devReg, procReg, outputDevice, targetProc) = await checkPreconditions() else { return }

        // Configure duration:
        // 1. SOAK_DURATION_SECONDS (e.g. 5 for rapid verification)
        // 2. SOAK_DURATION_HOURS (e.g. 24 for full endurance)
        // 3. RUN_SOAK_TEST == "1" (defaults to 24h)
        // 4. Default for normal swift test runs: 3 seconds smoke endurance
        let durationSeconds: Double
        let isFullSoak: Bool
        if let secStr = ProcessInfo.processInfo.environment["SOAK_DURATION_SECONDS"], let s = Double(secStr) {
            durationSeconds = s
            isFullSoak = s >= 3600.0
        } else if let hrStr = ProcessInfo.processInfo.environment["SOAK_DURATION_HOURS"], let h = Double(hrStr) {
            durationSeconds = h * 3600.0
            isFullSoak = true
        } else if ProcessInfo.processInfo.environment["RUN_SOAK_TEST"] == "1" {
            durationSeconds = 24.0 * 3600.0
            isFullSoak = true
        } else {
            durationSeconds = 3.0
            isFullSoak = false
        }

        let sampleIntervalSeconds: Double = durationSeconds > 10.0 ? 30.0 : 1.0
        let totalSamples = max(1, Int(ceil(durationSeconds / sampleIntervalSeconds)))

        print("--- AudioRouter Real CoreAudio Soak Test ---")
        print("Duration: \(durationSeconds)s (\(String(format: "%.2f", durationSeconds / 3600.0)) hours), Sample Interval: \(sampleIntervalSeconds)s, Total Samples: \(totalSamples)")
        print("Output Device: \(outputDevice.name) [UID: \(outputDevice.uid)]")
        print("Source Process: \(targetProc.bundleID?.rawValue ?? "unknown") [PID: \(targetProc.pid)]")

        // Build route
        let dest = DestinationEndpoint(deviceUID: outputDevice.uid, displayName: outputDevice.name)
        let source = SourceEndpoint(
            bundleID: targetProc.bundleID!,
            processObjectID: targetProc.processObjectID,
            displayName: targetProc.bundleID!.rawValue
        )
        let route = Route(
            source: source,
            destination: dest,
            configuration: RouteConfiguration(gain: 1.0, isMuted: false, muteSource: false),
            desiredState: .active
        )
        let eventBus = EventBus()
        let tapMgr = ProcessTapManager()
        let aggMgr = AggregateDeviceManager()
        let runtime = AudioRuntime(tapManager: tapMgr, aggregateManager: aggMgr, eventBus: eventBus)
        let coordinator = GraphCoordinator(
            compiler: GraphCompiler(),
            runtime: runtime,
            deviceProvider: devReg,
            processProvider: procReg,
            eventBus: eventBus
        )

        // Setup CSV log file
        let fileManager = FileManager.default
        let resultsDir = URL(fileURLWithPath: "build/soak-results")
        try? fileManager.createDirectory(at: resultsDir, withIntermediateDirectories: true)
        let timestampFormatter = ISO8601DateFormatter()
        let logFileURL = resultsDir.appendingPathComponent("soak_log_\(Int(Date().timeIntervalSince1970)).csv")
        let csvHeader = "Timestamp,ElapsedSec,RSS_KB,CPU_Percent,Threads,MachPorts,FileDescriptors,ActiveTaps,ActiveAggregates,Callbacks,Frames\n"
        try? csvHeader.write(to: logFileURL, atomically: true, encoding: .utf8)

        let profiler = ResourceProfiler()
        var snapshots: [SoakSnapshot] = []
        let startTime = Date()

        // Apply graph and start real routing
        try await coordinator.applyGraph(routes: [route])

        guard let executor = await runtime.executor(for: route.id) as? NativeRouteExecutor else {
            Issue.record("Failed to obtain NativeRouteExecutor for active soak route")
            await coordinator.stopAll()
            return
        }

        #expect(await executor.state == .running, "Soak route must be running")

        // Sampling loop
        for sampleIndex in 0..<totalSamples {
            try await Task.sleep(for: .seconds(sampleIntervalSeconds))

            let sampleDate = Date()
            let elapsed = sampleDate.timeIntervalSince(startTime)
            let meter = executor.currentMeterReading()
            let profilerSample = profiler.sample()
            let rssKB = profilerSample.residentMemoryMB * 1024.0
            let machPorts = profiler.machPortCount()
            let fds = profiler.openFileDescriptorCount()
            let activeTaps = await tapMgr.activeTapCount
            let activeAggregates = await aggMgr.activeAggregateCount

            let snapshot = SoakSnapshot(
                timestamp: sampleDate,
                elapsedSeconds: elapsed,
                residentSizeKB: rssKB,
                cpuPercent: profilerSample.cpuPercent,
                threadCount: profilerSample.threadCount,
                machPortCount: machPorts,
                fileDescriptorCount: fds,
                activeTaps: activeTaps,
                activeAggregates: activeAggregates,
                callbackCount: meter.callbackCount,
                framesProcessed: meter.framesProcessed
            )
            snapshots.append(snapshot)

            // Append CSV row
            let row = String(
                format: "%@,%.2f,%.1f,%.2f,%d,%d,%d,%d,%d,%llu,%llu\n",
                timestampFormatter.string(from: sampleDate),
                elapsed,
                rssKB,
                profilerSample.cpuPercent,
                profilerSample.threadCount,
                machPorts,
                fds,
                activeTaps,
                activeAggregates,
                meter.callbackCount,
                meter.framesProcessed
            )
            if let handle = try? FileHandle(forWritingTo: logFileURL) {
                _ = handle.seekToEndOfFile()
                if let data = row.data(using: String.Encoding.utf8) {
                    handle.write(data)
                }
                try? handle.close()
            }

            if sampleIndex == 0 || (sampleIndex + 1) % 10 == 0 || sampleIndex == totalSamples - 1 {
                print("Soak sample \(sampleIndex + 1)/\(totalSamples) [\(String(format: "%.1f", elapsed))s]: RSS=\(String(format: "%.1f", rssKB / 1024.0)) MB, CPU=\(String(format: "%.1f", profilerSample.cpuPercent))%, Ports=\(machPorts), FDs=\(fds), Frames=\(meter.framesProcessed)")
            }
        }

        // Teardown
        await coordinator.stopAll()
        #expect(await runtime.activeExecutorCount == 0, "All executors must be torn down after soak")
        #expect(await tapMgr.activeTapCount == 0, "All taps must be destroyed after soak")
        #expect(await aggMgr.activeAggregateCount == 0, "All aggregate devices must be destroyed after soak")

        // Compute summary statistics
        guard !snapshots.isEmpty else {
            Issue.record("No snapshots collected during soak test")
            return
        }

        let sortedRSS = snapshots.map { $0.residentSizeKB }.sorted()
        let count = sortedRSS.count
        let minRSS = sortedRSS.first ?? 0
        let maxRSS = sortedRSS.last ?? 0
        let medianRSS = sortedRSS[count / 2]
        let p95Index = min(count - 1, Int(Double(count) * 0.95))
        let p95RSS = sortedRSS[p95Index]

        // OLS linear regression slope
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

        let baselinePorts = snapshots.first?.machPortCount ?? 0
        let finalPorts = snapshots.last?.machPortCount ?? 0
        let baselineFDs = snapshots.first?.fileDescriptorCount ?? 0
        let finalFDs = snapshots.last?.fileDescriptorCount ?? 0
        let totalFrames = snapshots.last?.framesProcessed ?? 0

        let summary = SoakSummary(
            sampleCount: count,
            totalDurationSeconds: snapshots.last?.elapsedSeconds ?? 0,
            minRSSKB: minRSS,
            medianRSSKB: medianRSS,
            p95RSSKB: p95RSS,
            maxRSSKB: maxRSS,
            linearRegressionSlopeKBPerSec: slope,
            baselineMachPorts: baselinePorts,
            finalMachPorts: finalPorts,
            baselineFDs: baselineFDs,
            finalFDs: finalFDs,
            totalFramesProcessed: totalFrames
        )

        print("--- Soak Test Summary ---")
        print("Samples: \(summary.sampleCount), Elapsed: \(String(format: "%.1f", summary.totalDurationSeconds))s")
        print("RSS: Min=\(String(format: "%.1f", summary.minRSSKB / 1024.0)) MB, Max=\(String(format: "%.1f", summary.maxRSSKB / 1024.0)) MB, Delta=\(String(format: "%+.1f", (summary.maxRSSKB - summary.minRSSKB) / 1024.0)) MB")
        print("OLS Regression Slope: \(String(format: "%.6f", summary.linearRegressionSlopeKBPerSec)) KB/s")
        print("Mach Ports: Baseline=\(summary.baselineMachPorts), Final=\(summary.finalMachPorts), Delta=\(summary.finalMachPorts - summary.baselineMachPorts)")
        print("File Descriptors: Baseline=\(summary.baselineFDs), Final=\(summary.finalFDs), Delta=\(summary.finalFDs - summary.baselineFDs)")
        print("Total Frames Processed: \(summary.totalFramesProcessed)")
        print("CSV Log: \(logFileURL.path)")

        let portGrowth = summary.finalMachPorts - summary.baselineMachPorts
        let fdGrowth = summary.finalFDs - summary.baselineFDs

        if isFullSoak {
            // M18 Spec Thresholds for long duration
            #expect(abs(summary.linearRegressionSlopeKBPerSec) <= 0.05, "Linear regression RSS slope must be <= 0.05 KB/s")
            #expect(summary.maxRSSKB - summary.minRSSKB < 50_000.0, "RSS growth must be under 50 MB over soak period")
            #expect(portGrowth <= 10, "Mach port growth must be <= 10 (growth was \(portGrowth))")
            #expect(fdGrowth <= 5, "File descriptor growth must be <= 5 (growth was \(fdGrowth))")
        } else {
            // Smoke test thresholds
            #expect(summary.maxRSSKB - summary.minRSSKB < 50_000.0, "Smoke RSS growth must be under 50 MB")
            #expect(portGrowth <= 25, "Mach port growth must be stable (growth was \(portGrowth))")
            #expect(fdGrowth <= 5, "FD count must be stable (growth was \(fdGrowth))")
        }
    }
}
