# Architecture — Purr

## 1. High-Level Overview

Purr splits cleanly into two layers:
1. **Testable Core (`Packages/PurrCore`)** — Pure SwiftPM modules with zero `.xcodeproj` coupling, allowing fast headless `swift build` and `swift test` by humans and AI agents.
2. **Thin macOS App Shell (`App/`)** — Native SwiftUI + AppKit `.app` bundle hosting the menu bar UI, non-activating HUD `NSPanel`, permissions onboarding, `Info.plist`, and entitlements.

```text
┌─────────────────────────────────────────────────────────────────────────┐
│                           App/ (Thin macOS .app)                        │
│  MenuBarExtra / StatusItem  │  FloatingIndicatorPanel  │  PermissionsUI │
└──────────────────────────────┬──────────────────────────────────────────┘
                               │ observes / dispatches intents
┌──────────────────────────────▼──────────────────────────────────────────┐
│                       Packages/PurrCore (SwiftPM)                       │
│                                                                         │
│  ┌──────────────────────┐        ┌───────────────────────────────────┐  │
│  │ HotkeyMonitor        │        │ DictationCoordinator (Actor/SM)   │  │
│  │ (Right ⌘ solo tap)   ├───────►│ idle -> listening -> finalizing   │  │
│  └──────────────────────┘        └──────┬──────────┬──────────┬──────┘  │
│                                         │          │          │         │
│         ┌───────────────────────────────┘          │          └──────┐  │
│         ▼                                          ▼                 ▼  │
│  ┌──────────────────┐                    ┌──────────────────┐ ┌───────┐ │
│  │ AudioCapture     │ 16kHz Float32 PCM  │ TinyASREngine    │ │ Model │ │
│  │ (AVAudioEngine)  ├───────────────────►│ (Swift wrapper)  │ │ Store │ │
│  └──────────────────┘                    └────────┬─────────┘ └───────┘ │
│                                                   │ FFI                 │
│                                          ┌────────▼─────────┐           │
│                                          │ CTinyASR         │           │
│                                          │ (tinyasr.h + .a) │           │
│                                          └────────┬─────────┘           │
│                                                   │                     │
│                                  hypothesis diff  ▼                     │
│                         ┌─────────────────────────────────────┐         │
│                         │ DictationOutputSink (Protocol)      │         │
│                         ├─────────────────────────────────────┤         │
│                         │ 1. LiveCursorRewriter (MVP primary) │         │
│                         │ 2. HudPasteOutputSink (Fallback)    │         │
│                         └─────────────────────────────────────┘         │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## 2. Planned Module Breakdown

### `CTinyASR` (C Interop Target)
- Wraps `include/tinyasr.h` and links `libtinyasr.a` built from `dkaraush/tinyasr` via `cargo build --release --features c-api --target aarch64-apple-darwin`.
- Build is automated and reproducible through `scripts/build-tinyasr.sh` (pinned to a specific commit/tag of `dkaraush/tinyasr`).
- Built `.a` artifacts are kept local/gitignored (or staged in a local ignored directory referenced by `Package.swift` / `xcconfig`).

### `PurrCore` (SwiftPM Library)
Pure, testable building blocks with protocol boundaries for hardware/OS interactions:

1. **`RightCommandTapDetector`** (pure state machine, 100% unit-testable)
   - Inputs: modifier flag events (`flagsChanged`), keyDown events, mouse click/drag events, timestamps.
   - Rules:
     - Tracks Right Command keycode (`54` / `0x36`).
     - Fires `.toggleDictation` **only** when Right Command transitions down -> up, no other modifier or key was pressed in between, and press duration is below a configurable max tap threshold (e.g., `0.35s`, so holding `⌘` while thinking about a shortcut does not accidentally trigger).
   - Paired with a thin macOS `CGEventTap` adapter (`GlobalHotkeyMonitor`).

2. **`HypothesisDiffer`** (pure algorithm, 100% unit-testable)
   - Given `previousText: String` and `nextText: String`:
     - Computes the longest common prefix in Unicode scalar / grapheme clusters (careful with Cyrillic combining marks and macOS Backspace behavior — each Backspace deletes one grapheme cluster / extended grapheme or UTF-16 unit depending on target app; unit-test edge cases thoroughly!).
     - Returns `TextEdit(backspaces: Int, insertText: String)`.
   - Keeps a rolling safety cap and resets cleanly whenever an utterance commits or focus changes.

3. **`DictationOutputSink` (Protocol)**
   - `func beginSession(context: FocusContext)`
   - `func applyHypothesis(_ text: String, isFinal: Bool)`
   - `func endSession()`
   - **Primary MVP Implementation — `LiveCursorRewriter`:**
     - Uses `HypothesisDiffer` to compute delta.
     - Sends synthetic Backspace key events (`kVK_Delete`, `0x33`) + Unicode text chunks via `CGEvent` (`keyboardSetUnicodeString`, chunked to <= 20 UTF-16 code units per event, as macOS caps `keyboardSetUnicodeString` length per event).
     - Checks frontmost app PID (`NSWorkspace.shared.frontmostApplication?.processIdentifier`) before emitting Backspaces; if focus switched away from the session's starting app, resets the previous text anchor so it never deletes text in the wrong app.
   - **Fallback Implementation — `ClipboardPasteSink`:**
     - Displays interim text in the floating HUD; on `endSession()`, backs up `NSPasteboard.general`, places final text on clipboard, triggers `⌘V`, and restores the previous clipboard contents after a short delay.

4. **`AudioCaptureService`**
   - Uses `AVAudioEngine` input node + `AVAudioConverter` to convert hardware sample rate (typically 48 kHz) into `TinyASR`'s expected mono 16 kHz `Float32` PCM format.
   - Emits normalized RMS audio level (for the floating indicator waveform) and PCM chunks via an `AsyncStream` / lock-free ring buffer without blocking the real-time audio render thread.

5. **`TinyASREngine`**
   - Safe Swift actor wrapping `CTinyASR` C pointers (`OpaquePointer`).
   - Manages model lifecycle (load/unload `.tzf` model for active language), streaming audio feeding, partial hypothesis callbacks, and end-of-utterance finalization.
   - Ensures C memory is freed deterministically (`deinit` / explicit `close()`).

6. **`LanguageResolver` & `ModelManager`**
   - Maps `LanguageMode` (`.russian`, `.english`, `.followKeyboard`) to a concrete TinyASR language code (`ru` / `en`) using Carbon `TISCopyCurrentKeyboardInputSource`.
   - Downloads `.tzf` models on demand from `TelegramMessenger/TinyASR` to `~/Library/Application Support/Purr/models/` with atomic temp-file move and SHA-256 checksum verification.

7. **`DictationCoordinator`**
   - Central state machine (`idle`, `preparingModel`, `listening`, `finalizing`, `error`) coordinating `GlobalHotkeyMonitor`, `LanguageResolver`, `AudioCaptureService`, `TinyASREngine`, `DictationOutputSink`, sound feedback, and UI state (`@Observable`).

---

## 3. Threading & Concurrency Model

- **MainActor:** SwiftUI / AppKit UI state, `NSPanel` presentation, `NSWorkspace` focus checks, `TISCopyCurrentKeyboardInputSource`.
- **Audio Real-Time Thread (`AVAudioEngine` tap):** Minimal work only—convert/copy PCM buffer and push into bounded buffer + compute RMS level. Zero locks, zero C ASR inference calls, zero MainActor hops synchronously.
- **Dedicated ASR Worker / Actor:** Pulls PCM chunks from the buffer, runs `TinyASR` C API calls off the main thread, emits throttled hypothesis updates (e.g., max every 80–120ms to avoid flooding `CGEvent` queue).
- **CGEventTap Thread / RunLoop:** Lightweight event filtering for Right `⌘`; forwards events asynchronously to `RightCommandTapDetector`.

---

## 4. macOS Permissions & Sandbox Constraints

- **App Sandbox:** Disabled (`com.apple.security.app-sandbox = false`). Global key event taps (`CGEventTap`) and synthetic text injection into arbitrary apps (`CGEventPost`) are incompatible with the Mac App Store sandbox.
- **Required TCC Permissions:**
  1. **Microphone** — `NSMicrophoneUsageDescription` in `Info.plist`.
  2. **Accessibility** — Required to post `CGEvent` keystrokes and read focused-app metadata.
  3. **Input Monitoring** — Required to observe global Right `⌘` events across all applications.
- **Development Signing Note:** Use a consistent local signing identity (Apple Development certificate or consistent ad-hoc setup) during local Xcode builds so macOS TCC does not invalidate Accessibility/Input Monitoring grants on every rebuild.
