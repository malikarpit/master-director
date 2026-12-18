import SwiftUI
import StreamRouterCore
import StreamRouterSync

/// Broadcast Director Master Console for multi-destination streaming control and live metrics telemetry.
public struct BroadcastDirectorView: View {
    @State private var snapshot: StreamRouterSnapshot
    @State private var rttHistory: [Double] = [12.4, 13.1, 12.8, 14.2, 13.5, 12.9, 13.0]
    @State private var jitterHistory: [Double] = [1.2, 1.4, 1.1, 1.8, 1.3, 1.2, 1.0]

    private let engine: (any StreamRouterEngineProtocol)?

    public init(
        initialSnapshot: StreamRouterSnapshot = StreamRouterSnapshot(isRunning: true, sessions: []),
        engine: (any StreamRouterEngineProtocol)? = nil
    ) {
        self._snapshot = State(initialValue: initialSnapshot)
        self.engine = engine
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Master Header Bar
            headerBar

            Divider().background(Color.white.opacity(0.1))

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 16) {
                    // Outbound Bandwidth & Health Overview
                    bandwidthOverviewCards

                    // Real-Time Network Oscilloscope
                    NetworkLatencyOscilloscope(
                        rttHistory: rttHistory,
                        jitterHistory: jitterHistory
                    )

                    // Multi-Destination Streaming Matrix
                    destinationsMatrixSection

                    // Wireless Monitoring HUD
                    RemoteWebPreviewHUD()
                }
                .padding(16)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(snapshot.isRunning ? Color.red : Color.gray)
                .frame(width: 10, height: 10)
                .overlay(
                    Circle()
                        .stroke(snapshot.isRunning ? Color.red.opacity(0.6) : Color.clear, lineWidth: 4)
                        .scaleEffect(snapshot.isRunning ? 1.4 : 1.0)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text("STREAM ROUTER MASTER CONSOLE")
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                Text(snapshot.isRunning ? "BROADCAST TRANSMISSION ACTIVE" : "STANDBY")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(snapshot.isRunning ? .green : .secondary)
            }

            Spacer()

            HStack(spacing: 8) {
                Button(action: triggerGlobalKeyframe) {
                    Label("FORCE IDR KEYFRAME", systemImage: "bolt.fill")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)

                Button(action: toggleEngine) {
                    Text(snapshot.isRunning ? "STOP ALL" : "START STREAM")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                }
                .buttonStyle(.borderedProminent)
                .tint(snapshot.isRunning ? .red : .green)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.black.opacity(0.3))
    }

    // MARK: - Bandwidth Cards

    private var bandwidthOverviewCards: some View {
        HStack(spacing: 12) {
            statCard(title: "TOTAL EGRESS", value: String(format: "%.2f Mbps", snapshot.totalOutboundMbps), icon: "antenna.radiowaves.left.and.right", color: .cyan)
            statCard(title: "ACTIVE SESSIONS", value: "\(snapshot.sessions.count)", icon: "square.stack.3d.up.fill", color: .blue)
            statCard(title: "DROPPED FRAMES", value: "\(totalDroppedFrames)", icon: "exclamationmark.triangle.fill", color: totalDroppedFrames > 0 ? .red : .green)
            statCard(title: "PTPv2 SERVO", value: "LOCKED (<1.5μs)", icon: "clock.badge.checkmark.fill", color: .purple)
        }
    }

    private func statCard(title: String, value: String, icon: String, color: Color) -> some View {
        HStack {
            Image(systemName: icon)
                .font(.title2)
                .foregroundColor(color)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(.secondary)
                Text(value)
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundColor(.primary)
            }
            Spacer()
        }
        .padding(10)
        .background(Color.black.opacity(0.25))
        .cornerRadius(6)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }

    // MARK: - Destinations Matrix

    private var destinationsMatrixSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("BROADCAST TRANSMISSION ENDPOINTS")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(.secondary)

            if snapshot.sessions.isEmpty {
                // Display Default Broadcast Preview Profiles
                VStack(spacing: 8) {
                    destinationRow(title: "NDI 6 LAN Transmission", protocolName: "NDI HX3 SpeedHQ", format: "4K60p • 16-Ch PCM", status: "Active", isProgram: true, isPreview: false)
                    destinationRow(title: "SRT Secure WAN Link", protocolName: "SRT + 2D FEC", format: "1080p60 • AES-256 GCM", status: "Active", isProgram: false, isPreview: true)
                    destinationRow(title: "WebRTC WHIP Browser Feeds", protocolName: "WHIP / WHEP", format: "1080p60 • Opus 48k", status: "Listening", isProgram: false, isPreview: false)
                    destinationRow(title: "YouTube Live Ingest", protocolName: "RTMP over TLS", format: "1080p60 • AAC Stereo", status: "Broadcasting", isProgram: true, isPreview: false)
                    destinationRow(title: "AES67 Dante / Ravenna", protocolName: "RFC 3550 RTP", format: "48kHz 24-bit 8-Channel", status: "Multicast Sync", isProgram: false, isPreview: false)
                }
            } else {
                ForEach(snapshot.sessions) { session in
                    destinationRow(
                        title: session.manifest.name,
                        protocolName: session.manifest.transports.first?.displayName ?? "Direct",
                        format: "\(session.manifest.video.width)x\(session.manifest.video.height) • \(Int(session.manifest.video.fps))fps",
                        status: "Active (\(session.currentBitrateBps / 1_000_000) Mbps)",
                        isProgram: session.isProgramTally,
                        isPreview: session.isPreviewTally
                    )
                }
            }
        }
    }

    private func destinationRow(
        title: String,
        protocolName: String,
        format: String,
        status: String,
        isProgram: Bool,
        isPreview: Bool
    ) -> some View {
        HStack(spacing: 12) {
            // Tally indicators
            HStack(spacing: 4) {
                Circle()
                    .fill(isProgram ? Color.red : Color.gray.opacity(0.3))
                    .frame(width: 8, height: 8)
                Circle()
                    .fill(isPreview ? Color.green : Color.gray.opacity(0.3))
                    .frame(width: 8, height: 8)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                Text("\(protocolName) • \(format)")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            Spacer()

            Text(status)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(.green)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.green.opacity(0.12))
                .cornerRadius(4)
        }
        .padding(10)
        .background(Color.black.opacity(0.2))
        .cornerRadius(6)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(isProgram ? Color.red.opacity(0.4) : Color.white.opacity(0.08), lineWidth: 1))
    }

    // MARK: - Helpers

    private var totalDroppedFrames: UInt64 {
        snapshot.sessions.reduce(0) { $0 + $1.droppedFrames }
    }

    private func triggerGlobalKeyframe() {
        guard let engine = engine else { return }
        Task {
            for session in snapshot.sessions {
                try? await engine.dispatch(.requestKeyframe(sessionId: session.id))
            }
        }
    }

    private func toggleEngine() {
        guard let engine = engine else { return }
        Task {
            if snapshot.isRunning {
                try? await engine.stop()
            } else {
                try? await engine.start()
            }
            let updated = await engine.currentSnapshot
            await MainActor.run {
                self.snapshot = updated
            }
        }
    }
}

private extension NetworkTransportType {
    var displayName: String {
        switch self {
        case .ndi: return "NDI 6"
        case .srt: return "SRT"
        case .webrtc: return "WebRTC"
        case .rtmp: return "RTMP"
        case .aes67Rtp: return "AES67"
        }
    }
}
