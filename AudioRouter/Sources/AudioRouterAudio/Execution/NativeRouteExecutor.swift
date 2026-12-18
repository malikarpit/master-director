import Foundation
import CoreAudio
import OSLog
import Accelerate
import Darwin
import AudioRouterCore
import AudioRouterPlatform
import AudioRouterDiagnostics

/// Real-time non-blocking audio tap receiver for downstream recording, visualizers, or virtual mic loopback.
public protocol AudioTapReceiver: AnyObject, Sendable {
    /// Pushes stereo/multi-channel float audio frames.
    /// MUST be non-blocking, lock-free, and wait-free.
    func pushFrames(_ buffer: UnsafePointer<Float>, frameCount: Int, channels: Int)
}

private final class RouteIOProcContext: @unchecked Sendable {
    let meter: AtomicAudioMeter
    let parameters: AtomicRouteParameters
    let channelMapping: ChannelMapping
    weak var tapReceiver: AudioTapReceiver?

    init(
        meter: AtomicAudioMeter,
        parameters: AtomicRouteParameters,
        channelMapping: ChannelMapping,
        tapReceiver: AudioTapReceiver? = nil
    ) {
        self.meter = meter
        self.parameters = parameters
        self.channelMapping = channelMapping
        self.tapReceiver = tapReceiver
    }
}

/// Executes a single route: source process → combined aggregate → native Core Audio IOProc → physical output.
///
/// Implements zero-latency audio streaming using `AudioDeviceCreateIOProcID` directly
/// on the combined aggregate device. Eliminates AUHAL format mismatches and microphone
/// default fallbacks inherent to high-level graph wrappers.
public final class NativeRouteExecutor: @unchecked Sendable, RouteExecuting {
    public let routeID: RouteID
    private var tapHandle: TapHandle?
    private var aggregateHandle: AggregateHandle?
    private var ioProcID: AudioDeviceIOProcID?
    private var ioProcContext: Unmanaged<RouteIOProcContext>?
    private var activeContext: RouteIOProcContext?
    private weak var tapReceiver: AudioTapReceiver?
    private var isDeviceStarted: Bool = false

    private var _state: RouteActualState = .idle
    private let lock = NSLock() // Used strictly for control plane lifecycle (start/stop)

    public let atomicMeter = AtomicAudioMeter()
    public let atomicParameters: AtomicRouteParameters

    private let tapManager: ProcessTapManager
    private let aggregateManager: AggregateDeviceManager
    private let processObjectID: PlatformObjectHandle
    private let outputDevice: DeviceRecord
    private let sourceFormat: AudioFormatDescriptor
    private var configuration: RouteConfiguration

    public var state: RouteActualState {
        get async {
            lock.withLock { _state }
        }
    }

    /// Marks the route as actively running in coordinated execution.
    public func markRunning() {
        lock.withLock { _state = .running }
    }

    /// Marks the route as cleanly stopped in coordinated execution.
    public func markStopped() {
        lock.withLock { _state = .stopped }
    }

    /// Marks the route as failed due to an execution error.
    public func markFailed() {
        lock.withLock { _state = .failed }
    }

    /// Marks the route as running in degraded mode.
    public func markDegraded() {
        lock.withLock { _state = .degraded }
    }

    /// Marks the route as currently recovering.
    public func markRecovering() {
        lock.withLock { _state = .recovering }
    }

    /// Transitions the route to a new legal state according to the state machine.
    public func transition(to newState: RouteActualState) {
        lock.withLock {
            if _state.canTransition(to: newState) {
                _state = newState
            }
        }
    }

    public init(
        routeID: RouteID,
        processObjectID: PlatformObjectHandle,
        outputDevice: DeviceRecord,
        sourceFormat: AudioFormatDescriptor = .standardProcessing,
        configuration: RouteConfiguration,
        tapManager: ProcessTapManager,
        aggregateManager: AggregateDeviceManager
    ) {
        self.routeID = routeID
        self.processObjectID = processObjectID
        self.outputDevice = outputDevice
        self.configuration = configuration
        self.atomicParameters = AtomicRouteParameters(
            gain: configuration.gain,
            isMuted: configuration.isMuted,
            pan: configuration.pan
        )
        self.tapManager = tapManager
        self.aggregateManager = aggregateManager
        self.sourceFormat = sourceFormat
    }

    /// Sets or removes an active downstream audio tap receiver (for recording, loopback, or visualizers).
    public func setAudioTapReceiver(_ receiver: AudioTapReceiver?) {
        lock.withLock {
            self.tapReceiver = receiver
            self.activeContext?.tapReceiver = receiver
        }
    }

    /// Toggles the brickwall anti-clip limiter.
    public func setLimiterEnabled(_ enabled: Bool) {
        atomicParameters.updateLimiter(enabled: enabled)
    }

    /// Sets auto-ducking attenuation (1.0 = normal, 0.2 = ducked by 14 dB).
    public func setDuckingGain(_ gain: Float) {
        atomicParameters.updateDucking(gain: gain)
    }

    /// Updates equalizer shelf gains in dB.
    public func updateEQ(bassDB: Float, trebleDB: Float) {
        atomicParameters.updateEQ(bassDB: bassDB, trebleDB: trebleDB)
    }

    /// Toggles downstream tap recording.
    public func setTapRecordingActive(_ active: Bool) {
        atomicParameters.updateTapRecording(active: active)
    }

    public func start() async throws {
        lock.withLock { _state = .starting }

        do {
            let outputFormat = outputDevice.outputFormat
                        guard sourceFormat.sampleRate.isFinite, sourceFormat.sampleRate > 0,
                                    outputFormat.sampleRate.isFinite, outputFormat.sampleRate > 0,
                                    sourceFormat.channelCount > 0,
                                    outputFormat.channelCount > 0 else {
                throw AudioRouterError.unsupportedCapability(
                                        "Native route has invalid source or destination format metadata."
                )
            }

            // Step 1: Create tap for source process
            let tap = try await tapManager.createTap(
                processObjectID: processObjectID,
                name: "AudioRouter.\(routeID.rawValue.uuidString.prefix(8))",
                muteSource: configuration.muteSource
            )
            self.tapHandle = tap

            // Step 2: Create combined aggregate device (tap input + physical output sub-device)
            let aggregate = try await aggregateManager.createCombinedAggregate(
                tapUID: tap.tapUID,
                outputDeviceUID: outputDevice.uid,
                name: "AudioRouter Route \(routeID.rawValue.uuidString.prefix(8))"
            )
            self.aggregateHandle = aggregate

            // Step 3: Register real-time CoreAudio IOProc on the combined aggregate device
            let context = RouteIOProcContext(
                meter: self.atomicMeter,
                parameters: self.atomicParameters,
                channelMapping: configuration.channelMapping,
                tapReceiver: self.tapReceiver
            )
            self.activeContext = context
            let unmanagedCtx = Unmanaged.passRetained(context)
            self.ioProcContext = unmanagedCtx

            var procID: AudioDeviceIOProcID? = nil
            let procStatus = AudioDeviceCreateIOProcID(
                aggregate.objectID,
                nativeRouteIOProcCallback,
                unmanagedCtx.toOpaque(),
                &procID
            )
            guard procStatus == noErr, let validProcID = procID else {
                throw AudioRouterError.coreAudioError(procStatus, context: "AudioDeviceCreateIOProcID")
            }
            self.ioProcID = validProcID

            // Step 4: Start real-time hardware IO streaming
            let startStatus = AudioDeviceStart(aggregate.objectID, validProcID)
            guard startStatus == noErr else {
                throw AudioRouterError.engineStartFailed("AudioDeviceStart failed with status \(startStatus)")
            }
            self.isDeviceStarted = true

            lock.withLock { _state = .running }
        } catch {
            await tearDownResources()
            lock.withLock { _state = .error }
            if let routerError = error as? AudioRouterError {
                throw routerError
            }
            throw AudioRouterError.engineStartFailed(error.localizedDescription)
        }
    }

    public func stop() async throws {
        lock.withLock { _state = .stopping }

        await tearDownResources()
        lock.withLock { _state = .stopped }
    }

    /// Removes engine resources in the reverse order of creation. This is shared
    /// by normal shutdown and failed startup so a failed route cannot leave a
    /// private aggregate device or process tap behind.
    private func tearDownResources() async {
        self.activeContext = nil

        if let aggregate = aggregateHandle, let procID = ioProcID {
            if isDeviceStarted {
                AudioDeviceStop(aggregate.objectID, procID)
                isDeviceStarted = false
            }
            AudioDeviceDestroyIOProcID(aggregate.objectID, procID)
            self.ioProcID = nil
        }

        if let ctx = ioProcContext {
            ctx.release()
            self.ioProcContext = nil
        }

        if let aggregate = aggregateHandle {
            await aggregateManager.destroyAggregate(aggregate)
            aggregateHandle = nil
        }

        if let tap = tapHandle {
            do {
                try await tapManager.destroyTap(tap)
            } catch {
                os.Logger.audio.error("Failed to destroy tap \(tap.tapUID): \(error)")
            }
            tapHandle = nil
        }
    }

    public func updateConfiguration(_ newConfiguration: RouteConfiguration) throws {
        guard newConfiguration.gain.isFinite, (0...2).contains(newConfiguration.gain) else {
            throw AudioRouterError.graphValidationError(.invalidRouteParameters(routeID))
        }
        guard newConfiguration.pan.isFinite, (-1...1).contains(newConfiguration.pan) else {
            throw AudioRouterError.graphValidationError(.invalidRouteParameters(routeID))
        }
        lock.withLock {
            self.configuration = newConfiguration
        }
        atomicParameters.update(
            gain: newConfiguration.gain,
            isMuted: newConfiguration.isMuted,
            pan: newConfiguration.pan
        )
    }

    public func setConfiguration(_ newConfiguration: RouteConfiguration) throws {
        try updateConfiguration(newConfiguration)
    }

    public func observeMetering() async -> AsyncStream<MeterReading> {
        AsyncStream(MeterReading.self) { continuation in
            let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInteractive))
            timer.schedule(deadline: .now(), repeating: .milliseconds(100))
            timer.setEventHandler { [weak self] in
                guard let self else {
                    timer.cancel()
                    continuation.finish()
                    return
                }
                continuation.yield(self.atomicMeter.snapshot())
            }
            continuation.onTermination = { _ in
                timer.cancel()
            }
            timer.resume()
        }
    }

    /// Read instantaneous metering reading synchronously and wait-free
    public func currentMeterReading() -> MeterReading {
        atomicMeter.snapshot()
    }
}

/// Real-time audio render callback executed on Core Audio's high-priority IO thread.
/// Copies tapped input audio buffers to destination output buffers while applying SIMD gain, mute, pan,
/// ducking, anti-clipping brickwall limiting, and downstream tap forwarding.
private func nativeRouteIOProcCallback(
    inDevice: AudioObjectID,
    inNow: UnsafePointer<AudioTimeStamp>,
    inInputData: UnsafePointer<AudioBufferList>,
    inInputTime: UnsafePointer<AudioTimeStamp>,
    outOutputData: UnsafeMutablePointer<AudioBufferList>,
    inOutputTime: UnsafePointer<AudioTimeStamp>,
    inClientData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let inClientData else { return noErr }
    let ctx = Unmanaged<RouteIOProcContext>.fromOpaque(inClientData).takeUnretainedValue()

    let params = ctx.parameters.current()
    let isMuted = params.isMuted
    let ducking = max(0.0, min(1.0, params.duckingGain))
    let vol = isMuted ? 0.0 : max(0.0, min(2.0, params.gain)) * ducking
    let pan = max(-1.0, min(1.0, params.pan))
    let isLimiterEnabled = params.isLimiterEnabled

    let inBuffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
    let outBuffers = UnsafeMutableAudioBufferListPointer(outOutputData)

    var peak: Float = 0.0
    var sampleCount: UInt32 = 0
    var firstOutPtr: UnsafePointer<Float>? = nil

    for outBuf in outBuffers {
        guard let outPtr = outBuf.mData?.assumingMemoryBound(to: Float.self) else { continue }
        memset(outPtr, 0, Int(outBuf.mDataByteSize))
        sampleCount = max(
            sampleCount,
            UInt32(Int(outBuf.mDataByteSize) / MemoryLayout<Float>.size)
        )
        if firstOutPtr == nil {
            firstOutPtr = UnsafePointer(outPtr)
        }
    }

    for mapping in ctx.channelMapping.mappings {
        guard mapping.inputChannel >= 0,
              mapping.inputChannel < inBuffers.count,
              mapping.outputChannel >= 0,
              mapping.outputChannel < outBuffers.count,
              let inPtr = inBuffers[mapping.inputChannel].mData?.assumingMemoryBound(to: Float.self),
              let outPtr = outBuffers[mapping.outputChannel].mData?.assumingMemoryBound(to: Float.self) else {
            continue
        }

        let inputFrameCount = Int(inBuffers[mapping.inputChannel].mDataByteSize) / MemoryLayout<Float>.size
        let outputFrameCount = Int(outBuffers[mapping.outputChannel].mDataByteSize) / MemoryLayout<Float>.size
        guard inputFrameCount > 0, outputFrameCount > 0 else { continue }
        sampleCount = max(sampleCount, UInt32(outputFrameCount))

        if isMuted || vol == 0 {
            continue
        }

        var channelGain = vol * mapping.gain
        if mapping.outputChannel == 0 && pan > 0 {
            channelGain *= (1.0 - pan)
        } else if mapping.outputChannel == 1 && pan < 0 {
            channelGain *= (1.0 + pan)
        }

        if inputFrameCount == outputFrameCount {
            // Same-rate path: vectorized accumulation without interpolation.
            vDSP_vsma(
                inPtr,
                1,
                &channelGain,
                outPtr,
                1,
                outPtr,
                1,
                vDSP_Length(outputFrameCount)
            )
        } else {
            // Bounded block conversion. The caller owns both buffers; no heap
            // storage or unbounded work is introduced on the I/O thread.
            let sourceStep = inputFrameCount > 1
                ? Double(inputFrameCount - 1) / Double(max(1, outputFrameCount - 1))
                : 0.0
            for outputFrame in 0..<outputFrameCount {
                let sourcePosition = Double(outputFrame) * sourceStep
                let lowerIndex = min(Int(sourcePosition.rounded(.down)), inputFrameCount - 1)
                let upperIndex = min(lowerIndex + 1, inputFrameCount - 1)
                let fraction = Float(sourcePosition - Double(lowerIndex))
                let interpolated = inPtr[lowerIndex] +
                    (inPtr[upperIndex] - inPtr[lowerIndex]) * fraction
                outPtr[outputFrame] += interpolated * channelGain
            }
        }

    }

    // Apply limiting and metering after all mapped contributions have been summed.
    for outBuf in outBuffers {
        guard let outPtr = outBuf.mData?.assumingMemoryBound(to: Float.self) else { continue }
        let frameCount = Int(outBuf.mDataByteSize) / MemoryLayout<Float>.size
        if isLimiterEnabled {
            for frame in 0..<frameCount {
                let sample = outPtr[frame]
                if sample > 0.95 {
                    outPtr[frame] = 0.95 + 0.05 * tanhf((sample - 0.95) / 0.05)
                } else if sample < -0.95 {
                    outPtr[frame] = -0.95 - 0.05 * tanhf((-sample - 0.95) / 0.05)
                }
            }
        }

        var channelPeak: Float = 0.0
        vDSP_maxmgv(outPtr, 1, &channelPeak, vDSP_Length(frameCount))
        if channelPeak > peak { peak = channelPeak }
    }

    // Stage 4: Forward to active downstream tap receiver (Recording / Virtual Mic / Visualizer)
    if params.isTapRecordingActive,
       outBuffers.count == 1,
       let receiver = ctx.tapReceiver,
       let samples = firstOutPtr,
       sampleCount > 0 {
        receiver.pushFrames(samples, frameCount: Int(sampleCount), channels: 1)
    }

    ctx.meter.recordFrames(count: sampleCount, peak: peak, samples: firstOutPtr)
    return noErr
}
