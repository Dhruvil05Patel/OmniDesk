# Phase 2 · Step 3 Execution Plan — Vellum Pocket Drop Shelf

- **Branch:** `feat/phase-2` (HEAD `a23313d`)
- **Artifact Plan:** [`phase2_step3_vellum_drop_shelf_plan.md`](file:///Users/dhruvilpatel/.gemini/antigravity-cli/brain/445c43d6-1f54-4277-9f30-186a6815ca9a/phase2_step3_vellum_drop_shelf_plan.md)
- **Master Roadmap:** [`PHASE2_MASTER_ROADMAP.md`](file:///Users/dhruvilpatel/Desktop/OmniDesk/.agents/plan/PHASE2_MASTER_ROADMAP.md)
- **Prerequisites Completed:** Phase 1 (`364149b`), Phase 2 · Step 1 (`e60c425`), Phase 2 · Step 2 (`a23313d`)
- **Scope:** **Phase 2 · Step 3 ONLY** (`VellumDropShelfViews.swift`, `NotchClipboardAndShelfViews.swift`, `Phase2VellumDropShelfTests.swift`). Step 4 (`Obsidian Node Trace, Today Header & Settings Sidebar`) stays deferred until Step 3 passes `critics` + serialized `OmniDeskTests` and is committed.
- **Agents, Skills & Slash Commands:**
  - Agents: `planner` -> `ui` -> `critics` -> `testing` -> `github-commit`
  - Skills: `.agents/skills/omnidesk-liquid-ui/SKILL.md`, `.agents/skills/macos-drag-drop-shelf/SKILL.md`, `.agents/skills/swiftui-hud-verification/SKILL.md`, `grounded-ui-code-critic`, `swift-test`
  - Slash Commands: `/plan`, `/grill-me`, `/boost`, `/artifact`, `/swift-test`, `/compact`

## Execution Checklist (Step 3 Only)
1. **Vellum Pocket Components (`[NEW] OmniDesk/UI/VellumDropShelfViews.swift`):**
   - Place in synced `OmniDesk/UI/` (`no .pbxproj edits`; explicit `CoreGraphics`, `Foundation`, `SwiftUI`, `AppKit` imports).
   - Define `public nonisolated enum VellumPocketMetrics: Sendable` calculating bounded stacked preview tilt angles (`-7°...7°` idle / widened `-11°...11°` during drag-over, strictly `0°` when `reduceMotion == true`) and vertical lifts.
   - Implement `VellumPocketDropZone` & `VellumPocketStackPreview` (layered frosted glass pocket lip + fanned card stack peeking on empty / `isDropActive`, compact when staged items occupy `shelfItemsList`, honoring `reduceMotion`, `reduceTransparency`, `colorSchemeContrast == .increased`, and `differentiateWithoutColor`).
   - Implement `VellumShelfItemCard` wrapping staged items in a vellum surface with top specular chamfer, framed `32×32` `ShelfIconCache` Finder icon well, non-clipping outer card geometry so `OmniTactileButtonStyle` focus rings stay unclipped, and strict preservation of `ShelfDragSourceRepresentable` (`NSDraggingSource`) overlay clear of right action buttons (`Ask AI`, `Reveal in Finder`, `Remove`).
2. **Shelf View Integration (`[MODIFY] Views/NotchClipboardAndShelfViews.swift`):**
   - Replace `dropZoneBanner(isEmpty:)` (`lines 1426–1494`) with `VellumPocketDropZone` (paired with `ShelfIconCache.shared` thumbnails when items are staged) and refactor `ShelfItemRow` (`lines 1694–1920`) to delegate to `VellumShelfItemCard`.
   - Keep `DynamicIslandNotchShelfView` initializer, `ShelfDragSourceNSView`, `shelfToolbar` (`Drag All`, `Ask AI`, `Clear Shelf`), `ShelfChromeHeightPreferenceKey`, and `ShelfListHeightPreferenceKey` intact.
3. **Critic Audit & Serialized Tests (`[NEW] OmniDeskTests/Phase2VellumDropShelfTests.swift`):**
   - Unit test `VellumPocketMetrics` tilt/lift clamping and zero-motion invariant (`reduceMotion == true`).
   - Host `VellumPocketDropZone` (empty, populated, `isDropActive`, Light/Dark host) and `VellumShelfItemCard` (existing, temporary snippet, missing-on-disk) within `<= 436pt` width bounds (`480 - 44`).
   - Host isolated `DynamicIslandNotchShelfView` across empty and multi-item staged shelves using isolated `NotchShelfManager` / `DynamicIslandPanelController()`.
   - Pass `critics` (`0 [BLOCKER]`, `0 [WARNING]`) -> serialized `xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' -parallel-testing-enabled NO clean test -only-testing:OmniDeskTests`.
