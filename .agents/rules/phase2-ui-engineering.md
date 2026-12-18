# Phase 2 UI & Anti-Hallucination Engineering Rule

Always enforce these workspace rules alongside root `AGENTS.md` before planning, writing, or auditing any OmniDesk Phase 2 UI change.

## 1. Zero-Trust Branch & Sequential Execution Guard
- Run `git branch --show-current` first. Never edit Swift source files directly on `main`, `master`, or a closed/pushed Phase 1 PR branch (`feat/phase1-brand-notch-icon`); confirm branch creation (`feat/phase2-...`) with the user first.
- Execute **one Phase 2 step at a time**:
  1. Inspect every target Swift/SwiftUI/Test file slice directly via `read_file` before writing code or citing line numbers.
  2. Write and obtain explicit user approval on `.agents/plan/PHASE2_STEP<N>_..._PLAN.md` (and matching artifact plan) before editing source files.
  3. Implement Step `N` cleanly -> run `critics` review (loop back until `0 [BLOCKER]`, `0 [WARNING]`) -> run serialized `OmniDeskTests` -> generate visual preview when layout/motion changed -> update `walkthrough.md` -> commit only Step `N` before drafting Step `N+1`.

## 2. Xcode Synced Module & Swift 6 Compiler Rules
- **No Root `Views/` Additions Without `.pbxproj`:** `OmniDesk/` (`OmniDesk/Brand/`, `OmniDesk/UI/`) and `OmniDeskTests/` auto-discover `.swift` files via `PBXFileSystemSynchronizedRootGroup`. Place new reusable Phase 2 SwiftUI components under `OmniDesk/UI/` rather than root `Views/` unless updating `OmniDesk.xcodeproj/project.pbxproj`.
- **Swift 6 Flags:**
  - `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`: SwiftUI views stay `@MainActor`; pure data enums/helpers needing background/`nonisolated` usage must be explicitly marked `nonisolated` and `Sendable` without touching `@MainActor` `Color.omni*` properties.
  - `SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES`: Declare explicit `import SwiftUI`, `import Foundation`, `import CoreGraphics`, `import AppKit`, or `import Combine` in every file.
- **Zero Force-Unwrapping:** Never introduce `!` force-unwraps or `try!`.

## 3. Design System & Phase 1 Brand Continuity
- **Canonical Tokens Only:** Reference `Utilities/DesignTokens.swift` (`DynamicIslandPalette`, `Color.omni*`, `VisualEffectBlur`, `MinimalCardModifier`, `OmniTactileButtonStyle`, `KeyboardShortcutBadge`). Zero raw hex literals.
- **Preserve Phase 1 Identity:** Never reintroduce generic `"sparkles"` brand/status placeholders or unstyled `Circle()` status dots; build atop `OmniMarkView`, `OmniMarkState`, and `OmniNotchEdgeLightOverlay`.
- **Preserve Hardware Constraints:** Never break `DynamicIslandPanelController` hardware-notch idle stealth, `clampedWingWidth` (`auxiliaryTopLeftArea`/`auxiliaryTopRightArea`), `PreferenceKey` bidirectional height tracking, or AppKit `NSDraggingDestination`/`NSDraggingSource` non-activating drag behavior.

## 4. Mandatory Accessibility & Battery Hygiene
- Gate every spring/matchedGeometry/repeating visual effect on `@Environment(\.accessibilityReduceMotion)` (use `.opacity` or `nil` fallback).
- Gate continuous `TimelineView` loops strictly to active transient states (zero idle redraw timers on battery).
- Adapt fills/strokes cleanly for `@Environment(\.accessibilityReduceTransparency)`, `@Environment(\.colorSchemeContrast)`, and `@Environment(\.accessibilityDifferentiateWithoutColor)`.
- Maintain `>= 24×24pt` comfortable interactive targets, visible keyboard focus (`OmniTactileButtonStyle`), logical Tab/Esc focus order, and crisp VoiceOver labels/values/hints.
