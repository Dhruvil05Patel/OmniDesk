# OmniDesk 🎙️🖥️

> **Voice-Controlled Universal macOS Operating Layer**  
> A native Swift & SwiftUI desktop assistant living flush inside the macOS notch/top bezel to unify hands-free voice commands, multi-turn tool orchestration across 100% local models (`Ollama` + on-device `WhisperKit`), paid cloud APIs (`Groq`, `Anthropic`, `OpenAI`, `Gemini`), and headless `Claude Code CLI`, active screen/selection context, cursor-anywhere AI dictation & inline rewrites, Notch Live Activities (focus timer, media playback, meeting countdowns & fullscreen auto-hide), macOS system controls & multi-display Accessibility window tiling, Smart Clipboard History & Optional Notch File Shelf, Apple Shortcuts CLI & Finder File Automation, neural TTS voice feedback, calendar/mail/notes automation, and zero-trust action confirmation.

---

## 📌 Project Overview

**OmniDesk** is a native macOS assistant built around an ultra-slim notch-resident Dynamic Island UI with GPU-composited animations & WCAG 2.2 AA accessibility adaptation, continuous/on-demand voice capture (`Apple Speech` or SPM `Argmax WhisperKit` Core ML weights), human-sounding neural & Apple Premium TTS feedback, a multi-turn tool-calling agent routed through an AI Provider & Local Privacy Hub (`Ollama`, `LM Studio`, `Anthropic API`, `OpenAI`, `Google Gemini`, `Groq Cloud`, `Claude Code CLI`), active window/selection/OCR context awareness, cursor-anywhere AI dictation & inline selection rewrites, Notch Live Activities, macOS system controls & multi-display window tiling, encrypted clipboard history & drag-and-drop notch file shelf, Apple Shortcuts CLI & symlink-safe Finder automation, desktop connectors, and a zero-trust safety gate.

### 🚀 What's Implemented

1. **Notch-Resident Dynamic Island, Live Activities & Standalone Windows**:
   - **Flush Notch Anchoring & GPU-Composited Spring Morph** ([`DynamicIslandPanelController.swift`](Controllers/DynamicIslandPanelController.swift)): Lives at bezel level (`MainMenu + 3`) flush against `screen.frame.maxY` inside the hardware camera housing (`max(168, ceil(notchW + 4)) × ceil(notchH)`, fitting `183×32pt` on MacBook Air M3; `122pt` wide on non-notch displays) with symmetrical Live Activity wing clamping (`clampedWingWidth`), throttled `MainActor.assumeIsolated` hover tracking (`120ms` in / `450ms` out), single-step panel frame sizing paired with deferred `0.30s` collapse/height-shrink and `0.28s` wing-shrink finalizers, bidirectional height sizing (`InteractiveIslandHostingView.sizingOptions = []`), and fullscreen Space auto-hide (`FullscreenBehaviorMode`: `.autoHide`, `.suppressHoverOnly`, `.alwaysShow`) + summon override (`revealForUrgentPrompt()`).
   - **Notch Live Activities, Smooth Bezier Silhouette & Agent UI** ([`DynamicIslandContainerView.swift`](Views/DynamicIslandContainerView.swift)): Uses `DynamicIslandNotchShape` (`Shape` / `InsettableShape`), pure-GPU dark gradient surface with specular inner hairline (`reduceTransparency` fallback, decoupled unanimated `HeaderHeightPreferenceKey` + `targetTotalHeight` sizing), collapsed symmetrical Live Activity notch wings (`FocusTimer`, `MediaPlayback`, `UpcomingMeeting`), expanded `liveActivityStrip` (`25m` Focus shortcut, timer pause/resume/`+5m`/stop, HID media controls, imminent meeting countdown & `https://` join link), `contextControlsBar` (`Context: <App>`, `OCR`, `Dictate` `⌥⇧D`), shared `AgentToolTraceStrip` badges, scrollable selectable reply card (**New Chat `⌘K`**), and `.allowsHitTesting(controller.isExpanded)` removal guard.
   - **Focus Timer, Media Monitor, Calendar Countdown & Fullscreen Space Monitor** (`OmniDesk/LiveActivities/`): Wall-clock countdowns ([`FocusTimerManager.swift`](OmniDesk/LiveActivities/FocusTimerManager.swift)), passive Apple Music/Spotify `DistributedNotificationCenter` + debounced CoreAudio output monitor excluding OmniDesk TTS + HID media keys ([`MediaPlaybackMonitor.swift`](OmniDesk/LiveActivities/MediaPlaybackMonitor.swift)), EventKit upcoming meeting monitor ([`CalendarCountdownMonitor.swift`](OmniDesk/LiveActivities/CalendarCountdownMonitor.swift)), multi-signal fullscreen detector ([`FullscreenSpaceMonitor.swift`](OmniDesk/LiveActivities/FullscreenSpaceMonitor.swift)), and [`LiveActivitiesConnector.swift`](OmniDesk/LiveActivities/LiveActivitiesConnector.swift).
   - **Dedicated Windows & Menu Bar**: [`DashboardWindowController.swift`](OmniDesk/Controllers/DashboardWindowController.swift) (`⌘D`), [`SettingsWindowController.swift`](OmniDesk/Controllers/SettingsWindowController.swift) (`⌘,`), and [`MenuBarExtraController.swift`](Controllers/MenuBarExtraController.swift).

2. **Multi-Turn Tool-Calling Agent & Connected AI Provider Hub (`AgentOrchestrator` + `OmniDesk/LLM/`)**:
   - **Scoped & Compact ReAct Loop** ([`AgentOrchestrator.swift`](OmniDesk/Agent/AgentOrchestrator.swift), [`AgentModels.swift`](OmniDesk/Agent/AgentModels.swift), [`ActionHandler.swift`](ActionRouters/ActionHandler.swift)): Routes seamlessly through `AIProviderRouter.shared` across all registered providers, selects relevant connectors using compact OpenAI tool schemas (`toGroqToolDictionary(compact: true)`), enforces leading `.user` turn invariants during history trimming, avoids silent cloud fallbacks when local/non-Groq providers fail, and wraps `<tool_result>` / `<untrusted_content>` tags against prompt injection.
   - **100% Local AI Mode (`Ollama` / `LM Studio`) & Privacy Routing** ([`AIProviderManager.swift`](OmniDesk/LLM/AIProviderManager.swift), [`OllamaDiscoveryService.swift`](OmniDesk/LLM/OllamaDiscoveryService.swift), [`OpenAICompatibleToolTransport.swift`](OmniDesk/LLM/OpenAICompatibleToolTransport.swift)): Discovers installed local models (`GET /api/tags`, `GET /v1/models`) and pulls models on demand (`POST /api/pull`), supports `<tool_call>` JSON fallback parsing for small local models, enforces loopback-only endpoints (`localhost`, `127.0.0.1`, `::1`) + offline TTS (`Apple Natural`) + offline STT (`WhisperKit` / `requiresOnDeviceRecognition`) under `100% Offline Local-Only Mode`, and offers opt-in local routing for sensitive Mail/Obsidian/Clipboard/Finder requests.
   - **Paid Cloud APIs & ToS-Compliant Headless Claude Code CLI** ([`ProviderKeychainStore.swift`](OmniDesk/LLM/ProviderKeychainStore.swift), [`AnthropicMessagesTransport.swift`](OmniDesk/LLM/AnthropicMessagesTransport.swift), [`ClaudeCodeCLITransport.swift`](OmniDesk/LLM/ClaudeCodeCLITransport.swift)): Connects **Anthropic Messages API** (`x-api-key`, `anthropic-version: 2023-06-01`, `input_schema`, `tool_use`/`tool_result` with strict role alternation), **OpenAI API**, **Google Gemini API** (OpenAI-compat endpoint), **Groq Cloud** (`400`/`404`/`429` model rotation in [`AIService.swift`](Services/AIService.swift)), and **Custom OpenAI** servers using macOS Keychain storage (`kSecUseDataProtectionKeychain` + `-34018` fallback). Spawns user-installed `claude` CLI in `--tools "" --strict-mcp-config --disable-slash-commands --no-session-persistence --output-format json` print mode so all desktop tools still execute through OmniDesk's `SafetyPolicyGate` without scraping consumer OAuth credentials.
   - **On-Demand `WhisperKit` (`1.1.1`) Core ML Speech Recognition** ([`ArgmaxWhisperBridge.swift`](OmniDesk/VoiceActivation/ArgmaxWhisperBridge.swift), [`WhisperKitEngine.swift`](OmniDesk/VoiceActivation/WhisperKitEngine.swift), [`WhisperKitConfig.swift`](OmniDesk/VoiceActivation/WhisperKitConfig.swift)): Integrates Argmax `WhisperKit` via SPM with on-demand `Tiny`/`Base`/`Small` downloads cached under `~/Library/Application Support/OmniDesk/Models/WhisperKit/`, single-flight ANE preparation, and complete `AudioEncoder.mlmodelc` + `TextDecoder.mlmodelc` cache verification.

3. **Active Screen, Window & Selected-Text Context (`ScreenContextConnector`)**:
   - **External Focus Tracking** ([`ActiveAppTracker.swift`](OmniDesk/Context/ActiveAppTracker.swift)): Tracks the last non-OmniDesk frontmost application via `NSWorkspace.didActivateApplicationNotification` (with CoreGraphics `topVisibleExternalWindowSnapshot` z-order fallback at launch and before querying) so hovering or clicking the Dynamic Island never loses your target Xcode/Browser/Terminal/Mail window.
   - **Tier 1 Accessibility & Browser URL Context** ([`ScreenContextConnector.swift`](OmniDesk/Context/ScreenContextConnector.swift)): Exposes `screen_get_active_context` and `screen_get_selected_text` reading focused window titles, `kAXSelectedTextAttribute` (with Chromium/Electron `AXManualAccessibility` opt-in for Chrome, VS Code, Slack, Arc, Brave), and active browser URLs (`Safari`, `Chrome`, `Arc`, `Brave`).
   - **Tier 2 On-Demand Vision OCR**: Exposes `screen_ocr_active_window` via macOS 14+ `ScreenCaptureKit` (`SCScreenshotManager.captureImage`) and off-main-thread Apple `Vision` (`VNRecognizeTextRequest`), capped at `2500` chars with zero continuous background recording.

4. **Cursor-Anywhere AI Dictation & Inline Selection Rewrite (`TextInjectionConnector`)**:
   - **Dual-Path System Text Injector** ([`TextInjectionConnector.swift`](OmniDesk/TextInjection/TextInjectionConnector.swift), [`TextInjectionModels.swift`](OmniDesk/TextInjection/TextInjectionModels.swift)): Injects cleaned speech (`text_insert_at_cursor`) or rewritten text (`text_replace_selection`) into native Cocoa or Chromium/Electron apps via `kAXSelectedTextAttribute` when settable, falling back cleanly to multi-UTI `NSPasteboard` snapshotting + `CGEvent` `Cmd+V` synthesis with a non-clobbering clipboard `changeCount` restore guard and `CGPreflightPostEventAccess()` verification.
   - **Disfluency Cleanup & Prompt-Safe Rewrites** ([`DictationTransformService.swift`](OmniDesk/TextInjection/DictationTransformService.swift)): Strips spoken filler words (`"um"`, `"uh"`), fixes punctuation/capitalization, resolves spoken self-corrections (`cleanDictation`), and rewrites highlighted text wrapped inside `<untrusted_content type="selected_text">` (`rewriteSelectedText`).
   - **Instant Hotkeys & Safety Separation** ([`MainViewModel.swift`](ViewModels/MainViewModel.swift), [`SafetyPolicyGate.swift`](Services/Safety/SafetyPolicyGate.swift)): Dedicated `⌥⇧D` cursor-dictation toggle (`VoiceInputCaptureMode.cursorDictation`, auto-approved by default and configurable in Settings) and `⌥⇧R` inline selection rewrite (always confirmed through `SafetyPolicyGate` unless session-whitelisted).

5. **Wake Word, Audio Stability, Speech-to-Text & Human-Sounding TTS**:
   - **Custom Wake Word (`"Nexus"` / `"Hey Nexus"`)** ([`KeywordsConfig.swift`](OmniDesk/VoiceActivation/KeywordsConfig.swift), [`WakeWordDetector.swift`](OmniDesk/VoiceActivation/WakeWordDetector.swift), [`AudioRingBuffer.swift`](OmniDesk/VoiceActivation/AudioRingBuffer.swift)): Continuous in-memory ring buffering with zero-allocation in-place `rawRMS` / `currentRMS` pre-gating (`200ms` overlapping window, `3.0s` activation cooldown) and instant audio acknowledgement ([`WakeAcknowledgementPlayer.swift`](OmniDesk/VoiceActivation/WakeAcknowledgementPlayer.swift)).
   - **Human Neural & Apple Premium TTS** ([`GroqOrpheusTTSService.swift`](OmniDesk/VoiceActivation/GroqOrpheusTTSService.swift), [`TTSVoiceConfig.swift`](OmniDesk/VoiceActivation/TTSVoiceConfig.swift), [`WakeAcknowledgementPlayer.swift`](OmniDesk/VoiceActivation/WakeAcknowledgementPlayer.swift)): Supports `TTSProviderMode` (`Auto`, `Groq Orpheus (Cloud HD)` using `canopylabs/orpheus-v1-english` with personas `troy`/`diana`/`hannah`/`autumn`/`austin`/`daniel`, and `Apple System Voice (Offline)`), auto-ranks Apple `.premium` / `.enhanced` / `com.apple.siri.natural.*` voices (`selectBestLocalVoice`, `bestLocalNaturalVoice()`), filters legacy robotic novelty voices (`isRoboticNoveltyVoice`), and falls back offline or when Orpheus terms acceptance is required (`orpheusTermsRequired`).
   - **Single-Owner CoreAudio Topology** ([`VoiceService.swift`](Services/VoiceService.swift), [`VoiceActivationEngine.swift`](OmniDesk/VoiceActivation/VoiceActivationEngine.swift)): Eliminates `VoiceProcessingIO` (`560541551`) and `-10877` faults via `os_unfair_lock`-guarded `TapBridge` with reusable `resampleScratch` buffer (`CommandAudioAccumulator.resample(into:)`), injected `attachWakeRingBuffer`, `audioEngine.stop()`-before-`removeTap` teardown ordering, `isMixerConnectedForAEC` checks, stopped-engine AEC toggling, wall-clock silence detection, `DispatchQueue.main.async` delegate hops, and `SFSpeechRecognizer` `stopRecordingAndFinalize()` (plus [`WhisperKitEngine.swift`](OmniDesk/VoiceActivation/WhisperKitEngine.swift) / [`WhisperKitConfig.swift`](OmniDesk/VoiceActivation/WhisperKitConfig.swift)).

6. **macOS System Controls & Multi-Display Accessibility Window Tiling (`OmniDesk/SystemControl/`)**:
   - **Native System Controls** ([`SystemControlConnector.swift`](OmniDesk/SystemControl/SystemControlConnector.swift), [`SystemAudioHALManager.swift`](OmniDesk/SystemControl/SystemAudioHALManager.swift), [`SystemControlModels.swift`](OmniDesk/SystemControl/SystemControlModels.swift)): Exposes `com.omnidesk.system` (`system_get_status`, `system_set_appearance`, `system_audio_control`, `system_display_brightness`, `system_power_and_connectivity`) with off-`@MainActor` execution, CoreAudio HAL volume/mute/output switching, HID brightness stepping, `networksetup` Wi-Fi inspection/toggling, non-crashing `system_profiler` Bluetooth inspection, `/usr/bin/shortcuts` Focus execution (with `x-apple.systempreferences:` fallback), and zero-trust confirmation for Lock Screen (`⌃⌘Q`), Display/Mac Sleep (`pmset displaysleepnow` / System Events), and connectivity changes.
   - **Accessibility Window Tiling** ([`WindowManagementConnector.swift`](OmniDesk/SystemControl/WindowManagementConnector.swift), [`SystemWindowTiler.swift`](OmniDesk/SystemControl/SystemWindowTiler.swift), [`WindowTilingModels.swift`](OmniDesk/SystemControl/WindowTilingModels.swift)): Exposes `com.omnidesk.windows` (`window_list_windows`, `window_arrange`) supporting 17 Rectangle/Raycast-style layouts (halves, quadrants, thirds, maximize, center, next/previous display, and 1-level exact + PID-fallback undo), configurable `0...24pt` snap gaps, AppKit-to-AX multi-display coordinate translation (`WindowTilingGeometry`), temporary `AXEnhancedUserInterface` suppression (skipped under VoiceOver), and 3-step `Size -> Position -> Size` clamping.

7. **Smart Clipboard History & Optional Notch File Shelf (`OmniDesk/ClipboardShelf/`)**:
   - **Privacy-First Encrypted Clipboard History** ([`ClipboardHistoryManager.swift`](OmniDesk/ClipboardShelf/ClipboardHistoryManager.swift), [`ClipboardEncryptionStore.swift`](OmniDesk/ClipboardShelf/ClipboardEncryptionStore.swift), [`ClipboardConnector.swift`](OmniDesk/ClipboardShelf/ClipboardConnector.swift)): Tolerant `0.75s` `NSPasteboard.general.changeCount` observer skipping `org.nspasteboard.{ConcealedType,TransientType,AutoGeneratedType}`, password managers, and F3 [`TextInjectionConnector.swift`](OmniDesk/TextInjection/TextInjectionConnector.swift) transient swaps; SHA-256 deduplication preserving pins; `CryptoKit` `AES.GCM` encrypted persistence (`clipboard_history.enc`) with Keychain key + `ClipboardPersistenceLoadGuard`; global **`⌥⇧V`** hotkey; AI transforms (`Clean`, `Summarize`, `Fix Grammar`, `Bullet Points`, `Format JSON`); and `clipboard_search` / `clipboard_manage` tools.
   - **Non-Activating Notch Drop Shelf** ([`NotchShelfManager.swift`](OmniDesk/ClipboardShelf/NotchShelfManager.swift), [`NotchShelfConnector.swift`](OmniDesk/ClipboardShelf/NotchShelfConnector.swift), [`NotchClipboardAndShelfViews.swift`](Views/NotchClipboardAndShelfViews.swift)): Unified AppKit `NSDraggingDestination` (including `NSFilePromiseReceiver`) auto-expanding on notch drag while honoring `FullscreenBehaviorMode`; `NSDraggingSource` single & batch `"Drag All"` drag-out without stealing focus; temporary cache materialization for dropped URLs/text/images; and `shelf_list` / `shelf_manage` tools.

8. **Apple Shortcuts CLI & Hazel-Style Finder File Automation (`OmniDesk/Automation/`)**:
   - **Timeout-Guarded Apple Shortcuts Bridge** ([`ShortcutsConnector.swift`](OmniDesk/Automation/ShortcutsConnector.swift), [`SystemTimeoutCommandRunner.swift`](OmniDesk/Automation/SystemTimeoutCommandRunner.swift)): Lists folders/identifiers (`shortcuts list --folders --show-identifiers`) and runs `/usr/bin/shortcuts` cleanly without shell interpolation using isolated `0o700`/`0o600` temp workspaces (`-i`/`-o`/`--output-type`), `-`-flag injection guards, forbidden `input_paths` blocks, non-blocking `DispatchSource` `O_NONBLOCK` pipe draining (`256 KB` cap), configurable execution timeouts (`15–60s` with `SIGTERM`/`SIGKILL` watchdog), and mandatory `.destructiveOrOutbound` confirmation.
   - **Symlink-Safe Finder & Spotlight Automation** ([`FinderFileService.swift`](OmniDesk/Automation/FinderFileService.swift), [`FinderFileConnector.swift`](OmniDesk/Automation/FinderFileConnector.swift)): Enforces left-to-right `canonicalizeURL` + APFS case-sensitivity validation over `~/Downloads`, `~/Desktop`, `~/Documents` and Security-Scoped custom folders (`SecurityScopedBookmarkTracker`), `/usr/bin/mdfind` + `FileManager` fallback search, dry-run `preview_organize` (`by_type`, `by_extension`, `by_year_month`), collision-safe `organize_directory`/`move_files`/`batch_rename`/`create_folder`/`reveal_in_finder`, and symlink-safe reversible `trash_files` (`FileManager.trashItem`, zero `removeItem`), backed by `Info.plist` folder privacy strings.

9. **Desktop Connectors, MCP & Zero-Trust Safety Gate**:
   - **Registered Connectors (`14`)** ([`ActionHandler.swift`](ActionRouters/ActionHandler.swift), [`ConnectorProtocol.swift`](ActionRouters/ConnectorProtocol.swift)):
     - [`TaskConnector.swift`](OmniDesk/Agent/TaskConnector.swift) (`tasks_list`, `tasks_create`, `tasks_complete`, `tasks_clear_all`)
     - [`ScreenContextConnector.swift`](OmniDesk/Context/ScreenContextConnector.swift) (`screen_get_active_context`, `screen_get_selected_text`, `screen_ocr_active_window`)
     - [`TextInjectionConnector.swift`](OmniDesk/TextInjection/TextInjectionConnector.swift) (`text_insert_at_cursor`, `text_replace_selection`)
     - [`LiveActivitiesConnector.swift`](OmniDesk/LiveActivities/LiveActivitiesConnector.swift) (`live_activity_status`, `live_activity_timer_start`, `live_activity_timer_control`, `live_activity_media_control`)
     - [`SystemControlConnector.swift`](OmniDesk/SystemControl/SystemControlConnector.swift) (`system_get_status`, `system_set_appearance`, `system_audio_control`, `system_display_brightness`, `system_power_and_connectivity`)
     - [`WindowManagementConnector.swift`](OmniDesk/SystemControl/WindowManagementConnector.swift) (`window_list_windows`, `window_arrange`)
     - [`ClipboardConnector.swift`](OmniDesk/ClipboardShelf/ClipboardConnector.swift) (`clipboard_search`, `clipboard_manage`)
     - [`NotchShelfConnector.swift`](OmniDesk/ClipboardShelf/NotchShelfConnector.swift) (`shelf_list`, `shelf_manage`)
     - [`ShortcutsConnector.swift`](OmniDesk/Automation/ShortcutsConnector.swift) (`shortcuts_list`, `shortcuts_run`)
     - [`FinderFileConnector.swift`](OmniDesk/Automation/FinderFileConnector.swift) (`finder_search_and_inspect`, `finder_organize_or_move`, `finder_trash_files`)
     - [`CalendarService.swift`](Services/CalendarService.swift) (`EventKit` events, free/busy slots, reminders)
     - [`MailConnector.swift`](Services/MailConnector.swift) (`NSAppleScript` Mail search, read, draft, send)
     - [`ObsidianConnector.swift`](Services/ObsidianConnector.swift) (Security-Scoped Bookmarks Markdown vault access)
     - [`AppControlConnector.swift`](Services/AppControlConnector.swift) (`NSWorkspace` & `AXUIElement` UI inspection/actions)
     - [`MCPBridge.swift`](Services/MCP/MCPBridge.swift) (JSON-RPC 2.0 Model Context Protocol bridge exposing all tools)
   - **Zero-Trust Safety & Auditing** ([`SafetyPolicyGate.swift`](Services/Safety/SafetyPolicyGate.swift), [`AuditLogger.swift`](Services/Safety/AuditLogger.swift), [`ActionConfirmationModalView.swift`](Views/ActionConfirmationModalView.swift)): Suspends reversible/destructive operations for UI or hands-free voice approval, separates fast cursor insertion (`autoApproveCursorDictation`), Live Activity voice actions (`autoApproveLiveActivityTools`), and reversible system/window controls (`autoApproveSystemAndWindowControls`) from gated selection rewrites (`text_replace_selection`) and strictly confirmed power/connectivity actions (`system_power_and_connectivity`), propagates user-edited arguments (`evaluatePolicyWithDecision`), and writes SHA-256 hashed records to `audit.jsonl`.

10. **Adaptive Theming, WCAG 2.2 AA Accessibility & System Utilities**:
   - [`DesignTokens.swift`](Utilities/DesignTokens.swift): `AppTheme` (`System`, `Dark`, `Light`), adaptive Light/Dark WCAG 2.2 AA semantic tokens (`omniAccent`, `omniEmerald`, `omniAmber`, `omniRed`, `omniTextMuted`, `omniDestructiveFill`), `DynamicIslandPalette`, `VisualEffectBlur`, `OmniTactileButtonStyle` (hover, spring scale, keyboard focus ring), `accessibilityReduceTransparency` / `accessibilityReduceMotion` / high-contrast support, and `ThemeManager.targetNSAppearance` sync.
   - [`GlobalHotKeyManager.swift`](Utilities/GlobalHotKeyManager.swift) (`⌥Space`, `⌘⌥O`, `⌥⇧M`, `⌥⇧D`, `⌥⇧R`) & [`LoginItemManager.swift`](Utilities/LoginItemManager.swift).

---

## 🏗️ Architecture & Data Flow

```mermaid
flowchart TD
    User(["🗣️ Voice / ⌘⌥O / ⌥⇧D / ⌥⇧R / Hover Notch"]) -->|Wake Word 'Nexus' or Hotkey| VAE["VoiceActivationEngine\nAudioRingBuffer + WakeWordDetector"]
    VAE -->|Single-Owner Tap| VS["VoiceService\nAVAudioEngine + SFSpeechRecognizer"]
    AAT["ActiveAppTracker\nLast External App + Window Z-Order"] --> MVM["MainViewModel\nReply + Dictation + Tool Trace + Tasks"]
    VS -->|Transcript & RMS| DI["DynamicIslandContainerView\nLive Activities + Context Chips + DashboardView"]
    LA["FocusTimer, MediaPlayback,\nCalendarCountdown & FullscreenMonitor"] --> DI
    LA --> MVM
    DI -->|Prompt, Cursor Dictation or Rewrite| MVM
    MVM -->|Spoken Feedback| TTS["WakeAcknowledgementPlayer\nGroq Orpheus HD / Apple Natural TTS"]

    subgraph Agent Pipeline [Multi-Turn Orchestrator]
        MVM -->|Sanitized <untrusted_content>| AO["AgentOrchestrator\n5-Step Bounded Loop"]
        AO <-->|Scoped Tools + tool_calls| AIS["GroqToolTransport\nqwen3.8-27b / gpt-oss Cooldown Rotation"]
    end

    subgraph Safety & Connectors [Zero-Trust Execution]
        AO -->|Dispatch Tool| SPG["SafetyPolicyGate\nEdited Args + Voice Approval + AuditLogger"]
        MVM -->|Dictation / Rewrite Dispatch| SPG
        SPG -->|Approved| AH["ActionHandler & MCPBridge"]
        AH --> TC["TaskConnector / Local Tasks"]
        AH --> SC["ScreenContextConnector / AX + Vision OCR"]
        AH --> TIC["TextInjectionConnector / AX + Cmd+V"]
        AH --> LAC["LiveActivitiesConnector / Timer + Media"]
        AH --> SYSC["SystemControlConnector / CoreAudio + HID"]
        AH --> WMC["WindowManagementConnector / AX Tiling"]
        AH --> CBC["ClipboardConnector / AES-GCM History"]
        AH --> NSC["NotchShelfConnector / Drag-Drop Shelf"]
        AH --> SHC["ShortcutsConnector / /usr/bin/shortcuts"]
        AH --> FFC["FinderFileConnector / Root-Jail + mdfind + Trash"]
        AH --> CS["CalendarService / EventKit"]
        AH --> MC["MailConnector / AppleScript"]
        AH --> OC["ObsidianConnector / Bookmarks"]
        AH --> AC["AppControlConnector / NSWorkspace"]
    end
```

---

## 📁 Repository File Report

### 1. Application Entry, Controllers & State Management
| File | Status | Description |
| :--- | :---: | :--- |
| [`App/OmniDeskApp.swift`](App/OmniDeskApp.swift) | **Active** | App entrypoint (`@main`), menu bar/island/hotkeys (`⌥Space`, `⌘⌥O`, `⌥⇧M`, `⌥⇧D`, `⌥⇧R`) startup, and termination cleanup. |
| [`Controllers/DynamicIslandPanelController.swift`](Controllers/DynamicIslandPanelController.swift) | **Active** | Flush notch `NSPanel` controller (`183×32pt` on M3 notch; GPU single-step resize + deferred `0.30s`/`0.28s` finalize; symmetrical Live Activity wings; fullscreen Space auto-hide; throttled hover tracking). |
| [`Controllers/MenuBarExtraController.swift`](Controllers/MenuBarExtraController.swift) | **Active** | macOS menu bar item, wake-word display, and session whitelist reset. |
| [`OmniDesk/Controllers/DashboardWindowController.swift`](OmniDesk/Controllers/DashboardWindowController.swift) | **Active** | Standalone Dashboard window controller synced with `ThemeManager.targetNSAppearance`. |
| [`OmniDesk/Controllers/SettingsWindowController.swift`](OmniDesk/Controllers/SettingsWindowController.swift) | **Active** | Standalone resizable Settings window controller (`456×540`) preserving Dark/Light appearance. |
| [`ViewModels/MainViewModel.swift`](ViewModels/MainViewModel.swift) | **Active** | `@MainActor` coordinator managing `TodoTask` persistence, `AgentOrchestrator` session/replies/traces, Screen Context toggles/permissions, `VoiceInputCaptureMode` cursor dictation & inline rewrites, Live Activity wings/timers/media/fullscreen bindings, `SafetyPolicyGate` approval, and TTS feedback/preview. |

### 2. Multi-Turn Agent, Screen Context, Dictation, Live Activities, System Controls, Clipboard/Shelf & Automation (`OmniDesk/Agent/`, `OmniDesk/Context/`, `OmniDesk/TextInjection/`, `OmniDesk/LiveActivities/`, `OmniDesk/SystemControl/`, `OmniDesk/ClipboardShelf/`, `OmniDesk/Automation/`)
| File | Status | Description |
| :--- | :---: | :--- |
| [`OmniDesk/Agent/AgentModels.swift`](OmniDesk/Agent/AgentModels.swift) | **Active** | `Sendable` conversation turns, tool calls, `AgentToolTraceStep`, `AgentExecutionResult`, and `LLMToolTransportProtocol`. |
| [`OmniDesk/Agent/AgentOrchestrator.swift`](OmniDesk/Agent/AgentOrchestrator.swift) | **Active** | Bounded 5-step tool-calling loop, prompt-scoped tool payload selection, `300s` idle TTL, balanced multi-tool output truncation, `<tool_result>` / `<untrusted_content>` escaping, and offline fallback. |
| [`OmniDesk/Agent/TaskConnector.swift`](OmniDesk/Agent/TaskConnector.swift) | **Active** | `com.omnidesk.tasks` connector (`tasks_list`, `tasks_create`, `tasks_complete`, `tasks_clear_all`). |
| [`OmniDesk/Context/ScreenContextModels.swift`](OmniDesk/Context/ScreenContextModels.swift) | **Active** | `ActiveAppSnapshot`, `ActiveAppContext`, and protocol abstractions (`AccessibilitySelectionProviding`, `BrowserURLProviding`, `WindowOCRProviding`). |
| [`OmniDesk/Context/ActiveAppTracker.swift`](OmniDesk/Context/ActiveAppTracker.swift) | **Active** | Observes `NSWorkspace.didActivateApplicationNotification` while ignoring OmniDesk itself, with CoreGraphics `topVisibleExternalWindowSnapshot` z-order fallback. |
| [`OmniDesk/Context/ScreenContextConnector.swift`](OmniDesk/Context/ScreenContextConnector.swift) | **Active** | `com.omnidesk.screen` (`screen_get_active_context`, `screen_get_selected_text`, `screen_ocr_active_window` via `ScreenCaptureKit` + `Vision`). |
| [`OmniDesk/TextInjection/TextInjectionModels.swift`](OmniDesk/TextInjection/TextInjectionModels.swift) | **Active** | `TextInjectionMethod` (`.accessibilityDirect` / `.pasteboardCmdV`), `TextInjectionResult`, and `TextInjectionProviding`. |
| [`OmniDesk/TextInjection/TextInjectionConnector.swift`](OmniDesk/TextInjection/TextInjectionConnector.swift) | **Active** | `com.omnidesk.text` (`text_insert_at_cursor`, `text_replace_selection`) and `SystemTextInjector` (`kAXSelectedTextAttribute` + multi-UTI pasteboard snapshot/restore + `CGEvent` `Cmd+V` + `CGPreflightPostEventAccess()`). |
| [`OmniDesk/TextInjection/DictationTransformService.swift`](OmniDesk/TextInjection/DictationTransformService.swift) | **Active** | Filler-word cleanup/self-correction resolution (`cleanDictation`) and `<untrusted_content>`-wrapped selection rewriting (`rewriteSelectedText`). |
| [`OmniDesk/LiveActivities/LiveActivityModels.swift`](OmniDesk/LiveActivities/LiveActivityModels.swift) | **Active** | `Sendable` Live Activity snapshots (`FocusTimerSnapshot`, `NowPlayingSnapshot`, `UpcomingMeetingSnapshot`, `FullscreenBehaviorMode`) and test-isolation protocols. |
| [`OmniDesk/LiveActivities/FocusTimerManager.swift`](OmniDesk/LiveActivities/FocusTimerManager.swift) | **Active** | Wall-clock focus/Pomodoro countdown timer with 1Hz running ticks, pause/resume/`+5m`/stop, completion chime, and spoken alert hook. |
| [`OmniDesk/LiveActivities/MediaPlaybackMonitor.swift`](OmniDesk/LiveActivities/MediaPlaybackMonitor.swift) | **Active** | Passive Music/Spotify distributed notifications, debounced CoreAudio output monitor excluding OmniDesk TTS, HID media keys, and explicit metadata sync. |
| [`OmniDesk/LiveActivities/CalendarCountdownMonitor.swift`](OmniDesk/LiveActivities/CalendarCountdownMonitor.swift) | **Active** | Read-only EventKit upcoming meeting countdown (`EKEventStoreChanged`) with `https://` meeting URL filtering. |
| [`OmniDesk/LiveActivities/FullscreenSpaceMonitor.swift`](OmniDesk/LiveActivities/FullscreenSpaceMonitor.swift) | **Active** | Multi-signal notch-aware fullscreen Space detector (`NSApplication.PresentationOptions`, `AXFullScreen`, `CGWindowListCopyWindowInfo`) with `0.35s` debounce. |
| [`OmniDesk/LiveActivities/LiveActivitiesConnector.swift`](OmniDesk/LiveActivities/LiveActivitiesConnector.swift) | **Active** | `com.omnidesk.live_activities` connector (`live_activity_status`, `live_activity_timer_start`, `live_activity_timer_control`, `live_activity_media_control`). |
| [`OmniDesk/SystemControl/SystemControlModels.swift`](OmniDesk/SystemControl/SystemControlModels.swift) | **Active** | `Sendable` system status/audio device snapshots and protocol abstractions (`SystemAudioControlling`, `SystemCommandRunning`, `HIDKeyPosting`). |
| [`OmniDesk/SystemControl/SystemAudioHALManager.swift`](OmniDesk/SystemControl/SystemAudioHALManager.swift) | **Active** | CoreAudio HAL volume/mute/output switcher (`VirtualMainVolume` + channel fallback, `matchOutputDevice`), subprocess runner, and off-main HID brightness stepping. |
| [`OmniDesk/SystemControl/SystemControlConnector.swift`](OmniDesk/SystemControl/SystemControlConnector.swift) | **Active** | `com.omnidesk.system` (`system_get_status`, `system_set_appearance`, `system_audio_control`, `system_display_brightness`, `system_power_and_connectivity`). |
| [`OmniDesk/SystemControl/WindowTilingModels.swift`](OmniDesk/SystemControl/WindowTilingModels.swift) | **Active** | 17 `WindowTileLayout` presets, multi-display `ScreenFrameDescriptor`, `WindowTilingProviding`, and pure `WindowTilingGeometry` (`0...24pt` gap clamping, AppKit↔AX flips). |
| [`OmniDesk/SystemControl/SystemWindowTiler.swift`](OmniDesk/SystemControl/SystemWindowTiler.swift) | **Active** | `AXUIElement` window tiler with `ActiveAppTracker` fallback, `AXEnhancedUserInterface` suppression (skipped under VoiceOver), `Size -> Position -> Size` clamping, and 1-level undo. |
| [`OmniDesk/SystemControl/WindowManagementConnector.swift`](OmniDesk/SystemControl/WindowManagementConnector.swift) | **Active** | `com.omnidesk.windows` connector (`window_list_windows`, `window_arrange`) dispatching `AXUIElement` IPC off `@MainActor`. |
| [`OmniDesk/ClipboardShelf/ClipboardShelfModels.swift`](OmniDesk/ClipboardShelf/ClipboardShelfModels.swift) | **Active** | `Sendable` clipboard/shelf models (`DynamicIslandTab`, `ClipboardHistoryEntry`, `NotchShelfItem`) and mockable protocols (`PasteboardObserving`, `ClipboardPersistenceProviding`, `ClipboardTextTransforming`). |
| [`OmniDesk/ClipboardShelf/ClipboardEncryptionStore.swift`](OmniDesk/ClipboardShelf/ClipboardEncryptionStore.swift) | **Active** | `SystemPasteboardObserver`, `SystemClipboardTextTransformer`, and `CryptoKit` `AES.GCM` Keychain-backed store (`clipboard_history.enc`). |
| [`OmniDesk/ClipboardShelf/ClipboardHistoryManager.swift`](OmniDesk/ClipboardShelf/ClipboardHistoryManager.swift) | **Active** | `0.75s` `changeCount` observer, `nspasteboard.org` privacy filters, F3 internal suppression, SHA-256 deduplication, and `ClipboardPersistenceLoadGuard`. |
| [`OmniDesk/ClipboardShelf/NotchShelfManager.swift`](OmniDesk/ClipboardShelf/NotchShelfManager.swift) | **Active** | Reference-only Finder file staging, temp `.webloc`/`.txt`/`.png` materialization, and managed cache cleanup. |
| [`OmniDesk/ClipboardShelf/ClipboardConnector.swift`](OmniDesk/ClipboardShelf/ClipboardConnector.swift) | **Active** | `com.omnidesk.clipboard` (`clipboard_search`, `clipboard_manage`). |
| [`OmniDesk/ClipboardShelf/NotchShelfConnector.swift`](OmniDesk/ClipboardShelf/NotchShelfConnector.swift) | **Active** | `com.omnidesk.shelf` (`shelf_list`, `shelf_manage`). |
| [`OmniDesk/Automation/AutomationModels.swift`](OmniDesk/Automation/AutomationModels.swift) | **Active** | `Sendable` Shortcuts & Finder inspection/move models (`ShortcutDescriptor`, `FinderOrganizationStrategy`, `FinderPlannedMove`) and mockable protocols (`TimeoutCommandRunning`, `ShortcutsExecuting`, `FinderFileAutomating`). |
| [`OmniDesk/Automation/SystemTimeoutCommandRunner.swift`](OmniDesk/Automation/SystemTimeoutCommandRunner.swift) | **Active** | Non-blocking `O_NONBLOCK` + `DispatchSourceRead` runner (`256 KB` cap) with `SIGTERM`/`SIGKILL` timeout watchdog. |
| [`OmniDesk/Automation/ShortcutsConnector.swift`](OmniDesk/Automation/ShortcutsConnector.swift) | **Active** | `SystemShortcutsDriver` (`/usr/bin/shortcuts` `-i`/`-o`/`--output-type`) & `com.omnidesk.shortcuts` (`shortcuts_list`, `shortcuts_run`). |
| [`OmniDesk/Automation/FinderFileService.swift`](OmniDesk/Automation/FinderFileService.swift) | **Active** | Symlink-canonicalized root jail over `Downloads`/`Desktop`/`Documents` + `SecurityScopedBookmarkTracker`, `mdfind` + fallback search, dry-run organize, collision-safe moves/renames, and Trash-only deletion. |
| [`OmniDesk/Automation/FinderFileConnector.swift`](OmniDesk/Automation/FinderFileConnector.swift) | **Active** | `com.omnidesk.files` (`finder_search_and_inspect`, `finder_organize_or_move`, `finder_trash_files`). |
| [`OmniDesk/LLM/AIProviderModels.swift`](OmniDesk/LLM/AIProviderModels.swift) | **Active** | `LLMProviderKind` (`8` local/cloud backends), non-secret `AIProviderConfiguration`, `OllamaModelInfo`, and `isLoopbackURL(_:)` enforcement. |
| [`OmniDesk/LLM/ProviderKeychainStore.swift`](OmniDesk/LLM/ProviderKeychainStore.swift) | **Active** | macOS Keychain API key storage (`DataProtectionKeychain` + `-34018` fallback) and `resolveCredential(for:)`. |
| [`OmniDesk/LLM/OllamaDiscoveryService.swift`](OmniDesk/LLM/OllamaDiscoveryService.swift) | **Active** | Local `/api/tags`, `/v1/models`, and `/api/pull` service for Ollama and LM Studio. |
| [`OmniDesk/LLM/OpenAICompatibleToolTransport.swift`](OmniDesk/LLM/OpenAICompatibleToolTransport.swift) | **Active** | Multi-turn tool transport for OpenAI, Gemini, Ollama, LM Studio, and custom OpenAI-compatible endpoints (`<tool_call>` JSON fallback). |
| [`OmniDesk/LLM/AnthropicMessagesTransport.swift`](OmniDesk/LLM/AnthropicMessagesTransport.swift) | **Active** | Native Anthropic Messages API (`/v1/messages`, `input_schema`, `tool_use`/`tool_result` translation with strict role alternation). |
| [`OmniDesk/LLM/ClaudeCodeCLITransport.swift`](OmniDesk/LLM/ClaudeCodeCLITransport.swift) | **Active** | ToS-compliant headless `claude -p --tools "" --strict-mcp-config --disable-slash-commands` transport routed through `SafetyPolicyGate`. |
| [`OmniDesk/LLM/AIProviderManager.swift`](OmniDesk/LLM/AIProviderManager.swift) | **Active** | `AIProviderRouter` & `@MainActor` `AIProviderManager` driving Offline Local-Only locks, hybrid private routing, discovery, and health tests. |
| [`OmniDesk/LLM/AIProviderSettingsSection.swift`](OmniDesk/LLM/AIProviderSettingsSection.swift) | **Active** | Interactive `INTELLIGENCE ENGINE & AI HUB` card (progressive disclosure, Keychain controls, Ollama pull) & `WhisperKitWeightsManagerRow`. |

### 3. Voice Activation, Audio Pipeline & Speech
| File | Status | Description |
| :--- | :---: | :--- |
| [`OmniDesk/VoiceActivation/VoiceActivationEngine.swift`](OmniDesk/VoiceActivation/VoiceActivationEngine.swift) | **Active** | Coordinates wake word `"Nexus"`, command capture, STT finalization, error state transitions, and hands-free confirmation. |
| [`Services/VoiceService.swift`](Services/VoiceService.swift) | **Active** | Single-owner `AVAudioEngine`, `TapBridge` (`os_unfair_lock`, reusable scratch resampler, injected ring buffer), guarded AEC disconnect & `stop()`-before-`removeTap` teardown, and `SFSpeechRecognizer` `stopRecordingAndFinalize()`. |
| [`OmniDesk/VoiceActivation/WakeWordDetector.swift`](OmniDesk/VoiceActivation/WakeWordDetector.swift) | **Active** | Streaming wake-word detection engine. |
| [`OmniDesk/VoiceActivation/KeywordsConfig.swift`](OmniDesk/VoiceActivation/KeywordsConfig.swift) | **Active** | Wake-word configuration (`"Nexus"` / `"Hey Nexus"`). |
| [`OmniDesk/VoiceActivation/AudioRingBuffer.swift`](OmniDesk/VoiceActivation/AudioRingBuffer.swift) | **Active** | Circular in-memory audio buffer with allocation-free in-place `rawRMS` / `currentRMS`. |
| [`OmniDesk/VoiceActivation/CommandAudioAccumulator.swift`](OmniDesk/VoiceActivation/CommandAudioAccumulator.swift) | **Active** | Buffers 16kHz PCM audio frames with zero-alloc `resample(into:)` scratch reuse. |
| [`OmniDesk/VoiceActivation/SpeechRecognitionEngineProtocol.swift`](OmniDesk/VoiceActivation/SpeechRecognitionEngineProtocol.swift) | **Active** | Protocol abstraction for Apple STT and WhisperKit engines. |
| [`OmniDesk/VoiceActivation/ArgmaxWhisperBridge.swift`](OmniDesk/VoiceActivation/ArgmaxWhisperBridge.swift) | **Active** | Isolated wrapper over Argmax `WhisperKit` (`1.1.1`) SPM (`download`, `loadPipeline`, `DecodingOptions`) avoiding symbol collisions. |
| [`OmniDesk/VoiceActivation/WhisperKitEngine.swift`](OmniDesk/VoiceActivation/WhisperKitEngine.swift) | **Active** | Real `WhisperKit` Core ML download/compile/transcribe engine, single-flight `prepare()`, `@MainActor` `WhisperKitModelManager`, and test mocks. |
| [`OmniDesk/VoiceActivation/WhisperKitConfig.swift`](OmniDesk/VoiceActivation/WhisperKitConfig.swift) | **Active** | `WhisperModelTier` (`Tiny`/`Base`/`Small`), Application Support Core ML cache validation (`AudioEncoder.mlmodelc` + `TextDecoder.mlmodelc`), and persistence. |
| [`OmniDesk/VoiceActivation/GroqOrpheusTTSService.swift`](OmniDesk/VoiceActivation/GroqOrpheusTTSService.swift) | **Active** | Cloud HD neural speech client (`canopylabs/orpheus-v1-english`) with 195-char truncation and `termsAcceptanceRequired` error mapping. |
| [`OmniDesk/VoiceActivation/WakeAcknowledgementPlayer.swift`](OmniDesk/VoiceActivation/WakeAcknowledgementPlayer.swift) | **Active** | Instant audio acknowledgement, Groq Orpheus HD playback, `.premium`/`.enhanced` Apple voice ranking, novelty voice filtering, and preview/echo suppression. |
| [`OmniDesk/VoiceActivation/TTSVoiceConfig.swift`](OmniDesk/VoiceActivation/TTSVoiceConfig.swift) | **Active** | `TTSProviderMode` (`auto`/`groqOrpheus`/`appleSystem`), Orpheus persona selection, speech rate/pitch clamping, and AEC default config. |

### 4. UI Views & Design System
| File | Status | Description |
| :--- | :---: | :--- |
| [`Views/DynamicIslandContainerView.swift`](Views/DynamicIslandContainerView.swift) | **Active** | Bezier `DynamicIslandNotchShape`, stealth collapsed notch + symmetrical Live Activity wings, `Assistant`/`Clipboard`/`Shelf` tab switcher, `AgentToolTraceStrip` (`Shortcuts`/`Files`/`Clipboard`/`Shelf`/`System`/`Window` trace labels), scrollable reply card, and `.allowsHitTesting(controller.isExpanded)` removal guard. |
| [`Views/NotchClipboardAndShelfViews.swift`](Views/NotchClipboardAndShelfViews.swift) | **Active** | `DynamicIslandClipboardView` (`⌘F` search, filter chips, `↑/↓/⏎/⌘⏎/⌫`, AI transform presets) and `DynamicIslandNotchShelfView` (`ShelfDragSourceNSView` single/batch drag-out, `ShelfIconCache`, unified drop highlight). |
| [`Views/DashboardView.swift`](Views/DashboardView.swift) | **Active** | Main dashboard view, dynamic header provider status pill, `liveActivityBanner`, `assistantResponseCard`, and `SettingsView` hosting AI Hub, WhisperKit downloads, TTS offline-lock notice, Cursor Dictation, Screen Context, Live Activities, System/Window, Clipboard/Shelf, and Shortcuts/Files. |
| [`Views/VoiceView.swift`](Views/VoiceView.swift) | **Active** | 15-bar RMS waveform visualizer, reactive provider/privacy badge (`AIProviderManager`), `omniDestructiveFill` tactile controls, and voice toggle. |
| [`Views/TaskListView.swift`](Views/TaskListView.swift) | **Active** | Task feed with quick-add field, completion toggles, accessible delete actions, and date/time chips. |
| [`Views/ActionConfirmationModalView.swift`](Views/ActionConfirmationModalView.swift) | **Active** | Interactive zero-trust confirmation modal for `SafetyPolicyGate` with modal VoiceOver/Escape support. |
| [`Utilities/DesignTokens.swift`](Utilities/DesignTokens.swift) | **Active** | `AppTheme`, `ThemeManager`, adaptive Light/Dark WCAG 2.2 AA tokens (`omniDestructiveFill`), `DynamicIslandPalette`, `VisualEffectBlur`, `OmniTactileButtonStyle`, and accessibility transparency/contrast helpers. |

### 5. Models, Services, Connectors & Safety
| File | Status | Description |
| :--- | :---: | :--- |
| [`Models/Task.swift`](Models/Task.swift) | **Active** | `TodoTask` (`Identifiable`, `Equatable`, `Codable`, `Sendable`). |
| [`Models/AIResponse.swift`](Models/AIResponse.swift) | **Active** | Structured `Codable` schema for single-turn fallback intent responses. |
| [`Services/AIService.swift`](Services/AIService.swift) | **Active** | `GroqToolTransport` (`qwen/qwen3.8-27b` + `openai/gpt-oss-120b`/`20b` `400`/`404`/`429` cooldown rotation + shortest-delay retry + `<think>` stripping) and `parseIntent(from:)` fallback. |
| [`ActionRouters/ActionHandler.swift`](ActionRouters/ActionHandler.swift) | **Active** | Registers `14` connectors, generates full or prompt/history-scoped Groq schemas (`groqToolsPayload(forPrompt:...)`), and dispatches through `SafetyPolicyGate`. |
| [`ActionRouters/ConnectorProtocol.swift`](ActionRouters/ConnectorProtocol.swift) | **Active** | Unified `Connector` protocol, `ToolDefinition.toGroqToolDictionary(compact:)` preserving enum literals, and `AnyCodableValue`. |
| [`Services/CalendarService.swift`](Services/CalendarService.swift) | **Active** | Apple `EventKit` calendar & reminder integration. |
| [`Services/MailConnector.swift`](Services/MailConnector.swift) | **Active** | Apple Mail automation via `nonisolated` `NSAppleScript` runner. |
| [`Services/ObsidianConnector.swift`](Services/ObsidianConnector.swift) | **Active** | Security-scoped bookmark vault access for Obsidian notes. |
| [`Services/AppControlConnector.swift`](Services/AppControlConnector.swift) | **Active** | App launch/focus/termination & `AXUIElement` inspection/clicks. |
| [`Services/MCP/MCPBridge.swift`](Services/MCP/MCPBridge.swift) | **Active** | Native Swift MCP JSON-RPC 2.0 server bridge with edited-argument policy support. |
| [`Services/Safety/SafetyPolicyGate.swift`](Services/Safety/SafetyPolicyGate.swift) | **Active** | Continuation-based confirmation gate supporting `autoApproveCursorDictation`, `autoApproveLiveActivityTools`, `autoApproveSystemAndWindowControls`, `autoApproveClipboardAndShelf`, and `autoApproveSafeFileReveal` while gating `paste_item`, `delete_item`, `shelf clear`, `organize/move/rename`, `shortcuts_run`, and `finder_trash_files`, plus edited arguments (`evaluatePolicyWithDecision`). |
| [`Services/Safety/AuditLogger.swift`](Services/Safety/AuditLogger.swift) | **Active** | Append-only SHA-256 hashed action audit logging (`~/Library/Logs/OmniDesk/audit.jsonl`). |
| [`Utilities/GlobalHotKeyManager.swift`](Utilities/GlobalHotKeyManager.swift) | **Active** | Carbon hotkeys (`⌥Space`, `⌘⌥O`, `⌥⇧M`, `⌥⇧D`, `⌥⇧R`). |
| [`Utilities/LoginItemManager.swift`](Utilities/LoginItemManager.swift) | **Active** | Launch-at-login management. |
| [`Services/GmailService.swift`](Services/GmailService.swift) | **Placeholder** | Reserved stub for future Google OAuth / Gmail REST integration. |
| [`Utilities/Permissions.swift`](Utilities/Permissions.swift) | **Placeholder** | Reserved stub for a unified TCC permissions hub (`F9`). |

### 6. Tests (`156` Passed, `0` Failed Across 13 Suites)
| File | Status | Description |
| :--- | :---: | :--- |
| [`OmniDeskTests/LocalAIAndProviderHubTests.swift`](OmniDeskTests/LocalAIAndProviderHubTests.swift) | **Active** | `9` tests: config/loopback validation, Keychain store & error-safe UI save/reset, `OpenAICompatibleToolTransport` (`Gemini`/`Ollama` `<tool_call>`), `OllamaDiscoveryService`, `AnthropicMessagesTransport` (`tool_use`/`tool_result`/alternation), headless `ClaudeCodeCLITransport` (`--tools ""`/`--strict-mcp-config`/`--`), offline lock isolation & hybrid privacy routing, and Settings UI hosting. |
| [`OmniDeskTests/ShortcutsAndFinderAutomationTests.swift`](OmniDeskTests/ShortcutsAndFinderAutomationTests.swift) | **Active** | `5` tests: `SystemTimeoutCommandRunner` cap/timeout termination, `SystemShortcutsDriver` & `ShortcutsConnector` (`-i`/`-o`, `-`-flag/credential guards, single escaped output), `FinderFileService` symlink/APFS root jail, `mdfind`/fallback, `preview_organize`/`organize`/`rename`/`trash` symlink safety, action-scoped `SafetyPolicyGate`, `14`-connector routing, `MCPBridge`, and `SettingsView` hosting. |
| [`OmniDeskTests/ClipboardAndNotchShelfTests.swift`](OmniDeskTests/ClipboardAndNotchShelfTests.swift) | **Active** | `6` tests: `nspasteboard.org` privacy filters & F3 transient non-pollution, SHA-256 deduplication/pinning/eviction, `AES.GCM` encryption & non-clobbering load guard, `NotchShelfManager` staging/materialization/cleanup, `ClipboardConnector`/`NotchShelfConnector` + `.image` paste, action-scoped `SafetyPolicyGate`, routing, `MCPBridge`, drag/hotkey guards, and UI hosting. |
| [`OmniDeskTests/SystemControlAndWindowTilingTests.swift`](OmniDeskTests/SystemControlAndWindowTilingTests.swift) | **Active** | `9` tests: `WindowTilingGeometry` across all 17 layouts (`0pt`/`8pt` gaps) + asymmetric multi-display AX conversion, `SystemWindowTiler` undo/permission guards, `WindowManagementConnector` gap clamping, `SystemAudioHALManager.matchOutputDevice` + `SystemControlConnector` appearance/HID brightness/Wi-Fi/Focus/power mocks, zero-trust `SafetyPolicyGate` boundaries + `AuditLogger`, prompt routing + compact schema enum preservation, `MCPBridge` discovery, and Settings UI hosting. |
| [`OmniDeskTests/LiveActivitiesAndFullscreenTests.swift`](OmniDeskTests/LiveActivitiesAndFullscreenTests.swift) | **Active** | `8` tests: `FocusTimerManager` lifecycle, `MediaPlaybackMonitor` notifications & TTS suppression, `CalendarCountdownMonitor`, `FullscreenSpaceMonitor`, `DynamicIslandPanelController` auto-hide/wing bounds/bidirectional resize, `LiveActivitiesConnector` + `SafetyPolicyGate` + `MCPBridge`, and WCAG 2.2 AA contrast + SwiftUI view checks. |
| [`OmniDeskTests/TextInjectionAndHumanVoiceTests.swift`](OmniDeskTests/TextInjectionAndHumanVoiceTests.swift) | **Active** | `8` tests: multi-UTI `NSPasteboard` snapshot/non-clobber restore, `TextInjectionConnector` & `MCPBridge`, `SafetyPolicyGate` dictation vs. rewrite separation, `DictationTransformService`, `MainViewModel` cursor dictation & rewrite, `TTSVoiceConfig`, novelty voice filtering/ranking, and `GroqOrpheusTTSService` terms/truncation fallback. |
| [`OmniDeskTests/AgentOrchestratorTests.swift`](OmniDeskTests/AgentOrchestratorTests.swift) | **Active** | `9` tests: Groq schemas, prompt/history-scoped compact schemas preserving enum tokens, `TaskConnector`, 3-step chaining, edited confirmation args across `ActionHandler` & `MCPBridge`, loop cap, sanitization, idle TTL/reset, and `<think>`/`429` parsing. |
| [`OmniDeskTests/ScreenContextConnectorTests.swift`](OmniDeskTests/ScreenContextConnectorTests.swift) | **Active** | `6` tests: `ActiveAppTracker` self-filtering & window fallback, AX selection/URL truncation, TCC denials, mock Vision OCR, `MCPBridge` discovery, `<untrusted_content>` escaping, and Tier 1/Tier 2 wiring. |
| [`OmniDeskTests/OmniDeskTests.swift`](OmniDeskTests/OmniDeskTests.swift) | **Active** | `47` serialized core model, persistence, `AIService`, `AppTheme`, connectors, and `SafetyPolicyGate` unit tests. |
| [`OmniDeskTests/AudioStabilityAndLifecycleTests.swift`](OmniDeskTests/AudioStabilityAndLifecycleTests.swift) | **Active** | `12` tests: CoreAudio `560541551` guards, flush M3 notch alignment/size bounds, hover promotion, Settings frame, and theme sync. |
| [`OmniDeskTests/VoiceActivationTests.swift`](OmniDeskTests/VoiceActivationTests.swift) | **Active** | `19` tests: wake-word detection, zero-alloc ring buffer wrap-around RMS & scratch resampler reuse, AEC off-toggle safety, confirmation lockout, and voice activation states. |
| [`OmniDeskTests/WhisperKitSTTTests.swift`](OmniDeskTests/WhisperKitSTTTests.swift) | **Active** | `11` tests: `.appleSystem` STT fallback, readiness checks, Core ML cache encoder+decoder validation, download/progress/delete hooks, and mock transcript tests. |
| [`OmniDeskTests/LocalTTSEchoCancellationTests.swift`](OmniDeskTests/LocalTTSEchoCancellationTests.swift) | **Active** | `7` tests: TTS acknowledgement and echo-cancellation lock tests. |
| [`OmniDeskUITests/OmniDeskUITests.swift`](OmniDeskUITests/OmniDeskUITests.swift) | **Active** | UI test harness (`XCTestCase` / `XCUIApplication`). |
| [`OmniDeskUITests/OmniDeskUITestsLaunchTests.swift`](OmniDeskUITests/OmniDeskUITestsLaunchTests.swift) | **Active** | UI launch verification tests. |

### 7. Antigravity Agents, Skills, Plans & Configuration
- **Multi-Agent Team**: [`.agents/agents/`](.agents/agents/) (`orchestrator`, `planner`, `ui`, `logic-backend`, `testing`, grounded anti-hallucination `critics`, and `github*` workflow agents).
- **Skills**: [`.agents/skills/`](.agents/skills/) (`audio-stability-debugging`, `cloud-ai-providers-and-claude-cli`, `compact`, `eventkit-calendar`, `groq-tool-orchestration`, `local-ai-ollama-whisperkit`, `local-stt-whisperkit`, `local-tts-engine`, `macos-accessibility-automation`, `macos-applescript-bridge`, `macos-clipboard-history`, `macos-drag-drop-shelf`, `macos-finder-automation`, `macos-media-now-playing`, `macos-notch-fullscreen`, `macos-screen-ocr-vision`, `macos-security-tcc`, `macos-shortcuts-cli`, `macos-system-controls`, `macos-text-injection`, `macos-window-tiling`, `security-scoped-bookmarks`, `swift-mcp-engine`, `voice-task-pipeline`, `wake-word-detection`).
- **Plans**: [`.agents/plan/`](.agents/plan/) (including `F1_AGENT_ORCHESTRATOR_PLAN.md`, `F2_SCREEN_CONTEXT_PLAN.md`, `F3_DICTATION_AND_HUMAN_TTS_PLAN.md`, `F4_NOTCH_LIVE_ACTIVITIES_PLAN.md`, `F5_SYSTEM_CONTROLS_AND_WINDOW_TILING_PLAN.md`, `F6_CLIPBOARD_HISTORY_NOTCH_SHELF_PLAN.md`, `F7_SHORTCUTS_FINDER_AUTOMATION_PLAN.md`, `F8_LOCAL_AI_AND_PROVIDER_HUB_PLAN.md`, and `UI_POLISH_CRITICS_AND_BUGFIX_PLAN.md`).
- **Secrets & Project**: [`Secrets.template.xcconfig`](Secrets.template.xcconfig), [`OmniDesk/Info.plist`](OmniDesk/Info.plist), [`OmniDesk/OmniDesk.entitlements`](OmniDesk/OmniDesk.entitlements), [`OmniDesk.xcodeproj/project.pbxproj`](OmniDesk.xcodeproj/project.pbxproj).

---

## ⚙️ Setup, Build & Test

### Prerequisites
- macOS 14.0 (Sonoma) or newer
- Xcode 15 or newer
- **Groq Cloud API Key** (default cloud provider) **or** local **Ollama** (`ollama serve`) / **LM Studio** / **Anthropic** / **OpenAI** / **Gemini** / **Claude Code CLI** (`claude`) configured in Settings → **Intelligence Engine & AI Hub**

### Installation
1. **Clone & configure secrets**:
   ```bash
   git clone https://github.com/Dhruvil05Patel/OmniDesk.git
   cd OmniDesk
   cp Secrets.template.xcconfig Secrets.xcconfig
   ```
   Set `GROQ_API_KEY = gsk_your_actual_groq_key_here` in `Secrets.xcconfig` and link it in Xcode under **Project → Info → Configurations**.

2. **Permissions (TCC) & Optional Voice Setup**:
   - Prompted on demand when first used: **Microphone**, **Speech Recognition**, **Calendar / Reminders**, **Automation (Mail / Browsers)**, **Accessibility / PostEvent** (`CGPreflightPostEventAccess()` & Settings → Privacy & Security → Accessibility for selected-text, UI control, and cursor text injection), and **Screen Recording** (only when running Vision OCR).
   - *(Optional for Human Neural / Premium TTS)*: Accept `canopylabs/orpheus-v1-english` terms once in the [Groq Console Playground](https://console.groq.com/playground?model=canopylabs%2Forpheus-v1-english) for Cloud HD speech, and download Enhanced/Premium voices in macOS **System Settings → Accessibility → Spoken Content** for offline natural Apple speech.

3. **Build from CLI**:
   ```bash
   xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' build
   ```

4. **Run Unit Test Suite (`156 passed, 0 failed`)**:
   ```bash
   xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' clean test -only-testing:OmniDeskTests
   ```

---

## ⌨️ Keyboard Shortcuts & Controls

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

---

## 🗺️ Roadmap

- [x] **Notch-Resident Dynamic Island**: Flush MacBook notch anchoring with smooth Bezier silhouette and hover pop-out.
- [x] **Voice Activation (Wake Word `"Nexus"`)**: Continuous ring-buffered wake-word detection and audio acknowledgement.
- [x] **Desktop Connectors & MCP**: `EventKit` Calendar, Apple Mail (`NSAppleScript`), Obsidian Bookmarks, `NSWorkspace` App Control, `TaskConnector`, and `MCPBridge` (JSON-RPC 2.0).
- [x] **Zero-Trust Safety Gate**: Continuation-based confirmation modal, argument editing, hands-free voice confirmation, and SHA-256 `AuditLogger`.
- [x] **F1 — Multi-Turn Tool-Calling `AgentOrchestrator`**: Bounded 5-step tool chaining, Groq model rotation (`400`/`404`/`429`), conversation memory, and Island/Dashboard trace UI.
- [x] **F2 — Active Screen, Window & Selected-Text Context**: `ActiveAppTracker`, Accessibility selection (`AXManualAccessibility`), browser URLs, and on-demand `ScreenCaptureKit` + `Vision` OCR.
- [x] **F3 — Cursor-Anywhere AI Dictation, Inline Rewrite & Human Neural TTS**: `TextInjectionConnector` (`kAXSelectedTextAttribute` + multi-UTI `NSPasteboard`/`Cmd+V`), `DictationTransformService`, `⌥⇧D`/`⌥⇧R` hotkeys, `GroqOrpheusTTSService`, and ranked Apple `.premium`/`.enhanced` voice synthesis.
- [x] **F4 — Notch Live Activities, Media Controls & Fullscreen Auto-Hide**: `FocusTimerManager`, `MediaPlaybackMonitor`, `CalendarCountdownMonitor`, `FullscreenSpaceMonitor`, `LiveActivitiesConnector`, symmetrical collapsed wings, UI polish + grounded `Critics` agent, GPU morph animations, CoreAudio `-10877` / battery fixes, and Groq token-scoping optimization.
- [x] **F5 — macOS System Controls & Accessibility Window Tiling**: `SystemControlConnector`, `SystemAudioHALManager`, `SystemWindowTiler`, `WindowManagementConnector` (`17` multi-display layouts + 1-level undo), zero-trust power/connectivity confirmation gate, Settings controls (`Accessibility` grant + snap gap), and `"System"`/`"Window"` trace chips.
- [x] **F6 — Smart Clipboard History & Optional Notch File Shelf**: `ClipboardHistoryManager`, `ClipboardEncryptionStore` (`AES.GCM` + Keychain), `NotchShelfManager`, `ClipboardConnector`, `NotchShelfConnector`, `⌥⇧V` hotkey, F3 transient pasteboard non-pollution, non-activating AppKit drag-in/drag-out Shelf, and `CLIPBOARD & NOTCH SHELF` Settings UI.
- [x] **F7 — Apple Shortcuts CLI & Finder File Automation**: `ShortcutsConnector` (`shortcuts list`/`run`/`view` with bounded `DispatchSource` timeout), `FinderFileService` & `FinderFileConnector` (symlink-canonicalized root jail over `Downloads`/`Desktop`/`Documents` + custom bookmarks, `mdfind` search, dry-run `preview_organize`, collision-safe organize/move/rename, `FileManager.trashItem`), `Info.plist` folder TCC strings, and `SHORTCUTS & FILE AUTOMATION` Settings UI.
- [x] **F8 — 100% Local AI Mode & Connected AI Provider Hub**: Multi-provider `AIProviderRouter` & `AIProviderManager` (`Ollama` `/api/tags` + `/api/pull` + `<tool_call>` fallback, `LM Studio`, `Anthropic Messages API`, `OpenAI`, `Google Gemini`, `Groq`, Custom OpenAI, and ToS-compliant headless `Claude Code CLI` with `--tools ""` / `--strict-mcp-config` behind `SafetyPolicyGate`), macOS Keychain API key storage, loopback-enforced Offline Local-Only Mode across LLM/Dictation/Clipboard/TTS/STT (`requiresOnDeviceRecognition`), `argmaxinc/WhisperKit` `1.1.1` SPM Core ML download/compile lifecycle, `NSAllowsLocalNetworking`, and interactive Settings AI Hub UI.
- [ ] **F9 — Bot-Free Local Meeting Notes & Unified Permissions/Gmail Completion**
