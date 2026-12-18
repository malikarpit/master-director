import Foundation
import ControlRouterCore
import ControlRouterKernel

/// High-speed bridge dispatching conditioned modulation values directly to AudioRouter and VisualRouter.
public final class AVModulationBridge: @unchecked Sendable {
    public typealias AudioParameterHandler = @Sendable (AudioTargetParameter, Float) -> Void
    public typealias VisualParameterHandler = @Sendable (VisualTargetParameter, Float) -> Void

    public var onAudioModulation: AudioParameterHandler?
    public var onVisualModulation: VisualParameterHandler?

    private let atomicParameters: AtomicControlParameters

    public init(atomicParameters: AtomicControlParameters) {
        self.atomicParameters = atomicParameters
    }

    /// Dispatches a conditioned parameter update directly to the appropriate target engine.
    public func dispatchModulation(target: ControlTarget, value: Float) {
        // 1. Update internal lock-free atomic parameter container
        atomicParameters.store(value: value, for: target.targetIdentifier)

        // 2. Route directly to engine handlers
        switch target {
        case .audio(let audioParam):
            onAudioModulation?(audioParam, value)

        case .visual(let visualParam):
            onVisualModulation?(visualParam, value)

        default:
            break
        }
    }
}
