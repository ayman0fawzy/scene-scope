# Scene Scope iOS — Wi-Fi Beta (`v1.0.0`, build `1`)

First native **Swift / SwiftUI** build of **Scene Scope** for iPhone & iPad (`iOS 16+`), scoped intentionally to **Wi-Fi camera connections only** (no USB-C / MFi complexity in v1).

> **Honest status:** Authored on Windows (`AYMAN-PC`) where Xcode cannot run locally. It has **not yet been compiled or tested on a real Mac or physical iPhone**. Build & run unit tests via the included GitHub Actions `macos-latest` workflow below, or open in Xcode on a Mac.

## Included in `v1.0.0` (Wi-Fi Beta)

- **3-State Fixed HUD Button (`FULL` → `SHOOT` → `PURE` → `FULL`)** — exact parity with Android `v4.1.3`:
  - `FULL` (`HUD` / `قوائم`, `●●●`): everything visible.
  - `SHOOT` (`HIDE` / `إخفاء`, `●●○`): hides top bar, drawer, and dock; **keeps** shutter/`REC`/`AF`/`BODY`, active Scopes, Spot Meter, False Color legend, and Frame Guides.
  - `PURE` (`SHOW` / `إظهار`, `●○○`): hides everything except the clean frame and a subtle translucent button to restore.
- **Wi-Fi Camera Engines (ported from Android `v4.1.3`):**
  - **Nikon PTP/IP (`15740`)**: targets **D7200** (`0x9203`) & **Z6II** / Z-series (`0x9428` + `0x941C` with fallback), live ISO/Av/Tv/EV/WB, Shutter, Movie REC, AF, manual focus nudge, `PC` / `BODY` unlock.
  - **Canon Wi-Fi**: probes **CCAPI (`8080`)** first, falls back to **EOS PTP/IP (`15740`)** with the `v4.1.2` handshake fixes (`SetRemoteMode 0→1→5→2`, non-fatal `0x2002` when `event=0x2001`, `waiting frames` diagnostic status).
  - **Sony Wi-Fi (Beta)**: Smart Remote HTTP JSON-RPC (`8080` / `10000`, `192.168.122.1`) + exact binary liveview frame parser.
  - **Offline Test Card**: animated SMPTE bars + 18% middle gray band + ramp so scopes & overlays work with zero camera attached.
- **Real-Time Monitoring Tools:** Histogram (RGB + Luma), Waveform, Vectorscope, Center Spot Meter (IRE + EV), False Color (Classic & EL Zone), Zebra (70% / 95%), Focus Peaking (Sobel), Aspect Guides (`2.39:1`, `16:9`, `9:16`, `4:5`, `1:1`), Dual Format (`16:9` + `9:16`), Grid, Flip H, EN/AR RTL toggle, Brightness boost, Touch Lock, Save Snapshot to Photos.
- **Unit Tests (`SceneScopeTests/SceneScopeIosTests.swift`):** 8 XCTest cases covering the 3-state HUD cycle, visibility flags, Canon `v4.1.2` handshake rule, `PtpDeviceInfo` parser, Nikon Z / Canon Cinema detectors, JPEG SOI fast-path, middle gray EV math, and deterministic PTP/IP GUID.

## Build via GitHub Actions (No Mac Required)

1. Push `scene-scope-ios/` and `.github/workflows/build-scene-scope-ios.yml` to your GitHub repo.
2. Open **Actions → Build Scene Scope iOS (Wi-Fi Beta) → Run workflow**.
3. The `macos-latest` runner will:
   - Install **XcodeGen** and generate `SceneScope.xcodeproj` from [project.yml](project.yml).
   - Run all unit tests on iOS Simulator via `xcodebuild test`.
   - Build and upload **`SceneScope-iOS-WiFi-Beta-Unsigned-IPA`**.

## Installing on iPhone

- **Option 1 (Free personal testing):** Sideload the unsigned `.ipa` using **AltStore / Sideloadly** (requires re-signing every 7 days on free Apple ID) — or build straight to your iPhone from Xcode on a Mac.
- **Option 2 (TestFlight / Public Beta for friends in Saudi Arabia & Egypt):** Enroll in **Apple Developer Program (`$99/yr`)**, add your `DEVELOPMENT_TEAM` and Distribution certificate + provisioning profile in GitHub Secrets (or Xcode Archive), and upload via **TestFlight** (up to 10,000 beta testers with zero 7-day expiry).

## iOS Permission Notes

- On first Wi-Fi connection, iOS prompts for **Local Network** access (`NSLocalNetworkUsageDescription`) — tap **Allow**, otherwise sockets to `192.168.x.x` are blocked by iOS.
- On **TestFlight / iPhone** testing, please start with **Nikon D7200 / Z6II** and **Canon C50**, then send back screenshots of the status pill if any handshake code appears.
