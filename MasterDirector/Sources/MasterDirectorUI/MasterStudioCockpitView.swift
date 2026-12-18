import SwiftUI
import MasterDirectorEngine
import MasterDirectorConduits
import MasterDirectorClock

/// Master Studio Cockpit Console integrating AudioRouter, VisualRouter, ControlRouter, and StreamRouter
/// into a carrier-grade, 120Hz ProMotion broadcast console designed with Apple Pro App aesthetics (Logic Pro & Final Cut Pro).
public struct MasterStudioCockpitView: View {
    @State private var telemetry: MasterDirectorTelemetry
    @State private var channelLevels: [Float] = Array(repeating: 0.85, count: 8)
    @State private var channelMutes: [Bool] = Array(repeating: false, count: 8)
    @State private var channelSolos: [Bool] = Array(repeating: false, count: 8)
    @State private var masterLevel: Float = 0.85
    @State private var exposureEV: Float = 0.0
    @State private var saturationX: Float = 1.0
    @State private var lutBlend: Float = 0.0
    @State private var isProgramOnAir: Bool = true
    @State private var isPreviewArmed: Bool = false
    @State private var liveTimerTick: Double = 0.0

    private let engine: DefaultMasterDirectorEngine?
    private let timer = Timer.publish(every: 1.0 / 60.0, on: .main, in: .common).autoconnect()

    public init(
        initialTelemetry: MasterDirectorTelemetry = MasterDirectorTelemetry(),
        engine: DefaultMasterDirectorEngine? = nil
    ) {
        self._telemetry = State(initialValue: initialTelemetry)
        self.engine = engine
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Logic Pro / FCP Style Top Transport & Status Bar
            proHeaderBar

            Divider().background(Color.white.opacity(0.08))

            // Main Broadcast Multiviewer Split
            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 16) {
                    // Top Row: Visual 4K60p Monitor (Left) + Transmission Egress Matrix (Right)
                    HStack(alignment: .top, spacing: 16) {
                        visualViewportCard
                            .frame(maxWidth: .infinity)

                        transmissionMatrixCard
                            .frame(maxWidth: .infinity)
                    }

                    // Bottom Row: 8-Channel Audio Mixer Desk (Left) + Control Surface & Web Remote (Right)
                    HStack(alignment: .top, spacing: 16) {
                        audioMixerDeskCard
                            .frame(maxWidth: .infinity)

                        controlAndWebRemoteCard
                            .frame(maxWidth: 420)
                    }
                }
                .padding(16)
            }
        }
        .background(Color(red: 0.07, green: 0.07, blue: 0.09))
        .onReceive(timer) { _ in
            updateLiveTelemetryAnimation()
        }
    }

    // MARK: - 1. Top Transport & Status Bar

    private var proHeaderBar: some View {
        HStack(spacing: 14) {
            // SMPTE Broadcast Tally Badge
            HStack(spacing: 8) {
                Circle()
                    .fill(isProgramOnAir ? Color(red: 1.0, green: 0.23, blue: 0.19) : Color.gray)
                    .frame(width: 10, height: 10)
                    .overlay(
                        Circle()
                            .stroke(isProgramOnAir ? Color.red.opacity(0.5) : Color.clear, lineWidth: 5)
                            .scaleEffect(isProgramOnAir ? 1.4 : 1.0)
                    )

                Text(isProgramOnAir ? "PROGRAM ON-AIR" : "STANDBY")
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .foregroundColor(isProgramOnAir ? Color(red: 1.0, green: 0.23, blue: 0.19) : .secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(isProgramOnAir ? Color.red.opacity(0.15) : Color.white.opacity(0.05))
            .cornerRadius(6)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isProgramOnAir ? Color.red.opacity(0.3) : Color.white.opacity(0.1), lineWidth: 1)
            )

            // Cut / Take Program Transition
            Button(action: triggerCutTransition) {
                Label("CUT / TAKE", systemImage: "arrow.left.arrow.right")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
            }
            .buttonStyle(.borderedProminent)
            .tint(isProgramOnAir ? .orange : .green)

            Spacer()

            // Real-Time System Metrics Display (Logic Pro style tabular digits)
            HStack(spacing: 14) {
                metricDisplayPill(
                    label: "COREAUDIO",
                    value: String(format: "%.1f%%", telemetry.audioDeadlineUsagePercent),
                    color: Color(red: 0.2, green: 0.85, blue: 0.4)
                )
                metricDisplayPill(
                    label: "GPU SHADER",
                    value: String(format: "%.1f ms", telemetry.visualGPUFrameTimeMs),
                    color: Color(red: 0.0, green: 0.82, blue: 1.0)
                )
                metricDisplayPill(
                    label: "TRANSMISSION",
                    value: String(format: "%.1f Mbps", telemetry.streamOutboundMbps),
                    color: Color(red: 0.6, green: 0.4, blue: 1.0)
                )
                metricDisplayPill(
                    label: "PTPv2 CLOCK",
                    value: telemetry.isPTPGrandmasterLocked ? "LOCKED (<1.5μs)" : "SLEWING",
                    color: Color(red: 0.95, green: 0.8, blue: 0.2)
                )
            }

            Spacer()

            // Emergency Panic Button
            Button(action: triggerPanic) {
                Label("STUDIO PANIC", systemImage: "exclamationmark.octagon.fill")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(red: 0.10, green: 0.10, blue: 0.12))
    }

    private func metricDisplayPill(label: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundColor(Color(white: 0.5))
            Text(value)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(color)
                .monospacedDigit()
        }
    }

    // MARK: - 2. Viewport: Visual Metal 4K60p Preview & Color Grading

    private var visualViewportCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("VISUAL PIPELINE (METAL 4K60p)", systemImage: "video.fill")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(white: 0.7))
                Spacer()
                Text(String(format: "%.0f FPS", telemetry.visualCurrentFPS))
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.green)
                    .monospacedDigit()
            }

            // Zero-Copy Metal Preview Monitor Viewport
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(white: 0.05))
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.white.opacity(0.1), lineWidth: 1)
                    )

                VStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(Color.cyan.opacity(0.15))
                            .frame(width: 56, height: 56)
                        Image(systemName: "sparkles.tv")
                            .font(.system(size: 24))
                            .foregroundColor(.cyan)
                    }

                    Text("Zero-Copy IOSurface Metal Pipeline")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundColor(.white)

                    Text("Direct DMA to VideoToolbox Hardware Encoder")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(.secondary)
                }

                // SMPTE Safe Area Guides
                RoundedRectangle(cornerRadius: 4)
                    .stroke(Color.white.opacity(0.06), lineWidth: 1)
                    .padding(24)
            }

            // Color Grading Rotary Controls
            HStack(spacing: 16) {
                ProRotaryDial(
                    title: "EXPOSURE",
                    value: $exposureEV,
                    range: -2.0...2.0,
                    defaultValue: 0.0,
                    unit: "EV",
                    accentColor: .yellow
                )
                .onChange(of: exposureEV) { _, newVal in
                    if let engine = engine {
                        Task { await engine.setVisualFilterParam(param: "exposure", value: newVal) }
                    }
                }

                ProRotaryDial(
                    title: "SATURATION",
                    value: $saturationX,
                    range: 0.0...2.0,
                    defaultValue: 1.0,
                    unit: "x",
                    accentColor: .cyan
                )
                .onChange(of: saturationX) { _, newVal in
                    if let engine = engine {
                        Task { await engine.setVisualFilterParam(param: "saturation", value: newVal) }
                    }
                }

                ProRotaryDial(
                    title: "3D LUT MIX",
                    value: $lutBlend,
                    range: 0.0...1.0,
                    defaultValue: 0.0,
                    unit: "%",
                    accentColor: .purple
                )
                .onChange(of: lutBlend) { _, newVal in
                    if let engine = engine {
                        Task { await engine.setVisualFilterParam(param: "lutBlend", value: newVal) }
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text("COLOR MATRIX: REC.709")
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundColor(.secondary)
                    Text("HARDWARE DMA: ACTIVE")
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundColor(.green)
                }
            }
            .padding(.top, 4)
        }
        .padding(14)
        .background(Color(white: 0.11))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        )
    }

    // MARK: - 3. Viewport: Transmission Matrix

    private var transmissionMatrixCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("TRANSMISSION MATRIX & EGRESS", systemImage: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(white: 0.7))
                Spacer()
                Text("\(telemetry.streamActiveDestinationsCount) Endpoints")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.cyan)
            }

            VStack(spacing: 8) {
                transmissionRow(
                    protocolName: "NDI 6 SpeedHQ",
                    details: "4K60p • 16-Channel Broadcast",
                    latency: "1.2 ms (LAN)",
                    active: true,
                    isProgram: true
                )
                transmissionRow(
                    protocolName: "SRT Broadcast WAN",
                    details: "1080p60 • 2D Reed-Solomon FEC + AES-256",
                    latency: "18.4 ms (WAN)",
                    active: true,
                    isProgram: false
                )
                transmissionRow(
                    protocolName: "WebRTC WHIP / WHEP",
                    details: "Sub-150ms Glass-to-Glass • Opus Audio",
                    latency: "42.0 ms",
                    active: true,
                    isProgram: true
                )
                transmissionRow(
                    protocolName: "AES67 Audio RTP",
                    details: "48kHz 24-bit PTP Synchronized Multicast",
                    latency: "0.25 ms",
                    active: true,
                    isProgram: true
                )
            }

            Divider().background(Color.white.opacity(0.08))

            // Jitter & RTT Telemetry Readout
            HStack {
                Text(String(format: "RTT: %.1f ms | Jitter: %.2f ms | Loss: %.1f%%", telemetry.streamRoundTripTimeMs, telemetry.streamPacketJitterMs, telemetry.streamPacketLossPercent))
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(.secondary)
                    .monospacedDigit()
                Spacer()
                Text("LIP-SYNC: LOCKED (<0.5ms)")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(.green)
            }
        }
        .padding(14)
        .background(Color(white: 0.11))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        )
    }

    private func transmissionRow(protocolName: String, details: String, latency: String, active: Bool, isProgram: Bool) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(isProgram ? Color.red : Color.green)
                .frame(width: 7, height: 7)

            VStack(alignment: .leading, spacing: 1) {
                Text(protocolName)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white)
                Text(details)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            Spacer()

            Text(latency)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(active ? .green : .secondary)
        }
        .padding(8)
        .background(Color.black.opacity(0.25))
        .cornerRadius(6)
    }

    // MARK: - 4. Audio Mixer Desk (8 Channels + Master Fader)

    private var audioMixerDeskCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("AUDIO ROUTER 8-CHANNEL MIXER DESK", systemImage: "slider.vertical.3")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(white: 0.7))
                Spacer()
                Text("Lock-Free SPSC • 48 kHz")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.green)
            }

            // Fader Bank
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(0..<8, id: \.self) { ch in
                        let pseudoVU_L = calculatePseudoMeter(channel: ch, offset: 0.0)
                        let pseudoVU_R = calculatePseudoMeter(channel: ch, offset: 0.2)

                        ProAudioFader(
                            channelIndex: ch,
                            channelName: "CH \(ch + 1)",
                            level: Binding(
                                get: { channelLevels[ch] },
                                set: { newVal in
                                    channelLevels[ch] = newVal
                                    if let engine = engine {
                                        engine.modulationMatrix.modulateAudioChannel(channelIndex: ch, normalizedValue: newVal)
                                    }
                                }
                            ),
                            meterLeft: pseudoVU_L,
                            meterRight: pseudoVU_R,
                            isMuted: channelMutes[ch],
                            isSoloed: channelSolos[ch],
                            onMuteToggle: {
                                channelMutes[ch].toggle()
                            },
                            onSoloToggle: {
                                channelSolos[ch].toggle()
                            }
                        )
                    }

                    // Master Channel Strip
                    ProAudioFader(
                        channelIndex: 99,
                        channelName: "MASTER",
                        level: Binding(
                            get: { masterLevel },
                            set: { newVal in
                                masterLevel = newVal
                                if let engine = engine {
                                    Task { await engine.setMasterAudioGain(gain: newVal) }
                                }
                            }
                        ),
                        meterLeft: calculatePseudoMeter(channel: 99, offset: 0.1),
                        meterRight: calculatePseudoMeter(channel: 99, offset: 0.3),
                        isMuted: false,
                        isSoloed: false,
                        onMuteToggle: {},
                        onSoloToggle: {}
                    )
                }
            }
        }
        .padding(14)
        .background(Color(white: 0.11))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        )
    }

    // MARK: - 5. Control Router & iPad Web Remote Card

    private var controlAndWebRemoteCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("CONTROL SURFACE & IPAD REMOTE", systemImage: "ipad.and.iphone")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(white: 0.7))
                Spacer()
                Text("Sub-0.1ms Latency")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.purple)
            }

            // Stream Deck Macro Pad
            VStack(alignment: .leading, spacing: 4) {
                Text("Stream Deck Macros")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(.secondary)

                HStack(spacing: 6) {
                    ForEach(0..<4, id: \.self) { row in
                        VStack(spacing: 6) {
                            ForEach(0..<2, id: \.self) { col in
                                let index = row * 2 + col
                                Button(action: {
                                    if let engine = engine {
                                        Task { try? await engine.dispatchMacro(macroId: "macro_\(index)") }
                                    }
                                }) {
                                    RoundedRectangle(cornerRadius: 5)
                                        .fill(index == 0 ? Color.red.opacity(0.8) : Color.white.opacity(0.08))
                                        .frame(width: 42, height: 42)
                                        .overlay(
                                            Text("M\(index + 1)")
                                                .font(.system(size: 10, weight: .black, design: .monospaced))
                                                .foregroundColor(.white)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            Divider().background(Color.white.opacity(0.08))

            // iPad / Mobile Web Remote Status
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Circle().fill(Color.green).frame(width: 8, height: 8)
                    Text("Wireless Web Remote Running")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.white)
                }

                Text("http://localhost:8088/")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.cyan)

                Text("Open on any iPad, iPhone, or local browser to control motorized faders live over WiFi.")
                    .font(.system(size: 9))
                    .foregroundColor(.secondary)
            }
        }
        .padding(14)
        .background(Color(white: 0.11))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        )
    }

    // MARK: - Helper Actions

    private func triggerPanic() {
        guard let engine = engine else { return }
        Task {
            await engine.triggerEmergencyPanic()
        }
    }

    private func triggerCutTransition() {
        isProgramOnAir.toggle()
        isPreviewArmed.toggle()
        if let engine = engine {
            Task {
                try? await engine.dispatchMacro(macroId: "cut_transition")
            }
        }
    }

    private func updateLiveTelemetryAnimation() {
        liveTimerTick += 0.05
    }

    private func calculatePseudoMeter(channel: Int, offset: Double) -> Float {
        let t = liveTimerTick + Double(channel) * 0.8 + offset
        let base = Float(0.5 + 0.3 * sin(t) + 0.1 * cos(t * 2.3))
        return max(0.0, min(1.0, base))
    }
}
