# F2 Plan: Active Screen, Window & Selected-Text Context (`ScreenContextConnector`)

- **Branch**: `feat/f2-screen-context` (branched off `origin/main` `43c8c0a` with PR #12 F1 merged)
- **Required Skills**:
  - `.agents/skills/macos-screen-ocr-vision/SKILL.md`
  - `.agents/skills/macos-accessibility-automation/SKILL.md`
  - `.agents/skills/macos-applescript-bridge/SKILL.md`
  - `.agents/skills/macos-security-tcc/SKILL.md`
  - `.agents/skills/groq-tool-orchestration/SKILL.md`
  - `swift-test` & `.agents/skills/compact/SKILL.md`

## Phase Checklist & Subagent Owners

1. **Logic & Backend (`logic-backend`)**:
   - `OmniDesk/Info.plist`: Add `NSScreenCaptureUsageDescription` and extend `NSAppleEventsUsageDescription`.
   - `OmniDesk/Context/ScreenContextModels.swift`: Add `ActiveAppSnapshot`, `ActiveAppContext`, `AccessibilitySelectionProviding`, `BrowserURLProviding`, `WindowOCRProviding` (`Sendable`).
   - `OmniDesk/Context/ActiveAppTracker.swift`: `@MainActor ObservableObject` tracking last non-OmniDesk `NSWorkspace` app (`didActivateApplicationNotification`).
   - `OmniDesk/Context/ScreenContextConnector.swift`: `Connector` (`id = "com.omnidesk.screen"`) implementing `screen_get_active_context`, `screen_get_selected_text`, and `screen_ocr_active_window` (macOS 14+ `SCScreenshotManager` + off-main-thread `VNRecognizeTextRequest`, strict char truncation, TCC checks, Chromium `AXManualAccessibility`).
   - `ActionRouters/ActionHandler.swift`: Register `ScreenContextConnector()`.
   - `OmniDesk/Agent/AgentOrchestrator.swift`: Add optional `screenContext: String?` on `execute(userInput:screenContext:)` wrapped inside `<untrusted_content type="active_screen_context">...</untrusted_content>` (`<= 1800` chars) with closing-tag escaping + teach system prompt when to call screen/selection/OCR tools.
   - `ViewModels/MainViewModel.swift`: Add `includeScreenContextByDefault` (UserDefaults-backed, default `true`), one-shot `attachScreenOCRForNextTurn` toggle, `activeExternalAppName`, and Tier 1/Tier 2 context gathering in `processVoiceInput`.
2. **UI/UX (`ui`)**:
   - `Views/DynamicIslandContainerView.swift`: Add compact external-app context chip (`Context: <App>`) + 1-click `"Attach OCR"` toggle in `standardAssistantBody`, AND fix `-layoutSubtreeIfNeeded` warning by deferring `controller.updateExpandedHeight` via `DispatchQueue.main.async` inside `.onPreferenceChange(IslandHeightPreferenceKey.self)`.
   - `Views/DashboardView.swift`: Add `"Screen & Selection Context"` section in `SettingsView` (preserve existing frame/Dark appearance fixes) with toggle + Accessibility & Screen Recording status badges + System Settings links.
3. **Testing (`testing`)**:
   - `OmniDeskTests/ScreenContextConnectorTests.swift`: Mock-provider unit tests covering `ActiveAppTracker`, `ScreenContextConnector` tools, TCC denied errors, char truncation, `<untrusted_content>` escaping, `ActionHandler` / `MCPServerBridge` discovery, and full clean `xcodebuild clean test -only-testing:OmniDeskTests`.
4. **GitHub (`github`)**:
   - Phase-wise Conventional Commits on `feat/f2-screen-context`; audit diff & conflicts vs `origin/main`; wait for explicit push/PR confirmation.
