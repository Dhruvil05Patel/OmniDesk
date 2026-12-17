# OmniDesk — Multi-Agent Development Instructions & Architectural Reference

**Location:** `AGENTS.md` (Repository Root)  
**Project:** OmniDesk — Native macOS "Jarvis-Style" Assistive Operating Layer (`F0`–`F9` Complete)  
**Platform:** macOS 14 (Sonoma) – macOS 27+ (Sequoia / Tahoe) | Swift 5.10 / Swift 6 | Pure AppKit + SwiftUI  

---

## 1. System Overview & Active Compiler Environment

OmniDesk is an ambient, notch-resident macOS desktop copilot combining continuous voice activation, on-device speech/text pipelines, multi-provider AI orchestration (cloud + local + headless Claude Code CLI), `16` native OS connectors, a native MCP server bridge, and a zero-trust execution safety layer.

### Active Xcode Build Flags (`OmniDesk.xcodeproj/project.pbxproj`)
- `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` — UI and default types run on `@MainActor`; concurrent transport/background helpers must opt out cleanly (`nonisolated`, `actor`, `Sendable`).
- `SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES` — Every `.swift` file must declare explicit imports (`AppKit`, `Foundation`, `UniformTypeIdentifiers`, etc.); transitive imports are rejected.
- `ENABLE_APP_SANDBOX = NO` — Distributed with Developer ID / Hardened Runtime and explicit TCC entitlements (`OmniDesk/OmniDesk.entitlements`, `OmniDesk/Info.plist`) so `CGEvent`, Apple Events, AXUIElement, ScreenCaptureKit, and process controls operate without sandbox Mach task port failures (see `.agents/summary.md`).
- **Xcode Group Syncing Warning**: `OmniDesk/`, `OmniDeskTests/`, and `OmniDeskUITests/` use `fileSystemSynchronizedGroups` (auto-discovered on disk), **whereas new files added inside root-level directories (`App/`, `ActionRouters/`, `Controllers/`, `Models/`, `Services/`, `Utilities/`, `ViewModels/`, `Views/`) MUST also be registered in `OmniDesk.xcodeproj/project.pbxproj`**. Place new feature modules under `OmniDesk/<FeatureModule>/` whenever possible.

---

## 2. Build & Verification Commands

Run all commands from the repository root (`/Users/dhruvilpatel/Desktop/OmniDesk`):

```bash
# Build Application
xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' build

# Run Full Unit Test Suite (MUST run serialized; see note below)
xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' -parallel-testing-enabled NO clean test -only-testing:OmniDeskTests

# Run a Single Test Suite or Single Test Method
xcodebuild test -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' -parallel-testing-enabled NO -only-testing:OmniDeskTests/<SuiteName>/<testMethodName>
```

> **Serialized Test Baseline (`165 passed, 0 failed, 0 skipped` across `14` test suites):** Always keep `-parallel-testing-enabled NO` when running the full `OmniDeskTests` target. Parallel runner workers contend on shared host defaults, HUD panels, Keychain, and CoreAudio hardware across `AudioStabilityAndLifecycleTests` and `LiveActivitiesAndFullscreenTests`.

---

## 3. Repository & Module Map

```text
OmniDesk/
├── App/OmniDeskApp.swift                  # App lifecycle, menu bar, global bindings
├── ActionRouters/
│   ├── ConnectorProtocol.swift            # ToolDefinition JSON Schema contract & connector protocol
│   └── ActionHandler.swift                # Central router registering all 16 connectors + MCPBridge
├── Controllers/
│   ├── DynamicIslandPanelController.swift # Non-activating NSPanel notch controller (183×32pt M3 baseline)
│   └── MenuBarExtraController.swift       # Status bar menu & quick actions
├── Models/                                # AIResponse.swift, Task.swift
├── Services/
│   ├── AIService.swift                    # Tool-calling ReAct coordinator -> AIProviderRouter
│   ├── AppControlConnector.swift          # App launch/focus/quit connector
│   ├── CalendarService.swift              # EventKit calendar & availability connector
│   ├── GmailService.swift                 # Legacy mail helper (paired with OmniDesk/Gmail/)
│   ├── MailConnector.swift                # NSAppleScript Apple Mail connector
│   ├── ObsidianConnector.swift            # Security-scoped bookmark Obsidian note connector
│   ├── VoiceService.swift                 # Push-to-talk, dictation & releaseMicrophoneForExternalCapture()
│   ├── MCP/MCPBridge.swift                # MCPServerBridge JSON-RPC 2.0 over stdio
│   └── Safety/
│       ├── SafetyPolicyGate.swift         # Continuation suspension, per-category auto-approve & policy tiers
│       └── AuditLogger.swift              # Append-only SHA-256 chained audit.jsonl
├── Utilities/
│   ├── DesignTokens.swift                 # Canonical semantic colors, spacing & typography tokens
│   ├── GlobalHotKeyManager.swift          # Carbon RegisterEventHotKey dispatcher (6 hotkeys)
│   ├── LoginItemManager.swift             # SMAppService launch-at-login toggle
│   └── Permissions.swift                  # PermissionsManager (9-domain passive TCC state)
├── ViewModels/MainViewModel.swift         # Core UI state, tool traces, ReAct turn binding
├── Views/                                 # DynamicIslandContainerView, NotchClipboardAndShelfViews, DashboardView, VoiceView, TaskListView, ActionConfirmationModalView
└── OmniDesk/                              # fileSystemSynchronizedGroups feature modules:
    ├── Agent/                             # AgentModels, AgentOrchestrator, TaskConnector
    ├── Automation/                        # AutomationModels, FinderFileConnector, FinderFileService, ShortcutsConnector, SystemTimeoutCommandRunner
    ├── ClipboardShelf/                    # ClipboardConnector, ClipboardEncryptionStore, ClipboardHistoryManager, ClipboardShelfModels, NotchShelfConnector, NotchShelfManager
    ├── Context/                           # ActiveAppTracker, ScreenContextConnector, ScreenContextModels
    ├── Controllers/                       # DashboardWindowController, SettingsWindowController
    ├── Gmail/                             # GmailConnector, GmailModels, GmailSettingsSection, GmailTokenKeychainStore
    ├── LiveActivities/                    # CalendarCountdownMonitor, FocusTimerManager, FullscreenSpaceMonitor, LiveActivitiesConnector, LiveActivityModels, MediaPlaybackMonitor
    ├── LLM/                               # AIProviderManager, AIProviderModels, AIProviderSettingsSection, AnthropicMessagesTransport, ClaudeCodeCLITransport, OllamaDiscoveryService, OpenAICompatibleToolTransport, ProviderKeychainStore
    ├── Meetings/                          # MeetingAudioCaptureService, MeetingNotesConnector, MeetingNotesManager, MeetingNotesModels, MeetingNotesSettingsAndHUDViews, MeetingNotesStore
    ├── Permissions/                       # PermissionsHubSection
    ├── SystemControl/                     # SystemAudioHALManager, SystemControlConnector, SystemControlModels, SystemWindowTiler, WindowManagementConnector, WindowTilingModels
    ├── TextInjection/                     # DictationTransformService, TextInjectionConnector, TextInjectionModels
    └── VoiceActivation/                   # ArgmaxWhisperBridge, AudioRingBuffer, CommandAudioAccumulator, GroqOrpheusTTSService, SpeechRecognitionEngineProtocol, TTSVoiceConfig, VoiceActivationEngine, WakeAcknowledgementPlayer, WakeWordDetector, WhisperKitConfig, WhisperKitEngine
```

---

## 4. Implemented Features (`F0`–`F9`), Connectors & Hotkeys

### Feature Milestones
| Milestone | Capabilities Delivered |
| :--- | :--- |
| **F0: Core HUD & Voice** | Hardware-matched Notch `DynamicIslandPanelController` (`183×32pt` MacBook Air M3 footprint, hover expand, Dark Mode & WCAG 2.2 AA tokens), `"Nexus"` / `"Hey Nexus"` wake word (`WakeWordDetector`), `WhisperKit` `1.1.1` local Core ML STT (`WhisperKitEngine`), Task Manager, Calendar (`EventKit`), Mail (`NSAppleScript`), Obsidian bookmarks, App Control, MCP JSON-RPC bridge, `SafetyPolicyGate`, `AuditLogger`. |
| **F1: Agent Orchestrator** | Multi-turn ReAct tool calling (`AgentOrchestrator.swift`, `TaskConnector.swift`), live execution trace pills in Notch HUD, Groq HTTP `400`/`404`/`429` automatic model rotation, `Task` recurrence & natural reminders. |
| **F2: Screen Context & OCR** | Active app metadata (`ActiveAppTracker.swift`), AX selection extraction (Cocoa + Electron/Chromium), on-demand `SCScreenshotManager` capture + Vision `VNRecognizeTextRequest` OCR (`ScreenContextConnector.swift`). |
| **F3: Dictation & Human TTS** | Cursor-anywhere injection (`AXSelectedTextAttribute` + multi-UTI pasteboard snapshot/restore + `CGEvent` `Cmd+V` in `TextInjectionConnector.swift`), `DictationTransformService`, `GroqOrpheusTTSService`, Apple `.premium`/`.enhanced` voices (`TTSVoiceConfig.swift`). |
| **F4: Notch Live Activities** | Symmetrical notch wings & expanded cards (`LiveActivitiesConnector.swift`): Now Playing (`MediaPlaybackMonitor`), Pomodoro/Focus countdowns (`FocusTimerManager`), upcoming calendar timer (`CalendarCountdownMonitor`), fullscreen Space auto-hide (`FullscreenSpaceMonitor`). |
| **F5: System & Window Tiling** | CoreAudio HAL volume/mute/output device control (`SystemAudioHALManager.swift`), Dark Mode, display brightness HID, Wi-Fi, Focus Shortcuts, Lock (`SystemControlConnector.swift`), `Size -> Position -> Size` multi-display AX window tiling with `AXEnhancedUserInterface` suppression (`SystemWindowTiler.swift`, `WindowManagementConnector.swift`). |
| **F6: Clipboard & Notch Shelf** | AES-GCM encrypted pasteboard history skipping Concealed/Transient/AutoGenerated secrets (`ClipboardHistoryManager.swift`, `ClipboardEncryptionStore.swift`, `ClipboardConnector.swift`), 4-tab Notch HUD (`Assistant`, `Meetings`, `Clipboard`, `Shelf`) with drag-in/drag-out `NSDraggingSource` file staging (`NotchShelfManager.swift`, `NotchShelfConnector.swift`). |
| **F7: Shortcuts & Finder** | Bounded `/usr/bin/shortcuts` `list`/`run`/`view` (`ShortcutsConnector.swift`, `SystemTimeoutCommandRunner.swift`), Spotlight (`mdfind`), dry-run organization previews, symlink-canonicalized root jail & Trash-only deletion (`FinderFileService.swift`, `FinderFileConnector.swift`). |
| **F8: Multi-Provider & Local AI** | Unified `AIProviderRouter` & `AIProviderManager` supporting `Ollama`, `LM Studio`, `Anthropic`, `OpenAI`, `Gemini`, `Groq`, Custom OpenAI-compatible, headless `ClaudeCodeCLITransport`, Keychain secrets (`ProviderKeychainStore.swift`), and `100% Offline Local-Only Mode`. |
| **F9: Meetings, Hub & Gmail** | Bot-free `SCStream` (`.audio` + `.microphone`) meeting recorder & `REC MM:SS` fullscreen-persistent notch indicator (`MeetingAudioCaptureService.swift`, `MeetingNotesManager.swift`, `MeetingNotesConnector.swift`), 9-domain passive Permissions Hub (`PermissionsHubSection.swift`), native Google OAuth 2.0 PKCE + Keychain REST `GmailConnector.swift` (`OmniDesk/Gmail/`). |

### Registered Desktop Connectors (`ActionHandler.swift` — 16 Total + MCP)
1. `com.omnidesk.tasks` (`TaskConnector`) · 2. `com.omnidesk.screen` (`ScreenContextConnector`) · 3. `com.omnidesk.text` (`TextInjectionConnector`) · 4. `com.omnidesk.live_activities` (`LiveActivitiesConnector`) · 5. `com.omnidesk.system` (`SystemControlConnector`) · 6. `com.omnidesk.windows` (`WindowManagementConnector`) · 7. `com.omnidesk.clipboard` (`ClipboardConnector`) · 8. `com.omnidesk.shelf` (`NotchShelfConnector`) · 9. `com.omnidesk.shortcuts` (`ShortcutsConnector`) · 10. `com.omnidesk.files` (`FinderFileConnector`) · 11. `com.omnidesk.meetings` (`MeetingNotesConnector`) · 12. `com.omnidesk.gmail` (`GmailConnector`) · 13. `com.omnidesk.calendar` (`CalendarService`) · 14. `com.omnidesk.mail` (`MailConnector`) · 15. `com.omnidesk.obsidian` (`ObsidianConnector`) · 16. `com.omnidesk.apps` (`AppControlConnector`) · + `MCPServerBridge` (`Services/MCP/MCPBridge.swift`).

### Global Carbon Hotkeys (`Utilities/GlobalHotKeyManager.swift`)
| Shortcut | ID | Action |
| :--- | :---: | :--- |
| `Option + Space` (`kVK_Space`) | 1 | Toggle Notch / HUD Panel |
| `Option + Shift + M` (`kVK_ANSI_M`) | 2 | Global Mute Toggle |
| `Command + Option + O` (`kVK_ANSI_O`) | 3 | Activate Voice Copilot |
| `Option + Shift + D` (`kVK_ANSI_D`) | 4 | Cursor-Anywhere Dictation |
| `Option + Shift + R` (`kVK_ANSI_R`) | 5 | Inline Selection Rewrite |
| `Option + Shift + V` (`kVK_ANSI_V`) | 6 | Toggle Notch Clipboard History Tab |

---

## 5. Non-Negotiable Architecture & Security Invariants

1. **Zero Force-Unwrapping & Concurrency Hygiene**: Avoid `!` unwraps; use `guard let` / `if let` and typed errors. Isolate UI types on `@MainActor`, keep shared state `Sendable`, and cancel background `Task`s / timers on stop.
2. **Single Audio Owner Arbitration**: Never open simultaneous active `AVAudioEngine` taps and `SCStream` `.microphone` captures. Coordinate handoffs via `VoiceActivationEngine.isExternalCaptureActive` and `VoiceService.releaseMicrophoneForExternalCapture()`.
3. **Zero-Trust Policy Gate (`SafetyPolicyGate`)**: Every outbound action, file mutation/Trash, OS toggle, or email/calendar send must call `SafetyPolicyGate.shared.evaluatePolicyWithDecision(...)`.
   - `.destructiveOrOutbound` (sending Gmail/Mail, deleting/Trashing files, quitting apps, posting external changes) is **never** whitelistable.
   - Fine-grained toggles (`autoApproveCursorDictation`, `autoApproveLiveActivityTools`, `autoApproveSystemAndWindowControls`, `autoApproveClipboardAndShelf`, `autoApproveSafeFileReveal`, `autoApproveMeetingTools` — which defaults to `false`) are strictly scoped.
   - Route logs through `AuditLogger` (SHA-256 hash-chained `audit.jsonl`).
4. **Prompt-Injection Boundary Sanitization**: Untrusted external content (emails, OCR text, clipboard snippets, meeting transcripts, Finder filenames, tool outputs) MUST strip/escape boundary markers and wrap inside `<untrusted_content type="...">...</untrusted_content>` before entering LLM context.
5. **Claude CLI Isolation**: `ClaudeCodeCLITransport` executes non-interactively with `--tools "" --strict-mcp-config --disable-slash-commands` and respects `Offline Local-Only Mode`.
6. **Keychain & TCC Discipline**: Store API keys, OAuth tokens, and AES keys in `ProviderKeychainStore`, `GmailTokenKeychainStore`, and `ClipboardEncryptionStore` (preserving `DataProtectionKeychain` + `-34018` entitlementless fallback for unsigned/CLI builds). Probe TCC states passively (`PermissionsManager`) without spawning unprompted OS popups.
7. **Design Tokens & Accessibility**: Reference `Utilities/DesignTokens.swift` (never raw hex colors or magic spacing). Honor WCAG 2.2 AA contrast, hit targets, `accessibilityReduceMotion`, `accessibilityReduceTransparency`, and keyboard navigation across all HUD/Settings/Dashboard surfaces.

---

## 6. Multi-Agent Development Team & Five-Phase Pipeline

OmniDesk uses `13` specialized role definitions under `.agents/agents/`:

| Agent | File | Role & Write Scope |
| :--- | :--- | :--- |
| **Orchestrator** | `.agents/agents/orchestrator.md` | Sequences phases, enforces contracts & loopbacks. |
| **Planner** | `.agents/agents/planner.md` | Writes plans in `.agents/plan/<TASK>_PLAN.md`. **Read-only on code.** |
| **UI / UX** | `.agents/agents/ui.md` | Researches Apple HIG / WCAG; implements SwiftUI views & `DesignTokens`. |
| **Logic & Backend** | `.agents/agents/logic-backend.md` | Implements services, connectors, audio/LLM transports & safety gates. |
| **Critics** | `.agents/agents/critics.md` | Zero-fabrication adversarial reviewer (`file:line_range`, `search_web` HIG/WCAG). **Read-only.** |
| **Testing** | `.agents/agents/testing.md` | Runs `xcodebuild test` & authors tests in `OmniDeskTests/`. **Never edits production code.** |
| **GitHub Team** | `.agents/agents/github*.md` | `github.md` (Coordinator), `github-branch.md`, `github-commit.md`, `github-compare.md`, `github-pr-review.md`, `github-push.md`, `github-pr.md`. |

```text
[Request] -> 0. Branch Guard -> 1. Planner -> 2. UI/UX + 3. Logic/Backend -> 3b. Critics (BLOCKER -> loopback) -> 4. Testing (FAIL -> loopback) -> 5. GitHub Coordinator
```
**Loopback Rule**: If `Critics` emits any `[BLOCKER]` or `Testing` reports a compile error / failing test, `Orchestrator` routes exact diagnostics back to `UI / UX` or `Logic & Backend` and re-runs Critic + Serialized Tests before any Git action.

---

## 7. Zero-Trust Git & GitHub Safety Rules

- **Mandatory Pre-Flight Branch Check**: Run `git branch --show-current` before planning, editing, testing, or staging. If on `main` or `master`, halt and request explicit user confirmation via `github-branch` before creating/switching branches.
- **Explicit Confirmation Gates**: Never switch/create branches, push for the first time, or create a PR without explicit user confirmation detailing source branch, target branch, and scope.
- **Protected Branches & History**: Never commit or push directly to `main`/`master`; `git push --force` and `--force-with-lease` are permanently banned.
- **Conflict & Secret Audit**: Verify zero conflicts against base branch via `git merge-tree` before PR creation; inspect `git diff --cached` and block `Secrets.xcconfig`, `.env`, API keys, or OAuth tokens. Commit phase-wise and file-wise with Conventional Commits (`feat:`, `fix:`, `test:`, `docs:`).

---

## 8. Knowledge Base: Plans, Domain Skills & Global Skills

- **Feature & Fix Plans (`.agents/plan/` — `21` files)**: `AGENT_SYSTEM_PLAN.md`, `CONNECTOR_PLAN.md`, `F1_AGENT_ORCHESTRATOR_PLAN.md` through `F9_MEETING_NOTES_PERMISSIONS_GMAIL_PLAN.md`, `UI_POLISH_CRITICS_AND_BUGFIX_PLAN.md`, `AUDIO_ERROR_FIX_PLAN.md`, `VOICE_ACTIVATION_PLAN.md`, `LOCAL_STT_WHISPERKIT_PLAN.md`, `LOCAL_TTS_ECHO_CANCELLATION_PLAN.md`, `INTENT_ROUTING_AND_MODAL_FIX_PLAN.md`, `WIRING_PLAN.md`, `HOTKEY_VOICE_ASSISTANT_PLAN.md`, `PR_AGENT_AND_BRANCH_GUARD_PLAN.md`, `dynamic_plans.md`.
- **Workspace Skills (`.agents/skills/` — `27` skills)**: All core macOS, Audio/STT/TTS, AI Provider, Safety, and MCP domain skills (`audio-stability-debugging`, `cloud-ai-providers-and-claude-cli`, `compact`, `eventkit-calendar`, `groq-tool-orchestration`, `local-ai-ollama-whisperkit`, `local-stt-whisperkit`, `local-tts-engine`, `macos-accessibility-automation`, `macos-applescript-bridge`, `macos-clipboard-history`, `macos-drag-drop-shelf`, `macos-finder-automation`, `macos-media-now-playing`, `macos-meeting-audio-notes`, `macos-notch-fullscreen`, `macos-screen-ocr-vision`, `macos-security-tcc`, `macos-shortcuts-cli`, `macos-system-controls`, `macos-tcc-hub-and-gmail-oauth`, `macos-text-injection`, `macos-window-tiling`, `security-scoped-bookmarks`, `swift-mcp-engine`, `voice-task-pipeline`, `wake-word-detection`).
- **Global Gemini CLI Skills (`~/.gemini/config/skills/`)**: Includes the `23` transferable macOS/AI/Swift domain skills plus `zero-trust-git-workflow`, `multi-agent-dev-pipeline`, and `grounded-ui-code-critic` alongside `compact`, `swift-test`, `logo-design`, and `skill-creator`.
- **Historical Context**: `.agents/summary.md` & `README.md`.
