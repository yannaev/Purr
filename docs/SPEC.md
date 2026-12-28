# Product Specification — Purr

**Status:** Drafted from initial design interview (2026-12-29)  
**Target Platform:** macOS 14.0+ (Apple Silicon `arm64`)  
**ASR Engine:** [`dkaraush/tinyasr`](https://github.com/dkaraush/tinyasr) + [`TelegramMessenger/TinyASR`](https://huggingface.co/TelegramMessenger/TinyASR) models

---

## 1. Vision

Purr is a lightweight, fully offline macOS dictation utility that lives quietly in the menu bar. Press Right `⌘` once to start speaking, see text appear directly at your cursor in real time, and press Right `⌘` again to stop. Zero cloud latency, minimal RAM footprint (~46 MB per loaded INT4 model), and zero interference with normal macOS workflows.

---

## 2. Core User Flow (MVP v0.1)

1. **Start Dictation:**
   - User presses and releases **Right Command (`⌘`)** quickly without pressing any other key or clicking/dragging.
   - A subtle start sound plays, the menu bar icon switches to active state, and a compact non-activating floating indicator (pulsing mic / audio level) appears without stealing focus from the current text field.
2. **Live Dictation at Cursor:**
   - Purr streams microphone audio (16 kHz mono float PCM) into `TinyASR`.
   - As `TinyASR` emits updated hypotheses, Purr computes the minimal diff against the previously emitted text for the current active utterance and updates the text **directly at the cursor** (via Backspace + Unicode text insertion).
   - Punctuation and capitalization come from `TinyASR`'s built-in pipeline.
3. **Stop Dictation:**
   - User taps **Right Command (`⌘`)** again.
   - Purr flushes remaining audio frames, applies the final hypothesis update (including `TinyASR` second-pass refinement where applicable), plays a subtle stop sound, hides the floating indicator, and returns to idle state.

### Safety & Fallback Behavior
- **Focus-change guard:** If the user switches apps or clicks away during live dictation, Purr must never send stray Backspaces into the new window; it resets the editable prefix anchor (or stops cleanly).
- **Planned fallback mode:** Because live in-place rewriting via Backspace can behave inconsistently in some terminals or Electron apps, the output mechanism must be abstracted so Purr can switch to **Floating HUD Preview + Paste-on-Stop** (preserving clipboard contents) without re-architecting ASR or audio capture.

---

## 3. Languages & Models (MVP)

- **Supported MVP languages:** Russian (`ru`) and English (`en`).
- **Language selection:**
  - Default mode: **`Auto (Voice RU/EN)`** — completely independent of macOS keyboard layout. Starts streaming immediately in `ru` (0 ms latency; Russian + mixed English tech terms work right away), then runs `tinylid` (`tinylid.bin`, ~4 MiB) over the first ~1–1.3s of speech; if confident pure English (`p >= 0.72`), hot-swaps the session to `en`, replays the short opening buffer in ~6 ms, updates the Notch badge `RU -> EN`, and rewrites the opening words cleanly. Short English phrases (< 1.3s) are also checked on stop.
  - Manual overrides in Menu Bar: `Russian`, `English`, and `Follow Keyboard (RU/EN)`.
- **Stop on Enter (default on):**
  - Pressing plain `Return` or `Keypad Enter` (or `⌘+Enter`) while listening immediately stops dictation cleanly without emitting trailing Backspaces or second-pass edits into the already-submitted input box. `Shift+Enter` and `Option+Enter` keep dictation active for multi-line messages.
- **Model delivery & storage:**
  - Models are **not** bundled inside `.app`.
  - A single compact pack `models/en-ru-uk.tzf.gz` (~35 MiB) covers **both English (`en`) and Russian (`ru`)** (plus Ukrainian), paired with `models/silero_vad.onnx.gz` (~1–2 MiB) for built-in Silero VAD.
  - On first launch, Purr downloads and decompresses both files from Hugging Face (`TelegramMessenger/TinyASR`) into `~/Library/Application Support/Purr/models/` (`en-ru-uk.tzf` and `silero_vad.onnx`) with progress feedback and atomic installation.

---

## 4. UI & System Integration

- **Menu Bar App (`LSUIElement = true`):**
  - No Dock icon, no main window on launch.
  - Menu bar icon reflects state: idle, listening, downloading model, or permission required.
  - Menu items: Start/Stop Dictation, Language selector (`RU` / `EN` / `Follow Keyboard`), Output Mode selector (Live Rewrite / Paste on Stop when added), Model Status / Download, Permissions Check, Launch at Login (optional), Quit.
- **Floating Recording Indicator (Dynamic Island / Notch):**
  - On notched MacBooks (`NSScreen.safeAreaInsets.top > 0`), expands smoothly out of the left and right sides of the hardware notch in pure black (flush with the top bezel, same height as the menu bar, zero overlap with content below): pulsing red dot + audio bars on the left wing, active language badge (`RU`/`EN`) on the right wing, with optional downward expansion only when showing live preview in `Paste on Stop` mode.
  - On non-notched displays, falls back to a compact top-center black Dynamic Island pill.
  - Strictly non-activating (`NSPanel` with `.nonactivatingPanel`, `canBecomeKey = false`, `ignoresMouseEvents = true`), visible across Spaces and full-screen apps.
- **Audio Feedback:**
  - Subtle, non-intrusive system sounds for start and stop (mutable in settings).
- **Permissions Onboarding:**
  - Clear checklist guiding the user to grant:
    1. **Microphone** (`AVCaptureDevice` / `NSMicrophoneUsageDescription`)
    2. **Accessibility** (`AXIsProcessTrustedWithOptions` — required for synthetic key/text injection)
    3. **Input Monitoring** (`CGPreflightListenEventAccess` / `CGRequestListenEventAccess` — required for global `CGEventTap` / modifier monitoring)

---

## 5. Out of Scope for MVP v0.1

To keep v0.1 fast to ship and reliable, the following are explicitly deferred:
- Intel (`x86_64`) / Universal binary support
- Developer ID notarization, DMG installer, and Sparkle auto-updates
- Dictation history / transcript manager UI
- Spoken language auto-detection (`tinylid`) mid-utterance
- All 75 TinyASR languages UI browser (MVP focuses on `ru` + `en`, while keeping model registry data-driven so adding more languages later is trivial)
- Custom voice commands ("new line", "delete last word") or LLM post-processing
