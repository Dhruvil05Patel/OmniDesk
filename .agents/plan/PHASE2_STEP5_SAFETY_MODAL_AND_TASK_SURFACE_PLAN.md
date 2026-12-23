# Phase 2 · Step 5 Execution Plan — Liquid Titanium Safety Authorization Modal & Dashboard Task Surface

- **Branch:** `feat/phase-2` (HEAD `7654132`)
- **Artifact Plan:** [`phase2_step5_safety_modal_and_task_surface_plan.md`](file:///Users/dhruvilpatel/.gemini/antigravity-cli/brain/445c43d6-1f54-4277-9f30-186a6815ca9a/phase2_step5_safety_modal_and_task_surface_plan.md)
- **Master Roadmap:** [`PHASE2_MASTER_ROADMAP.md`](file:///Users/dhruvilpatel/Desktop/OmniDesk/.agents/plan/PHASE2_MASTER_ROADMAP.md)
- **Prerequisites Completed:** Phase 1 (`364149b`), Phase 2 · Step 1 (`e60c425`), Step 2 (`a23313d`), Step 3 (`9e5a036`), Step 4 (`7654132`)
- **Scope:** **Phase 2 · Step 5 ONLY**: `OmniDesk/UI/SafetyAuthorizationCard.swift`, `Views/ActionConfirmationModalView.swift`, `Views/TaskListView.swift`, and `OmniDeskTests/Phase2SafetyAndTaskSurfaceTests.swift`.
- **Agents, Skills & Slash Commands:**
  - Agents: `planner` -> `ui` -> `critics` -> `testing` -> `github-commit`
  - Skills: `.agents/skills/omnidesk-liquid-ui/SKILL.md`, `.agents/skills/swiftui-hud-verification/SKILL.md`, `grounded-ui-code-critic`, `swift-test`, `zero-trust-git-workflow`
  - Slash Commands: `/plan`, `/artifact`, `/boost`, `/swift-test`, `/compact`

## Execution Checklist (Step 5 Only)
1. **New Phase 2 UI Module (`[NEW]` under synced `OmniDesk/UI/`):**
   - `OmniDesk/UI/SafetyAuthorizationCard.swift`:
     - Define `nonisolated` `SafetyAuthorizationMetrics: Sendable` (risk badge label/glyph metadata, sorted bounded parameter rows formatting `ActionRequest.arguments`).
     - Define `SafetyAuthorizationDialogContent` integrating `OmniMarkView(state: .approvalRequired, size: 22)`, Liquid Titanium top chamfer highlight, `differentiateWithoutColor` risk badge glyphs (`xmark.octagon.fill`, `pencil.circle.fill`, `checkmark.shield.fill`) + dashed border on destructive tier, adaptive `reduceTransparency` backdrop & surface fills, WCAG 2.2 AA contrast on `"Authorize Action"` (`Color.omniDestructiveFill`, semantic border without raw `.black.opacity` hacks), and unclipped `OmniTactileButtonStyle` targets (`minHeight: 32`).
2. **Integrate Across Safety Modal & Task Card (`[MODIFY]`):**
   - `Views/ActionConfirmationModalView.swift`: Upgrade overlay scrim (`reduceTransparency` opaque vs subtle dim) and delegate modal body to `SafetyAuthorizationDialogContent` while preserving `SafetyPolicyGate` `approveActiveRequest()` / `rejectActiveRequest()`, `.defaultAction` (`↵`), `.cancelAction` (`ESC`), `.accessibilityAddTraits(.isModal)`, and `.accessibilityAction(.escape)`.
   - `Views/TaskListView.swift`:
     - Remove outer `.clipShape(...)` clipping on `MinimalTaskRow` so `OmniTactileButtonStyle` `-2pt` focus rings on the checkbox (`26×26`) and delete button (`26×26`) render completely unclipped (`>= 4pt` margin + `.background(RoundedRectangle().fill(...))`).
     - Raise unhovered delete icon visibility (`increaseContrast ? 1.0 : 0.78`) to meet WCAG 2.2 SC 1.4.11 non-text contrast without hover dependency.
     - Upgrade schedule chips (`date` / `time`) into tactile titanium micro-pills and align empty-state framing with `DashboardTodayHeader` & `reduceTransparency` opaque surface fallbacks.
3. **Critic Audit & Serialized Tests (`[NEW] OmniDeskTests/Phase2SafetyAndTaskSurfaceTests.swift`):**
   - Test `SafetyAuthorizationMetrics` risk metadata & sorted parameter formatting.
   - Host `SafetyAuthorizationDialogContent` and `ActionConfirmationModalView(policyGate:)` across all `3` `ActionRiskLevel` tiers in Dark & Light modes (isolated `SafetyPolicyGate` instance, restoring state cleanly).
   - Host `TaskListView` across empty, scheduled, completed, and Light/Dark configurations inside `<= 660pt` dashboard widths.
   - Pass `critics` (`0 [BLOCKER]`, `0 [WARNING]`) -> full serialized `xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' -parallel-testing-enabled NO clean test -only-testing:OmniDeskTests`.
