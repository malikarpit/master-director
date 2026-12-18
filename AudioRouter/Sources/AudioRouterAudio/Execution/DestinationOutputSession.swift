import Foundation
import CoreAudio
import Atomics
import AudioRouterCore
import AudioRouterPlatform
import OSLog

/// A pre-allocated route mixing slot inside a shared destination IOProc context.
public final class RouteMixSlot: @unchecked Sendable {
    public var routeID: RouteID
    public var sourceProcessObjectID: PlatformObjectHandle
    public var tapUID: String
    public var tapChannelOffset: Int
    public var tapChannelCount: Int
    public let atomicParameters: AtomicRouteParameters
    public let atomicMeter: AtomicAudioMeter
    public var channelMapping: ChannelMapping
    public let isActive: ManagedAtomic<Bool>

    public init(
        routeID: RouteID,
        sourceProcessObjectID: PlatformObjectHandle,
        tapUID: String,
        tapChannelOffset: Int = 0,
        tapChannelCount: Int = 2,
        atomicParameters: AtomicRouteParameters = AtomicRouteParameters(),
        atomicMeter: AtomicAudioMeter = AtomicAudioMeter(),
        channelMapping: ChannelMapping = .identity(channels: 2)
    ) {
        self.routeID = routeID
        self.sourceProcessObjectID = sourceProcessObjectID
        self.tapUID = tapUID
        self.tapChannelOffset = tapChannelOffset
        self.tapChannelCount = tapChannelCount
        self.atomicParameters = atomicParameters
        self.atomicMeter = atomicMeter
        self.channelMapping = channelMapping
        self.isActive = ManagedAtomic<Bool>(true)
    }
}

/// Real-time audio context owned by a `DestinationOutputSession`.
/// Holds pre-allocated summation buffers, route slots, and safety limiters.
public final class DestinationIOProcContext: @unchecked Sendable {
    public let maxFrames: Int = 4096
    public let maxChannels: Int = 8
    public let outputChannelCount: Int
    public let sumBuffer: UnsafeMutablePointer<Float>
    public let destinationMeter: AtomicAudioMeter

    private let maxSlots = 32
    public let slots: [RouteMixSlot]
    public let slotCount: ManagedAtomic<Int>

    public init(outputChannelCount: Int = 2) {
        self.outputChannelCount = max(1, min(maxChannels, outputChannelCount))
        let totalSamples = maxChannels * maxFrames
        self.sumBuffer = UnsafeMutablePointer<Float>.allocate(capacity: totalSamples)
        self.sumBuffer.initialize(repeating: 0.0, count: totalSamples)
        self.destinationMeter = AtomicAudioMeter()
        self.slotCount = ManagedAtomic<Int>(0)

        var initialSlots: [RouteMixSlot] = []
        for _ in 0..<maxSlots {
            initialSlots.append(RouteMixSlot(
                routeID: RouteID(),
                sourceProcessObjectID: PlatformObjectHandle(0),
                tapUID: ""
            ))
        }
        self.slots = initialSlots
        for slot in self.slots {
            slot.isActive.store(false, ordering: .relaxed)
        }
    }

    deinit {
        sumBuffer.deallocate()
    }

    /// Fast soft-saturation limiter function for anti-clipping headroom protection.
    public static func softLimit(_ sample: Float) -> Float {
        if sample > 1.0 {
            return 1.0 - expf(-sample + 0.5) * 0.5
        } else if sample < -1.0 {
            return -1.0 + expf(sample + 0.5) * 0.5
        }
        return sample
    }

    @discardableResult
    public func attachRoute(
        routeID: RouteID,
        sourceProcessObjectID: PlatformObjectHandle,
        tapUID: String,
        tapChannelOffset: Int,
        tapChannelCount: Int,
        parameters: AtomicRouteParameters,
        meter: AtomicAudioMeter,
        channelMapping: ChannelMapping
    ) -> Bool {
        // Update existing active slot if already registered
        for slot in slots {
            if slot.isActive.load(ordering: .relaxed) && slot.routeID == routeID {
                slot.sourceProcessObjectID = sourceProcessObjectID
                slot.tapUID = tapUID
                slot.tapChannelOffset = tapChannelOffset
                slot.tapChannelCount = tapChannelCount
                slot.channelMapping = channelMapping
                let current = parameters.current()
                slot.atomicParameters.update(gain: current.gain, isMuted: current.isMuted, pan: current.pan)
                return true
            }
        }
        for slot in slots {
            if !slot.isActive.load(ordering: .relaxed) {
                slot.routeID = routeID
                slot.sourceProcessObjectID = sourceProcessObjectID
                slot.tapUID = tapUID
                slot.tapChannelOffset = tapChannelOffset
                slot.tapChannelCount = tapChannelCount
                slot.channelMapping = channelMapping
                // Copy current parameter values
                let current = parameters.current()
                slot.atomicParameters.update(gain: current.gain, isMuted: current.isMuted, pan: current.pan)
                slot.isActive.store(true, ordering: .releasing)
                slotCount.wrappingIncrement(ordering: .relaxed)
                return true
            }
        }
        return false
    }

    public func detachRoute(routeID: RouteID) {
        for slot in slots {
            if slot.routeID == routeID && slot.isActive.load(ordering: .relaxed) {
                slot.isActive.store(false, ordering: .releasing)
                slotCount.wrappingDecrement(ordering: .relaxed)
                return
            }
        }
    }

    /// Offline execution method for deterministic verification of multi-slot summation,
    /// per-slot gain/pan/mute, and brickwall anti-clipping limiter.
    public func processOffline(
        inputs: [RouteID: [Float]],
        frameCount: Int
    ) -> [Float] {
        let clampedFrames = min(frameCount, maxFrames)
        let outputChannels = self.outputChannelCount
        let totalSumSamples = outputChannels * clampedFrames
        sumBuffer.initialize(repeating: 0.0, count: totalSumSamples)

        for slot in slots {
            guard slot.isActive.load(ordering: .relaxed) else { continue }
            guard let inputFloats = inputs[slot.routeID] else { continue }
            let params = slot.atomicParameters.current()
            if params.isMuted {
                slot.atomicMeter.recordFrames(count: UInt32(clampedFrames), peak: 0.0)
                continue
            }
            let gain = max(0.0, min(2.0, params.gain)) * max(0.0, min(1.0, params.duckingGain))
            if gain == 0.0 {
                slot.atomicMeter.recordFrames(count: UInt32(clampedFrames), peak: 0.0)
                continue
            }
            let pan = max(-1.0, min(1.0, params.pan))
            let panL = pan <= 0 ? 1.0 : Float(1.0 - pan)
            let panR = pan >= 0 ? 1.0 : Float(1.0 + pan)
            let effectiveGainL = gain * panL
            let effectiveGainR = gain * panR
            var routePeak: Float = 0.0

            let availableFrames = min(clampedFrames, inputFloats.count)
            for f in 0..<availableFrames {
                let sample = inputFloats[f]
                let peakSample = abs(sample)
                if peakSample > routePeak { routePeak = peakSample }

                let outL = sample * effectiveGainL
                let outR = sample * effectiveGainR

                sumBuffer[0 * maxFrames + f] += outL
                if outputChannels > 1 {
                    sumBuffer[1 * maxFrames + f] += outR
                }
            }
            slot.atomicMeter.recordFrames(count: UInt32(availableFrames), peak: routePeak * gain)
        }

        var destPeak: Float = 0.0
        for ch in 0..<outputChannels {
            let chOffset = ch * maxFrames
            for f in 0..<clampedFrames {
                var sample = sumBuffer[chOffset + f]
                sample = Self.softLimit(sample)
                sumBuffer[chOffset + f] = sample
                let peak = abs(sample)
                if peak > destPeak { destPeak = peak }
            }
        }
        destinationMeter.recordFrames(count: UInt32(clampedFrames), peak: destPeak)

        var result: [Float] = []
        result.reserveCapacity(clampedFrames)
        for f in 0..<clampedFrames {
            result.append(sumBuffer[f])
        }
        return result
    }
}

/// Actor owning the physical aggregate device, unified summation mixing bus,
/// and Core Audio IOProc for a single output destination (Phase 3).
public actor DestinationOutputSession {
    public let deviceUID: DeviceUID
    public let outputDevice: DeviceRecord
    public let outputFormat: AudioFormatDescriptor

    private let aggregateManager: AggregateDeviceManager
    private var aggregateHandle: AggregateHandle?
    private var ioProcID: AudioDeviceIOProcID?
    private var activeContext: DestinationIOProcContext?
    private var ioProcContext: Unmanaged<DestinationIOProcContext>?
    private var isDeviceStarted: Bool = false

    /// Optional hook to simulate IOProc start in unit testing without physical Core Audio devices.
    public var ioProcStarter: (@Sendable (_ aggregateObjectID: AudioObjectID) throws -> AudioDeviceIOProcID)?
    /// Optional hook to simulate IOProc stop in unit testing.
    public var ioProcStopper: (@Sendable (_ aggregateObjectID: AudioObjectID, _ procID: AudioDeviceIOProcID) -> Void)?

    public func setIOProcHooks(
        starter: (@Sendable (_ aggregateObjectID: AudioObjectID) throws -> AudioDeviceIOProcID)?,
        stopper: (@Sendable (_ aggregateObjectID: AudioObjectID, _ procID: AudioDeviceIOProcID) -> Void)?
    ) {
        self.ioProcStarter = starter
        self.ioProcStopper = stopper
    }

    public private(set) var activeRoutes: [RouteID: RouteBinding] = [:]
    public private(set) var routeSlots: [RouteID: RouteMixSlot] = [:]
    public let destinationMeter: AtomicAudioMeter = AtomicAudioMeter()

    public init(
        deviceUID: DeviceUID,
        outputDevice: DeviceRecord,
        outputFormat: AudioFormatDescriptor? = nil,
        aggregateManager: AggregateDeviceManager,
        ioProcStarter: (@Sendable (_ aggregateObjectID: AudioObjectID) throws -> AudioDeviceIOProcID)? = nil,
        ioProcStopper: (@Sendable (_ aggregateObjectID: AudioObjectID, _ procID: AudioDeviceIOProcID) -> Void)? = nil
    ) {
        self.deviceUID = deviceUID
        self.outputDevice = outputDevice
        self.outputFormat = outputFormat ?? outputDevice.outputFormat
        self.aggregateManager = aggregateManager
        self.ioProcStarter = ioProcStarter
        self.ioProcStopper = ioProcStopper
    }

    /// Number of routes currently attached to this destination session.
    public var routeCount: Int {
        activeRoutes.count
    }

    /// Attaches or updates a route binding targeting this output device.
    public func attachRoute(
        _ binding: RouteBinding,
        tapUID: String,
        parameters: AtomicRouteParameters,
        meter: AtomicAudioMeter
    ) {
        activeRoutes[binding.routeID] = binding
        if let slot = routeSlots[binding.routeID] {
            slot.channelMapping = binding.configuration.channelMapping
            let p = parameters.current()
            slot.atomicParameters.update(gain: p.gain, isMuted: p.isMuted, pan: p.pan)
        } else {
            let slot = RouteMixSlot(
                routeID: binding.routeID,
                sourceProcessObjectID: binding.sourceGroupID,
                tapUID: tapUID,
                tapChannelOffset: 0,
                tapChannelCount: 2,
                atomicParameters: parameters,
                atomicMeter: meter,
                channelMapping: binding.configuration.channelMapping
            )
            routeSlots[binding.routeID] = slot
            activeContext?.attachRoute(
                routeID: binding.routeID,
                sourceProcessObjectID: binding.sourceGroupID,
                tapUID: tapUID,
                tapChannelOffset: 0,
                tapChannelCount: 2,
                parameters: parameters,
                meter: meter,
                channelMapping: binding.configuration.channelMapping
            )
        }
    }

    /// Detaches a route from this destination session.
    public func detachRoute(_ routeID: RouteID) {
        activeRoutes.removeValue(forKey: routeID)
        if let slot = routeSlots.removeValue(forKey: routeID) {
            slot.isActive.store(false, ordering: .releasing)
            activeContext?.detachRoute(routeID: routeID)
        }
    }

    /// Starts or restarts the shared destination aggregate device and IOProc
    /// binding all unique sub-taps feeding this destination.
    public func start(tapUIDs: [String]) async throws {
        guard !isDeviceStarted else { return }

        let context = DestinationIOProcContext(outputChannelCount: Int(outputFormat.channelCount))
        self.activeContext = context

        // Attach all current route slots into the real-time context
        var channelOffset = 0
        for (_, slot) in routeSlots {
            slot.tapChannelOffset = channelOffset
            context.attachRoute(
                routeID: slot.routeID,
                sourceProcessObjectID: slot.sourceProcessObjectID,
                tapUID: slot.tapUID,
                tapChannelOffset: channelOffset,
                tapChannelCount: slot.tapChannelCount,
                parameters: slot.atomicParameters,
                meter: slot.atomicMeter,
                channelMapping: slot.channelMapping
            )
            channelOffset += slot.tapChannelCount
        }

        let unmanagedCtx = Unmanaged.passRetained(context)
        self.ioProcContext = unmanagedCtx

        // Create aggregate device combining all sub-taps with this physical output
        let aggregate = try await aggregateManager.createCombinedAggregate(
            tapUIDs: tapUIDs.isEmpty ? ["dummy"] : tapUIDs,
            outputDeviceUID: deviceUID,
            name: "AudioRouter Mix [\(outputDevice.name)]"
        )
        self.aggregateHandle = aggregate

        if let customStarter = ioProcStarter {
            let validProcID = try customStarter(aggregate.objectID)
            self.ioProcID = validProcID
        } else {
            var procID: AudioDeviceIOProcID? = nil
            let procStatus = AudioDeviceCreateIOProcID(
                aggregate.objectID,
                destinationOutputIOProcCallback,
                unmanagedCtx.toOpaque(),
                &procID
            )
            guard procStatus == noErr, let validProcID = procID else {
                unmanagedCtx.release()
                self.ioProcContext = nil
                self.activeContext = nil
                await aggregateManager.destroyAggregate(aggregate)
                self.aggregateHandle = nil
                throw AudioRouterError.coreAudioError(procStatus, context: "AudioDeviceCreateIOProcID (Destination Session)")
            }
            self.ioProcID = validProcID

            let startStatus = AudioDeviceStart(aggregate.objectID, validProcID)
            guard startStatus == noErr else {
                AudioDeviceDestroyIOProcID(aggregate.objectID, validProcID)
                self.ioProcID = nil
                unmanagedCtx.release()
                self.ioProcContext = nil
                self.activeContext = nil
                await aggregateManager.destroyAggregate(aggregate)
                self.aggregateHandle = nil
                throw AudioRouterError.engineStartFailed("AudioDeviceStart failed on destination \(deviceUID.rawValue): \(startStatus)")
            }
        }

        self.isDeviceStarted = true
    }

    /// Cleanly stops and tears down the destination aggregate and IOProc.
    public func stop() async {
        if let aggregate = aggregateHandle, let procID = ioProcID {
            if let customStopper = ioProcStopper {
                customStopper(aggregate.objectID, procID)
            } else {
                if isDeviceStarted {
                    AudioDeviceStop(aggregate.objectID, procID)
                }
                AudioDeviceDestroyIOProcID(aggregate.objectID, procID)
            }
            isDeviceStarted = false
            self.ioProcID = nil
        }

        if let ctx = ioProcContext {
            ctx.release()
            self.ioProcContext = nil
        }
        self.activeContext = nil

        if let aggregate = aggregateHandle {
            await aggregateManager.destroyAggregate(aggregate)
            self.aggregateHandle = nil
        }
    }
}

/// Real-time Core Audio render callback for shared destination fan-in mixing.
/// Sums multiple tapped source buffers into a shared mix buffer with independent gains,
/// pan, mute, and brickwall anti-clipping safety limits.
public func destinationOutputIOProcCallback(
    inDevice: AudioObjectID,
    inNow: UnsafePointer<AudioTimeStamp>,
    inInputData: UnsafePointer<AudioBufferList>,
    inInputTime: UnsafePointer<AudioTimeStamp>,
    outOutputData: UnsafeMutablePointer<AudioBufferList>,
    inOutputTime: UnsafePointer<AudioTimeStamp>,
    inClientData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let inClientData else { return noErr }
    let ctx = Unmanaged<DestinationIOProcContext>.fromOpaque(inClientData).takeUnretainedValue()

    let outList = outOutputData.pointee
    guard outList.mNumberBuffers > 0 else { return noErr }

    let frameCount = Int(outList.mBuffers.mDataByteSize) / MemoryLayout<Float>.size
    let clampedFrames = min(frameCount, ctx.maxFrames)
    let outputChannels = ctx.outputChannelCount

    // 1. Zero out destination summation buffer
    let totalSumSamples = outputChannels * clampedFrames
    ctx.sumBuffer.initialize(repeating: 0.0, count: totalSumSamples)

    // 2. Accumulate active route branches into sum buffer
    let inList = inInputData.pointee
    var destinationPeak: Float = 0.0

    for slot in ctx.slots {
        guard slot.isActive.load(ordering: .relaxed) else { continue }
        let params = slot.atomicParameters.current()
        if params.isMuted {
            slot.atomicMeter.recordFrames(count: UInt32(clampedFrames), peak: 0.0)
            continue
        }

        let gain = max(0.0, min(2.0, params.gain)) * max(0.0, min(1.0, params.duckingGain))
        if gain == 0.0 {
            slot.atomicMeter.recordFrames(count: UInt32(clampedFrames), peak: 0.0)
            continue
        }

        let pan = max(-1.0, min(1.0, params.pan))
        let panL = pan <= 0 ? 1.0 : Float(1.0 - pan)
        let panR = pan >= 0 ? 1.0 : Float(1.0 + pan)
        let effectiveGainL = gain * panL
        let effectiveGainR = gain * panR

        var routePeak: Float = 0.0

        // Extract input buffers for this slot
        let inputBufferCount = Int(inList.mNumberBuffers)
        let chOffset = slot.tapChannelOffset

        if inputBufferCount > 0 {
            withUnsafePointer(to: inList.mBuffers) { bufPtr in
                let inputRaw = bufPtr.advanced(by: min(chOffset, inputBufferCount - 1)).pointee.mData
                if let inputFloats = inputRaw?.assumingMemoryBound(to: Float.self) {
                    for f in 0..<clampedFrames {
                        let sample = inputFloats[f]
                        let peakSample = abs(sample)
                        if peakSample > routePeak { routePeak = peakSample }

                        let outL = sample * effectiveGainL
                        let outR = sample * effectiveGainR

                        ctx.sumBuffer[0 * ctx.maxFrames + f] += outL
                        if outputChannels > 1 {
                            ctx.sumBuffer[1 * ctx.maxFrames + f] += outR
                        }
                    }
                }
            }
        }

        slot.atomicMeter.recordFrames(count: UInt32(clampedFrames), peak: routePeak * gain)
    }

    // 3. Destination Safety Limiter (soft-clipping anti-clip brickwall ceiling at 1.0)
    for ch in 0..<outputChannels {
        let chOffset = ch * ctx.maxFrames
        for f in 0..<clampedFrames {
            var sample = ctx.sumBuffer[chOffset + f]
            // Fast soft-saturation limiter
            if sample > 1.0 {
                sample = 1.0 - expf(-sample + 0.5) * 0.5
            } else if sample < -1.0 {
                sample = -1.0 + expf(sample + 0.5) * 0.5
            }
            ctx.sumBuffer[chOffset + f] = sample

            let peak = abs(sample)
            if peak > destinationPeak { destinationPeak = peak }
        }
    }

    // 4. Render final summed and limited mix to destination output buffer
    withUnsafeMutablePointer(to: &outOutputData.pointee.mBuffers) { outBufPtr in
        for ch in 0..<min(Int(outList.mNumberBuffers), outputChannels) {
            if let destRaw = outBufPtr.advanced(by: ch).pointee.mData {
                let destFloats = destRaw.assumingMemoryBound(to: Float.self)
                let srcCh = ctx.sumBuffer.advanced(by: ch * ctx.maxFrames)
                destFloats.initialize(from: srcCh, count: clampedFrames)
            }
        }
    }

    ctx.destinationMeter.recordFrames(count: UInt32(clampedFrames), peak: destinationPeak)
    return noErr
}
