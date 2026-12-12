# OmniDesk 🎙️🖥️

> **Voice-Controlled Universal macOS Operating Layer**  
> A native Swift & SwiftUI desktop assistant anchored in the macOS notch/top bezel to unify voice dictation, calendar scheduling, desktop automation, and zero-trust action confirmation.

---

## 📌 Project Overview

**OmniDesk** is a native macOS assistant built around an ambient, notch-resident Dynamic Island UI, an always-on/on-demand voice pipeline, Groq Cloud intent classification, extensible desktop connectors, and a zero-trust safety gate.

### 🚀 What's Implemented

1. **Notch-Resident Dynamic Island & Standalone Windows**:
   - **Hardware Notch / Top-Bezel Anchoring** ([`DynamicIslandPanelController.swift`](Controllers/DynamicIslandPanelController.swift)): Floats at bezel level (`MainMenu + 3`) flush with the top edge of the screen, with `+4pt` bottom clearance and automatic hover pop-out (`120ms` hover-in / `450ms` hover-out).
   - **Smooth Bezier Silhouette** ([`DynamicIslandContainerView.swift`](Views/DynamicIslandContainerView.swift)): Uses `DynamicIslandNotchShape` (`Shape` / `InsettableShape`) with hardware-notch ear cutouts, frosted `.hudWindow` backdrop, forced high-contrast Dark HUD palette, first-click focus (`acceptsFirstMouse`), `@FocusState` command input, and `.pinned` expansion during typing, active recording, or safety prompts.
   - **Dedicated Windows & Menu Bar**: [`DashboardWindowController.swift`](OmniDesk/Controllers/DashboardWindowController.swift) (`⌘D`), [`SettingsWindowController.swift`](OmniDesk/Controllers/SettingsWindowController.swift) (`⌘,`), and [`MenuBarExtraController.swift`](Controllers/MenuBarExtraController.swift).

2. **Wake Word, Audio Stability & Speech-to-Text**:
   - **Custom Wake Word (`"Nexus"` / `"Hey Nexus"`)** ([`KeywordsConfig.swift`](OmniDesk/VoiceActivation/KeywordsConfig.swift), [`WakeWordDetector.swift`](OmniDesk/VoiceActivation/WakeWordDetector.swift), [`AudioRingBuffer.swift`](OmniDesk/VoiceActivation/AudioRingBuffer.swift)): Continuous low-power audio ring buffering with wake-word triggering and instant acknowledgement feedback ([`WakeAcknowledgementPlayer.swift`](OmniDesk/VoiceActivation/WakeAcknowledgementPlayer.swift)).
   - **Single-Owner CoreAudio Topology** ([`VoiceService.swift`](Services/VoiceService.swift), [`VoiceActivationEngine.swift`](OmniDesk/VoiceActivation/VoiceActivationEngine.swift)): Eliminates `VoiceProcessingIO` (`560541551`) faults via `os_unfair_lock`-guarded `TapBridge`, stopped-engine AEC toggling (`TTSVoiceConfig`), hardware sample-rate decimation, and wall-clock silence detection.
   - **Speech Recognition & Finalization**: Uses Apple's `SFSpeechRecognizer` (`stopRecordingAndFinalize()` awaiting `isFinal` up to 600ms) behind `SpeechRecognitionEngineProtocol`, alongside [`WhisperKitEngine.swift`](OmniDesk/VoiceActivation/WhisperKitEngine.swift) / [`WhisperKitConfig.swift`](OmniDesk/VoiceActivation/WhisperKitConfig.swift) readiness fallback and [`TTSVoiceConfig.swift`](OmniDesk/VoiceActivation/TTSVoiceConfig.swift).

3. **Low-Latency AI Intent Classification**:
   - **Groq Cloud Inference** ([`AIService.swift`](Services/AIService.swift)): Structured JSON `AIResponse` parsing with automatic HTTP `400`/`404` fallback to `llama-3.1-8b-instant`.
   - **Local Fast-Paths & Offline Resilience** ([`MainViewModel.swift`](ViewModels/MainViewModel.swift)): Immediate local command handling, `UserDefaults` persistence for `TodoTask` items, and zero-discard fallback when offline.

4. **Desktop Connectors, MCP & Zero-Trust Safety Gate**:
   - **Action Routing & Connectors** ([`ActionHandler.swift`](ActionRouters/ActionHandler.swift), [`ConnectorProtocol.swift`](ActionRouters/ConnectorProtocol.swift)):
     - [`CalendarService.swift`](Services/CalendarService.swift) (`EventKit` scheduling & conflict checks)
     - [`MailConnector.swift`](Services/MailConnector.swift) (`NSAppleScript` Mail automation)
     - [`ObsidianConnector.swift`](Services/ObsidianConnector.swift) (Security-Scoped Bookmarks vault access)
     - [`AppControlConnector.swift`](Services/AppControlConnector.swift) (`NSWorkspace` app control)
     - [`GmailService.swift`](Services/GmailService.swift) (Google OAuth / Gmail integration)
     - [`MCPBridge.swift`](Services/MCP/MCPBridge.swift) (JSON-RPC 2.0 Model Context Protocol bridge)
   - **Zero-Trust Safety & Auditing** ([`SafetyPolicyGate.swift`](Services/Safety/SafetyPolicyGate.swift), [`AuditLogger.swift`](Services/Safety/AuditLogger.swift), [`ActionConfirmationModalView.swift`](Views/ActionConfirmationModalView.swift)): Suspends outbound/destructive operations for explicit UI or hands-free voice confirmation and logs actions.

5. **Adaptive Theming & System Utilities**:
   - [`DesignTokens.swift`](Utilities/DesignTokens.swift): `AppTheme` (`System`, `Dark`, `Light`), `DynamicIslandPalette`, `VisualEffectBlur` (`NSVisualEffectView`), vibrant-safe `Color.adaptive`, and `ThemeManager.targetNSAppearance` sync across all windows and panels.
   - [`GlobalHotKeyManager.swift`](Utilities/GlobalHotKeyManager.swift) (`⌘⌥O`), [`LoginItemManager.swift`](Utilities/LoginItemManager.swift), and [`Permissions.swift`](Utilities/Permissions.swift).

---

## 🏗️ Architecture & Data Flow

```mermaid
flowchart TD
    User([🗣️ User Voice / ⌘⌥O / Hover]) -->|Wake Word 'Nexus' or Hotkey| VAE[VoiceActivationEngine\nAudioRingBuffer + WakeWordDetector]
    VAE -->|Single-Owner Tap| VS[VoiceService\nAVAudioEngine + SFSpeechRecognizer / WhisperKit]
    VS -->|Finalized Transcript & RMS| DI[DynamicIslandContainerView\nDynamicIslandNotchShape + DashboardView]
    DI -->|Dispatch Command| MVM[MainViewModel\nObservableObject]

    subgraph AI Pipeline [Groq Cloud Inference]
        MVM -->|JSON Schema Prompt| AIS[AIService\nllama-3.1-8b-instant]
        AIS -->|AIResponse| MVM
    end

    subgraph Safety & Connectors [Zero-Trust Execution]
        MVM -->|Save Task| UD[(UserDefaults\nCodable TodoTask)]
        MVM -->|Execute Intent| SPG[SafetyPolicyGate\nConfirmation & AuditLogger]
        SPG -->|Approved| AH[ActionHandler]
        AH --> CS[CalendarService / EventKit]
        AH --> MC[MailConnector / AppleScript]
        AH --> OC[ObsidianConnector / Bookmarks]
        AH --> AC[AppControlConnector / NSWorkspace]
        AH --> MCP[MCPBridge / JSON-RPC 2.0]
    end
```

---

## 📁 Repository File Report

### 1. Application Entry, Controllers & State Management
| File | Status | Description |
| :--- | :---: | :--- |
| [`App/OmniDeskApp.swift`](App/OmniDeskApp.swift) | **Active** | App entrypoint (`@main`), menu bar/island lifecycle, and clean `DynamicIslandPanelController.shared.stop()` termination cleanup. |
| [`Controllers/DynamicIslandPanelController.swift`](Controllers/DynamicIslandPanelController.swift) | **Active** | Notch/top-bezel `NSPanel` controller, `InteractiveIslandHostingView` (`NSTrackingArea`, `acceptsFirstMouse`), hover monitors, and `.collapsed` / `.hover` / `.pinned` sizing. |
| [`Controllers/MenuBarExtraController.swift`](Controllers/MenuBarExtraController.swift) | **Active** | macOS menu bar item, status controls, wake-word display, and session whitelist reset. |
| [`OmniDesk/Controllers/DashboardWindowController.swift`](OmniDesk/Controllers/DashboardWindowController.swift) | **Active** | Standalone Dashboard window controller synced with `ThemeManager.targetNSAppearance`. |
| [`OmniDesk/Controllers/SettingsWindowController.swift`](OmniDesk/Controllers/SettingsWindowController.swift) | **Active** | Standalone resizable Settings window controller (`456×540`) preserving Dark/Light appearance. |
| [`ViewModels/MainViewModel.swift`](ViewModels/MainViewModel.swift) | **Active** | `@MainActor` presentation state, `TodoTask` persistence, singleton callback protection, AI coordination, and `ActionHandler` dispatch. |

### 2. Voice Activation, Audio Pipeline & Speech
| File | Status | Description |
| :--- | :---: | :--- |
| [`OmniDesk/VoiceActivation/VoiceActivationEngine.swift`](OmniDesk/VoiceActivation/VoiceActivationEngine.swift) | **Active** | Coordinates wake word `"Nexus"`, command recording, STT finalization, error state transitions, and hands-free confirmation. |
| [`Services/VoiceService.swift`](Services/VoiceService.swift) | **Active** | Single-owner `AVAudioEngine`, `TapBridge` (`os_unfair_lock`), CoreAudio AEC/downsampling guards, and `SFSpeechRecognizer` `stopRecordingAndFinalize()`. |
| [`OmniDesk/VoiceActivation/WakeWordDetector.swift`](OmniDesk/VoiceActivation/WakeWordDetector.swift) | **Active** | Streaming wake-word detection engine. |
| [`OmniDesk/VoiceActivation/KeywordsConfig.swift`](OmniDesk/VoiceActivation/KeywordsConfig.swift) | **Active** | Wake-word keyword configuration (`"Nexus"` / `"Hey Nexus"`). |
| [`OmniDesk/VoiceActivation/AudioRingBuffer.swift`](OmniDesk/VoiceActivation/AudioRingBuffer.swift) | **Active** | Circular in-memory audio buffer for continuous pre-wake capture. |
| [`OmniDesk/VoiceActivation/CommandAudioAccumulator.swift`](OmniDesk/VoiceActivation/CommandAudioAccumulator.swift) | **Active** | Buffers spoken command audio frames for STT decoding. |
| [`OmniDesk/VoiceActivation/SpeechRecognitionEngineProtocol.swift`](OmniDesk/VoiceActivation/SpeechRecognitionEngineProtocol.swift) | **Active** | Protocol abstraction for Apple STT and WhisperKit engines. |
| [`OmniDesk/VoiceActivation/WhisperKitEngine.swift`](OmniDesk/VoiceActivation/WhisperKitEngine.swift) | **Active** | WhisperKit integration & readiness/mock transcript store. |
| [`OmniDesk/VoiceActivation/WhisperKitConfig.swift`](OmniDesk/VoiceActivation/WhisperKitConfig.swift) | **Active** | STT engine selection config (defaults to `.appleSystem`). |
| [`OmniDesk/VoiceActivation/WakeAcknowledgementPlayer.swift`](OmniDesk/VoiceActivation/WakeAcknowledgementPlayer.swift) | **Active** | Instant audio acknowledgement & TTS playback coordination. |
| [`OmniDesk/VoiceActivation/TTSVoiceConfig.swift`](OmniDesk/VoiceActivation/TTSVoiceConfig.swift) | **Active** | TTS and AEC default configuration (`isEchoCancellationEnabled = false` by default). |

### 3. UI Views & Design System
| File | Status | Description |
| :--- | :---: | :--- |
| [`Views/DynamicIslandContainerView.swift`](Views/DynamicIslandContainerView.swift) | **Active** | Bezier `DynamicIslandNotchShape`, Dark HUD frosted layout, waveform/status indicators, inline command `TextField`, and circular action buttons. |
| [`Views/DashboardView.swift`](Views/DashboardView.swift) | **Active** | Main dashboard view, status banners, shortcut legend, and `SettingsView` (`ScrollView` non-zero frame sizing). |
| [`Views/VoiceView.swift`](Views/VoiceView.swift) | **Active** | 15-bar RMS waveform visualizer, voice toggle via `VoiceActivationEngine.shared`, and error banner display. |
| [`Views/TaskListView.swift`](Views/TaskListView.swift) | **Active** | Task feed with quick-add field, completion toggles, hover delete, and date/time chips. |
| [`Views/ActionConfirmationModalView.swift`](Views/ActionConfirmationModalView.swift) | **Active** | Interactive zero-trust confirmation modal for `SafetyPolicyGate`. |
| [`Utilities/DesignTokens.swift`](Utilities/DesignTokens.swift) | **Active** | `AppTheme`, `ThemeManager`, `DynamicIslandPalette`, `VisualEffectBlur`, `Color.adaptive`, and spacing/surface tokens. |

### 4. Models, Services, Connectors & Safety
| File | Status | Description |
| :--- | :---: | :--- |
| [`Models/Task.swift`](Models/Task.swift) | **Active** | `TodoTask` (`Identifiable`, `Equatable`, `Codable`, `Sendable`). |
| [`Models/AIResponse.swift`](Models/AIResponse.swift) | **Active** | Structured `Codable` schema for Groq intent responses. |
| [`Services/AIService.swift`](Services/AIService.swift) | **Active** | Groq Cloud API client with `400`/`404` model fallback (`llama-3.1-8b-instant`). |
| [`ActionRouters/ActionHandler.swift`](ActionRouters/ActionHandler.swift) | **Active** | Routes classified intents through `SafetyPolicyGate` to desktop connectors. |
| [`ActionRouters/ConnectorProtocol.swift`](ActionRouters/ConnectorProtocol.swift) | **Active** | Shared protocol for desktop service connectors. |
| [`Services/CalendarService.swift`](Services/CalendarService.swift) | **Active** | Apple `EventKit` calendar read/write integration. |
| [`Services/MailConnector.swift`](Services/MailConnector.swift) | **Active** | Apple Mail automation via sanitized `NSAppleScript`. |
| [`Services/ObsidianConnector.swift`](Services/ObsidianConnector.swift) | **Active** | Security-scoped bookmark vault access for Obsidian notes. |
| [`Services/AppControlConnector.swift`](Services/AppControlConnector.swift) | **Active** | App launch/focus/control via `NSWorkspace`. |
| [`Services/GmailService.swift`](Services/GmailService.swift) | **Active** | Gmail integration service. |
| [`Services/MCP/MCPBridge.swift`](Services/MCP/MCPBridge.swift) | **Active** | Native Swift Model Context Protocol (JSON-RPC 2.0) bridge. |
| [`Services/Safety/SafetyPolicyGate.swift`](Services/Safety/SafetyPolicyGate.swift) | **Active** | Continuation-based confirmation gate for outbound/destructive actions. |
| [`Services/Safety/AuditLogger.swift`](Services/Safety/AuditLogger.swift) | **Active** | Structured action audit logging. |
| [`Utilities/GlobalHotKeyManager.swift`](Utilities/GlobalHotKeyManager.swift) | **Active** | Global `⌘⌥O` hotkey registration. |
| [`Utilities/LoginItemManager.swift`](Utilities/LoginItemManager.swift) | **Active** | Launch-at-login management. |
| [`Utilities/Permissions.swift`](Utilities/Permissions.swift) | **Active** | macOS TCC permission helpers (Microphone, Speech, Calendar, Automation). |

### 5. Tests
| File | Status | Description |
| :--- | :---: | :--- |
| [`OmniDeskTests/OmniDeskTests.swift`](OmniDeskTests/OmniDeskTests.swift) | **Active** | Core model, persistence, `AIService`, `AppTheme`, and `SafetyPolicyGate` unit tests. |
| [`OmniDeskTests/VoiceActivationTests.swift`](OmniDeskTests/VoiceActivationTests.swift) | **Active** | Wake-word detection, ring buffer, and voice activation state tests. |
| [`OmniDeskTests/WhisperKitSTTTests.swift`](OmniDeskTests/WhisperKitSTTTests.swift) | **Active** | STT fallback (`.appleSystem`), readiness checks, and mock transcript tests. |
| [`OmniDeskTests/LocalTTSEchoCancellationTests.swift`](OmniDeskTests/LocalTTSEchoCancellationTests.swift) | **Active** | TTS acknowledgement and echo-cancellation lock tests. |
| [`OmniDeskTests/AudioStabilityAndLifecycleTests.swift`](OmniDeskTests/AudioStabilityAndLifecycleTests.swift) | **Active** | CoreAudio `560541551` guards, notch alignment, hover promotion, Settings frame, and theme sync tests (**92 total passing tests, 0 failures** across `OmniDeskTests`). |
| [`OmniDeskUITests/OmniDeskUITests.swift`](OmniDeskUITests/OmniDeskUITests.swift) | **Active** | UI test harness (`XCTestCase` / `XCUIApplication`). |
| [`OmniDeskUITests/OmniDeskUITestsLaunchTests.swift`](OmniDeskUITests/OmniDeskUITestsLaunchTests.swift) | **Active** | UI launch verification tests. |

### 6. Antigravity Skills & Configuration
- **Skills**: [`.agents/skills/`](.agents/skills/) (`audio-stability-debugging`, `compact`, `eventkit-calendar`, `local-stt-whisperkit`, `local-tts-engine`, `macos-accessibility-automation`, `macos-applescript-bridge`, `macos-security-tcc`, `security-scoped-bookmarks`, `swift-mcp-engine`, `voice-task-pipeline`, `wake-word-detection`).
- **Secrets & Project**: [`Secrets.template.xcconfig`](Secrets.template.xcconfig), [`OmniDesk/Info.plist`](OmniDesk/Info.plist), [`OmniDesk/OmniDesk.entitlements`](OmniDesk/OmniDesk.entitlements), [`OmniDesk.xcodeproj/project.pbxproj`](OmniDesk.xcodeproj/project.pbxproj).

---

## ⚙️ Setup, Build & Test

### Prerequisites
- macOS 14.0 (Sonoma) or newer
- Xcode 15 or newer
- Groq Cloud API Key ([console.groq.com](https://console.groq.com))

### Installation
1. **Clone & configure secrets**:
   ```bash
   git clone https://github.com/Dhruvil05Patel/OmniDesk.git
   cd OmniDesk
   cp Secrets.template.xcconfig Secrets.xcconfig
   ```
   Set `GROQ_API_KEY = gsk_your_actual_groq_key_here` in `Secrets.xcconfig` and link it in Xcode under **Project → Info → Configurations**.

2. **Build from CLI**:
   ```bash
   xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' build
   ```

3. **Run Unit Test Suite (`92 passed, 0 failed`)**:
   ```bash
   xcodebuild test -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' -only-testing:OmniDeskTests
   ```

---

## ⌨️ Keyboard Shortcuts & Controls

| Shortcut / Trigger | Context | Action |
| :--- | :--- | :--- |
| **`⌘⌥O`** | Global | Toggle Dynamic Island / Voice Dictation |
| **Hover Top Notch** | Global | Pop out Dynamic Island (`120ms` in / `450ms` out) |
| **`"Nexus"` / `"Hey Nexus"`** | Wake Word Enabled | Trigger hands-free voice command capture |
| **`⌘D`** | Dynamic Island / App | Open Standalone Dashboard Window |
| **`⌘,`** | Anywhere | Open macOS Settings Window |
| **`Esc`** | Expanded / Recording | Stop Recording or Collapse Dynamic Island |
| **`↵` (Return)** | Island / Quick Add | Submit typed command or manual task |
| **`Space`** | Dashboard (Idle) | Start Voice Dictation |

---

## 🗺️ Roadmap

- [x] **Notch-Resident Dynamic Island**: Top-bezel/notch anchoring with smooth Bezier silhouette and hover pop-out.
- [x] **Voice Activation (Wake Word `"Nexus"`)**: Continuous ring-buffered wake-word detection and audio acknowledgement.
- [x] **Desktop Connectors & MCP**: `EventKit` Calendar, Apple Mail (`NSAppleScript`), Obsidian Bookmarks, `NSWorkspace` App Control, and `MCPBridge` (JSON-RPC 2.0).
- [x] **Zero-Trust Safety Gate**: Continuation-based confirmation modal & hands-free voice confirmation with `AuditLogger`.
- [x] **Menu Bar Daemon Mode**: Persistent menu bar extra with global `⌘⌥O` hotkey.
- [ ] **Local WhisperKit Model Bundling**: Bundle quantized Core ML / ANE Whisper weights for 100% offline multilingual decoding without requiring Apple STT fallback.
