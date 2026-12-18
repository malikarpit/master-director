(() => {
  "use strict";

  const themeBtn = document.getElementById("themeToggle");
  if (themeBtn) {
    themeBtn.addEventListener("click", () => {
      const root = document.documentElement;
      root.dataset.theme = root.dataset.theme === "dark" ? "light" : "dark";
    });
  }

  const PACKAGES = {
    AudioRouter: {
      maturity: "Beta",
      loc: "21,777 src · 20,781 test",
      tests: "362 CI passed (+31 hw/DMG gated)",
      ciTime: "1m 35s",
      summary: "Driverless per-application macOS audio routing engine built on Core Audio Process Taps (AudioHardwareCreateProcessTap), lock-free ring buffers, SIMD DSP, brickwall limiting, deterministic graph compiler, and SwiftUI Mixer/Graph UI.",
      targets: ["AudioRouterCore", "AudioRouterPlatform", "AudioRouterAudio", "AudioRouterDiagnostics", "AudioRouterUI", "AudioRouterCLI", "AudioRouterApp"],
      frameworks: ["CoreAudio", "Accelerate (vDSP)", "SwiftUI", "swift-atomics"],
      cmd: "cd AudioRouter && swift test --parallel\nswift build -c release --product AudioRouterCLI\nswift build -c release --product AudioRouterApp",
    },
    VisualRouter: {
      maturity: "Alpha",
      loc: "4,245 src · 423 test",
      tests: "14 / 14 XCTest passed",
      ciTime: "26s",
      summary: "Zero-copy CVPixelBuffer visual routing pipeline integrating ScreenCaptureKit capture abstractions, Metal frame processing, thread-safe CIContext multi-format screenshot/recording, and display enumeration.",
      targets: ["VisualRouterCore", "VisualRouterPlatform", "VisualRouterPipeline", "VisualRouterOutput", "VisualRouterRecord", "VisualRouterUI"],
      frameworks: ["ScreenCaptureKit", "Metal", "CoreVideo", "CoreImage", "swift-atomics"],
      cmd: "cd VisualRouter && swift test --parallel",
    },
    ControlRouter: {
      maturity: "Alpha",
      loc: "2,639 src · 311 test",
      tests: "17 / 17 XCTest passed",
      ciTime: "25s",
      summary: "Low-latency hardware control interception and conditioning kernel with nonlinear response ballistics, rotary encoder integration, macro sequencing, and lock-free modulation matrix routing.",
      targets: ["ControlRouterCore", "ControlRouterPlatform", "ControlRouterKernel", "ControlRouterModulation", "ControlRouterUI"],
      frameworks: ["CoreMIDI", "IOKit HID", "SwiftUI", "swift-atomics"],
      cmd: "cd ControlRouter && swift test --parallel",
    },
    StreamRouter: {
      maturity: "Alpha",
      loc: "2,705 src · 488 test",
      tests: "18 / 18 XCTest passed",
      ciTime: "32s",
      summary: "Hardware-accelerated VideoToolbox encoding and multi-protocol transport framing (NDI, SRT, WebRTC, RTMP, AES67) featuring adaptive bitrate (ABR) rate control, forward error correction (FEC), jitter buffers, and A/V sync math.",
      targets: ["StreamRouterCore", "StreamRouterCodec", "StreamRouterTransport", "StreamRouterSync", "StreamRouterUI"],
      frameworks: ["VideoToolbox", "CoreMedia", "Network.framework", "swift-atomics"],
      cmd: "cd StreamRouter && swift test --parallel",
    },
    MasterDirector: {
      maturity: "Alpha",
      loc: "2,872 src · 449 test",
      tests: "17 / 17 XCTest passed",
      ciTime: "1m 28s",
      summary: "Top-level orchestrator linking AudioRouter, VisualRouter, ControlRouter, and StreamRouter through zero-copy conduits, a unified master clock & lip-sync servo, and a zero-dependency NWListener touch web console (MasterStudioRemoteServer).",
      targets: ["MasterDirectorConduits", "MasterDirectorClock", "MasterDirectorEngine", "MasterDirectorUI", "MasterDirectorCLI", "MasterDirectorApp"],
      frameworks: ["Network.framework (NWListener)", "SwiftUI", "All 4 Sibling Packages", "swift-atomics"],
      cmd: "cd MasterDirector && swift test --parallel\nswift build -c release --product MasterDirectorCLI\nswift build -c release --product MasterDirectorApp",
    },
  };

  const pkgPanel = document.getElementById("pkgInspector");
  function renderPkg(key) {
    const p = PACKAGES[key];
    pkgPanel.innerHTML = `
      <div class="pkg-grid">
        <div>
          <h3>${key} <span class="tag">${p.maturity}</span></h3>
          <p class="section-sub">${p.summary}</p>
          <div class="tag-list">${p.targets.map((t) => `<span class="tag">${t}</span>`).join("")}</div>
          <p class="muted-note"><strong>Frameworks:</strong> ${p.frameworks.join(" · ")}</p>
        </div>
        <div>
          <div class="pkg-stats">
            <div class="pkg-stat"><span class="kicker">Codebase</span><strong>${p.loc.split(" · ")[0]}</strong></div>
            <div class="pkg-stat"><span class="kicker">CI Tests</span><strong>${p.tests.split(" ")[0]}</strong></div>
            <div class="pkg-stat"><span class="kicker">macOS 15 CI</span><strong>${p.ciTime}</strong></div>
          </div>
          <pre class="code-block">${p.cmd}</pre>
        </div>
      </div>`;
  }

  document.querySelectorAll("[data-pkg]").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll("[data-pkg]").forEach((b) => b.classList.remove("is-active"));
      btn.classList.add("is-active");
      renderPkg(btn.dataset.pkg);
    });
  });
  renderPkg("AudioRouter");

  // Interactive Lip-Sync & Master Clock Latency Simulator
  const slFrames = document.getElementById("slFrames");
  const slRate = document.getElementById("slRate");
  const slFps = document.getElementById("slFps");
  const slVDepth = document.getElementById("slVDepth");
  const slJitter = document.getElementById("slJitter");

  const RATES = [48000, 96000];
  const FPS = [30, 60, 120];

  function renderClock() {
    const frames = Number(slFrames.value);
    const rate = RATES[Number(slRate.value)];
    const fps = FPS[Number(slFps.value)];
    const vDepth = Number(slVDepth.value);
    const jitter = Number(slJitter.value);

    document.getElementById("lblFrames").textContent = `${frames} frames`;
    document.getElementById("lblRate").textContent = `${rate / 1000} kHz`;
    document.getElementById("lblFps").textContent = `${fps} fps`;
    document.getElementById("lblVDepth").textContent = `${vDepth} frames`;
    document.getElementById("lblJitter").textContent = `${jitter} ms`;

    // Double-buffered Core Audio ring buffer (2 * block)
    const audioMs = (2 * frames / rate) * 1000;
    const videoMs = (vDepth / fps) * 1000;
    const lipSyncDelay = videoMs - audioMs;
    const totalMs = Math.max(audioMs, videoMs) + jitter;

    document.getElementById("outAudioMs").textContent = `${audioMs.toFixed(2)} ms`;
    document.getElementById("outVideoMs").textContent = `${videoMs.toFixed(2)} ms`;
    document.getElementById("outDelayMs").textContent =
      lipSyncDelay >= 0 ? `+${lipSyncDelay.toFixed(2)} ms` : `${lipSyncDelay.toFixed(2)} ms`;
    document.getElementById("outTotalMs").textContent = `${totalMs.toFixed(2)} ms`;

    const verdict = document.getElementById("servoVerdict");
    if (lipSyncDelay >= 0) {
      verdict.innerHTML =
        `<strong>Servo Action:</strong> Delay audio conduit by <code>+${lipSyncDelay.toFixed(2)} ms</code> ` +
        `to lock audio to the ${fps} fps Metal video pipeline (within ITU-R BT.1359 ±15 ms lip-sync tolerance).`;
    } else {
      verdict.innerHTML =
        `<strong>Servo Action:</strong> Audio buffer exceeds video frame period by <code>${Math.abs(lipSyncDelay).toFixed(2)} ms</code>; ` +
        `lower Core Audio buffer frames or delay video output by 1 frame to preserve exact sync.`;
    }
  }

  [slFrames, slRate, slFps, slVDepth, slJitter].forEach((el) => el.addEventListener("input", renderClock));
  renderClock();

  // Quick Start Tabs
  const QS = {
    all: `git clone https://github.com/malikarpit/master-director.git
cd master-director

(cd AudioRouter    && swift test --parallel)
(cd ControlRouter  && swift test --parallel)
(cd VisualRouter   && swift test --parallel)
(cd StreamRouter   && swift test --parallel)
(cd MasterDirector && swift test --parallel)`,
    release: `# Build optimized Release binaries (macOS 14.2+ Apple Silicon · Swift 6)
(cd AudioRouter && swift build -c release --product AudioRouterCLI && swift build -c release --product AudioRouterApp)
(cd MasterDirector && swift build -c release --product MasterDirectorCLI && swift build -c release --product MasterDirectorApp)`,
    hw: `# Requires physical macOS audio devices + Screen & System Audio Recording TCC grant
cd AudioRouter
RUN_HARDWARE_TESTS=1 swift test`,
  };

  const qsCode = document.getElementById("qsCode");
  const copyBtn = document.getElementById("copyQsBtn");
  let activeQs = "all";

  function renderQs() { qsCode.textContent = QS[activeQs]; }
  document.querySelectorAll("[data-qs]").forEach((tab) => {
    tab.addEventListener("click", () => {
      document.querySelectorAll("[data-qs]").forEach((t) => t.classList.remove("is-active"));
      tab.classList.add("is-active");
      activeQs = tab.dataset.qs;
      renderQs();
    });
  });
  if (copyBtn) {
    copyBtn.addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText(QS[activeQs]);
        copyBtn.textContent = "Copied!";
        setTimeout(() => { copyBtn.textContent = "Copy"; }, 1400);
      } catch {
        copyBtn.textContent = "Select & Copy";
      }
    });
  }
  renderQs();
})();
