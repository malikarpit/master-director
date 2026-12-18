# Security Policy

## Supported Versions

| Version | Supported |
| :--- | :---: |
| `0.4.x-beta` / `main` | Yes |

## Security & Privacy Architecture

- **100% User-Space Operation:** MasterDirector and AudioRouter require zero `.kext` kernel extensions, zero `.dext` DriverKit extensions, and never require disabling macOS System Integrity Protection (SIP).
- **Minimal Safari Companion Surface:** `SafariExtension` uses Manifest V3 with `"permissions": ["tabs"]` only — zero `content_scripts`, zero `host_permissions`, zero DOM inspection, and loopback-only (`127.0.0.1`) IPC (enforced by automated tests in `SafariSecurityTests.swift`).
- **Signing & Notarization Hygiene:** Release signing scripts (`AudioRouter/scripts/notarize_release.sh`) read credentials exclusively from environment variables (`APPLE_ID`, `NOTARY_PASSWORD`, `TEAM_ID`). Never commit certificates, `.p12` files, or notarization credentials.
- **Local Network Console:** `MasterStudioRemoteServer` binds to localhost/LAN via Apple `Network.framework` for local studio touch control; do not expose its port directly to untrusted public networks without an authenticated reverse proxy.

## Reporting a Vulnerability

Please report suspected security issues privately via **GitHub Security Advisories** (`Security` → `Report a vulnerability`) rather than opening a public issue. Include affected package, macOS version, and reproduction steps; expect an initial response within 72 hours.
