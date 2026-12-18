# Master Director — Unified Cross-Engine Integration Specification

## 1. Executive Summary & Topology
`MasterDirector` is the carrier-grade neural integration engine of the macOS System Control Suite. It unifies four modular subsystems:
- **Part 1: Audio Engine (`AudioRouter`)**
- **Part 2: Visual Engine (`VisualRouter`)**
- **Part 3: HID & Control Router (`ControlRouter`)**
- **Part 4: Transmission & Network Router (`StreamRouter`)**

```
┌─────────────────────────────────────────────────────────────────────────────────────────────────────────────────┐
│                                       MASTER DIRECTOR INTEGRATION TOPOLOGY                                      │
├─────────────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│                                                                                                                 │
│   INGRESS & CONTROL PLANE (Hardware Interception & WebRTC DataChannels)                                         │
│   ┌───────────────────────────┐     ┌───────────────────────────┐     ┌─────────────────────────────────────┐   │
│   │ Physical Control Surfaces │     │ Remote Mobile Browser     │     │ External NDI / Switcher Tally       │   │
│   │ • Mackie MCU Motor Faders │     │ • iPad / iPhone Touch HUD │     │ • Program (RED) / Preview (GREEN)   │   │
│   │ • Stream Deck USB Keys    │     │ • SCTP DataChannel Ingress│     │ • Studio Automation Protocol (SAP)  │   │
│   │ • MIDI CC / Rotary Knobs  │     │ • 60Hz Binary VU Feedback │     │ • Bi-directional XML Metadata       │   │
│   └─────────────┬─────────────┘     └─────────────┬─────────────┘     └──────────────────┬──────────────────┘   │
│                 │                                 │                                      │                      │
│                 ▼                                 ▼                                      ▼                      │
│   NEURAL INTEGRATION CONDUITS (Part 5: Zero-Copy Memory & Real-Time Signal Buses)                              │
│   ┌─────────────────────────────────────────────────────────────────────────────────────────────────────────┐   │
│   │ 1. VisualToVideoToolboxConduit: Metal MTLTexture ──[Zero-Copy IOSurface]──► VideoToolbox H.264/HEVC     │   │
│   │ 2. AudioToTransmissionConduit: CoreAudio IOProc ──[Lock-Free SPSC Ring]──► AAC / Opus / AES67 RTP       │   │
│   │ 3. ControlModulationMatrix: Conditioning Kernel ──[Atomic Bit-Punning]──► Audio DSP & Metal Uniforms    │   │
│   │ 4. BidirectionalWebRTCBridge: SCTP DataChannel ◄──[Binary Frame 60Hz]──► Remote Mobile Browser Mixer    │   │
│   │ 5. HardwareTallyFeedbackBridge: NDI Inbound Tally ──► Stream Deck LCD Canvas & Motorized Haptic Faders   │   │
│   │ 6. UnifiedMasterClock: PTPv2 UTC Network ◄──[Micro-Slew PID Loop]──► Audio Sample & GPU VBLANK Clocks   │   │
│   └────────────────────────────────────────────────────┬────────────────────────────────────────────────────┘   │
│                                                        │                                                        │
│                                                        ▼                                                        │
│   UNIFIED BROADCAST MULTI-DESTINATION EGRESS (Synchronized Live Transmission)                                   │
│   ┌───────────────────────────┬────────────────────────────┬─────────────────────────────┬──────────────────┐   │
│   │ NDI 6 / NDI HX Egress     │ SRT Secure WAN Egress      │ WebRTC WHIP/WHEP Egress     │ RTMP / RTMPS     │   │
│   │ • 4K60p SpeedHQ Video     │ • Point-to-point UDP       │ • Zero-install browser view │ • YouTube Live   │   │
│   │ • 16-Channel Float Audio  │ • ARQ + 2D XOR Parity FEC  │ • Sub-150ms glass-to-glass  │ • Twitch Live    │   │
│   │ • Live Tally Feedback     │ • AES-128/256 GCM crypt    │ • Dual-directional Control  │ • FLV AAC/H.264  │   │
│   └───────────────────────────┴────────────────────────────┴─────────────────────────────┴──────────────────┘   │
│                                                                                                                 │
└─────────────────────────────────────────────────────────────────────────────────────────────────────────────────┘
```

---

## 2. Zero-Copy Memory & Buffer Architecture

### 2.1 Visual-to-VideoToolbox Zero-Copy Texture Conduit
- **Memory Subsystem**: Apple Silicon Unified Memory Architecture (UMA).
- **Ingress**: `VisualRouter`'s `FrameProcessor` renders processed frames directly into a `CVPixelBuffer` created with `kCVPixelBufferIOSurfacePropertiesKey: [:]` and `kCVPixelBufferMetalCompatibilityKey: true`.
- **Handoff**: The memory handle (`IOSurfaceRef`) is passed directly to `VTCompressionSessionEncodeFrame`.
- **Zero Copies**: GPU VRAM and VideoToolbox dedicated hardware encoders operate directly on the exact same physical memory pages, eliminating CPU memory duplication.

### 2.2 CoreAudio Wait-Free SPSC Circular Ring Buffer
- **Capacity**: $C = 65,536$ Float32 samples ($2^{16}$).
- **Mask**: $\text{Mask} = C - 1 = 65,535$.
- **Pointer Math**:
  $$\text{Index} = \text{Counter} \ \& \ \text{Mask}$$
- **Memory Ordering**:
  - Write: `writeIndex.wrappingIncrement(by: count, ordering: .releasing)`
  - Read: `readIndex.wrappingIncrement(by: count, ordering: .releasing)`
  - Space check: `currentRead = readIndex.load(ordering: .acquiring)`
- **Real-Time Safety**: Zero heap allocations, zero locks, zero Obj-C messaging. Guaranteed to complete within $< 100\ \mu\text{s}$ during 5.33ms CoreAudio HAL IOProc deadline.

---

## 3. Clock Synchronization & Lip-Sync Micro-Slewing
 oscillators in audio interfaces, display controllers, and remote network clocks run at slightly varying frequencies (manufacturing drift $\pm 10\text{ to }50\text{ ppm}$).
- **Skew Detection**:
  $$\Delta_{\text{skew}}[k] = \text{PTS}_{\text{video}}[k] - \text{PTS}_{\text{audio}}[k]$$
- **PID Micro-Slewing Control Loop**:
  $$u[k] = K_p \Delta_{\text{skew}}[k] + K_i \sum_{j=0}^k \Delta_{\text{skew}}[j] + K_d (\Delta_{\text{skew}}[k] - \Delta_{\text{skew}}[k-1])$$
- **Coefficients**:
  - $K_p = 0.04$
  - $K_i = 0.0008$
  - $K_d = 0.005$
- **Clamping**: Slew factor is strictly clamped to $[0.9995, 1.0005]$ ($\pm 0.05\%$). This eliminates hours of drift while keeping audio pitch shifts undetectable to human hearing.

---

## 4. Cross-Engine Control Modulation Transfer Functions

### 4.1 Audio Musical Fader Curve
For normalized input $x \in [0.0, 1.0]$:
$$G(x) = \begin{cases} 0.0, & x \le 0.001 \\ x^2 \times 2.0, & x > 0.001 \end{cases}$$
Providing a musical logarithmic response with $+6.02\text{ dB}$ (2.0x linear multiplier) of studio gain headroom.

### 4.2 Visual Shader Uniform Curves
- **Exposure**: $E(x) = -2.0 + 4.0 \cdot x$ ($-2\text{ EV}$ to $+2\text{ EV}$)
- **Saturation**: $S(x) = 2.0 \cdot x$ ($0\times$ monochrome to $2\times$ hyper-saturated)
- **Bitwise Crush**: $B(x) = \lfloor 1.0 + 7.0 \cdot x \rfloor$ ($1\text{-bit}$ up to $8\text{-bit}$)

---

## 5. WebRTC SCTP Binary Telemetry Frame Format (60 Hz)
Host-to-mobile remote mixer telemetry packets are serialized into a 17-byte binary frame:

| Byte Offset | Field Name | Type | Description |
| :---: | :--- | :---: | :--- |
| `0..3` | Magic Identifier | `UInt32` | ASCII `0x54454C4D` ("TELM") in Big Endian |
| `4..7` | Sequence Number | `UInt32` | Monotonically incrementing 32-bit frame counter |
| `8..11` | Master VU Left | `Float32` | Normalized peak level $[0.0, 1.0]$ |
| `12..15`| Master VU Right | `Float32` | Normalized peak level $[0.0, 1.0]$ |
| `16` | Tally Flags | `UInt8` | Bit 0: Program (On-Air), Bit 1: Preview (Cued) |

---

## 6. End-to-End Glass-to-Glass Latency Budget

| Pipeline Stage | Subsystem | Latency | Buffer Strategy |
| :--- | :--- | :---: | :--- |
| Audio Ingress | `AudioRouter` CoreAudio HAL | $2.67\text{ ms}$ | 128-sample I/O cycle @ 48 kHz |
| Video Ingress | `VisualRouter` ScreenCaptureKit | $4.16\text{ ms}$ | 60 FPS frame interval |
| Metal Processing | `VisualRouter` Compute Shaders | $3.10\text{ ms}$ | GPU async command buffer |
| Hardware Compression | `StreamRouter` VideoToolbox H.264/HEVC | $4.50\text{ ms}$ | Real-time low-latency slice encoding |
| LAN Transmission | `StreamRouter` NDI 6 / SpeedHQ | $1.80\text{ ms}$ | Sub-frame packet fragmentation |
| **Total Glass-to-Glass (LAN)** | **MasterDirector Pipeline** | **$\mathbf{16.23\text{ ms}}$** | **$\approx 1$ frame at 60 FPS (Sub-frame)** |
