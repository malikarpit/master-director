# Security Policy

## Supported Versions

Security updates are actively provided for the following versions of AudioRouter:

| Version | Supported          |
| :---    | :---               |
| 1.0.x   | :white_check_mark: |
| < 1.0.0 | :x:                |

---

## Reporting a Vulnerability

The AudioRouter team takes security and user privacy seriously. If you discover a security vulnerability, please do **NOT** open a public issue on GitHub.

Instead, please report vulnerabilities by emailing:

📧 **`security@audiorouter.app`**

Please include:
- A detailed description of the vulnerability.
- Steps to reproduce or proof-of-concept exploit code.
- Affected macOS version, hardware model, and AudioRouter version.
- Any potential mitigations you have identified.

### Response Timeline
- **Initial Response**: Within 48 hours of receipt.
- **Triage & Assessment**: Within 5 business days.
- **Coordinated Disclosure**: We request a 90-day embargo period from the date of initial contact before public disclosure, allowing time for remediation and distribution of a security patch.

---

## Security Architecture & Privacy Safeguards

AudioRouter is designed from the ground up with defensive security principles:

1. **Strict User Space (Driverless)**:
   - Operates entirely in macOS user space via Apple's documented Core Audio HAL APIs (`AudioHardwareCreateProcessTap`).
   - Does not load kernel extensions (`.kext`) or DriverKit extensions (`.dext`).
   - Does not require disabling System Integrity Protection (SIP).
2. **Minimal Entitlements**:
   - Hardened Runtime is enforced on all binaries.
   - `com.apple.security.get-task-allow` is strictly prohibited in production builds.
   - Requires explicit user authorization for Screen & System Audio Recording (TCC) and Microphone access.
3. **Safari Web Extension Isolation**:
   - The companion Web Extension communicates solely via local WebKit IPC.
   - It possesses **no DOM access**, **no page content scraping**, **no browsing history recording**, and **transmits no audio buffers**.
4. **Automated Diagnostic Redaction**:
   - The diagnostics subsystem automatically scrubs user home directory paths, usernames, macOS serial numbers, and sensitive process arguments prior to export.
