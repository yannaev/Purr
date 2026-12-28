# AGENTS.md — Repository Rules for Purr

**Purr** is a native macOS (Apple Silicon) menu-bar voice dictation app powered by [`dkaraush/tinyasr`](https://github.com/dkaraush/tinyasr) (on-device INT4 speech recognition).

This file is the single source of truth for any AI coding agent (Antigravity, Claude Code, Codex, Cursor, etc.) working in this repository. `CLAUDE.md` is a symlink to this file.

---

## 1. Mandatory Session Start Protocol

Before proposing changes or editing code, always read in this order:
1. `AGENTS.md` (this file)
2. `docs/STATUS.md` (current milestone, active work, blockers, and next steps)
3. `docs/SPEC.md` and `docs/ARCHITECTURE.md` (when touching product behavior, modules, or platform APIs)
4. `docs/DECISIONS.md` (before changing or revisiting any architectural choice)

Do not assume state from memory—inspect the actual repo files and `docs/STATUS.md`.

---

## 2. Repository Map

```text
purr/
├── AGENTS.md              # Rules & workflow for all AI agents (canonical)
├── CLAUDE.md -> AGENTS.md # Symlink for Claude Code compatibility
├── README.md              # Human-facing project overview
├── .gitignore             # Excludes build artifacts, DerivedData, and downloaded models
├── docs/
│   ├── SPEC.md            # Product requirements, UX behavior, and MVP boundaries
│   ├── ARCHITECTURE.md    # Module design, data flow, TinyASR bridge, macOS APIs
│   ├── DECISIONS.md       # Architecture Decision Records (ADRs)
│   └── STATUS.md          # Living handoff state & session log
├── Packages/
│   └── PurrCore/          # SwiftPM package (CTinyASR, PurrCore, PurrMacOS, PurrCoreTests)
├── App/                   # Thin Xcode app target (project.yml, Info.plist, SwiftUI shell)
├── scripts/               # Reproducible build scripts (build-tinyasr.sh, tinyasr.pin)
└── third_party/           # Local gitignored TinyASR clone & prebuilt libtinyasr.a
```

Keep this map updated whenever top-level directories are created or reorganized.

---

## 3. Core Engineering Invariants

1. **Testability first (SwiftPM core + thin App shell):**
   - Put all business logic, state machines, diff/rewrite algorithms, audio buffering, hotkey detection state machines, and TinyASR wrappers inside SwiftPM targets under `Packages/`.
   - Keep the Xcode `.app` target as thin as possible (entry point, SwiftUI views, entitlements, `Info.plist`, assets) so any agent can run `swift build` and `swift test` headlessly without modifying `.pbxproj` files.
2. **Protocol-abstracted text output (`DictationOutputSink`):**
   - Decouple ASR hypothesis updates from how text is delivered to the cursor.
   - MVP primary strategy: live in-place rewriting at the cursor (common-prefix diff -> Backspaces + Unicode insertion via `CGEvent`).
   - Fallback strategy: floating HUD preview + paste-on-stop (`NSPasteboard` with restore + `⌘V`). Switching strategies must not require modifying the ASR or audio pipeline.
3. **Cursor & focus safety during live rewriting:**
   - Never emit synthetic Backspaces into an unintended window. Track the frontmost application / focused element when dictation starts; if focus changes mid-session (or synthetic deletion count exceeds a safe bound), reset the committed-prefix anchor instead of deleting unrelated text.
4. **Never steal focus:**
   - The app runs as a menu-bar-only utility (`LSUIElement = true`).
   - The floating recording indicator MUST use a non-activating `NSPanel` (`.nonactivatingPanel`) so the user's active text field never loses focus when dictation starts or stops.
5. **Right `⌘` hotkey hygiene:**
   - Trigger toggle ONLY on a short solo press-and-release of Right Command (`kVK_RightCommand`, keycode `0x36` / `54`) with no other key pressed and no mouse drag in between. Never interfere with standard macOS shortcuts (`⌘C`, `⌘V`, `⌘Tab`, etc.).
6. **Real-time audio thread hygiene:**
   - Never allocate heavy objects, acquire contended locks, or run ASR inference on the `AVAudioEngine` real-time audio tap callback. Copy/resample PCM frames to a lock-free or dedicated actor/queue buffer for `TinyASR`.
7. **No large binaries or models in Git:**
   - Never commit downloaded `.tzf` / `.bin` model weights, `.a` static libraries, `.xcframework` build outputs, or `DerivedData` into git. Models are downloaded at runtime into `~/Library/Application Support/Purr/models`.
8. **Licensing awareness (GPL-3.0-or-later):**
   - `dkaraush/tinyasr` and `TelegramMessenger/TinyASR` models are licensed under **GPL-3.0-or-later**. Do not add dependencies with incompatible licenses, and preserve attribution and license notices.

---

## 4. Coding & Style Conventions

- **Language:** Write code, comments, identifiers, doc files, and git commits in clear English. Converse with the user in the language they use (Russian by default).
- **Swift version & concurrency:** Target Swift 6 strict concurrency where practical (`Sendable`, actors, structured concurrency). Target macOS 14.0+ on Apple Silicon (`arm64`).
- **Small, focused modules & files:** Prefer clear protocols and value types (`struct`, `enum`) for state machines so unit tests run fast without mocking macOS hardware.
- **No silent fallbacks or swallowed errors:** Surface permission issues (Microphone, Accessibility, Input Monitoring) and model/engine errors cleanly to the user UI and unified `os.Logger` logs.
- **Dependencies:** Prefer Apple system frameworks (`AppKit`, `SwiftUI`, `AVFoundation`, `Carbon`/`CoreGraphics`, `ApplicationServices`, `OSLog`) over third-party Swift packages unless a dependency provides clear, lasting value.

---

## 5. Build & Verification Commands

- **TinyASR native static library build (first setup or when `scripts/tinyasr.pin` / FFI changes):**
  ```bash
  ./scripts/build-tinyasr.sh
  ```
- **SwiftPM unit tests & build (required after every code change):**
  ```bash
  swift test --package-path Packages/PurrCore
  ```
- **Regenerate Xcode project (when `App/project.yml` or files under `App/Sources` change):**
  ```bash
  xcodegen generate --spec App/project.yml
  ```
- **macOS App build (when `App/` or linked SwiftPM targets change):**
  ```bash
  xcodebuild -project App/Purr.xcodeproj -scheme Purr -configuration Debug -destination 'platform=macOS,arch=arm64' build
  ```
- **Build Release and install to `/Applications/Purr.app`:**
  ```bash
  ./scripts/install-app.sh
  ```

Never claim a change works without running the relevant build/test commands (or explicitly noting what could not be run and why, e.g., interactive macOS GUI permissions).

---

## 6. Git & Handoff Protocol (Definition of Done)

Before finishing **any** work session or milestone:
1. Run all relevant automated checks (`swift test`, build checks) and confirm they pass.
2. Update `docs/STATUS.md`:
   - Move completed items out of "In Progress" / "Next Steps".
   - Record exact next concrete step(s), any newly discovered constraints, and a short entry in the **Session Log** (date, agent/tool if known, summary of changes, verification run).
3. If an architectural, UX, or dependency decision was made or changed, append an ADR to `docs/DECISIONS.md` and keep `docs/SPEC.md` / `docs/ARCHITECTURE.md` consistent.
4. Keep git history clean:
   - Never commit build artifacts, local IDE state, or downloaded models.
   - Use clear, concise Conventional Commits (`feat:`, `fix:`, `docs:`, `refactor:`, `chore:`, `test:`).
   - Do not force-push or rewrite shared history; do not commit without verifying `git status` and `git diff`.
