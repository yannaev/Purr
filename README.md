# Purr

**Instant, 100% offline voice dictation for Apple Silicon Macs** — powered by [`dkaraush/tinyasr`](https://github.com/dkaraush/tinyasr) (quantized INT4 speech recognition).

Tap **Right `⌘`** once, speak, and watch text appear directly at your cursor. Tap **Right `⌘`** again — or simply press **Enter** to send your message — and dictation stops cleanly.

![Platform](https://img.shields.io/badge/macOS-14.0%2B%20(Apple%20Silicon)-black?logo=apple)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)
![License](https://img.shields.io/badge/License-GPL--3.0--or--later-blue)

---

## Features

- **Conflict-free Right `⌘` Trigger** — Starts and stops only on a quick solo tap of **Right Command** (`⌘`). Everyday macOS shortcuts (`⌘C`, `⌘V`, `⌘Tab`, `⌘Space`) and long holds are completely untouched.
- **Live Text Directly at Cursor** — Streams hypotheses in real time at your cursor via Unicode `CGEvent` insertion with focus-change protection (and includes a one-click **Paste on Stop** fallback mode with clipboard restore for stubborn editors).
- **MacBook Notch Dynamic Island** — Expands smoothly out of the hardware notch at the top of your MacBook screen (zero overlap with your workspace) showing a live audio waveform and active language badge (`RU` / `EN`). Falls back to a sleek top-center pill on external displays.
- **Smart Voice Auto-Detection (`Auto RU/EN`)** — Never fight your keyboard layout again. Starts streaming immediately in Russian (handling Russian + English tech terms effortlessly) and automatically switches to native English via built-in `tinylid` when you speak an English sentence.
- **Stop on Enter** — Hitting `Enter` to send a chat message automatically ends dictation cleanly without leaking trailing words into the next message box (`Shift+Enter` and `Option+Enter` keep dictating for multi-line messages).
- **Tiny Offline Footprint** — Downloads ~41 MB of quantized INT4 models (`en-ru-uk.tzf`, `silero_vad.onnx`, `tinylid.bin`) on first launch; uses ~46 MB RAM with Apple Silicon GCD parallelism. Zero cloud servers, zero API keys, zero telemetry.

---

## Download & Install

1. Download the latest **`Purr-v0.1.0-arm64.dmg`** from [**GitHub Releases**](https://github.com/yannaev/Purr/releases).
2. Open the `.dmg` and drag **Purr.app** into **Applications**.
3. **First launch (macOS Gatekeeper note):** Because this open-source build is currently ad-hoc signed (not Apple-notarized yet), macOS may warn that the app is from an unidentified developer. Run once in Terminal:
   ```bash
   xattr -cr /Applications/Purr.app
   ```
   *(Or open **System Settings → Privacy & Security** and click **Open Anyway**.)*
4. Launch **Purr** from Applications. In the **Purr Setup** window:
   - Grant **Microphone** and **Accessibility** permissions.
   - Click **Download** to fetch the offline speech models (~41 MB, saved to `~/Library/Application Support/Purr/models/`).
5. Put your cursor in any app and tap **Right `⌘`**!

> **Requirements:** Apple Silicon Mac (`M1` / `M2` / `M3` / `M4` / `M5`) running **macOS 14.0 (Sonoma)** or newer.

---

## Usage Tips

| Action | Behavior |
|---|---|
| Quick solo tap **Right `⌘`** | Start / stop dictation |
| Press **Enter** (`Return` / Keypad `Enter`) while dictating | Submit message & stop dictation cleanly |
| Press **Shift+Enter** or **Option+Enter** | Insert newline without stopping dictation |
| Menu bar → **Language** | `Auto (Voice RU/EN)` (default), `Russian`, `English`, or `Follow Keyboard` |
| Menu bar → **Text Delivery** | `Live at Cursor` (default) or `Paste on Stop (Fallback)` |

---

## Build from Source

Prerequisites on Apple Silicon macOS:
- **Xcode 16+** (Swift 6)
- **Rust / Cargo** (`brew install rust`)
- **XcodeGen** (`brew install xcodegen`)

```bash
git clone https://github.com/yannaev/Purr.git
cd Purr

# 1. Build TinyASR native static library (libtinyasr.a)
./scripts/build-tinyasr.sh

# 2. Run SwiftPM core unit tests
swift test --package-path Packages/PurrCore

# 3. (Optional) Configure local Apple Development Team ID so macOS preserves Accessibility across rebuilds
cp App/Local.xcconfig.example App/Local.xcconfig

# 4. Build Release and install to /Applications/Purr.app
./scripts/install-app.sh

# 5. Build a distributable DMG installer in dist/
./scripts/build-release-dmg.sh 0.1.0
```

---

## Architecture & Agent Documentation

Purr separates testable SwiftPM core logic (`Packages/PurrCore`) from a thin SwiftUI/AppKit shell (`App/`). Full project documentation:
- [`AGENTS.md`](AGENTS.md) — Engineering invariants, build commands, and multi-agent workflow rules
- [`docs/SPEC.md`](docs/SPEC.md) — Product specification
- [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) — Module boundaries, threading model, and TinyASR C-interop
- [`docs/DECISIONS.md`](docs/DECISIONS.md) — Architecture Decision Records (ADRs)
- [`docs/STATUS.md`](docs/STATUS.md) — Current milestone and session handoff log

---

## Credits & License

- Powered by [`dkaraush/tinyasr`](https://github.com/dkaraush/tinyasr) and [`TelegramMessenger/TinyASR`](https://huggingface.co/TelegramMessenger/TinyASR) models (**GPL-3.0-or-later**).
- Voice activity detection uses [Silero VAD](https://github.com/snakers4/silero-vad) (MIT).
- Purr itself is licensed under the **GNU General Public License v3.0 or later** — see [`LICENSE`](LICENSE).
