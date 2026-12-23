# Phase 2 Master Sequential Roadmap — Liquid Titanium HUD & Dashboard Overhaul

- **Prerequisite Baseline:** Phase 1 merged into `main` at `364149b` (PR #21, `175/175` serialized `OmniDeskTests` passing).
- **Phase 2 Branch:** `feat/phase-2` (created from `main` @ `364149b` — never commit or work directly on `main`).
- **Governing Instructions & Rules:**
  - [`AGENTS.md`](file:///Users/dhruvilpatel/Desktop/OmniDesk/AGENTS.md)
  - [`.agents/rules/phase2-ui-engineering.md`](file:///Users/dhruvilpatel/Desktop/OmniDesk/.agents/rules/phase2-ui-engineering.md)
  - [`.agents/agents/ui.md`](file:///Users/dhruvilpatel/Desktop/OmniDesk/.agents/agents/ui.md) · [`critics.md`](file:///Users/dhruvilpatel/Desktop/OmniDesk/.agents/agents/critics.md) · [`testing.md`](file:///Users/dhruvilpatel/Desktop/OmniDesk/.agents/agents/testing.md) · [`orchestrator.md`](file:///Users/dhruvilpatel/Desktop/OmniDesk/.agents/agents/orchestrator.md)

---

## Sequential Execution Discipline (One Step at a Time)

Every Phase 2 step executes **strictly sequentially** to eliminate hallucinations, context drift, and cross-surface UI regressions:

```text
[Step N Selected]
   │
   ▼  (/plan, /grill-me)
1. Inspect exact target file slices -> Write .agents/plan/PHASE2_STEP<N>_*_PLAN.md -> Wait for User Approval
   │
   ▼  (UI Agent + /boost when complex; Skills: omnidesk-liquid-ui + domain skill)
2. Build cohesive component in OmniDesk/UI/ + integrate into target View (preserving DesignTokens & Phase 1 marks)
   │
   ▼  (Critics Agent; Skill: grounded-ui-code-critic)
3. Adversarial Read-Only Audit -> Loop back on any [BLOCKER] or [WARNING] until APPROVED
   │
   ▼  (/swift-test; Skill: swiftui-hud-verification)
4. Add unit/NSHostingView tests in OmniDeskTests/ -> Run full serialized OmniDeskTests (`0` failed, `0` skipped)
   │
   ▼  (/artifact, zero-trust-git-workflow -> /compact)
5. Update walkthrough.md -> Commit ONLY Step N to feat/phase-2 -> /compact before Step N+1
```

---

## Ordered Steps, Verified Targets, Skills & Slash Commands

| Step | Scope & Target Code Sites | Agents & Skills | Recommended Slash Commands | Status |
| :---: | :--- | :--- | :--- | :---: |
| **Step 1** | **Inlet Liquid Tab Switcher**: Shared `@Namespace` + `matchedGeometryEffect` sliding glass capsule in [`islandTabSwitcher`](file:///Users/dhruvilpatel/Desktop/OmniDesk/Views/DynamicIslandContainerView.swift#L1016-L1095) (`OmniDesk/UI/InletTabSwitcher.swift`), badge pills, keyboard/focus ring polish, dark/reduceMotion/increaseContrast verification | `planner` -> `ui` -> `critics` -> `testing`<br>Skills: `omnidesk-liquid-ui`, `swiftui-hud-verification`, `grounded-ui-code-critic`, `swift-test` | `/plan`, `/artifact`, `/swift-test`, `/compact` | **Planned Next** (`PHASE2_STEP1_INLET_TAB_SWITCHER_PLAN.md`) |
| **Step 2** | **Relay & Voice Mode Strip**: Replace inline `ProgressView()`, `5.5pt` dictation `Circle()`, and 4 plain `RoundedRectangle` bars in [`standardAssistantBody`](file:///Users/dhruvilpatel/Desktop/OmniDesk/Views/DynamicIslandContainerView.swift#L1463-L1545) + dot/waveform in [`VoiceView.swift`](file:///Users/dhruvilpatel/Desktop/OmniDesk/Views/VoiceView.swift#L41-L93) with a frosted cobalt-indigo Relay Voice Strip integrated cleanly with `OmniMarkView` | `planner` -> `ui` -> `critics` -> `testing`<br>Skills: `omnidesk-liquid-ui`, `voice-task-pipeline`, `swiftui-hud-verification`, `grounded-ui-code-critic`, `swift-test` | `/plan`, `/boost`, `/swift-test`, `/compact` | Deferred until Step 1 committed |
| **Step 3** | **Vellum Pocket Drop Shelf**: Restyle [`DynamicIslandNotchShelfView`](file:///Users/dhruvilpatel/Desktop/OmniDesk/Views/NotchClipboardAndShelfViews.swift#L1348-L1560) drop-zone banner and staged file stack into Aman-inspired frosted *Vellum* pocket cards with subtle drag-hover stack depth (`controller.isFileDragHoveredOverNotch`), preserving `NSDraggingSource` single/batch drag-out | `planner` -> `ui` -> `critics` -> `testing`<br>Skills: `omnidesk-liquid-ui`, `macos-drag-drop-shelf`, `swiftui-hud-verification`, `grounded-ui-code-critic`, `swift-test` | `/plan`, `/grill-me`, `/boost`, `/swift-test`, `/compact` | Deferred until Step 2 committed |
| **Step 4** | **Obsidian Node Workflow Trace, *Today* Header & Settings Sidebar**: Connect [`AgentToolTraceStrip`](file:///Users/dhruvilpatel/Desktop/OmniDesk/Views/DynamicIslandContainerView.swift#L2664-L2747) capsules with hairline connector nodes (`@uisabor`), balance [`DashboardView`](file:///Users/dhruvilpatel/Desktop/OmniDesk/Views/DashboardView.swift#L45-L160) with a *Today* contextual overview strip, and refactor [`SettingsView`](file:///Users/dhruvilpatel/Desktop/OmniDesk/Views/DashboardView.swift#L710-L775) into a clean macOS split sidebar rail | `planner` -> `ui` -> `critics` -> `testing`<br>Skills: `omnidesk-liquid-ui`, `swiftui-hud-verification`, `grounded-ui-code-critic`, `swift-test`, `zero-trust-git-workflow` | `/plan`, `/grill-me`, `/boost`, `/swift-test`, `/learn`, `/compact` | Deferred until Step 3 committed |

---

## Anti-Hallucination & Customization Architecture Notes

- **Slash Commands vs. Skills in Antigravity CLI:** Built-in user slash commands (`/plan`, `/grill-me`, `/boost`, `/swift-test`, `/artifact`, `/compact`, `/teamwork`, `/learn`) control session workflow and reasoning depth; domain procedures live as progressive-disclosure skills under [`.agents/skills/`](file:///Users/dhruvilpatel/Desktop/OmniDesk/.agents/skills) (`omnidesk-liquid-ui`, `swiftui-hud-verification`, `macos-drag-drop-shelf`, `voice-task-pipeline`, `macos-notch-fullscreen`) and repo rules under [`.agents/rules/`](file:///Users/dhruvilpatel/Desktop/OmniDesk/.agents/rules/phase2-ui-engineering.md).
- **Mandatory Pre-Flight for Every Step:** Before drafting Step `N`'s plan, verify the active branch via `git branch --show-current` and re-read the exact target file lines (never cite line ranges or symbol signatures from memory).
