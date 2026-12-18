import Foundation
import SwiftUI
import AudioRouterCore

/// Central MainActor presentation orchestrator for the AudioRouter mixer.
/// Derives presentation state strictly from `AudioRouterSnapshot` and translates
/// user gestures into atomic or structural `AudioRouterCommand`s.
@MainActor
public final class MixerViewModel: ObservableObject {
    @Published public private(set) var channels: [MixerChannel] = []
    @Published public private(set) var destinations: [MixerDestination] = []
    @Published public private(set) var executionState: ExecutionState = .inactive
    @Published public private(set) var revision: StateRevision = StateRevision(rawValue: 1)
    @Published public var layoutMode: LayoutMode = .normal
    @Published public var selectedSourceID: SourceID? = nil
    @Published public private(set) var activeProfile: Profile? = nil
    @Published public private(set) var availableProfiles: [Profile] = []

    public let telemetry: MixerTelemetry = MixerTelemetry()

    public let engine: any AudioRouterEngine
    private var eventSubscriptionTask: Task<Void, Never>?
    private var meterSubscriptionTask: Task<Void, Never>?

    public init(engine: any AudioRouterEngine) {
        self.engine = engine
    }

    deinit {
        eventSubscriptionTask?.cancel()
        meterSubscriptionTask?.cancel()
    }

    /// Boots the view model: fetches the initial snapshot and starts event/meter subscriptions.
    public func start() async {
        await refresh()
        subscribeToEvents()
        subscribeToMeters()
    }

    /// Unsubscribes from background streams when the mixer window closes or is hidden.
    public func stop() {
        eventSubscriptionTask?.cancel()
        eventSubscriptionTask = nil
        meterSubscriptionTask?.cancel()
        meterSubscriptionTask = nil
        telemetry.clear()
    }

    /// Pulls the latest immutable snapshot from the audio engine and updates presentation models.
    public func refresh() async {
        let snapshot = await engine.snapshot()
        self.revision = snapshot.revision
        self.executionState = snapshot.execution
        self.availableProfiles = snapshot.profiles
        self.activeProfile = snapshot.profiles.first { $0.id == snapshot.activeProfileID }
        self.destinations = MixerCommandAdapter.buildDestinations(from: snapshot)
        self.channels = MixerCommandAdapter.buildChannels(from: snapshot, destinations: self.destinations)
    }

    // ── Command Dispatchers ──

    public func createRoute(sourceID: SourceID, destinationID: DestinationID) async {
        let cmd = AudioRouterCommand.createRoute(CreateRouteCommand(
            sourceID: sourceID,
            destinationID: destinationID
        ))
        do {
            try await engine.send(cmd)
            await refresh()
        } catch {
            print("Failed to create route: \(error)")
        }
    }

    public func deleteRoute(routeID: RouteID) async {
        let cmd = AudioRouterCommand.deleteRoute(DeleteRouteCommand(routeID: routeID))
        do {
            try await engine.send(cmd)
            await refresh()
        } catch {
            print("Failed to delete route: \(error)")
        }
    }

    public func setGain(routeID: RouteID, gain: Float) async {
        let cmd = AudioRouterCommand.setRouteGain(routeID: routeID, gain: gain)
        do {
            try await engine.send(cmd)
        } catch {
            print("Failed to set gain: \(error)")
        }
    }

    public func setMute(routeID: RouteID, isMuted: Bool) async {
        let cmd = AudioRouterCommand.setRouteMuted(routeID: routeID, isMuted: isMuted)
        do {
            try await engine.send(cmd)
        } catch {
            print("Failed to set mute: \(error)")
        }
    }

    public func setBalance(routeID: RouteID, balance: Float) async {
        let cmd = AudioRouterCommand.setRouteBalance(routeID: routeID, balance: balance)
        do {
            try await engine.send(cmd)
        } catch {
            print("Failed to set balance: \(error)")
        }
    }

    public func setEnabled(routeID: RouteID, isEnabled: Bool) async {
        let cmd = AudioRouterCommand.setRouteEnabled(routeID: routeID, enabled: isEnabled)
        do {
            try await engine.send(cmd)
            await refresh()
        } catch {
            print("Failed to set enabled: \(error)")
        }
    }

    public func activateProfile(_ profileID: ProfileID) async {
        do {
            try await engine.send(.activateProfile(profileID))
            await refresh()
        } catch {
            print("Failed to activate profile: \(error)")
        }
    }

    public func createProfile(_ profile: Profile) async {
        do {
            try await engine.send(.createProfile(profile))
            await refresh()
        } catch {
            print("Failed to create profile: \(error)")
        }
    }

    public func deleteProfile(_ profileID: ProfileID) async {
        do {
            try await engine.send(.deleteProfile(profileID))
            await refresh()
        } catch {
            print("Failed to delete profile: \(error)")
        }
    }

    public func saveCurrentAsProfile(name: String) async {
        do {
            try await engine.send(.saveCurrentAsProfile(name: name))
            await refresh()
        } catch {
            print("Failed to save current as profile: \(error)")
        }
    }

    // ── Stream Subscriptions ──

    private func subscribeToEvents() {
        eventSubscriptionTask?.cancel()
        let stream = engine.events()
        eventSubscriptionTask = Task { [weak self] in
            guard let self else { return }
            for await _ in stream {
                await self.refresh()
            }
        }
    }

    private func subscribeToMeters() {
        meterSubscriptionTask?.cancel()
        let stream = engine.meters()
        meterSubscriptionTask = Task { [weak self] in
            guard let self else { return }
            for await meterSnapshot in stream {
                let allRoutes = self.channels.flatMap { $0.activeRoutes }
                self.telemetry.update(with: meterSnapshot, routes: allRoutes)
            }
        }
    }
}
