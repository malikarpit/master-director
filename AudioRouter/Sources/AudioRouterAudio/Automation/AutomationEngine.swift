import Foundation
import AudioRouterCore

/// Automation subsystem actor evaluating platform and engine events against user-defined rules.
///
/// Invariants:
/// 1. Command Uniformity (Gate 12): Dispatches changes strictly via `engine.send(AudioRouterCommand)`.
/// 2. Conflict Ordering (Gate 13): Competing rules resolve deterministically by descending `priority`.
/// 3. Manual Precedence (Gate 11): Manual UI adjustments override automated rule adjustments.
/// 4. Disabled Invariant (Gate 17): Inactive rules never fire or emit commands.
/// 5. Recursion Immunity (Gate 18): Circular rule chains are trapped at max depth 5 and suppressed.
/// 6. Storm Protection (M16 Gate 11): Rapid trigger bursts within 50ms trailing window are debounced.
/// 7. Flapping Damping (M16 Gate 12): Rapid device connect/disconnect events within 250ms are damped.
/// 8. Anti-Oscillation (M16 Gate 13): Profile switches enforce a 1,000ms cooldown window.
/// 9. Shutdown Safety (M16 Gate 14): Zero events or actions fire post-shutdown.
public actor AutomationEngine {
    private let engine: any AudioRouterEngine
    private var rules: [AutomationRule]
    private var cycleDepth: Int = 0
    private var visitedRuleIDs: Set<AutomationRuleID> = []
    private var manualOverrides: Set<RouteID> = []
    private var suppressedCyclesCount: Int = 0
    private var eventListeningTask: Task<Void, Never>?

    // M16 Hardening State
    private var isShutdown: Bool = false
    private var lastTriggerTimes: [String: Date] = [:]
    private let debounceWindow: TimeInterval = 0.05 // 50ms
    private var debouncedEventCount: Int = 0

    private var lastDeviceEventTimes: [String: Date] = [:]
    private let hysteresisWindow: TimeInterval = 0.25 // 250ms
    private var dampedFlappingCount: Int = 0

    private var lastProfileSwitchTime: Date?
    private let profileCooldownWindow: TimeInterval = 1.0 // 1000ms
    private var suppressedOscillationsCount: Int = 0

    public init(engine: any AudioRouterEngine, rules: [AutomationRule] = []) {
        self.engine = engine
        self.rules = rules
    }

    public func setRules(_ newRules: [AutomationRule]) {
        self.rules = newRules
    }

    public func addRule(_ rule: AutomationRule) {
        self.rules.append(rule)
    }

    public func currentRules() -> [AutomationRule] {
        self.rules
    }

    public func setManualPrecedence(for routeID: RouteID, enabled: Bool = true) {
        if enabled {
            manualOverrides.insert(routeID)
        } else {
            manualOverrides.remove(routeID)
        }
    }

    public func isUnderManualPrecedence(routeID: RouteID) -> Bool {
        manualOverrides.contains(routeID)
    }

    public func getSuppressedCyclesCount() -> Int {
        suppressedCyclesCount
    }

    public func getDebouncedEventCount() -> Int {
        debouncedEventCount
    }

    public func getDampedFlappingCount() -> Int {
        dampedFlappingCount
    }

    public func getSuppressedOscillationsCount() -> Int {
        suppressedOscillationsCount
    }

    public func isEngineShutdown() -> Bool {
        isShutdown
    }

    public func startListening() {
        isShutdown = false
        guard eventListeningTask == nil else { return }
        eventListeningTask = Task { [weak self] in
            guard let self else { return }
            let stream = self.engine.events()
            for await event in stream {
                guard !Task.isCancelled else { break }
                await self.handleEngineEvent(event)
            }
        }
    }

    public func stopListening() {
        isShutdown = true
        eventListeningTask?.cancel()
        eventListeningTask = nil
    }

    /// Primary event consumer mapping AudioRouterEvent to automation triggers.
    public func handleEngineEvent(_ event: AudioRouterEvent) async {
        // Gate 14: Shutdown Safety - drop all events post-shutdown
        guard !isShutdown else { return }

        switch event {
        case .sourceAdded(let source):
            if let bid = source.identity.bundleIdentifier {
                await evaluateCondition(.applicationLaunched(bundleID: bid))
            }
        case .sourceRemoved(let sourceID):
            await evaluateCondition(.applicationTerminated(bundleID: sourceID.rawValue.uuidString))

        case .destinationAdded(let destination):
            // Gate 12: Device Flapping Hysteresis (250ms)
            let devKey = destination.platformUID ?? destination.displayName
            let now = Date()
            if let lastTime = lastDeviceEventTimes[devKey], now.timeIntervalSince(lastTime) < hysteresisWindow {
                dampedFlappingCount += 1
                return
            }
            lastDeviceEventTimes[devKey] = now

            await evaluateCondition(.deviceConnected(nameOrUID: destination.displayName))
            if let uid = destination.platformUID {
                await evaluateCondition(.deviceConnected(nameOrUID: uid))
            }

        case .destinationRemoved(let destinationID):
            let devKey = destinationID.rawValue.uuidString
            let now = Date()
            if let lastTime = lastDeviceEventTimes[devKey], now.timeIntervalSince(lastTime) < hysteresisWindow {
                dampedFlappingCount += 1
                return
            }
            lastDeviceEventTimes[devKey] = now

            await evaluateCondition(.deviceDisconnected(nameOrUID: devKey))

        case .stateChanged(_, let snapshot):
            if let activeID = snapshot.activeProfileID {
                await evaluateCondition(.profileActivated(profileID: activeID))
            }
        default:
            break
        }
    }

    /// Evaluates a trigger condition against all enabled rules, sorted by priority.
    public func evaluateCondition(_ condition: AutomationCondition) async {
        guard !isShutdown else { return }

        // Gate 11: Storm Protection Debouncing (50ms) for inbound root triggers
        if cycleDepth == 0 {
            let key = conditionKey(condition)
            let now = Date()
            if let last = lastTriggerTimes[key], now.timeIntervalSince(last) < debounceWindow {
                debouncedEventCount += 1
                return
            }
            lastTriggerTimes[key] = now
        }

        let matchingRules = rules.filter { $0.isEnabled && matches($0.condition, condition) }
            .sorted { r1, r2 in
                if r1.priority != r2.priority {
                    return r1.priority > r2.priority // Gate 13: Deterministic precedence
                }
                return r1.id.rawValue.uuidString < r2.id.rawValue.uuidString
            }

        for rule in matchingRules {
            // Gate 18: Loop & Recursion Protection
            if cycleDepth >= 5 || visitedRuleIDs.contains(rule.id) {
                suppressedCyclesCount += 1
                continue
            }

            visitedRuleIDs.insert(rule.id)
            cycleDepth += 1
            defer {
                cycleDepth -= 1
                if cycleDepth == 0 {
                    visitedRuleIDs.removeAll()
                }
            }

            await executeAction(rule.action)
        }
    }

    private func conditionKey(_ condition: AutomationCondition) -> String {
        switch condition {
        case .deviceConnected(let s): return "dev_conn_\(s)"
        case .deviceDisconnected(let s): return "dev_disc_\(s)"
        case .applicationLaunched(let s): return "app_launch_\(s)"
        case .applicationTerminated(let s): return "app_term_\(s)"
        case .defaultDeviceChanged(let s): return "def_dev_\(s)"
        case .profileActivated(let id): return "prof_act_\(id.rawValue.uuidString)"
        }
    }

    private func matches(_ ruleCondition: AutomationCondition, _ triggeredCondition: AutomationCondition) -> Bool {
        switch (ruleCondition, triggeredCondition) {
        case (.deviceConnected(let r), .deviceConnected(let t)):
            return r.localizedCaseInsensitiveContains(t) || t.localizedCaseInsensitiveContains(r)
        case (.deviceDisconnected(let r), .deviceDisconnected(let t)):
            return r.localizedCaseInsensitiveContains(t) || t.localizedCaseInsensitiveContains(r)
        case (.applicationLaunched(let r), .applicationLaunched(let t)):
            return r == t
        case (.applicationTerminated(let r), .applicationTerminated(let t)):
            return r == t
        case (.defaultDeviceChanged(let r), .defaultDeviceChanged(let t)):
            return r == t
        case (.profileActivated(let r), .profileActivated(let t)):
            return r == t
        default:
            return false
        }
    }

    /// Executes an automation action strictly through the public engine facade (Gate 12).
    public func executeAction(_ action: AutomationAction) async {
        guard !isShutdown else { return }

        // Suspend commands if engine is in failed state
        let currentSnap = await engine.snapshot()
        if case .failed = currentSnap.execution {
            return
        }

        do {
            switch action {
            case .activateProfile(let profileID):
                // Gate 13: Profile Oscillation Cooldown (1,000ms) for independent triggers
                if cycleDepth == 0 {
                    let now = Date()
                    if let last = lastProfileSwitchTime, now.timeIntervalSince(last) < profileCooldownWindow {
                        suppressedOscillationsCount += 1
                        return
                    }
                    lastProfileSwitchTime = now
                }

                try await engine.send(.activateProfile(profileID))
                // Evaluate cascading profileActivated for loop detection
                await evaluateCondition(.profileActivated(profileID: profileID))

            case .setRouteGain(let srcSel, let dstSel, let gain):
                let snapshot = await engine.snapshot()
                if let route = findRoute(snapshot: snapshot, srcSel: srcSel, dstSel: dstSel) {
                    // Gate 11: Manual Precedence
                    if manualOverrides.contains(route.id) {
                        return
                    }
                    try await engine.send(.setRouteGain(routeID: route.id, gain: gain))
                }

            case .setRouteMuted(let srcSel, let dstSel, let isMuted):
                let snapshot = await engine.snapshot()
                if let route = findRoute(snapshot: snapshot, srcSel: srcSel, dstSel: dstSel) {
                    // Gate 11: Manual Precedence
                    if manualOverrides.contains(route.id) {
                        return
                    }
                    try await engine.send(.setRouteMuted(routeID: route.id, isMuted: isMuted))
                }

            case .enableRoute(let srcSel, let dstSel):
                let snapshot = await engine.snapshot()
                if let route = findRoute(snapshot: snapshot, srcSel: srcSel, dstSel: dstSel) {
                    try await engine.send(.setRouteEnabled(routeID: route.id, enabled: true))
                } else {
                    if let src = resolveSource(snapshot: snapshot, selector: srcSel),
                       let dst = resolveDestination(snapshot: snapshot, selector: dstSel) {
                        try await engine.send(.createRoute(CreateRouteCommand(
                            sourceID: src.id,
                            destinationID: dst.id,
                            enabled: true
                        )))
                    }
                }
            }
        } catch {
            // Handled cleanly
        }
    }

    private func findRoute(snapshot: AudioRouterSnapshot, srcSel: SourceSelector, dstSel: DestinationSelector) -> Route? {
        guard let src = resolveSource(snapshot: snapshot, selector: srcSel),
              let dst = resolveDestination(snapshot: snapshot, selector: dstSel) else {
            return nil
        }
        return snapshot.routes.first { $0.sourceID == src.id && $0.destinationID == dst.id }
    }

    private func resolveSource(snapshot: AudioRouterSnapshot, selector: SourceSelector) -> Source? {
        switch selector {
        case .bundleID(let bid):
            return snapshot.sources.first { $0.identity.bundleIdentifier == bid }
        case .processName(let name):
            return snapshot.sources.first { $0.displayName.localizedCaseInsensitiveContains(name) }
        case .browserTab(let origin, let titlePattern):
            return snapshot.sources.first { src in
                guard src.identity.identityScope == .browserTab else { return false }
                if let origin, let o = src.identity.browserIdentity?.origin, !o.localizedCaseInsensitiveContains(origin) {
                    return false
                }
                if let titlePattern, let t = src.identity.browserIdentity?.title, !t.localizedCaseInsensitiveContains(titlePattern) {
                    return false
                }
                return true
            }
        case .systemDefault:
            return snapshot.sources.first
        }
    }

    private func resolveDestination(snapshot: AudioRouterSnapshot, selector: DestinationSelector) -> Destination? {
        switch selector {
        case .deviceUID(let uid):
            return snapshot.destinations.first { $0.platformUID == uid }
        case .deviceName(let name):
            return snapshot.destinations.first { $0.displayName.localizedCaseInsensitiveContains(name) }
        case .transportType(let transport):
            return snapshot.destinations.first { $0.capabilities.transportType == transport }
        case .systemDefaultOutput:
            return snapshot.destinations.first
        }
    }
}
