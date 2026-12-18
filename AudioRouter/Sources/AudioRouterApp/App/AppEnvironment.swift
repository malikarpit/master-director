import Foundation
import AppKit
import AudioRouterCore
import AudioRouterAudio
import AudioRouterUI

/// Application dependency container holding the concrete live audio engine and presentation view model.
@MainActor
public final class AppEnvironment: ObservableObject {
    public let engine: any AudioRouterEngine
    public let viewModel: MixerViewModel
    public let graphViewModel: GraphViewModel
    private nonisolated(unsafe) var activeObserver: (any NSObjectProtocol)?

    public init(engine: (any AudioRouterEngine)? = nil) {
        let liveEngine = engine ?? DefaultAudioRouterEngine.live()
        self.engine = liveEngine
        self.viewModel = MixerViewModel(engine: liveEngine)
        self.graphViewModel = GraphViewModel(engine: liveEngine)
        self.setupActiveObserver()
    }

    deinit {
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
        }
    }

    private func setupActiveObserver() {
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshPermissions()
            }
        }
    }

    public func refreshPermissions() async {
        if let defaultEngine = engine as? DefaultAudioRouterEngine {
            let diag = await defaultEngine.diagnostics()
            if let perm = diag.permissions.first(where: { $0.kind == .systemAudioCapture }) {
                OnboardingState.shared.updatePermissionStatus(perm.status)
                if perm.status.isOperational {
                    try? await self.engine.send(.reconcilePlatformState)
                }
            }
        }
    }

    public func start() async {
        if let defaultEngine = engine as? DefaultAudioRouterEngine {
            await defaultEngine.start()
            await refreshPermissions()
        }
        await viewModel.start()
        await graphViewModel.start()
    }
}
