import XCTest
@testable import ControlRouterCore
@testable import ControlRouterKernel
@testable import ControlRouterModulation

final class ThreadSafetyTests: XCTestCase {

    func testConcurrentAtomicParameterAccess() {
        let params = AtomicControlParameters()
        let paramId = TargetParameterID("test.concurrent.volume")

        let iterations = 10_000
        let dispatchQueue = DispatchQueue(label: "com.audiorouter.test.concurrent", attributes: .concurrent)
        let group = DispatchGroup()

        // Writer Thread 1
        group.enter()
        dispatchQueue.async {
            for i in 0..<iterations {
                params.store(value: Float(i) / Float(iterations), for: paramId)
            }
            group.leave()
        }

        // Writer Thread 2
        group.enter()
        dispatchQueue.async {
            for i in (0..<iterations).reversed() {
                params.store(value: Float(i) / Float(iterations), for: paramId)
            }
            group.leave()
        }

        // Reader Thread 1
        group.enter()
        dispatchQueue.async {
            for _ in 0..<iterations {
                let val = params.load(for: paramId)
                XCTAssertGreaterThanOrEqual(val, 0.0)
                XCTAssertLessThanOrEqual(val, 1.0)
            }
            group.leave()
        }

        // Reader Thread 2
        group.enter()
        dispatchQueue.async {
            for _ in 0..<iterations {
                let val = params.load(for: paramId)
                XCTAssertGreaterThanOrEqual(val, 0.0)
                XCTAssertLessThanOrEqual(val, 1.0)
            }
            group.leave()
        }

        let result = group.wait(timeout: .now() + 5.0)
        XCTAssertEqual(result, .success, "Concurrent atomic read/write must complete without deadlock")
    }

    func testEngineLifecycleAndDispatch() async throws {
        let engine = DefaultControlRouterEngine(enableHardwareTaps: false)
        try await engine.start()

        let isRunning = await engine.isRunning
        XCTAssertTrue(isRunning)

        let binding = ControlBinding(
            sourcePortId: ControlPortID("test-port-1"),
            target: .audio(.masterVolume),
            profile: .audioFaderDefault
        )

        try await engine.dispatch(.addBinding(binding))

        let snapshot = await engine.currentSnapshot
        XCTAssertEqual(snapshot.activeBindings.count, 1)

        try await engine.stop()
        let isStopped = await engine.isRunning
        XCTAssertFalse(isStopped)
    }
}
