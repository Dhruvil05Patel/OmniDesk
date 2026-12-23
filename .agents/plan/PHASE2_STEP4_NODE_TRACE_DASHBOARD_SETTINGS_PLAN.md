# Phase 2 · Step 4 Execution Plan — Obsidian Node Trace, *Today* Dashboard Header & Settings Sidebar Rail

- **Branch:** `feat/phase-2` (HEAD `9e5a036`)
- **Artifact Plan:** [`phase2_step4_node_trace_dashboard_settings_plan.md`](file:///Users/dhruvilpatel/.gemini/antigravity-cli/brain/445c43d6-1f54-4277-9f30-186a6815ca9a/phase2_step4_node_trace_dashboard_settings_plan.md)
- **Master Roadmap:** [`PHASE2_MASTER_ROADMAP.md`](file:///Users/dhruvilpatel/Desktop/OmniDesk/.agents/plan/PHASE2_MASTER_ROADMAP.md)
- **Prerequisites Completed:** Phase 1 (`364149b`), Phase 2 · Step 1 (`e60c425`), Phase 2 · Step 2 (`a23313d`), Phase 2 · Step 3 (`9e5a036`)
- **Scope:** **Phase 2 · Step 4 ONLY** (final step of Phase 2): `ObsidianNodeTrace.swift`, `DashboardTodayHeader.swift`, `SettingsSidebarNavigation.swift`, `DynamicIslandContainerView.swift` (`AgentToolTraceStrip`), `DashboardView.swift` (`DashboardView` Today header + `SettingsView` split sidebar), `SettingsWindowController.swift`, and `Phase2NodeTraceDashboardSettingsTests.swift`.
- **Agents, Skills & Slash Commands:**
  - Agents: `planner` -> `ui` -> `critics` -> `testing` -> `github-commit`
  - Skills: `.agents/skills/omnidesk-liquid-ui/SKILL.md`, `.agents/skills/swiftui-hud-verification/SKILL.md`, `grounded-ui-code-critic`, `swift-test`, `zero-trust-git-workflow`
  - Slash Commands: `/plan`, `/grill-me`, `/boost`, `/artifact`, `/swift-test`, `/compact`

## Execution Checklist (Step 4 Only)
1. **New Phase 2 UI Modules (`[NEW]` under synced `OmniDesk/UI/`):**
   - `OmniDesk/UI/ObsidianNodeTrace.swift`: Define `nonisolated` `ObsidianNodeTraceMetrics` (total workflow latency summary, compact formatting) and `ObsidianNodeTraceStrip` rendering dark obsidian / adaptive Light-Dark node cards (`port status icon -> connector label -> latency capsule`) linked by directional hairline rails (`2pt` port dot + connecting hairline + subtle chevron), adapting cleanly for `.dynamicIsland` and `.dashboard` styles, `reduceMotion`, `reduceTransparency`, `colorSchemeContrast`, and `differentiateWithoutColor`.
   - `OmniDesk/UI/DashboardTodayHeader.swift`: Define `DashboardTodayHeader` displaying current weekday/date header, live next-meeting cue (`UpcomingMeetingSnapshot` + countdown badge when available, or calm ready cue), open vs completed task count pill, shelf/clipboard item summary, and an accessible `⌥ Space` Notch HUD trigger button (`OmniTactileButtonStyle`). Zero fabricated telemetry.
   - `OmniDesk/UI/SettingsSidebarNavigation.swift`: Define `SettingsCategory: String, CaseIterable, Identifiable, Sendable` (`general`, `voice`, `aiProviders`, `productivity`, `automation`, `privacy`) with icon/subtitle metadata and `SettingsSidebarRail` (`196pt` macOS sidebar column featuring `OmniMarkView(size: 16)` header, `>= 32pt` tactile sidebar items, visible `Differentiate Without Color` selection bar + `OmniTactileButtonStyle` focus rings, and Light/Dark adaptation).
2. **Integrate Across HUD, Dashboard & Settings (`[MODIFY]`):**
   - `Views/DynamicIslandContainerView.swift`: Upgrade `AgentToolTraceStrip` (`lines 2530–2613`) to delegate directly to `ObsidianNodeTraceStrip` (preserving exact `AgentToolTraceStrip(steps:style:)` API used by both `DynamicIslandContainerView:1522` and `DashboardView:680`).
   - `Views/DashboardView.swift`:
     - Insert `DashboardTodayHeader` at the top of `DashboardView`'s main `ScrollView` (`lines 142–185`) bound to `viewModel.tasks`, `calendarMonitor`, `shelfManager`, and `DynamicIslandPanelController.shared`.
     - Refactor `SettingsView` (`lines 710–1480`) into a clean two-pane macOS sidebar split (`SettingsSidebarRail` + category `ScrollView` detail column preserving every single existing toggle, picker, `MeetingNotesSettingsSection()`, `AIProviderSettingsSection()`, `GmailSettingsSection()`, `PermissionsHubSection()`, `Safety & Action Gateway`, `closeSettings()`, and keeping `SettingsView(initialCategory: .general)` zero-arg compatible).
   - `OmniDesk/Controllers/SettingsWindowController.swift`: Expand default window size from `456×540` (`minSize: 440×480, maxSize: 560×760`) to `720×580` (`minSize: 660×500, maxSize: 920×840`) so the `196pt` sidebar + detail pane have generous width while satisfying `AudioStabilityAndLifecycleTests` (`>= 440×480`).
3. **Critic Audit & Serialized Tests (`[NEW] OmniDeskTests/Phase2NodeTraceDashboardSettingsTests.swift`):**
   - Test `ObsidianNodeTraceMetrics` latency totals & formatting across empty, single, and mixed pass/fail traces.
   - Host `ObsidianNodeTraceStrip` (`.dynamicIsland` + `.dashboard` in Dark/Light), `DashboardTodayHeader`, `SettingsSidebarRail`, and all `6` `SettingsCategory` panes in `SettingsView(initialCategory:)` + `DashboardView()` across `.dark` and `.light` `ColorScheme`s.
   - Pass `critics` (`0 [BLOCKER]`, `0 [WARNING]`) -> full serialized `xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' -parallel-testing-enabled NO clean test -only-testing:OmniDeskTests`.
