# Setup, Permissions, Build & Keyboard Shortcuts

Back to [Docs Index](README.md) · [Root README](../README.md)

## Prerequisites
- **macOS `26.3+`** (`MACOSX_DEPLOYMENT_TARGET = 26.3` in `OmniDesk.xcodeproj/project.pbxproj`; Apple Silicon recommended for on-device Core ML WhisperKit & local LLM acceleration)
- **Xcode & Swift** toolchain supporting macOS SDK
- **AI Backend:** Local **Ollama** (`ollama serve`) / **LM Studio**, **Claude Code CLI** (`claude`), or an API key for **Groq Cloud**, **Anthropic**, **OpenAI**, or **Google Gemini** configured in **Settings → AI & Providers**

## Installation & Configuration

1. **Clone & configure optional default API key**
   ```bash
   git clone https://github.com/Dhruvil05Patel/OmniDesk.git
   cd OmniDesk
   echo 'GROQ_API_KEY = gsk_your_actual_groq_key_here' > Secrets.xcconfig
   ```
   Link the gitignored `Secrets.xcconfig` in Xcode under **Project → Info → Configurations** (or add API keys later via macOS Keychain in **Settings → AI & Providers**).

2. **Permissions (TCC) & Optional Voice Setup**
   - Checked passively in **Settings (`⌘,`) → Privacy & Mail → Permissions Hub** and prompted on demand when first used:
     - **Microphone** & **Speech Recognition** (wake word, voice commands, cursor dictation)
     - **Calendar / Reminders** (`EventKit` schedule & countdown wings)
     - **Automation** (Apple Mail, supported browsers for active tab URL, Apple Music/Spotify explicit sync)
     - **Accessibility / PostEvent** (`CGPreflightPostEventAccess()` for selected-text context, UI control, window tiling, and cursor text injection)
     - **Screen & System Audio** (`ScreenCaptureKit` for on-demand Vision OCR and local bot-free meeting recording)
     - **Obsidian Vault Bookmark** & **Finder Roots** (`Desktop`, `Documents`, `Downloads`, plus custom Security-Scoped folders)
   - *(Optional for Human Neural / Premium TTS)*: Accept `canopylabs/orpheus-v1-english` terms once in the [Groq Console Playground](https://console.groq.com/playground?model=canopylabs%2Forpheus-v1-english) for Cloud HD speech, and download Enhanced/Premium voices in macOS **System Settings → Accessibility → Spoken Content** for offline natural Apple speech.

3. **Build from CLI**
   ```bash
   # Debug build
   xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' build

   # Release build
   xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -configuration Release -destination 'platform=macOS' build
   ```

4. **Run Full Serialized Unit Test Suite (`193` passed, `0` failed, `0` skipped)**
   ```bash
   xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' -parallel-testing-enabled NO clean test -only-testing:OmniDeskTests
   ```
   > Always keep `-parallel-testing-enabled NO` on full runs — parallel workers contend on CoreAudio hardware, Keychain, `UserDefaults`, and shared HUD panels.

---

## Keyboard Shortcuts & Controls

| Shortcut / Trigger | Context | Action |
| :--- | :--- | :--- |
| **`⌘⌥O`** | Global | Toggle Voice Copilot Dictation |
| **`⌥⇧D`** | Global | Toggle Cursor-Anywhere AI Dictation (cleans & pastes speech into focused app) |
| **`⌥⇧R`** | Global | Rewrite Highlighted Selection in Active App (gated by `SafetyPolicyGate`) |
| **`⌥⇧V`** | Global | Toggle Smart Clipboard History inside Dynamic Island |
| **`⌥Space`** | Global | Expand / Collapse Dynamic Island Panel |
| **`⌥⇧M`** | Global | Toggle Microphone Mute |
| **Hover Top Notch** | Global | Pop out Dynamic Island (`120ms` in / `450ms` out) |
| **`"Nexus"` / `"Hey Nexus"`** | Wake Word Enabled | Trigger hands-free voice command capture |
| **`⌘D`** | Dynamic Island / App | Open Standalone Dashboard Window |
| **`⌘K`** | Island / Dashboard | Reset Multi-Turn Chat (`New Chat`) |
| **`⌘,`** | Anywhere | Open macOS Settings Window |
| **`Esc`** | Expanded / Recording / Gate | Stop Recording, Collapse Island, or Deny Confirmation |
| **`↵` (Return)** | Island / Quick Add / Gate | Submit typed command, manual task, or Approve Confirmation |
| **`Space`** | Dashboard (Idle) | Start Voice Dictation |
