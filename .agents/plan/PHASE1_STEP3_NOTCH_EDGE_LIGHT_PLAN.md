# Phase 1 · Step 3 Execution Plan — Collapsed Notch Edge Light & Wing Micro-States

- **Branch**: `feat/phase1-brand-notch-icon` (HEAD `0ccc4ca`)
- **Artifact Plan**: [`phase1_step3_notch_edge_light_plan.md`](file:///Users/dhruvilpatel/.gemini/antigravity-cli/brain/445c43d6-1f54-4277-9f30-186a6815ca9a/phase1_step3_notch_edge_light_plan.md)
- **Prerequisites Completed**: Step 1 (`601e0e8` — Liquid Titanium Notch Prism App Icon) & Step 2 (`0ccc4ca` — `OmniMarkView` + Menu Bar Template Icon)
- **Scope**: **Phase 1 · Step 3 ONLY** (Collapsed Notch *Edge Light* rim glow + symmetrical Wing Micro-States + elimination of the legacy collapsed `5.5pt` circle fallback). Future phases (`Vellum Drop Shelf`, `Inlet Tabs`, `Relay Voice Strip`, `Node Trace`, `Settings Sidebar`) stay out of scope.
- **Agents & Skills**: `ui` -> `critics` -> `testing` (`macos-notch-fullscreen`, `grounded-ui-code-critic`, `swift-test`)

## Execution Checklist (Step 3 Only)
1. **Collapsed Edge Light & Wing Badge Module (`[NEW] OmniDesk/Brand/OmniNotchEdgeLight.swift`)**:
   - Define `OmniNotchEdgeLightMode: Sendable, Equatable` (`.stealth`, `.titaniumSpecular`, `.awake`, `.listening(level: Float)`, `.thinking`, `.dictating`, `.approvalRequired`, `.muted`, `.error`, `.dragDropReady`, `.meetingRecording(paused: Bool)`) and deterministic `OmniNotchEdgeLightMode.resolve(...)`.
   - Build `OmniNotchEdgeLightOverlay<ShapeType: InsettableShape>: View` rendering inset specular/semantic rim strokes strictly inside `DynamicIslandNotchShape` (zero bleed outside `183×32pt` hardware notch bounds, zero repeating timers at idle, `TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion))` strictly gated on active `.thinking`, plus `accessibilityIncreaseContrast` & `accessibilityDifferentiateWithoutColor` dashed/double-stroke distinction).
   - Add compact wing status pill/micro-badge helper (`OmniNotchWingMicroBadge`) backed by `OmniMarkView` + `OmniMarkState`.
2. **Collapsed Notch & Wing Integration (`[MODIFY] Views/DynamicIslandContainerView.swift`)**:
   - Replace the static white/black stroke on both collapsed hardware-notch stealth mode (`lines 409–418`) and non-notch pill (`lines 457–466`) plus `collapsedNotchWingsView` (`lines 513–522`) with `OmniNotchEdgeLightOverlay` driven by `OmniNotchEdgeLightMode.resolve(...)` (preserving 100% unhovered idle stealth on hardware-notch Macs unless `increaseContrast` is active).
   - Wire `controller.isFileDragHoveredOverNotch` into `OmniNotchEdgeLightMode.resolve(...)` and `collapsedAccessibilityValue`.
   - Replace the legacy `Circle().fill(viewModel.status == .idle ? ...)` fallback in `collapsedRightWingContent` (`lines 730–735`) with `OmniNotchWingMicroBadge`, and surface compact non-idle assistant micro-states (`OmniMarkView(size: 11)` + short cue) cleanly in collapsed wings without displacing `REC MM:SS` privacy priority or exceeding `clampedWingWidth` budgets (`<= 82pt`).
3. **Critic Audit & Serialized Tests (`[NEW] OmniDeskTests/OmniNotchEdgeLightTests.swift`)**:
   - Unit test `OmniNotchEdgeLightMode.resolve(...)` precedence (drag hover, muted/error/approval/dictation/awake/listening/thinking, meeting recording, hover, non-notch, stealth idle).
   - Verify `NSHostingView` rendering across all `OmniNotchEdgeLightMode` cases, `reduceMotion`/`increaseContrast`/`differentiateWithoutColor`, and `DynamicIslandContainerView` collapsed stealth & wing micro-states (`collapsedWingWidth == 0` and `76pt`).
   - Run `critics` review -> serialized `xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' -parallel-testing-enabled NO clean test -only-testing:OmniDeskTests`.
