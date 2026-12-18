# Phase 1 · Step 2 Execution Plan — Morphing Notch & Menu Bar Brand Mark (`OmniMarkView`)

- **Branch**: `feat/phase1-brand-notch-icon` (created from `feat/f9-meeting-notes-permissions-gmail`, HEAD `e24484a`)
- **Artifact Plan**: [`phase1_step2_morphing_brand_mark_plan.md`](file:///Users/dhruvilpatel/.gemini/antigravity-cli/brain/445c43d6-1f54-4277-9f30-186a6815ca9a/phase1_step2_morphing_brand_mark_plan.md)
- **Prerequisite**: Step 1 (`601e0e8`) — Liquid Titanium Notch Prism App Icon & `.agents/brand/omnidesk-symbol.svg`
- **Scope**: Phase 1 · Step 2 ONLY (`OmniMarkView`, `OmniBrandIconRenderer`, Menu Bar, Dynamic Island HUD, Dashboard). Step 3 (Collapsed Notch Edge Light & Wing Micro-States) gets its own separate `.md` plan after Step 2 completes.
- **Agents & Skills**: `ui` -> `critics` -> `testing`

## Execution Checklist (Step 2 Only)
1. **Brand Mark & Menu Bar Renderer (`OmniDesk/Brand/OmniMarkView.swift`)**:
   - `[NEW] OmniDesk/Brand/OmniMarkView.swift`: Define `OmniMarkState` (`.idle(wakeArmed:)`, `.awake`, `.listening(level:)`, `.thinking`, `.dictating`, `.approvalRequired`, `.muted`, `.error`), SwiftUI `OmniMarkView` (Liquid Titanium Split-Prism geometry + Mull-style 6-dot morphing thinking constellation + audio-reactive bars with `accessibilityReduceMotion` and `TimelineView` gated strictly to active `.thinking`), and `OmniBrandIconRenderer.menuBarTemplateImage()` rendering an `18×18pt` template `NSImage` (`isTemplate = true`). Auto-discovered via `OmniDesk/` synchronized group.
2. **Menu Bar, Dynamic Island & Dashboard Integration**:
   - `[MODIFY] Controllers/MenuBarExtraController.swift`: Replace `"sparkles"` `NSStatusItem` symbol with `OmniBrandIconRenderer.menuBarTemplateImage()`.
   - `[MODIFY] Views/DynamicIslandContainerView.swift`: Replace `"sparkles"` in `headerBar`, `collapsedStatusGlyph`, and `.assistant` `islandTabSwitcher` icon with `OmniMarkView`.
   - `[MODIFY] Views/DashboardView.swift`: Replace `"sparkles"` in the top title bar and `assistantResponseCard` header with `OmniMarkView`.
3. **Critic Review & Serialized Tests (`OmniDeskTests/OmniBrandMarkTests.swift`)**:
   - `[NEW] OmniDeskTests/OmniBrandMarkTests.swift`: Test `OmniMarkState.resolve(...)` precedence, `OmniBrandIconRenderer.menuBarTemplateImage()` template/ink integrity, and `NSHostingView` rendering across all 8 states.
   - Run `critics` diff audit -> `xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' -parallel-testing-enabled NO clean test -only-testing:OmniDeskTests`.
