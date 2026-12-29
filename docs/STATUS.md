# Project Status & Agent Handoff — Purr

> **For any incoming agent:** Read `AGENTS.md` first, then this file. Update this file at the end of every session before handing off.

## Current Phase
**Phase 1 — MVP v0.1 Implemented & Building (Ready for Interactive macOS Verification)**

## Environment Snapshot (Verified 2026-12-29)
- **Workspace:** `<repo-root>` (`Purr`)
- **Host OS:** macOS 26.6.2 (Apple Silicon `arm64`)
- **Xcode / Swift:** Xcode 27.3, Swift 6.4.4
- **Rust / Cargo:** Rust 1.99.1 / Cargo 1.99.1 (`/opt/homebrew/bin`)
- **XcodeGen:** 2.49.1 (`/opt/homebrew/bin/xcodegen`)
- **Code Signing:** Configured via gitignored `App/Local.xcconfig` (`Apple Development` certificate)

## Completed
- [x] **Bootstrap:** Cross-agent rules & docs (`AGENTS.md`, `CLAUDE.md` symlink, `README.md`, `.gitignore`, `docs/{SPEC,ARCHITECTURE,DECISIONS,STATUS}.md`).
- [x] **Slice 1 — TinyASR Native Build & `CTinyASR` FFI:**
  - Pinned `dkaraush/tinyasr` (`39021c5372df3d311c9968583c60331e03ab097b`) in `scripts/tinyasr.pin`.
  - Created `scripts/build-tinyasr.sh` compiling `libtinyasr.a` (`arm64`, Apple M1 SIMD, `--features c-api`).
  - Wrapped `tinyasr.h` (API v10) + Apple GCD `dispatch_apply_f` P-core acceleration shim (`ctinyasr_shim.c`) in `CTinyASR`.
  - Implemented `TinyASREngine` actor (`tinyasr_load_file`, `tinyasr_session_new/push/finish/free`) and `TinyASREventParser`.
- [x] **Slice 2 — Core Pure Logic & Unit Tests (`Packages/PurrCore`):**
  - `RightCommandTapDetector` (pure state machine: solo Right `⌘` tap <= 0.35s, rejects chords & clicks).
  - `HypothesisDiffer` (NFC-normalized grapheme-cluster common prefix diffing + `maxSafeBackspaces` guard).
  - `DictationOutputSink` protocol, `GzipDecompressor` (`zlib`), `ModelManager` (`en-ru-uk.tzf.gz` + `silero_vad.onnx.gz` -> `~/Library/Application Support/Purr/models/`), and `DictationCoordinator`.
  - 19 unit tests across 5 Swift Testing suites passing in 0.06s.
- [x] **Slice 3 — macOS Platform Adapters (`PurrMacOS`):**
  - `GlobalHotkeyMonitor` (passive `.listenOnly` `CGEventTap` for Right `⌘`).
  - `AudioCaptureService` (`AVAudioEngine` -> 16 kHz mono Float32 PCM + RMS level).
  - `MacOSLanguageResolver` (`TISCopyCurrentKeyboardInputSource` RU/EN mapping).
  - `LiveCursorRewriter` (focus-PID guard + `kVK_Delete` + chunked Unicode `CGEvent`).
  - `ClipboardPasteSink` (HUD preview + `NSPasteboard` backup/paste/restore fallback).
  - `PermissionsManager` & `MacOSSoundFeedback`.
- [x] **Slice 4 — Thin macOS App Shell (`App/`):**
  - `App/project.yml` (XcodeGen -> `App/Purr.xcodeproj`), `Info.plist` (`LSUIElement = true`), `Purr.entitlements` (non-sandboxed).
  - `PurrApp` (`MenuBarExtra` + Setup window), `AppModel` (`@Observable`), `FloatingIndicatorPanel` (strictly non-activating `NSPanel` with live audio bars & RU/EN badge), and `OnboardingView` (3-step permissions + model download UI).
  - Verified clean signed `Debug` build via `xcodebuild`.

## In Progress
- [ ] **Interactive macOS Desktop Verification:** Run `Purr.app` on macOS, grant Microphone / Accessibility / Input Monitoring permissions, download `en-ru-uk.tzf` + `silero_vad.onnx`, and test live cursor rewriting across Notes, Xcode, Terminal, and Chrome/Telegram.

## Next Concrete Steps
1. Open `App/Purr.xcodeproj` in Xcode (or launch `/tmp/purr-derived-data/Build/Products/Debug/Purr.app`) and complete first-run setup (permissions + ~37 MB model download).
2. Test live dictation with Right `⌘` in Apple Notes, Terminal, Xcode, and Chrome/Telegram; tune `LiveCursorRewriter` Backspace pacing or `HypothesisDiffer` utterance spacing if any target app drops events.
3. Optional polish after live testing:
   - Add an offline integration test with a tiny recorded WAV fixture once models are downloaded.
   - Add custom app icon (`AppIcon.appiconset`) and configurable Right `⌘` tap timeout / alternative hotkey in Preferences.
   - Make initial git commit once user confirms interactive behavior.

## Known Risks & Notes
- **Local `swift test` in restricted sandboxes:** Pass `CLANG_MODULE_CACHE_PATH=/tmp/purr-module-cache` and `--disable-sandbox` if `/var/folders/.../ModuleCache` is read-only.
- **Live Backspace rewriting in terminals / rich editors:** If any app drops rapid synthetic Backspaces, increase `usleep(1200)` in `LiveCursorRewriter.swift` or switch to the built-in `Paste on Stop (Fallback)` mode in the menu bar.
- **`tinyasr` linker deployment target:** `libtinyasr.a` builds with Rust's standard library compiled for the host macOS SDK (causing harmless linker deployment-target warnings when targeting macOS 14.0); runtime uses only standard POSIX/libc symbols.

---

## Session Log

### 2026-12-29 — Initial Bootstrap (Antigravity)
- **What was done:** Conducted `/grill-me` design interview; created `AGENTS.md`, `CLAUDE.md` symlink, `README.md`, `.gitignore`, and `docs/{SPEC,ARCHITECTURE,DECISIONS,STATUS}.md`.
- **Verification:** Verified local toolchain (`macOS 26.6.2 arm64`, `Xcode 27.3`, `Swift 6.4.4`, `brew`).

### 2026-12-29 — MVP v0.1 Implementation (Antigravity)
- **What was done:** Installed `xcodegen` via Homebrew (Rust 1.99.1 already present); implemented Slices 1–4 end-to-end (`scripts/build-tinyasr.sh`, `Packages/PurrCore` with `CTinyASR` / `PurrCore` / `PurrMacOS`, and `App/` thin macOS app shell). Discovered and integrated `en-ru-uk.tzf.gz` + `silero_vad.onnx.gz` single bilingual pack, `tinyasr_load_file`, and Apple Silicon GCD `dispatch_apply_f` parallelism. Synced `AGENTS.md` and `docs/*`.
- **Verification:**
  - `./scripts/build-tinyasr.sh` -> built `libtinyasr.a` (`arm64`, 12 MB).
  - `swift test --package-path Packages/PurrCore` -> 19/19 tests in 5 suites passed (including live `CTinyASR` C FFI linkage).
  - `xcodegen generate --spec App/project.yml` -> generated `App/Purr.xcodeproj`.
  - `xcodebuild -project App/Purr.xcodeproj -scheme Purr -configuration Debug -destination 'platform=macOS,arch=arm64' build` -> `** BUILD SUCCEEDED **` (signed with Apple Development certificate).
### 2026-12-30 — Smart Leading-Space Insertion & Release v0.1.2 (Antigravity)
- **What was done:** Added `LeadingSpacePolicy` (`PurrCore`) and Accessibility caret lookback (`MacOSFocusProvider.precedingCharacterContext()` using `kAXSelectedTextRangeAttribute` + `kAXStringForRangeParameterizedAttribute` / `kAXValueAttribute` fallback) plus same-app session continuation tracking (reset on any user key/mouse activity via `GlobalHotkeyMonitor.onUserInputActivity` or Enter) so resuming dictation right after punctuation/words (e.g. `допустим. Потом`) never glues words together while never inserting stray spaces at the start of empty fields. Aligned `scripts/install-app.sh` to sign with `Developer ID Application` when available, bumped version to `0.1.2` (build 3), tagged `v0.1.2`, and notarized `dist/Purr-v0.1.2-arm64.dmg`.
- **Verification:** `swift test --package-path Packages/PurrCore` (29/29 tests in 6 suites passed); `NOTARY_PROFILE=purr-notary ./scripts/build-release-dmg.sh 0.1.2`.

### 2026-12-29 — Release v0.1.1 (Antigravity)
- **What was done:** Bumped version to `0.1.1` (build 2), tagged `v0.1.1`, and built/notarized `dist/Purr-v0.1.1-arm64.dmg` with the Accessibility onboarding popup fix.

### 2026-12-29 — Fix Duplicate Accessibility Alert in Setup (Antigravity)
- **What was done:** Fixed `PermissionsManager.requestAccessibilityAccess()` so `AXIsProcessTrustedWithOptions(prompt: true)` is only called on the first click (`Allow` button); subsequent clicks (`Open Settings`) open System Settings directly without spawning a redundant modal macOS `Accessibility Access` alert on top of System Settings.
- **Verification:** `swift test --package-path Packages/PurrCore` (23/23 passed).

### 2026-12-29 — Apple Developer ID Signing & Notarization (Antigravity)
- **What was done:** Upgraded `scripts/build-release-dmg.sh` to auto-detect `Developer ID Application`, sign with Hardened Runtime + timestamp, submit to Apple Notary Service (`xcrun notarytool --wait`), staple ticket (`xcrun stapler`), and verify with `spctl`. Removed the `xattr -cr` Gatekeeper workaround from `README.md`.
- **Verification:** `NOTARY_PROFILE=purr-notary ./scripts/build-release-dmg.sh 0.1.0` -> `status: Accepted`, `The staple and validate action worked!`, `spctl: accepted (source=Notarized Developer ID)`, SHA-256 `e71ca223c57d3060a82d2fac11d61eccf40c80d9e5b8e1e899b9aa9759225de9`.

### 2026-12-29 — Public GitHub Release v0.1.0 Prep (Antigravity)
- **What was done:** Added GPL-3.0 `LICENSE`, generated native macOS `AppIcon.appiconset` (`scripts/generate-icon.swift`), switched `App/project.yml` to portable `App/Signing.xcconfig` (`#include? "Local.xcconfig"`), added `scripts/build-release-dmg.sh` to package `dist/Purr-v0.1.0-arm64.dmg` + `SHA256SUMS.txt`, and wrote the public `README.md`.
- **Verification:** `swift test --package-path Packages/PurrCore` (23/23 passed); `./scripts/build-release-dmg.sh 0.1.0` built, ad-hoc signed, verified, and created DMG.

### 2026-12-29 — Eager Startup Fix for `MenuBarExtra` (Antigravity)
- **What was done:** Moved `bootstrap()`, initial permissions check, disk model check, and `GlobalHotkeyMonitor` startup into `AppModel.init()` (with idempotency guard) instead of relying on `.task` inside SwiftUI's lazily instantiated `MenuBarExtra` dropdown menu body. Now Purr shows `mic.fill`, preloads TinyASR, and listens for Right `⌘` immediately upon launch without needing to click the menu bar icon first.
- **Verification:** `./scripts/install-app.sh` (`** BUILD SUCCEEDED **`, reinstalled `/Applications/Purr.app`).

### 2026-12-29 — Voice Auto-Detect (`tinylid`) & Stop-on-Enter (Antigravity)
- **What was done:** Exposed `tinylid.h` + GCD parallelism in `CTinyASR`, added `tinylid.bin.gz` (~4 MB) download/background fetch to `ModelManager`, implemented optimistic `RU -> EN` voice auto-detection (`LanguageMode.autoVoice`, new default) in `TinyASREngine` + `DictationCoordinator`, and added `Stop on Enter` (stops dictation cleanly on `Return` / `Keypad Enter` without trailing post-Enter edits, preserving `Shift+Enter` / `Option+Enter` newlines; synthetic `CGEvent`s tagged with `0x50555252`).
- **Verification:** `swift test --package-path Packages/PurrCore` (23/23 tests in 5 suites passed); `./scripts/install-app.sh` (`** BUILD SUCCEEDED **`, installed to `/Applications/Purr.app`).

### 2026-12-29 — Dynamic Island Notch Indicator (Antigravity)
- **What was done:** Replaced the bottom floating pill in `App/Sources/FloatingIndicatorPanel.swift` with a MacBook hardware-notch-integrated Dynamic Island overlay (detects exact notch width/height via `NSScreen.safeAreaInsets` & `auxiliaryTopLeftArea`/`auxiliaryTopRightArea`, overrides `constrainFrameRect` to sit flush with the top bezel at status-bar+1 level, expands smoothly from behind the notch with concave top ears; falls back to a sleek top-center black pill on non-notched displays).
- **Verification:** Rebuilt Release and reinstalled `/Applications/Purr.app` via `./scripts/install-app.sh`.

### 2026-12-29 — Accessibility-Only Hotkey & `/Applications` Install (Antigravity)
- **What was done:** Added `scripts/install-app.sh` to build Release `Purr.app` and install to `/Applications/Purr.app`. Switched `GlobalHotkeyMonitor` to `.defaultTap` (pass-through) with `.listenOnly` fallback, eliminating the redundant macOS Input Monitoring TCC prompt since Accessibility already covers global `CGEventTap` + text insertion.
- **Verification:** `swift test --package-path Packages/PurrCore` (19/19 passed); `./scripts/install-app.sh` (`** BUILD SUCCEEDED **`, installed to `/Applications/Purr.app`).
- **Next:** User to test Right `⌘` live dictation across macOS apps and report feel/accuracy/pacing feedback.
