import Testing
import Foundation
@testable import AudioRouterDiagnostics

@Suite("Resource Profiler & Benchmark Tests")
struct ResourceBenchmarkTests {

    @Test("ResourceProfiler samples valid Mach task memory and threads")
    func testResourceProfilerBasicSampling() {
        let profiler = ResourceProfiler()
        let sample = profiler.sample()

        #expect(sample.residentMemoryMB > 1.0)
        #expect(sample.virtualMemoryMB > 10.0)
        #expect(sample.threadCount >= 1)
        #expect(sample.cpuPercent >= 0.0)
    }

    @Test("ResourceProfiler benchmark aggregator computes valid percentiles")
    func testResourceProfilerBenchmarkRun() async {
        let profiler = ResourceProfiler()
        let maxProcessCPU = Double(max(4, ProcessInfo.processInfo.activeProcessorCount)) * 100.0
        let report = await profiler.runBenchmark(
            profileName: "Test Profile",
            durationSeconds: 0.6,
            intervalSeconds: 0.1,
            targetMaxCPU: maxProcessCPU,
            targetMaxMemoryMB: 1024.0,
            targetMaxThreads: 256
        )

        #expect(report.sampleCount >= 3)
        #expect(report.durationSeconds >= 0.5)
        #expect(report.avgCPU >= 0.0)
        #expect(report.p95CPU >= report.minCPU)
        #expect(report.p99CPU >= report.p95CPU)
        #expect(report.maxCPU >= report.p99CPU)
        #expect(report.maxMemoryMB >= report.initialMemoryMB || report.maxMemoryMB > 1.0)
        #expect(report.maxThreadCount >= 1)
        #expect(report.passedThresholds == true)
        #expect(!report.description.isEmpty)
    }
}
