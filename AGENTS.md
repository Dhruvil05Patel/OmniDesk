# OmniDesk — Engineering & Multi-Agent Reference

**Project:** OmniDesk — Native macOS Copilot (`F0`–`F9` + Phase 1/2 Liquid Titanium UI Complete)  
**Target:** `macOS 26.3+` | Swift 5.10 / Swift 6 | Pure AppKit + SwiftUI  

---

## 1. Compiler Flags & Xcode Sync Rules (`OmniDesk.xcodeproj/project.pbxproj`)

- `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` — UI and default types isolate to `@MainActor`; concurrent helpers/models must opt out explicitly (`nonisolated`, `actor`, `Sendable`).
- `SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES` — Declare explicit imports (`AppKit`, `CoreGraphics`, `Foundation`, `SwiftUI`, `UniformTypeIdentifiers`) in every `.swift` file; transitive imports fail compilation.
- `ENABLE_APP_SANDBOX = NO` — Uses Hardened Runtime (`ENABLE_HARDENED_RUNTIME = YES`) with `OmniDesk/OmniDesk.entitlements` and `OmniDesk/Info.plist` for `CGEvent`, Apple Events, `AXUIElement`, and `ScreenCaptureKit`.
- **File Sync Rule:** `OmniDesk/`, `OmniDeskTests/`, and `OmniDeskUITests/` use `fileSystemSynchronizedGroups` (auto-discovered on disk). Root-level directories (`App/`, `ActionRouters/`, `Controllers/`, `Models/`, `Services/`, `Utilities/`, `ViewModels/`, `Views/`) require manual `.pbxproj` registration — place new modules inside `OmniDesk/<Feature>/`.

---

## 2. Build & Serialized Test Commands

Run from `/Users/dhruvilpatel/Desktop/OmniDesk`:

```bash
# Debug / Release Build
xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -configuration Release -destination 'platform=macOS' build

# Full Serialized Unit Test Suite (MUST keep -parallel-testing-enabled NO)
xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' -parallel-testing-enabled NO clean test -only-testing:OmniDeskTests

# Single Suite
xcodebuild test -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' -parallel-testing-enabled NO -only-testing:OmniDeskTests/<SuiteName>
```

> **Baseline (`193 passed, 0 failed, 0 skipped` across `6` XCTest + `16` Swift Testing suites):** Parallel test workers contend on CoreAudio hardware, Keychain, `UserDefaults`, and shared HUD panels — never omit `-parallel-testing-enabled NO` on full runs.

---

## 3. Repository & Module Map

```text
OmniDesk/
├── App/OmniDeskApp.swift                  # Lifecycle, menu bar, global bindings
├── ActionRouters/                         # ConnectorProtocol.swift, ActionHandler.swift (16 connectors + MCP)
├── Controllers/                           # DynamicIslandPanelController, MenuBarExtraController
├── Models/                                # AIResponse.swift, Task.swift (TodoTask)
├── Services/                              # AIService, AppControlConnector, CalendarService, GmailService, MailConnector, ObsidianConnector, VoiceService, MCP/MCPBridge, Safety/{SafetyPolicyGate, AuditLogger}
├── Utilities/                             # DesignTokens, GlobalHotKeyManager (6 hotkeys), LoginItemManager, Permissions
├── ViewModels/MainViewModel.swift         # Central UI state, ReAct tool trace, dictation & task binding
├── Views/                                 # DynamicIslandContainerView, NotchClipboardAndShelfViews, DashboardView, VoiceView, TaskListView, ActionConfirmationModalView
└── OmniDesk/                              # fileSystemSynchronizedGroups modules:
    ├── Agent/                             # AgentModels, AgentOrchestrator, TaskConnector
    ├── Automation/                        # AutomationModels, FinderFileConnector, FinderFileService, ShortcutsConnector, SystemTimeoutCommandRunner
    ├── Brand/                             # OmniMarkView, OmniNotchEdgeLight (Phase 1 Titanium Prism & Edge Glow)
    ├── ClipboardShelf/                    # ClipboardConnector, ClipboardEncryptionStore, ClipboardHistoryManager, ClipboardShelfModels, NotchShelfConnector, NotchShelfManager
    ├── Context/                           # ActiveAppTracker, ScreenContextConnector, ScreenContextModels
    ├── Controllers/                       # DashboardWindowController, SettingsWindowController (720×580, minSize 660×500)
    ├── Gmail/                             # GmailConnector, GmailModels, GmailSettingsSection, GmailTokenKeychainStore
    ├── LiveActivities/                    # CalendarCountdownMonitor, FocusTimerManager, FullscreenSpaceMonitor, LiveActivitiesConnector, LiveActivityModels, MediaPlaybackMonitor
    ├── LLM/                               # AIProviderManager, AIProviderModels, AIProviderSettingsSection, AnthropicMessagesTransport, ClaudeCodeCLITransport, OllamaDiscoveryService, OpenAICompatibleToolTransport, ProviderKeychainStore
    ├── Meetings/                          # MeetingAudioCaptureService, MeetingNotesConnector, MeetingNotesManager, MeetingNotesModels, MeetingNotesSettingsAndHUDViews, MeetingNotesStore
    ├── Permissions/                       # PermissionsHubSection (9-domain TCC UI)
    ├── SystemControl/                     # SystemAudioHALManager, SystemControlConnector, SystemControlModels, SystemWindowTiler, WindowManagementConnector, WindowTilingModels
    ├── TextInjection/                     # DictationTransformService, TextInjectionConnector, TextInjectionModels
    ├── UI/                                # Phase 2 components: InletTabSwitcher, RelayVoiceStrip, VellumDropShelfViews, ObsidianNodeTrace, DashboardTodayHeader, SettingsSidebarNavigation, SafetyAuthorizationCard
    └── VoiceActivation/                   # ArgmaxWhisperBridge, AudioRingBuffer, CommandAudioAccumulator, GroqOrpheusTTSService, SpeechRecognitionEngineProtocol, TTSVoiceConfig, VoiceActivationEngine, WakeAcknowledgementPlayer, WakeWordDetector, WhisperKitConfig, WhisperKitEngine
```

---

## 4. Non-Negotiable Architecture & Security Invariants

1. **Zero `!` Force-Unwraps & Clean Concurrency:** Use `guard let` / `if let` and typed errors. Keep `@MainActor` isolation on views/window controllers, `nonisolated Sendable` on pure metrics, and deterministic cleanup on stop/`deinit`.
2. **Single Audio Owner Arbitration:** Never run simultaneous active `AVAudioEngine` taps and `SCStream` `.microphone` captures; coordinate via `VoiceActivationEngine.isExternalCaptureActive` and `VoiceService.releaseMicrophoneForExternalCapture()`.
3. **Zero-Trust Policy Gate (`SafetyPolicyGate`):** Gate every external mutation, OS action, and email send via `SafetyPolicyGate.shared.evaluatePolicyWithDecision(...)`. `.destructiveOrOutbound` is never session-whitelistable; `autoApproveMeetingTools` defaults `false`. Log decisions via `AuditLogger`.
4. **Prompt-Injection Isolation:** Strip/escape delimiter tags and wrap untrusted external payloads (mail, OCR, clipboard snippets, meeting transcripts, file paths, tool outputs) inside `<untrusted_content type="...">...</untrusted_content>`.
5. **Claude CLI Isolation:** `ClaudeCodeCLITransport` invokes non-interactive print mode with `--tools "" --strict-mcp-config --disable-slash-commands` and obeys `offlineLocalOnlyMode`.
6. **Keychain & Passive TCC Hygiene:** Store secrets in `ProviderKeychainStore`, `GmailTokenKeychainStore`, and `ClipboardEncryptionStore` (preserving `DataProtectionKeychain` + `-34018` fallback). Probe TCC passively via `PermissionsManager` without unprompted OS popups.
7. **Design Tokens & WCAG 2.2 AA:** Use `Utilities/DesignTokens.swift` (`Color.omni*`, `DynamicIslandPalette`, `OmniTactileButtonStyle`, `.minimalCard`). Force `.environment(\.colorScheme, .dark)` only on always-dark HUD surfaces (never on adaptive Dashboard/Settings/Modal views). Never wrap `OmniTactileButtonStyle` buttons inside tight `.clipShape(...)` containers (`-2pt` outward focus rings need `>= 4pt` clearance and `>= 7pt` button spacing). Support `reduceMotion`, `reduceTransparency`, `colorSchemeContrast == .increased`, and `differentiateWithoutColor`.

---

## 5. Multi-Agent Pipeline & Zero-Trust Git Rules

- **Pipeline (`.agents/agents/`):** `Branch Guard -> Planner (.agents/plan/*.md) -> UI / Logic -> Critics (0 [BLOCKER] / 0 [WARNING]) -> Testing (serialized OmniDeskTests) -> GitHub Team`.
- **Rules & Skills:** Core UI guardrails live in `.agents/rules/phase2-ui-engineering.md`; domain & verification guides live in `.agents/skills/` (notably `omnidesk-liquid-ui`, `swiftui-hud-verification`, `audio-stability-debugging`, `macos-tcc-hub-and-gmail-oauth`, `macos-meeting-audio-notes`, `cloud-ai-providers-and-claude-cli`).
- **Git Safety:** Never work/commit on `main`/`master` or use `git push --force` / `--force-with-lease`. Never commit `Secrets.xcconfig`, `.env`, keys, `xcuserdata`, or `.DS_Store`. Always inspect `git merge-tree`, `git diff --cached`, and confirm tests pass after the final edit before committing, pushing, or opening a PR.
