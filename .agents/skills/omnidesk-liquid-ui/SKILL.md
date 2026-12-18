---
name: omnidesk-liquid-ui
description: >-
  Guides Phase 2 SwiftUI HUD, Inlet matchedGeometryEffect tab rails, Relay voice
  mode strips, Vellum pocket drop shelves, node workflow traces, and macOS Settings
  sidebars using OmniDesk DesignTokens, Phase 1 OmniMarkView/OmniNotchEdgeLight, and
  WCAG 2.2 AA accessibility adaptation. Use when implementing or reviewing Phase 2 UI
  upgrades in OmniDesk/UI or Views/.
---

# OmniDesk Liquid Titanium HUD & Phase 2 UI Craft

Use this skill when building any Phase 2 visual component for OmniDesk so every surface preserves hardware-notch precision, Liquid Titanium aesthetic coherence, Swift 6 build cleanliness, and WCAG 2.2 AA accessibility.

## 1. Module Placement & Compiler Guardrails

- Place new reusable SwiftUI views and components under **`OmniDesk/UI/`** (`PBXFileSystemSynchronizedRootGroup` auto-discovers them without editing `.pbxproj`). Do **not** add new `.swift` files inside root `Views/` unless updating `OmniDesk.xcodeproj/project.pbxproj`.
- Declare explicit imports (`import SwiftUI`, `import Foundation`, `import CoreGraphics`, `import AppKit`) for `SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES`.
- Keep SwiftUI `View`s and `@MainActor` UI models under default `MainActor` isolation (`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`); mark pure data helpers `nonisolated` + `Sendable` without referencing `@MainActor` `Color.omni*` tokens inside `nonisolated` getters.
- Zero `!` force-unwraps and zero raw hex color strings (`#...`).

## 2. Canonical DesignTokens & Phase 1 Brand Reuse

- **HUD Surface Tokens** (`Utilities/DesignTokens.swift`):
  - Dynamic Island HUD (`colorScheme: .dark`): `DynamicIslandPalette.surface`, `.opaqueSurface`, `.surfaceStroke`, `.highContrastSurfaceStroke`, `.specularHighlight`, `.controlFill`, `.controlHoverFill`, `.inputFill`, `.inputStroke`, `.highContrastInputStroke`, `.textPrimary`, `.textSecondary`, `.textMuted`.
  - Windowed Surfaces (`DashboardView`, `VoiceView`, `SettingsView`): `Color.omniBackground`, `.omniCardSurface`, `.omniCardSurfaceHover`, `.omniInputSurface`, `.omniBorder`, `.omniBorderHover`, `.omniTextPrimary`, `.omniTextSecondary`, `.omniTextMuted`, `.omniPillBackground`, `.omniAccent`, `.omniEmerald`, `.omniAmber`, `.omniRed`, `.omniDestructiveFill`.
- **Interactive Chrome**: Reuse `OmniTactileButtonStyle` (adds hover brightness + focus ring + `reduceMotion` spring press) and `.minimalCard(...)` (`MinimalCardModifier`).
- **Phase 1 Brand Continuity**: Reuse `OmniMarkView`, `OmniMarkState`, `OmniNotchEdgeLightOverlay`, and `OmniNotchWingMicroBadge` (`OmniDesk/Brand/`). Never reintroduce `"sparkles"` placeholders or unstyled `Circle()` dots for assistant states.

## 3. Accessibility & Motion Checklist

Before wrapping any Phase 2 view:
- **`reduceMotion`**: Wrap `.spring(...)` and `matchedGeometryEffect` tab/card transitions in `reduceMotion ? nil : .spring(...)` (never trigger continuous `TimelineView` loops when idle or when `reduceMotion == true`).
- **`reduceTransparency`**: Swap frosted/translucent fills (`.opacity(...)`, `VisualEffectBlur`) for opaque `DynamicIslandPalette.opaqueSurface` / `Color.omniCardSurface` surfaces.
- **`colorSchemeContrast == .increased`**: Promote stroke thickness to `>= 1.5pt` (`highContrastInputStroke` / `highContrastSurfaceStroke` / `Color.omniBorderHover`) ensuring `>= 3:1` WCAG 2.2 SC 1.4.11 boundary contrast.
- **`accessibilityDifferentiateWithoutColor`**: Pair status colors with icons, badges, or stroke dashes—never communicate state by tint alone.
- **Keyboard & VoiceOver**: Keep interactive controls `>= 24×24pt` (or `>= 26pt` tab height), preserve arrow/Tab traversal, expose `.accessibilityLabel`/`.accessibilityValue`/`.accessibilityHint`, and mark purely decorative icons `.accessibilityHidden(true)`.

## 4. Pattern Specs by Phase 2 Surface

- **Step 1 — Inlet Liquid Tab Switcher** (`Views/DynamicIslandContainerView.swift`):
  - Use `@Namespace private var tabNamespace` and `matchedGeometryEffect(id: tab.id, in: tabNamespace)` inside an `HStack` track with `DynamicIslandPalette.inputFill` backdrop so the active glass capsule glides smoothly across `Assistant`, `Meetings`, `Clipboard`, and `Shelf`.
  - Keep badge counts (`meetings.count`, `clipboard.count`, `shelf.count`), `.fixedSize()`, `.help(...)`, `OmniTactileButtonStyle`, and full `.accessibilityLabel`/`.accessibilityAddTraits(.isSelected)` intact.
- **Step 2 — Relay & Voice Mode Strip** (`DynamicIslandContainerView.swift` & `Views/VoiceView.swift`):
  - Replace inline `ProgressView()`, `Circle()` status dots, and plain `RoundedRectangle` bars with a frosted cobalt-indigo Relay Voice Pill pairing `OmniMarkView`, live smooth audio bars (`liveAudioLevel`), and status/shortcut typography.
- **Step 3 — Vellum Pocket Drop Shelf** (`Views/NotchClipboardAndShelfViews.swift`):
  - Restyle `dropZoneBanner` & item rows as layered *Vellum* pocket folders with subtle spring tilt/stack depth during `controller.isFileDragHoveredOverNotch`, keeping AppKit `ShelfDragSourceRepresentable` (`NSDraggingSource`) single & batch drag-out strictly uninterrupted.
- **Step 4 — Obsidian Node Trace, Today Dashboard & Settings Sidebar** (`AgentToolTraceStrip`, `DashboardView.swift`, `SettingsView`):
  - Link `AgentToolTraceStrip` pills with subtle hairline connectors (`connector -> status -> duration`), balance the `DashboardView` header with a crisp *Today* contextual overview strip (no heavy telemetry/charts), and organize `SettingsView` with a native macOS split sidebar rail.

## 5. Mandatory Pre-Completion Gate

1. Re-read touched lines and verify `OmniDesk` + `OmniDeskTests` compile (`xcodebuild ... build-for-testing`).
2. Dispatch `.agents/agents/critics.md` (with `grounded-ui-code-critic`) and resolve every `[BLOCKER]` and `[WARNING]`.
3. Follow `.agents/skills/swiftui-hud-verification/SKILL.md` to verify layout bounds and run full serialized `OmniDeskTests`.
