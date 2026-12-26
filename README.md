# OmniDesk

**The native macOS notch assistant.**  
Speak, dictate, manage windows and files, capture bot-free meeting notes, and control your Mac from an ambient Dynamic Island HUD—backed by your choice of 100% local AI or cloud models and protected by zero-trust action confirmation.

---

## Why OmniDesk

- **Liquid Titanium Dynamic Island HUD** — Lives flush inside the MacBook notch (`⌥Space` or hover) with smooth Live Activity wings for Focus timers, Now Playing media, Calendar countdowns, and full-screen Space auto-hide.
- **Hands-Free Voice & Cursor Dictation** — Always-on local wake word (`"Nexus"` / `"Hey Nexus"`), on-device **WhisperKit** (Core ML) & Apple Speech recognition, human neural speech replies, cursor-anywhere cleaned dictation (`⌥⇧D`), and instant inline selection rewrites (`⌥⇧R`).
- **Local-First AI & Multi-Provider Hub** — Run 100% offline with **Ollama** or **LM Studio** (with an enforced Offline Privacy Lock), use your installed **Claude Code CLI**, or connect **Anthropic**, **OpenAI**, **Gemini**, and **Groq** with API keys stored securely in macOS Keychain.
- **Built for Your Mac Workflow** — Inspect active app & Accessibility selections, capture on-demand Vision OCR, tile windows across displays (`17` layouts + undo), search AES-GCM encrypted Clipboard history (`⌥⇧V`), drag-and-drop files on the Vellum Notch Shelf, automate Apple Shortcuts & Spotlight/Finder safely, and access Calendar, Obsidian, Mail, and Gmail (`OAuth 2.0 PKCE`).
- **Bot-Free Local Meeting Notes** — Record call + mic audio privately via `ScreenCaptureKit` with no bots joining your call, a persistent `● REC` privacy indicator in the notch, local Markdown archiving, and one-click Obsidian/Task export.
- **Zero-Trust Safety Gate** — Outbound messages, deletions, and high-impact system actions pause for explicit approval (keyboard or hands-free voice) and write to a SHA-256 tamper-evident audit log.

---

## Requirements

- **OS:** macOS `26.3+` (Apple Silicon recommended for Core ML WhisperKit & local LLM acceleration)
- **Toolchain:** Xcode & Swift (to build from source)
- **AI Backend:** Local **Ollama** / **LM Studio**, **Claude Code CLI**, or an API key for **Groq**, **Anthropic**, **OpenAI**, or **Gemini**

---

## Quick Start

1. **Clone the repository**
   ```bash
   git clone https://github.com/Dhruvil05Patel/OmniDesk.git
   cd OmniDesk
   ```

2. **Configure optional default API key** *(or add keys later in **Settings → AI & Providers**)*
   ```bash
   echo 'GROQ_API_KEY = gsk_your_actual_groq_key_here' > Secrets.xcconfig
   # Link Secrets.xcconfig in Xcode project configurations if desired (gitignored)
   ```

3. **Build & launch**
   ```bash
   xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -configuration Release -destination 'platform=macOS' build
   ```
   Or open `OmniDesk.xcodeproj` in Xcode and press **⌘R**.

4. **Run the verification test suite**
   ```bash
   xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' -parallel-testing-enabled NO clean test -only-testing:OmniDeskTests
   ```

5. **Grant macOS permissions on demand**
   Open **Settings (`⌘,`) → Privacy & Mail → Permissions Hub** to inspect readiness across Microphone, Speech Recognition, Accessibility, Screen & System Audio, Calendar, Reminders, Automation, Obsidian Vault bookmark, and Finder folders.

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| **`⌥ Space`** | Toggle Dynamic Island HUD |
| **`⌘⌥ O`** | Activate Voice Copilot |
| **`⌥⇧ D`** | Cursor-Anywhere AI Dictation |
| **`⌥⇧ R`** | Rewrite Highlighted Selection |
| **`⌥⇧ V`** | Open Clipboard History Tab |
| **`⌥⇧ M`** | Toggle Microphone Mute |
| **`⌘ D`** / **`⌘ ,`** | Open Dashboard / Open Settings |
| **`⌘ K`** | Start New Chat |

---

## Privacy & Architecture

OmniDesk keeps sensitive data on your Mac by default: wake-word detection runs in memory, clipboard history is encrypted with CryptoKit `AES.GCM`, keys & OAuth tokens live strictly in macOS Keychain, and external content is boundary-tagged before reaching any model.

- Architecture, compiler flags, connector map, and multi-agent contributor rules live in [`AGENTS.md`](AGENTS.md).
- In-depth guides live in [`docs/`](docs/README.md): [`Architecture & Features`](docs/ARCHITECTURE.md) · [`Repository File Map`](docs/FILE_MAP.md) · [`Setup & Shortcuts`](docs/SETUP_AND_SHORTCUTS.md) · [`Roadmap`](docs/ROADMAP.md).
