import Testing
import Foundation
import AudioRouterCore

// ── Compile-Time Boundary Test: Only imports AudioRouterCore ──
// No CoreAudio, No AudioToolbox, No AudioDriverKit, No AudioRouterPlatform!

@Suite("M11 Domain Contract & Boundary Tests")
struct M11ContractDefinitionsTests {

    @Test("Gate 1 & 4: Compile-Time Boundary Test")
    func testCompileTimeBoundary() async throws {
        // Build a pure mock engine adhering strictly to the AudioRouterEngine protocol
        final class MockEngine: AudioRouterEngine, @unchecked Sendable {
            var currentRev = StateRevision(rawValue: 1)
            var storedRoutes: [Route] = []

            func snapshot() async -> AudioRouterSnapshot {
                AudioRouterSnapshot(
                    revision: currentRev,
                    sources: [],
                    destinations: [],
                    routes: storedRoutes,
                    graph: RoutingGraph(revision: currentRev),
                    execution: .inactive
                )
            }

            func send(_ command: AudioRouterCommand) async throws {
                switch command {
                case .createRoute(let cmd):
                    currentRev = currentRev.next()
                    let route = Route(
                        sourceID: cmd.sourceID,
                        destinationID: cmd.destinationID,
                        enabled: cmd.enabled,
                        gain: cmd.gain,
                        balance: cmd.balance
                    )
                    storedRoutes.append(route)
                default:
                    break
                }
            }

            func events() -> AsyncStream<AudioRouterEvent> {
                AsyncStream { $0.finish() }
            }

            func meters() -> AsyncStream<MeterSnapshot> {
                AsyncStream { $0.finish() }
            }

            func capabilities() async -> EngineCapabilities {
                .standard
            }

            func diagnostics() async -> DiagnosticsSnapshot {
                DiagnosticsSnapshot()
            }
        }

        let engine: any AudioRouterEngine = MockEngine()
        let snap = await engine.snapshot()
        #expect(snap.revision == StateRevision(rawValue: 1))

        let sourceA = SourceID()
        let destX = DestinationID()

        try await engine.send(.createRoute(CreateRouteCommand(
            sourceID: sourceA,
            destinationID: destX,
            gain: 0.8
        )))

        let updatedSnap = await engine.snapshot()
        #expect(updatedSnap.revision == StateRevision(rawValue: 2))
        #expect(updatedSnap.routes.count == 1)
        #expect(updatedSnap.routes.first?.sourceID == sourceA)
        #expect(updatedSnap.routes.first?.destinationID == destX)
        #expect(updatedSnap.routes.first?.gain == 0.8)
    }

    @Test("Gate 10: Persistence Compatibility Test (Domain JSON without Platform Pointers)")
    func testPersistenceCompatibility() throws {
        let routeID = RouteID()
        let sourceID = SourceID()
        let destID = DestinationID()

        let route = Route(
            id: routeID,
            sourceID: sourceID,
            destinationID: destID,
            enabled: true,
            gain: 0.95,
            balance: -0.25,
            channelMapping: .stereoDirect,
            latencyCompensation: LatencyCompensation(enabled: true, frames: 128)
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(route)
        let jsonString = String(decoding: data, as: UTF8.self)

        // Assert domain identifiers and parameters are present
        #expect(jsonString.contains(routeID.rawValue.uuidString))
        #expect(jsonString.contains(sourceID.rawValue.uuidString))
        #expect(jsonString.contains(destID.rawValue.uuidString))
        #expect(jsonString.contains("0.95"))
        #expect(jsonString.contains("-0.25"))

        // Assert zero platform/HAL pointer leakage
        #expect(!jsonString.contains("AudioObjectID"))
        #expect(!jsonString.contains("CATap"))
        #expect(!jsonString.contains("pointer"))
        #expect(!jsonString.contains("aggregateDevice"))

        // Roundtrip decode
        let decoder = JSONDecoder()
        let decoded = try decoder.decode(Route.self, from: data)
        #expect(decoded.id == routeID)
        #expect(decoded.sourceID == sourceID)
        #expect(decoded.destinationID == destID)
        #expect(decoded.gain == 0.95)
        #expect(decoded.balance == -0.25)
        #expect(decoded.enabled == true)
        #expect(decoded.latencyCompensation.frames == 128)
    }

    @Test("Gate 13: Revision Ordering Convergence Test")
    func testRevisionOrderingConvergence() {
        var observedRevision = StateRevision(rawValue: 10)

        func handleEventRevision(_ incoming: StateRevision) {
            if incoming > observedRevision {
                observedRevision = incoming
            }
        }

        // Newer event
        handleEventRevision(StateRevision(rawValue: 12))
        #expect(observedRevision == StateRevision(rawValue: 12))

        // Stale/out-of-order event must be discarded
        handleEventRevision(StateRevision(rawValue: 11))
        #expect(observedRevision == StateRevision(rawValue: 12))

        handleEventRevision(StateRevision(rawValue: 15))
        #expect(observedRevision == StateRevision(rawValue: 15))
    }

    @Test("Gate 18: Freeze Checklist Complete")
    func testFreezeChecklist() {
        // Verify all M11 types exist and instantiate with defaults
        let sourceID = SourceID()
        let destID = DestinationID()
        let routeID = RouteID()
        let nodeID = NodeID()
        let busID = BusID()
        let planID = ExecutionPlanID()
        let rev = StateRevision(rawValue: 1)

        #expect(sourceID.rawValue != destID.rawValue)
        #expect(routeID.rawValue != nodeID.rawValue)
        #expect(busID.rawValue != planID.rawValue)
        #expect(rev.next().rawValue == 2)

        let src = Source(
            id: sourceID,
            displayName: "Test Source",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.test.app"),
            capabilities: SourceCapabilities(identified: true, independentlyRoutable: true),
            availability: .available
        )
        #expect(src.availability.isAvailable)

        let dst = Destination(
            id: destID,
            displayName: "Test Output",
            kind: .physicalOutput,
            capabilities: DestinationCapabilities(outputChannelCount: 2),
            availability: .available
        )
        #expect(dst.capabilities.outputChannelCount == 2)

        let caps = EngineCapabilities.standard
        #expect(caps.nativeProcessCapture == true)
        #expect(caps.multiSourceRouting == true)
        #expect(caps.multiDestinationRouting == true)
    }
}
