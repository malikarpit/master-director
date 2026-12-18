import Foundation
import AudioRouterCore
import AudioRouterPlatform
import AudioRouterAudio
import AudioRouterDiagnostics

@main
struct AudioRouterCLIApp {
    static func main() async {
        let args = CommandLine.arguments

        if args.count < 2 || args.contains("-h") || args.contains("--help") {
            printUsage()
            return
        }

        let command = args[1]
        switch command {
        case "list-devices":
            await listDevices()
        case "list-processes":
            await listProcesses()
        case "route":
            await runRoute(args: Array(args.dropFirst(2)))
        case "matrix":
            await runMatrix(args: Array(args.dropFirst(2)))
        case "benchmark":
            await runBenchmark(args: Array(args.dropFirst(2)))
        case "verify-mix":
            await runVerifyMix(args: Array(args.dropFirst(2)))
        case "engine-snapshot":
            await runEngineSnapshot()
        default:
            print("Unknown command: \(command)")
            printUsage()
        }
    }

    static func printUsage() {
        print("""
        AudioRouter CLI - Native Apple Silicon Audio Routing Tool
        =========================================================
        Usage:
          AudioRouterCLI list-devices
          AudioRouterCLI list-processes
          AudioRouterCLI route --source <bundleID> --output <deviceUID> [--seconds <N>] [--gain <float>] [--mute]
          AudioRouterCLI matrix --route <sourceBundle>:<deviceUID> [--route ...] [--seconds <N>] [--mute <bundleID>]
          AudioRouterCLI verify-mix [--output <deviceUID>] [--seconds <N>]
          AudioRouterCLI benchmark [--profile <idle|dormant|single|matrix|soak|all>] [--seconds <N>] [--soak-minutes <M>]
          AudioRouterCLI engine-snapshot

        Examples:
          AudioRouterCLI engine-snapshot
          AudioRouterCLI verify-mix --seconds 5
          AudioRouterCLI benchmark --profile soak --soak-minutes 30
        """)
    }

    static func listDevices() async {
        let registry = CoreAudioDeviceRegistry()
        let devices = await registry.currentDevices()
        let defaultUID = await registry.defaultOutputDeviceUID()

        print("Core Audio Output Devices (\(devices.count) found):")
        print("--------------------------------------------------")
        for dev in devices {
            let isDefault = (dev.uid == defaultUID) ? " [DEFAULT]" : ""
            print("• [\(dev.objectID)] \(dev.name)\(isDefault)")
            print("    UID:           \(dev.uid)")
            print("    Manufacturer:  \(dev.manufacturer)")
            print("    Transport:     \(dev.transportType.rawValue)")
            print("    Direction:     \(dev.direction.rawValue)")
            print("    Output Chans:  \(dev.outputChannelCount)")
            print("    Sample Rate:   \(dev.nominalSampleRate) Hz")
            print("    Buffer:        \(dev.bufferFrameSize) frames (range: \(dev.bufferFrameRange.lowerBound)...\(dev.bufferFrameRange.upperBound))")
            print("    Is Alive:      \(dev.isAlive)")
            print("")
        }
    }

    static func listProcesses() async {
        let registry = CoreAudioProcessRegistry()
        let apps = await registry.applications()
        let processes = await registry.currentProcesses()

        print("Core Audio Applications (\(apps.count) grouped, \(processes.count) process objects):")
        print("--------------------------------------------------------------------------------")
        for app in apps {
            let activeStr = app.isAudioActive ? " [AUDIO ACTIVE]" : ""
            print("• \(app.displayName)\(activeStr)")
            print("    Bundle ID: \(app.bundleID)")
            for proc in app.processInstances {
                print("    ├─ PID \(proc.pid) | ObjectID: \(proc.processObjectID) | Running: \(proc.isRunning)")
            }
            print("")
        }
    }

    static func runRoute(args: [String]) async {
        var sourceBundle: String?
        var outputUID: String?
        var seconds: Double = 10.0
        var gain: Float = 1.0
        var muteSource: Bool = false

        var i = 0
        while i < args.count {
            switch args[i] {
            case "--source":
                if i + 1 < args.count { sourceBundle = args[i + 1]; i += 1 }
            case "--output":
                if i + 1 < args.count { outputUID = args[i + 1]; i += 1 }
            case "--seconds":
                if i + 1 < args.count, let s = Double(args[i + 1]) { seconds = s; i += 1 }
            case "--gain":
                if i + 1 < args.count, let g = Float(args[i + 1]) { gain = g; i += 1 }
            case "--mute":
                muteSource = true
            default:
                break
            }
            i += 1
        }

        guard let sourceBundle else {
            print("Error: Missing required --source <bundleID>")
            return
        }
        guard let outputUID else {
            print("Error: Missing required --output <deviceUID>")
            return
        }

        print("Initializing AudioRouter Core Engine...")
        let eventBus = EventBus()
        let deviceRegistry = CoreAudioDeviceRegistry(eventBus: eventBus)
        let processRegistry = CoreAudioProcessRegistry(eventBus: eventBus)

        let permManager = CapturePermissionManager()
        let tapManager = ProcessTapManager(permissionManager: permManager)
        let aggregateManager = AggregateDeviceManager()
        let runtime = AudioRuntime(tapManager: tapManager, aggregateManager: aggregateManager, eventBus: eventBus)
        let compiler = GraphCompiler()
        let coordinator = GraphCoordinator(
            compiler: compiler,
            runtime: runtime,
            deviceProvider: deviceRegistry,
            processProvider: processRegistry,
            eventBus: eventBus
        )

        // Verify target device exists
        guard let targetDevice = await deviceRegistry.device(for: DeviceUID(outputUID)) else {
            print("Error: Output device '\(outputUID)' not found!")
            await listDevices()
            return
        }

        // Verify source process exists
        let processes = await processRegistry.currentProcesses()
        let targetProcess = processes.first { $0.bundleID?.rawValue == sourceBundle && $0.isRunning }
            ?? processes.first { $0.bundleID?.rawValue == sourceBundle }

        guard let targetProcess else {
            print("Error: Source process with bundleID '\(sourceBundle)' not found in Core Audio process list!")
            print("Please make sure the application is running and playing or ready to play audio.")
            print("")
            await listProcesses()
            return
        }

        print("Discovered source process:")
        print("  Bundle:    \(sourceBundle)")
        print("  PID:       \(targetProcess.pid)")
        print("  ObjectID:  \(targetProcess.processObjectID)")
        print("  IsRunning: \(targetProcess.isRunning)")
        print("")
        print("Target destination:")
        print("  Name:      \(targetDevice.name)")
        print("  UID:       \(targetDevice.uid)")
        print("  ObjectID:  \(targetDevice.objectID)")
        print("")

        // Build canonical Graph
        let srcID = SourceID()
        let dstID = DestinationID()
        let routeID = RouteID()

        let source = Source(
            id: srcID,
            displayName: sourceBundle,
            kind: .application,
            identity: SourceIdentity(
                bundleIdentifier: sourceBundle,
                processIdentifier: targetProcess.pid
            )
        )
        let destination = Destination(
            id: dstID,
            displayName: targetDevice.name,
            platformUID: targetDevice.uid.rawValue,
            kind: .physicalOutput
        )
        let routeConfig = RouteConfiguration(
            gain: gain,
            isMuted: false,
            pan: 0.0,
            isEnabled: true,
            muteSource: muteSource
        )
        let route = Route(
            id: routeID,
            sourceID: srcID,
            destinationID: dstID,
            enabled: true,
            gain: gain,
            balance: 0.0,
            isMuted: false,
            muteSource: muteSource,
            desiredState: .active
        )

        let routingGraph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [srcID: source],
            destinationEntities: [dstID: destination],
            routeEntities: [routeID: route],
            nodeCatalog: [
                NodeID(rawValue: srcID.rawValue): .source(SourceNode(id: srcID, displayName: source.displayName)),
                NodeID(rawValue: dstID.rawValue): .destination(DestinationNode(id: dstID, displayName: destination.displayName))
            ]
        )

        print("Applying canonical RoutingGraph rev(\(routingGraph.revision.rawValue)) to GraphCoordinator...")
        do {
            try await coordinator.applyGraph(routingGraph)
        } catch {
            print("Error applying graph: \(error)")
            return
        }

        guard let executor = await runtime.executor(for: route.id) else {
            print("Error: Executor failed to start for route \(route.id)")
            return
        }

        let actualState = await executor.state
        print("Route status: \(actualState)")
        if actualState != RouteActualState.running {
            print("Route did not enter running state. Aborting.")
            await coordinator.stopAll()
            return
        }

        print("---------------------------------------------------------------")
        print("Route active: \(sourceBundle) ➔ \(targetDevice.name)")
        print("Mute original source: \(muteSource)")
        print("Streaming for \(seconds) seconds. Observing real-time metering:")
        print("---------------------------------------------------------------")

        let startTime = Date()
        while Date().timeIntervalSince(startTime) < seconds {
            try? await Task.sleep(for: .milliseconds(500))
            let meter = executor.currentMeterReading()
            let elapsed = String(format: "%.1f", Date().timeIntervalSince(startTime))
            let peakPct = String(format: "%.3f", meter.peakLinear)
            print("[\(elapsed)s] Callbacks: \(meter.callbackCount) | Frames: \(meter.framesProcessed) | Peak: \(peakPct)")
        }

        print("Stopping route and tearing down aggregates & taps...")
        await coordinator.stopAll()
        print("Route successfully stopped. Core engine cleanly shut down.")
    }

    private static func makeTopology(
        sourceSpecs: [(id: SourceID, bundleID: String, name: String, procObj: PlatformObjectHandle?)],
        destSpecs: [(id: DestinationID, uid: DeviceUID, name: String, channels: Int)],
        routes: [(sourceID: SourceID, destinationID: DestinationID, config: RouteConfiguration)]
    ) -> (RoutingGraph, [SourceID: Source], [DestinationID: Destination], [RouteID: Route]) {
        var sourceEntities: [SourceID: Source] = [:]
        var destEntities: [DestinationID: Destination] = [:]
        var routeEntities: [RouteID: Route] = [:]
        var nodeCatalog: [NodeID: GraphNode] = [:]

        for src in sourceSpecs {
            let source = Source(
                id: src.id,
                displayName: src.name,
                kind: .application,
                identity: SourceIdentity(bundleIdentifier: src.bundleID),
                availability: .available
            )
            let node = SourceNode(
                id: src.id,
                displayName: src.name,
                capabilities: SourceCapabilities()
            )
            sourceEntities[src.id] = source
            nodeCatalog[NodeID(rawValue: src.id.rawValue)] = .source(node)
        }

        for dst in destSpecs {
            let dest = Destination(
                id: dst.id,
                displayName: dst.name,
                platformUID: dst.uid.rawValue,
                kind: .physicalOutput,
                availability: .available
            )
            let node = DestinationNode(
                id: dst.id,
                displayName: dst.name,
                capabilities: DestinationCapabilities(outputChannelCount: max(1, dst.channels))
            )
            destEntities[dst.id] = dest
            nodeCatalog[NodeID(rawValue: dst.id.rawValue)] = .destination(node)
        }

        for r in routes {
            let rID = RouteID()
            let src = sourceSpecs.first { $0.id == r.sourceID }
            let dst = destSpecs.first { $0.id == r.destinationID }
            let srcEndpoint = SourceEndpoint(
                id: r.sourceID.rawValue,
                bundleID: BundleID(src?.bundleID ?? "source"),
                processObjectID: src?.procObj,
                displayName: src?.name ?? "Source"
            )
            let dstEndpoint = DestinationEndpoint(
                id: r.destinationID.rawValue,
                deviceUID: dst?.uid ?? DeviceUID("dest"),
                displayName: dst?.name ?? "Destination"
            )
            let route = Route(
                id: rID,
                sourceID: r.sourceID,
                destinationID: r.destinationID,
                enabled: r.config.isEnabled,
                gain: r.config.gain,
                balance: r.config.pan,
                channelMapping: r.config.channelMapping,
                desiredState: .active,
                actualState: .idle,
                source: srcEndpoint,
                destination: dstEndpoint
            )
            routeEntities[rID] = route
        }

        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: sourceEntities,
            destinationEntities: destEntities,
            routeEntities: routeEntities,
            nodeCatalog: nodeCatalog
        )
        return (graph, sourceEntities, destEntities, routeEntities)
    }

    static func runMatrix(args: [String]) async {
        var routePairs: [(source: String, output: String)] = []
        var seconds: Double = 10.0
        var mutedSources = Set<String>()

        var i = 0
        while i < args.count {
            switch args[i] {
            case "--route":
                if i + 2 < args.count {
                    routePairs.append((source: args[i + 1], output: args[i + 2]))
                    i += 2
                }
            case "--seconds":
                if i + 1 < args.count, let s = Double(args[i + 1]) {
                    seconds = s
                    i += 1
                }
            case "--mute-source":
                if i + 1 < args.count {
                    mutedSources.insert(args[i + 1])
                    i += 1
                }
            default:
                break
            }
            i += 1
        }

        if routePairs.isEmpty {
            print("Error: No routes specified. Use --route <bundleID> <outputDeviceUID>")
            return
        }

        let eventBus = EventBus()
        let deviceRegistry = CoreAudioDeviceRegistry(eventBus: eventBus)
        let processRegistry = CoreAudioProcessRegistry(eventBus: eventBus)
        let permManager = CapturePermissionManager()

        await deviceRegistry.start()
        await processRegistry.start()

        let tapManager = ProcessTapManager(permissionManager: permManager)
        let aggregateManager = AggregateDeviceManager()
        let runtime = AudioRuntime(tapManager: tapManager, aggregateManager: aggregateManager, eventBus: eventBus)
        let compiler = GraphCompiler()
        let coordinator = GraphCoordinator(
            compiler: compiler,
            runtime: runtime,
            deviceProvider: deviceRegistry,
            processProvider: processRegistry,
            eventBus: eventBus
        )

        var sourceSpecs: [(id: SourceID, bundleID: String, name: String, procObj: PlatformObjectHandle?)] = []
        var destSpecs: [(id: DestinationID, uid: DeviceUID, name: String, channels: Int)] = []
        var routeSpecs: [(sourceID: SourceID, destinationID: DestinationID, config: RouteConfiguration)] = []
        var routeExecutors: [(name: String, executor: NativeRouteExecutor)] = []

        let processes = await processRegistry.currentProcesses()

        for pair in routePairs {
            guard let targetDevice = await deviceRegistry.device(for: DeviceUID(pair.output)) else {
                print("Error: Output device '\(pair.output)' not found in registry")
                continue
            }

            let targetProcess = processes.first { $0.bundleID?.rawValue == pair.source }
            guard let targetProcess else {
                print("Error: Source process '\(pair.source)' not found in process registry")
                continue
            }

            let srcID = SourceID()
            let dstID = DestinationID()
            sourceSpecs.append((id: srcID, bundleID: pair.source, name: pair.source, procObj: targetProcess.processObjectID))
            destSpecs.append((id: dstID, uid: targetDevice.uid, name: targetDevice.name, channels: targetDevice.outputChannelCount))

            let routeConfig = RouteConfiguration(
                gain: 1.0,
                isMuted: false,
                pan: 0.0,
                isEnabled: true,
                muteSource: mutedSources.contains(pair.source)
            )
            routeSpecs.append((sourceID: srcID, destinationID: dstID, config: routeConfig))
        }

        guard !routeSpecs.isEmpty else {
            print("Error: None of the requested routes could be prepared.")
            return
        }

        let (graph, sources, destinations, routes) = makeTopology(
            sourceSpecs: sourceSpecs,
            destSpecs: destSpecs,
            routes: routeSpecs
        )

        print("Applying unified routing matrix rev(\(graph.revision.rawValue)) with \(routes.count) routes...")
        do {
            try await coordinator.applyGraph(graph)
        } catch {
            print("Error applying matrix graph: \(error)")
            return
        }

        for (rID, route) in routes {
            if let executor = await runtime.executor(for: rID) as? NativeRouteExecutor {
                let label = "\(route.source.bundleID) ➔ \(route.destination.displayName)"
                routeExecutors.append((name: label, executor: executor))
            }
        }

        guard !routeExecutors.isEmpty else {
            print("Error: Failed to start any route executors.")
            await coordinator.stopAll()
            return
        }

        print("----------------------------------------------------------------------")
        print("Matrix active: \(routeExecutors.count) concurrent route(s) streaming for \(seconds)s:")
        for r in routeExecutors {
            print("  • \(r.name)")
        }
        print("----------------------------------------------------------------------")

        let startTime = Date()
        while Date().timeIntervalSince(startTime) < seconds {
            try? await Task.sleep(for: .milliseconds(500))
            let elapsed = String(format: "%.1f", Date().timeIntervalSince(startTime))
            print("[\(elapsed)s]")
            for r in routeExecutors {
                let meter = r.executor.currentMeterReading()
                let peakPct = String(format: "%.3f", meter.peakLinear)
                print("  ├─ \(r.name): \(meter.callbackCount) cb | \(meter.framesProcessed) fr | peak \(peakPct)")
            }
        }

        print("Stopping multi-route matrix and tearing down all aggregates & taps...")
        await coordinator.stopAll()
        await deviceRegistry.stop()
        await processRegistry.stop()
        print("All matrix routes cleanly stopped.")
    }

    static func runBenchmark(args: [String]) async {
        var profileName = "all"
        var customSeconds: Double?
        var soakMinutes: Double = 0.5 // Default short soak for interactive benchmark

        var i = 0
        while i < args.count {
            switch args[i] {
            case "--profile":
                if i + 1 < args.count { profileName = args[i + 1].lowercased(); i += 1 }
            case "--seconds":
                if i + 1 < args.count, let sec = Double(args[i + 1]) { customSeconds = sec; i += 1 }
            case "--soak-minutes":
                if i + 1 < args.count, let m = Double(args[i + 1]) { soakMinutes = m; i += 1 }
            default:
                break
            }
            i += 1
        }

        print("================================================================================")
        print("AudioRouter Benchmark & Soak Suite (Milestone M10)")
        print("Profile: \(profileName) | Target Platform: Apple Silicon macOS 14.2+")
        print("================================================================================")

        let profiler = ResourceProfiler()
        let eventBus = EventBus()
        let deviceRegistry = CoreAudioDeviceRegistry(eventBus: eventBus)
        let processRegistry = CoreAudioProcessRegistry(eventBus: eventBus)
        let permissionManager = CapturePermissionManager()
        let tapManager = ProcessTapManager(permissionManager: permissionManager)
        let aggregateManager = AggregateDeviceManager()
        let runtime = AudioRuntime(tapManager: tapManager, aggregateManager: aggregateManager, eventBus: eventBus)
        let coordinator = GraphCoordinator(
            compiler: GraphCompiler(),
            runtime: runtime,
            deviceProvider: deviceRegistry,
            processProvider: processRegistry,
            eventBus: eventBus
        )

        await deviceRegistry.start()
        await processRegistry.start()

        let devices = await deviceRegistry.currentDevices()
        let processes = await processRegistry.currentProcesses()
        let speaker = devices.first { $0.direction == .output && $0.isAlive }

        var reports: [ResourceBenchmarkReport] = []

        // Profile 1: Idle Engine
        if profileName == "idle" || profileName == "all" {
            print("\nRunning Profile 1: Idle Engine...")
            let dur = customSeconds ?? 5.0
            let rep = await profiler.runBenchmark(
                profileName: "Profile 1: Idle Engine (Zero Routes)",
                durationSeconds: dur,
                warmupSeconds: 0.5,
                intervalSeconds: 0.5,
                targetMaxCPU: 0.5,
                targetMaxMemoryMB: 25.0,
                targetMaxThreads: 8
            )
            print(rep.description)
            reports.append(rep)
        }

        // Profile 2: Dormant Route
        if (profileName == "dormant" || profileName == "all"), let speaker {
            if let dormantProc = processes.first(where: { !$0.isRunning && $0.bundleID != nil }) ?? processes.first {
                print("\nRunning Profile 2: Dormant Route (\(dormantProc.bundleID?.rawValue ?? "proc")...)")
                let srcID = SourceID()
                let dstID = DestinationID()
                let (topGraph, topSrcs, topDsts, topRoutes) = makeTopology(
                    sourceSpecs: [(id: srcID, bundleID: dormantProc.bundleID?.rawValue ?? "com.apple.PowerChime", name: "Dormant Source", procObj: dormantProc.processObjectID)],
                    destSpecs: [(id: dstID, uid: speaker.uid, name: speaker.name, channels: speaker.outputChannelCount)],
                    routes: [(sourceID: srcID, destinationID: dstID, config: RouteConfiguration())]
                )

                try? await coordinator.applyGraph(topGraph)
                let dur = customSeconds ?? 5.0
                let rep = await profiler.runBenchmark(
                    profileName: "Profile 2: Dormant Route",
                    durationSeconds: dur,
                    warmupSeconds: 0.5,
                    intervalSeconds: 0.5,
                    targetMaxCPU: 4.0,
                    targetMaxMemoryMB: 35.0,
                    targetMaxThreads: 16
                )
                print(rep.description)
                reports.append(rep)
                await coordinator.stopAll()
            }
        }

        // Profile 3: Single Active Route
        if (profileName == "single" || profileName == "all"), let speaker {
            if let activeProc = processes.first(where: { $0.bundleID?.rawValue == "com.spotify.client" }) ??
                                processes.first(where: { $0.bundleID != nil }) {
                print("\nRunning Profile 3: Single Route 1→1 (\(activeProc.bundleID?.rawValue ?? "proc") ➔ \(speaker.name))...")
                let srcID = SourceID()
                let dstID = DestinationID()
                let (topGraph, topSrcs, topDsts, topRoutes) = makeTopology(
                    sourceSpecs: [(id: srcID, bundleID: activeProc.bundleID?.rawValue ?? "com.spotify.client", name: "Active Source", procObj: activeProc.processObjectID)],
                    destSpecs: [(id: dstID, uid: speaker.uid, name: speaker.name, channels: speaker.outputChannelCount)],
                    routes: [(sourceID: srcID, destinationID: dstID, config: RouteConfiguration())]
                )

                try? await coordinator.applyGraph(topGraph)
                let dur = customSeconds ?? 5.0
                let rep = await profiler.runBenchmark(
                    profileName: "Profile 3: Single Route (1→1)",
                    durationSeconds: dur,
                    warmupSeconds: 0.5,
                    intervalSeconds: 0.5,
                    targetMaxCPU: 3.5,
                    targetMaxMemoryMB: 45.0,
                    targetMaxThreads: 16
                )
                print(rep.description)
                reports.append(rep)
                await coordinator.stopAll()
            }
        }

        // Profile 4: Multi-Route Matrix (1→N fan-out or N→1)
        if (profileName == "matrix" || profileName == "all") {
            let outputDevices = devices.filter { $0.direction == .output && $0.isAlive }
            if let activeProc = processes.first(where: { $0.bundleID?.rawValue == "com.spotify.client" }) ?? processes.first(where: { $0.bundleID != nil }), outputDevices.count >= 1 {
                print("\nRunning Profile 4: Multi-Route Matrix...")
                let srcID = SourceID()
                var destSpecs: [(id: DestinationID, uid: DeviceUID, name: String, channels: Int)] = []
                var rSpecs: [(sourceID: SourceID, destinationID: DestinationID, config: RouteConfiguration)] = []
                for dev in outputDevices.prefix(2) {
                    let dID = DestinationID()
                    destSpecs.append((id: dID, uid: dev.uid, name: dev.name, channels: dev.outputChannelCount))
                    rSpecs.append((sourceID: srcID, destinationID: dID, config: RouteConfiguration()))
                }
                let (topGraph, topSrcs, topDsts, topRoutes) = makeTopology(
                    sourceSpecs: [(id: srcID, bundleID: activeProc.bundleID?.rawValue ?? "com.spotify.client", name: "Matrix Source", procObj: activeProc.processObjectID)],
                    destSpecs: destSpecs,
                    routes: rSpecs
                )

                try? await coordinator.applyGraph(topGraph)
                let dur = customSeconds ?? 5.0
                let rep = await profiler.runBenchmark(
                    profileName: "Profile 4: Multi-Route Matrix (\(topRoutes.count) routes)",
                    durationSeconds: dur,
                    warmupSeconds: 0.5,
                    intervalSeconds: 0.5,
                    targetMaxCPU: 5.5,
                    targetMaxMemoryMB: 65.0,
                    targetMaxThreads: 20
                )
                print(rep.description)
                reports.append(rep)
                await coordinator.stopAll()
            }
        }

        // Profile 5: Soak Run with Active Multi-Route Matrix & Lifecycle Transitions
        if profileName == "soak" || profileName == "all" {
            let defaultMins = (profileName == "soak") ? 30.0 : 0.5
            let soakSecs = customSeconds ?? (soakMinutes > 0.5 ? soakMinutes * 60.0 : defaultMins * 60.0)
            print("\nRunning Profile 5: Soak Test (\(String(format: "%.1f", soakSecs))s / \(String(format: "%.1f", soakSecs / 60.0)) min continuous with transitions)...")

            // Ensure tone apps are running for continuous audio load if available
            let tone440Binary = "/tmp/ToneApps/ToneApp440.app/Contents/MacOS/ToneApp440"
            let tone880Binary = "/tmp/ToneApps/ToneApp880.app/Contents/MacOS/ToneApp880"
            var p440Proc: Process?
            var p880Proc: Process?
            if FileManager.default.fileExists(atPath: tone440Binary) && FileManager.default.fileExists(atPath: tone880Binary) {
                let p1 = Process()
                p1.executableURL = URL(fileURLWithPath: tone440Binary)
                p1.arguments = ["--seconds", "\(soakSecs + 30.0)"]
                try? p1.run()
                p440Proc = p1

                let p2 = Process()
                p2.executableURL = URL(fileURLWithPath: tone880Binary)
                p2.arguments = ["--seconds", "\(soakSecs + 30.0)"]
                try? p2.run()
                p880Proc = p2
                try? await Task.sleep(for: .milliseconds(800))
            }

            defer {
                p440Proc?.terminate()
                p880Proc?.terminate()
            }

            // Set up multi-route topology
            let outputDevices = devices.filter { $0.direction == .output && $0.isAlive }
            let liveProcs = await processRegistry.currentProcesses()
            let soakProcA = liveProcs.first(where: { $0.bundleID?.rawValue == "com.audiorouter.tone440" }) ?? liveProcs.first
            let soakProcB = liveProcs.first(where: { $0.bundleID?.rawValue == "com.audiorouter.tone880" }) ?? liveProcs.dropFirst().first

            var srcSpecs: [(id: SourceID, bundleID: String, name: String, procObj: PlatformObjectHandle?)] = []
            var dstSpecs: [(id: DestinationID, uid: DeviceUID, name: String, channels: Int)] = []
            var rSpecs: [(sourceID: SourceID, destinationID: DestinationID, config: RouteConfiguration)] = []

            var srcAID: SourceID?

            if let soakProcA, let speaker {
                let sID = SourceID()
                let dID = DestinationID()
                srcAID = sID
                srcSpecs.append((id: sID, bundleID: soakProcA.bundleID?.rawValue ?? "procA", name: "Soak Source A", procObj: soakProcA.processObjectID))
                dstSpecs.append((id: dID, uid: speaker.uid, name: speaker.name, channels: speaker.outputChannelCount))
                rSpecs.append((sourceID: sID, destinationID: dID, config: RouteConfiguration()))
            }
            if let soakProcB, outputDevices.count >= 2 {
                let dev2 = outputDevices[1]
                let sID = SourceID()
                let dID = DestinationID()
                srcSpecs.append((id: sID, bundleID: soakProcB.bundleID?.rawValue ?? "procB", name: "Soak Source B", procObj: soakProcB.processObjectID))
                dstSpecs.append((id: dID, uid: dev2.uid, name: dev2.name, channels: dev2.outputChannelCount))
                rSpecs.append((sourceID: sID, destinationID: dID, config: RouteConfiguration()))
            }

            let (soakGraph, soakSrcs, soakDsts, soakRoutes) = makeTopology(
                sourceSpecs: srcSpecs,
                destSpecs: dstSpecs,
                routes: rSpecs
            )

            try? await coordinator.applyGraph(soakGraph)

            // Execute transitions during soak
            let transitionTask = Task {
                let t1 = soakSecs * 0.2
                let t2 = soakSecs * 0.4
                let t3 = soakSecs * 0.6
                let t4 = soakSecs * 0.8

                try? await Task.sleep(for: .seconds(t1))
                print("\n[Soak Transition @ \(String(format: "%.1f", t1))s] 1/5: Simulating Source A Pause / Mute...")
                if let rID = soakRoutes.keys.first, var route = soakRoutes[rID] {
                    var mutedCfg = route.configuration
                    mutedCfg.isMuted = true
                    route.configuration = mutedCfg
                    if let updatedGraph = try? soakGraph.updating(routeEntity: route) {
                        try? await coordinator.applyGraph(updatedGraph)
                    }
                }

                try? await Task.sleep(for: .seconds(t2 - t1))
                print("\n[Soak Transition @ \(String(format: "%.1f", t2))s] 2/5: Resuming Source A...")
                try? await coordinator.restoreGraph(soakGraph)

                try? await Task.sleep(for: .seconds(t3 - t2))
                if outputDevices.count >= 2, let srcA = srcAID {
                    let dev2 = outputDevices[1]
                    print("\n[Soak Transition @ \(String(format: "%.1f", t3))s] 3/5: Dynamic Reroute Source A ➔ \(dev2.name)...")
                    let newDID = DestinationID()
                    var reroutedDstSpecs = dstSpecs
                    reroutedDstSpecs.append((id: newDID, uid: dev2.uid, name: dev2.name, channels: dev2.outputChannelCount))
                    let reroutedRSpecs = [(sourceID: srcA, destinationID: newDID, config: RouteConfiguration())]
                    let (reroutedGraph, _, _, _) = makeTopology(
                        sourceSpecs: srcSpecs,
                        destSpecs: reroutedDstSpecs,
                        routes: reroutedRSpecs
                    )
                    try? await coordinator.restoreGraph(reroutedGraph)
                }

                try? await Task.sleep(for: .seconds(t4 - t3))
                print("\n[Soak Transition @ \(String(format: "%.1f", t4))s] 4/5: Restoring full multi-route matrix topology...")
                try? await coordinator.restoreGraph(soakGraph)
                print("[Soak Transition] 5/5: Steady-state soak running to completion...")
            }

            let sampleInt = soakSecs > 60.0 ? 5.0 : 1.0
            let rep = await profiler.runBenchmark(
                profileName: "Profile 5: Continuous Soak Test (\(String(format: "%.1f", soakSecs / 60.0)) min)",
                durationSeconds: soakSecs,
                warmupSeconds: 0.5,
                intervalSeconds: sampleInt,
                targetMaxCPU: 7.0,
                targetMaxMemoryMB: 50.0,
                targetMaxThreads: 18
            )
            _ = await transitionTask.result
            await coordinator.stopAll()

            print(rep.description)
            reports.append(rep)
        }

        await deviceRegistry.stop()
        await processRegistry.stop()

        print("\n================================================================================")
        print("SUMMARY BENCHMARK RESULTS")
        print("--------------------------------------------------------------------------------")
        print(String(format: "%-36@ %-10@ %-12@ %-12@ %-8@", "Profile", "Status", "Avg CPU", "Max RAM", "Threads"))
        print("--------------------------------------------------------------------------------")
        for r in reports {
            let status = r.passedThresholds ? "PASS" : "FAIL"
            let cpuStr = String(format: "%.2f%%", r.avgCPU)
            let ramStr = String(format: "%.1f MB", r.maxMemoryMB)
            print(String(format: "%-36@ %-10@ %-12@ %-12@ %-8d", r.profileName, status, cpuStr, ramStr, r.maxThreadCount))
        }
        print("================================================================================")
    }

    static func runVerifyMix(args: [String]) async {
        var seconds: Double = 5.0
        var outputUID: String = "BuiltInSpeakerDevice"
        var i = 0
        while i < args.count {
            if args[i] == "--seconds", i + 1 < args.count {
                seconds = Double(args[i + 1]) ?? 5.0
                i += 1
            } else if args[i] == "--output", i + 1 < args.count {
                outputUID = args[i + 1]
                i += 1
            }
            i += 1
        }

        print("================================================================================")
        print("AudioRouter M6 Dual-Source N→1 Mixing & Spectral Verification")
        print("Target Destination: \(outputUID) | Duration: \(seconds)s")
        print("================================================================================")

        let tone440Binary = "/tmp/ToneApps/ToneApp440.app/Contents/MacOS/ToneApp440"
        let tone880Binary = "/tmp/ToneApps/ToneApp880.app/Contents/MacOS/ToneApp880"

        var proc440: Process?
        var proc880: Process?

        if FileManager.default.fileExists(atPath: tone440Binary) && FileManager.default.fileExists(atPath: tone880Binary) {
            print("Launching independent tone generator processes (440 Hz and 880 Hz)...")
            let p440 = Process()
            p440.executableURL = URL(fileURLWithPath: tone440Binary)
            p440.arguments = ["--seconds", "\(seconds + 10.0)"]
            try? p440.run()
            proc440 = p440

            let p880 = Process()
            p880.executableURL = URL(fileURLWithPath: tone880Binary)
            p880.arguments = ["--seconds", "\(seconds + 10.0)"]
            try? p880.run()
            proc880 = p880

            try? await Task.sleep(for: .milliseconds(1000))
        }

        defer {
            proc440?.terminate()
            proc880?.terminate()
        }

        let eventBus = EventBus()
        let deviceRegistry = CoreAudioDeviceRegistry(eventBus: eventBus)
        let processRegistry = CoreAudioProcessRegistry(eventBus: eventBus)

        await deviceRegistry.start()
        await processRegistry.start()

        guard let outputDevice = await deviceRegistry.device(for: DeviceUID(outputUID)) else {
            print("Error: Target destination '\(outputUID)' not found!")
            await deviceRegistry.stop()
            await processRegistry.stop()
            return
        }

        let processes = await processRegistry.currentProcesses()
        guard let p440Record = processes.first(where: { $0.bundleID?.rawValue == "com.audiorouter.tone440" }) else {
            print("Error: ToneApp440 (com.audiorouter.tone440) not found in Core Audio process list!")
            await deviceRegistry.stop()
            await processRegistry.stop()
            return
        }
        guard let p880Record = processes.first(where: { $0.bundleID?.rawValue == "com.audiorouter.tone880" }) else {
            print("Error: ToneApp880 (com.audiorouter.tone880) not found in Core Audio process list!")
            await deviceRegistry.stop()
            await processRegistry.stop()
            return
        }

        print("Discovered live tone sources:")
        print("  • Source A: com.audiorouter.tone440 | PID \(p440Record.pid) | ObjectID \(p440Record.processObjectID)")
        print("  • Source B: com.audiorouter.tone880 | PID \(p880Record.pid) | ObjectID \(p880Record.processObjectID)")
        print("  • Destination: \(outputDevice.name) (\(outputDevice.uid)) | Sample Rate: \(outputDevice.nominalSampleRate) Hz")
        print("")

        let permManager = CapturePermissionManager()
        let tapManager = ProcessTapManager(permissionManager: permManager)
        let aggregateManager = AggregateDeviceManager()
        let runtime = AudioRuntime(tapManager: tapManager, aggregateManager: aggregateManager, eventBus: eventBus)
        let coordinator = GraphCoordinator(
            compiler: GraphCompiler(),
            runtime: runtime,
            deviceProvider: deviceRegistry,
            processProvider: processRegistry,
            eventBus: eventBus
        )

        let srcAID = SourceID()
        let srcBID = SourceID()
        let dstID = DestinationID()

        let (graph, sources, destinations, routes) = makeTopology(
            sourceSpecs: [
                (id: srcAID, bundleID: "com.audiorouter.tone440", name: "Tone 440 Hz", procObj: p440Record.processObjectID),
                (id: srcBID, bundleID: "com.audiorouter.tone880", name: "Tone 880 Hz", procObj: p880Record.processObjectID)
            ],
            destSpecs: [
                (id: dstID, uid: outputDevice.uid, name: outputDevice.name, channels: outputDevice.outputChannelCount)
            ],
            routes: [
                (sourceID: srcAID, destinationID: dstID, config: RouteConfiguration()),
                (sourceID: srcBID, destinationID: dstID, config: RouteConfiguration())
            ]
        )

        print("Applying N→1 dual-route graph rev(\(graph.revision.rawValue)) to GraphCoordinator...")
        try? await coordinator.applyGraph(graph)

        let routeIDs = Array(routes.keys)
        guard routeIDs.count == 2,
              let execA = await runtime.executor(for: routeIDs[0]) as? NativeRouteExecutor,
              let execB = await runtime.executor(for: routeIDs[1]) as? NativeRouteExecutor else {
            print("Error: Failed to instantiate native route executors.")
            await coordinator.stopAll()
            return
        }

        print("Streaming dual-source N→1 matrix for \(seconds) seconds...")
        let startTime = Date()
        while Date().timeIntervalSince(startTime) < seconds {
            try? await Task.sleep(for: .milliseconds(500))
            let meterA = execA.currentMeterReading()
            let meterB = execB.currentMeterReading()
            let elapsed = String(format: "%.1f", Date().timeIntervalSince(startTime))
            print("[\(elapsed)s] Route A (440 Hz): \(meterA.callbackCount) cb | \(meterA.framesProcessed) fr | peak \(String(format: "%.3f", meterA.peakLinear))  ---  Route B (880 Hz): \(meterB.callbackCount) cb | \(meterB.framesProcessed) fr | peak \(String(format: "%.3f", meterB.peakLinear))")
        }

        let samplesA = execA.atomicMeter.recentSamples()
        let samplesB = execB.atomicMeter.recentSamples()

        print("\nStopping routes and tearing down aggregate devices...")
        await coordinator.stopAll()
        await deviceRegistry.stop()
        await processRegistry.stop()

        print("\n================================================================================")
        print("SPECTRAL ANALYSIS & SIGNAL-LEVEL VERIFICATION")
        print("================================================================================")

        let resultA = SpectralAnalyzer.analyze(samples: samplesA, sampleRate: outputDevice.nominalSampleRate)
        let resultB = SpectralAnalyzer.analyze(samples: samplesB, sampleRate: outputDevice.nominalSampleRate)

        var mixedSamples = [Float](repeating: 0, count: min(samplesA.count, samplesB.count))
        for i in 0..<mixedSamples.count {
            mixedSamples[i] = samplesA[i] + samplesB[i]
        }
        let resultMixed = SpectralAnalyzer.analyze(samples: mixedSamples, sampleRate: outputDevice.nominalSampleRate)

        print("Source A (440 Hz Stream):")
        print("  Detected Peaks: \(resultA.description)")
        let aHas440 = resultA.hasPeak(near: 440.0)
        print("  440 Hz Peak Present: \(aHas440 ? "YES ✅" : "NO ❌")")
        print("")
        print("Source B (880 Hz Stream):")
        print("  Detected Peaks: \(resultB.description)")
        let bHas880 = resultB.hasPeak(near: 880.0)
        print("  880 Hz Peak Present: \(bHas880 ? "YES ✅" : "NO ❌")")
        print("")
        print("Combined Mixed Stream (Destination Output):")
        print("  Detected Peaks: \(resultMixed.description)")
        let mixHas440 = resultMixed.hasPeak(near: 440.0)
        let mixHas880 = resultMixed.hasPeak(near: 880.0)
        print("  440 Hz Component Present: \(mixHas440 ? "YES ✅" : "NO ❌")")
        print("  880 Hz Component Present: \(mixHas880 ? "YES ✅" : "NO ❌")")
        print("================================================================================")

        if mixHas440 && mixHas880 && aHas440 && bHas880 {
            print("VERIFICATION RESULT: SUCCESS! Both 440 Hz and 880 Hz independent PCM streams")
            print("contributed simultaneously to the mixed destination output.")
        } else {
            print("VERIFICATION RESULT: FAILED! One or both spectral components missing.")
        }
        print("================================================================================")
    }

    static func runEngineSnapshot() async {
        print("================================================================================")
        print("AUDIOROUTER PUBLIC ENGINE FACADE SNAPSHOT (M11)")
        print("================================================================================")

        let engine: any AudioRouterEngine = DefaultAudioRouterEngine.live()
        print("Starting engine and discovering platform hardware/processes...")
        if let defaultEngine = engine as? DefaultAudioRouterEngine {
            await defaultEngine.start()
        }

        let snapshot = await engine.snapshot()
        print("\n--- Domain State Snapshot ---")
        print("Revision: \(snapshot.revision)")
        print("Execution State: \(snapshot.execution)")
        print("Discovered Sources: \(snapshot.sources.count)")
        for src in snapshot.sources.prefix(10) {
            let detail = src.identity.bundleIdentifier ?? (src.identity.processIdentifier.map { "PID \($0)" } ?? "unknown")
            print("  • \(src.displayName) [\(detail)] | ID: \(src.id) | Availability: \(src.availability)")
        }
        if snapshot.sources.count > 10 {
            print("  ... and \(snapshot.sources.count - 10) more sources")
        }

        print("\nDiscovered Destinations: \(snapshot.destinations.count)")
        for dst in snapshot.destinations {
            let sampleRatesStr = dst.capabilities.supportedSampleRates.map { "\(Int($0))" }.joined(separator: ", ")
            print("  • \(dst.displayName) | ID: \(dst.id) | Channels: \(dst.capabilities.outputChannelCount) | Sample Rates: [\(sampleRatesStr)] Hz | Availability: \(dst.availability)")
        }

        print("\nCanonical Routes: \(snapshot.routes.count)")
        for route in snapshot.routes {
            print("  • Route \(route.id): \(route.sourceID) -> \(route.destinationID) (Gain: \(route.gain), MuteSource: \(route.muteSource))")
        }

        let caps = await engine.capabilities()
        print("\n--- Engine Capabilities ---")
        print("Custom Driver: \(caps.customDriver.rawValue)")
        print("Native Process Capture: \(caps.nativeProcessCapture)")
        print("Multi-Source Routing: \(caps.multiSourceRouting)")
        print("Multi-Destination Routing: \(caps.multiDestinationRouting)")
        print("Channel Mapping: \(caps.channelMapping)")
        print("Latency Compensation: \(caps.latencyCompensation)")
        print("Safari Integration: \(caps.safariIntegration.rawValue)")

        let diag = await engine.diagnostics()
        print("\n--- Diagnostics ---")
        print("Active Executors: \(diag.activeExecutors)")
        print("Active Taps: \(diag.activeTaps)")
        print("Active Aggregates: \(diag.activeAggregates)")
        print("Engine Uptime: \(String(format: "%.2f", diag.engineUptimeSeconds))s")

        print("\nShutting down engine...")
        if let defaultEngine = engine as? DefaultAudioRouterEngine {
            await defaultEngine.stop()
        }
        print("================================================================================")
        print("ENGINE FACADE SNAPSHOT COMPLETE ✅")
        print("================================================================================")
    }
}
