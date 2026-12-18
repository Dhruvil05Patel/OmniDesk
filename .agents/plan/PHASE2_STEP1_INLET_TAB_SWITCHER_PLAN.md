# Phase 2 · Step 1 Execution Plan — Inlet Liquid Tab Switcher

- **Branch:** `feat/phase-2` (created from `main` @ `364149b`)
- **Artifact Plan:** [`phase2_step1_inlet_tab_switcher_plan.md`](file:///Users/dhruvilpatel/.gemini/antigravity-cli/brain/445c43d6-1f54-4277-9f30-186a6815ca9a/phase2_step1_inlet_tab_switcher_plan.md)
- **Master Roadmap:** [`PHASE2_MASTER_ROADMAP.md`](file:///Users/dhruvilpatel/Desktop/OmniDesk/.agents/plan/PHASE2_MASTER_ROADMAP.md)
- **Scope:** **Phase 2 · Step 1 ONLY** (`InletTabSwitcherView` + `DynamicIslandContainerView.islandTabSwitcher` + `Phase2InletTabSwitcherTests`). Steps 2–4 stay deferred until Step 1 passes critic + serialized tests and is committed.
- **Agents, Skills & Slash Commands:**
  - Agents: `planner` -> `ui` -> `critics` -> `testing` -> `github-commit`
  - Skills: `.agents/skills/omnidesk-liquid-ui/SKILL.md`, `.agents/skills/swiftui-hud-verification/SKILL.md`, `grounded-ui-code-critic`, `swift-test`
  - Slash Commands: `/plan`, `/artifact`, `/swift-test`, `/compact`

## Execution Checklist (Step 1 Only)
1. **Branch Confirmation Gate:** Verified active branch `feat/phase-2` off `main` (`364149b`) before editing any `.swift` file.
2. **Inlet Tab Switcher Component (`[NEW] OmniDesk/UI/InletTabSwitcher.swift`):**
   - Create `public struct InletTabSwitcherView: View` under synced `OmniDesk/UI/` (auto-discovered, zero `.pbxproj` edits, explicit `SwiftUI`, `Foundation`, `CoreGraphics` imports).
   - Render unified recessed pill rail (`Capsule` in `DynamicIslandPalette.inputFill` / `opaqueSurface` for `reduceTransparency`) housing `availableIslandTabs`.
   - Use `@Namespace` + `matchedGeometryEffect(id: "activeInletTab", in: ...)` for the sliding liquid titanium/indigo glass highlight capsule (respecting `accessibilityReduceMotion`, `accessibilityReduceTransparency`, `colorSchemeContrast == .increased`, and `OmniTactileButtonStyle` keyboard focus rings).
   - Preserve `OmniMarkView` (`size: 11`) for `.assistant`, `tab.iconName` for `.meetings`/`.clipboard`/`.shelf`, badge count capsules, and complete accessibility labels/values/hints/traits.
3. **HUD Integration (`[MODIFY] Views/DynamicIslandContainerView.swift`):**
   - Replace inline `ForEach` capsule chrome in `islandTabSwitcher` (`lines 1016–1103`) with `InletTabSwitcherView`, maintaining `controller.pinExpansion()`, animated tab selection (`reduceMotion` aware), `tabHelpText(for:)`, and `tabAccessibilityValue(...)`.
4. **Critic Audit & Serialized Tests (`[NEW] OmniDeskTests/Phase2InletTabSwitcherTests.swift`):**
   - Test `NSHostingView` fitting width (`<= 436pt` budget on non-notch expanded width), min height (`>= 26pt`), all 4 tabs & 3-tab (`enableNotchFileShelf == false`) configurations, badge counts, and accessibility toggles.
   - Pass `critics` (`0 [BLOCKER]`, `0 [WARNING]`) -> serialized `xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' -parallel-testing-enabled NO clean test -only-testing:OmniDeskTests`.
