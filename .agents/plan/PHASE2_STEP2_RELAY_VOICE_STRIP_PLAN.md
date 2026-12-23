# Phase 2 · Step 2 Execution Plan — Relay & Voice Mode Strip

- **Branch:** `feat/phase-2` (HEAD `e60c425`)
- **Artifact Plan:** [`phase2_step2_relay_voice_strip_plan.md`](file:///Users/dhruvilpatel/.gemini/antigravity-cli/brain/445c43d6-1f54-4277-9f30-186a6815ca9a/phase2_step2_relay_voice_strip_plan.md)
- **Master Roadmap:** [`PHASE2_MASTER_ROADMAP.md`](file:///Users/dhruvilpatel/Desktop/OmniDesk/.agents/plan/PHASE2_MASTER_ROADMAP.md)
- **Prerequisites Completed:** Phase 1 (`364149b`) + Phase 2 · Step 1 (`e60c425` — Inlet Liquid Tab Switcher)
- **Scope:** **Phase 2 · Step 2 ONLY** (`RelayVoiceStrip.swift`, `DynamicIslandContainerView.swift` voice strip + transcript polish, `VoiceView.swift` Relay upgrade, `Phase2RelayVoiceStripTests.swift`). Steps 3 (`Vellum Pocket Drop Shelf`) and 4 (`Obsidian Node Trace / Today Header / Settings Sidebar`) stay deferred until Step 2 passes `critics` + serialized `OmniDeskTests` and is committed.
- **Agents, Skills & Slash Commands:**
  - Agents: `planner` -> `ui` -> `critics` -> `testing` -> `github-commit`
  - Skills: `.agents/skills/omnidesk-liquid-ui/SKILL.md`, `.agents/skills/voice-task-pipeline/SKILL.md`, `.agents/skills/swiftui-hud-verification/SKILL.md`, `grounded-ui-code-critic`, `swift-test`
  - Slash Commands: `/plan`, `/boost`, `/artifact`, `/swift-test`, `/compact`

## Execution Checklist (Step 2 Only)
1. **Shared Relay Components (`[NEW] OmniDesk/UI/RelayVoiceStrip.swift`):**
   - Place in synced `OmniDesk/UI/` (`no .pbxproj edits`; explicit `CoreGraphics`, `Foundation`, `SwiftUI` imports; `@MainActor`).
   - Implement `RelayWaveformVisualizer: View` rendering bounded, symmetrical Gaussian-weighted harmonic bars (`7` inline HUD bars or `17` Dashboard bars) reactively driven by clamped `audioLevel: Float` (`0...1`) without unbounded idle redraw loops, respecting `accessibilityReduceMotion`.
   - Implement `RelayHUDVoiceStrip: View` replacing the plain mic button, 4-bar indicator, inline `ProgressView()`, and `5.5pt` dictation `Circle()` inside `standardAssistantBody` (`DynamicIslandContainerView.swift:1413–1492`) with a frosted cobalt-indigo Relay Voice Pill pairing crisp mic capture controls, inline waveform, and an `OmniMarkView(size: 12)` semantic status badge.
   - Implement `RelayTranscriptSurface: View` providing clean obsidian/cobalt transcript framing for live voice transcripts in the HUD (`DynamicIslandContainerView.swift:1586–1597`).
2. **HUD & Dashboard Voice Integration:**
   - `[MODIFY] Views/DynamicIslandContainerView.swift`: Wire `RelayHUDVoiceStrip` and `RelayTranscriptSurface` into `standardAssistantBody`, preserving `toggleVoiceRecording()`, `statusMessage`, `IslandHeightPreferenceKey`, `<= 416pt` horizontal width budget, and VoiceOver labels/values/hints.
   - `[MODIFY] Views/VoiceView.swift`: Upgrade `VoiceView` (`lines 38–199`) to replace the `7pt` `circle.fill` indicator with `OmniMarkView` (`size: 14`, adaptive Light/Dark), swap `MinimalWaveformBar` for `RelayWaveformVisualizer` inside a cobalt-indigo glass trough, and preserve `isShortcutsDisabled` (`Space` / `Esc` gating), `Color.omniDestructiveFill` contrast, and the exact initializer signature (`VoiceView(voiceService:isShortcutsDisabled:onCommitTranscript:)`).
3. **Critic Audit & Serialized Tests (`[NEW] OmniDeskTests/Phase2RelayVoiceStripTests.swift`):**
   - Test `RelayWaveformVisualizer.clampedBarHeights(...)` strict bounds across `level: -0.5...2.0`, `isRecording: true/false`, and `reduceMotion: true/false`.
   - Host `RelayHUDVoiceStrip` (`<= 416pt` width across all `OmniMarkState`s + `isRecording` + status messages) and `VoiceView` across Dark and Light `ColorScheme`s with zero layout errors.
   - Run `critics` (`0 [BLOCKER]`, `0 [WARNING]`) -> serialized `xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' -parallel-testing-enabled NO clean test -only-testing:OmniDeskTests`.
