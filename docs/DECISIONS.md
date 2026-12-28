# Architecture Decision Records (ADRs)

Record every significant product, architectural, or tooling decision here so any agent can understand *why* things are built a certain way before changing them.

---

## ADR-001: Native Swift/SwiftUI + AppKit with Modular SwiftPM Core
- **Date:** 2026-12-29
- **Status:** Accepted
- **Context:** Purr needs low-level macOS integrations (`CGEventTap`, `CGEventPost`, `AVAudioEngine`, non-activating `NSPanel`, `TISCopyCurrentKeyboardInputSource`) and must be easy for multiple AI agents to build and test without brittle `.xcodeproj` edits.
- **Decision:** Build natively in Swift (macOS 14.0+, Apple Silicon `arm64`). Place all core logic, state machines, and `TinyASR` C-interop inside SwiftPM packages (`Packages/`), keeping the Xcode `.app` target as a thin shell.
- **Consequences:** Agents can run `swift test` rapidly and headlessly; `.pbxproj` churn stays minimal. Requires building `libtinyasr.a` via Rust (`cargo`) through a reproducible script.

## ADR-002: Right Command Short Solo Tap as Dictation Trigger
- **Date:** 2026-12-29
- **Status:** Accepted
- **Context:** User wants simple single-key `Command` toggle dictation without breaking everyday macOS shortcuts (`⌘C`, `⌘V`, `⌘Tab`, `⌘Space`).
- **Decision:** Default trigger is a short solo press-and-release of **Right Command** (`kVK_RightCommand`, keycode `54`) with no concurrent keys or mouse clicks and duration below tap threshold (~0.35s).
- **Consequences:** Zero collision with Left `⌘` shortcuts and safe even if user occasionally uses Right `⌘` in chords. Uses `CGEvent.tapCreate(..., options: .defaultTap)` returning every event untouched so only **Accessibility** (already required for text injection) is needed — no separate Input Monitoring permission required.

## ADR-003: Live In-Place Cursor Rewriting (Primary) Behind Abstract Output Sink
- **Date:** 2026-12-29
- **Status:** Accepted
- **Context:** User wants text to appear directly at the cursor in real time as they speak, with live hypothesis updates rewritten in place via Backspace + retype. However, in-place Backspace rewriting can occasionally misbehave in certain terminal emulators or rich web editors.
- **Decision:** Implement `LiveCursorRewriter` (`HypothesisDiffer` + `CGEvent` Backspace/Unicode) as the primary MVP `DictationOutputSink`, with focus-change guards. Keep the `DictationOutputSink` protocol clean so switching to a `ClipboardPasteSink` (HUD preview + paste on stop) is a drop-in fallback if real-world testing shows instability.
- **Consequences:** Delivers the desired live typing feel immediately while de-risking the main macOS UX hazard.

## ADR-004: Voice-Driven Auto Language Detection (`Auto RU/EN` via `tinylid`) + Stop on Enter
- **Date:** 2026-12-29 (Updated from keyboard-layout default after live developer feedback)
- **Status:** Accepted
- **Context:** Developers keep the English keyboard layout active most of the time even while speaking Russian or mixed Russian/English. Tying ASR language to the macOS keyboard layout caused Russian speech to fail whenever the EN keyboard was active. Meanwhile, `libtinyasr.a` already compiles `tinylid` (`tinylid.h`, ~4 MiB `tinylid.bin.gz`) with Silero VAD filtering.
- **Decision:** Make `Auto (Voice RU/EN)` the default mode: start optimistically in `ru` (zero startup delay; handles Russian + English code-switching naturally) and run `tinylid_detect(..., "ru,en")` once ~1.3s of audio (or on stop for short utterances) is buffered; hot-swap to `en` and replay the opening audio if confidence >= 0.72. Keep `Russian`, `English`, and `Follow Keyboard` as menu overrides. Also stop active dictation cleanly on plain `Return` / `Keypad Enter` (ignoring `Shift+Enter` / `Option+Enter`) without posting trailing post-Enter keystrokes.
- **Consequences:** Zero keyboard-layout friction, instant Russian startup, crisp English detection for full English sentences, and natural chat submission UX.

## ADR-005: On-Demand Model Download (`en-ru-uk.tzf` + `silero_vad.onnx`) to Application Support
- **Date:** 2026-12-29
- **Status:** Accepted
- **Context:** Bundling models inside `.app` bloats the app binary and repository. Inspection of `TelegramMessenger/TinyASR` showed that one model pack (`en-ru-uk.tzf.gz`, ~35 MiB) supports both Russian and English together, alongside `silero_vad.onnx.gz` (~1–2 MiB).
- **Decision:** Download and gzip-decompress `en-ru-uk.tzf` and `silero_vad.onnx` on first launch into `~/Library/Application Support/Purr/models/`. Load them via `tinyasr_load_file` (streaming `.tzf` tensors from disk to minimize peak RAM) and configure Apple Silicon P-core parallelism via `tinyasr_set_parallel_for` (`dispatch_apply_f`). Never commit model binaries to git.
- **Consequences:** Tiny repository and `.app` bundle, zero model reload when switching between Russian and English, and fast Apple Silicon inference. Requires a simple first-run download UI and offline error handling if models are missing.

## ADR-006: Menu-Bar-Only Presence + Non-Activating Floating Indicator
- **Date:** 2026-12-29
- **Status:** Accepted
- **Context:** Dictation must never steal focus from the user's cursor, while still giving unambiguous visual and audio feedback that the microphone is live.
- **Decision:** Configure app as `LSUIElement = true` (menu bar only, no Dock icon), show a compact non-activating `NSPanel` recording indicator while listening, and play subtle start/stop system sounds.
- **Consequences:** Zero focus disruption; clean macOS-native feel.

## ADR-007: TinyASR Integration & GPL-3.0-or-later License Compliance
- **Date:** 2026-12-29
- **Status:** Accepted
- **Context:** `dkaraush/tinyasr` provides a Rust core with `--features c-api` producing `libtinyasr.a` and `include/tinyasr.h`. Both the library and `TelegramMessenger/TinyASR` models are licensed under **GPL-3.0-or-later**.
- **Decision:** Link `libtinyasr.a` via a dedicated `CTinyASR` C-interop target built from a pinned `dkaraush/tinyasr` revision. Treat the project as GPL-3.0-or-later compatible if distributed publicly.
- **Consequences:** Minimal runtime overhead (~46 MB RAM, NEON/i8mm SIMD on Apple Silicon) and clear legal posture from day one.
