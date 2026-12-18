---
name: swiftui-hud-verification
description: >-
  Verifies OmniDesk SwiftUI HUD, Dynamic Island, Settings, and Dashboard views using
  headless NSHostingView layout fitting assertions, dark/light/high-contrast snapshots,
  singleton state isolation hygiene, and serialized xcodebuild OmniDeskTests execution.
  Use when authoring tests or validating any Phase 2 UI task before commit.
---

# SwiftUI HUD Verification & Serialized Test Execution

Use this skill after any SwiftUI / AppKit UI implementation change to prevent layout clipping, cross-suite singleton contamination, dark/light appearance regressions, and unverified visual claims.

## 1. Strict Test Isolation & Singleton Rules

`OmniDeskTests` hosts views inside the live `OmniDesk.app` host and accesses shared controllers (`DynamicIslandPanelController.shared`, `MainViewModel.shared`, `VoiceActivationEngine.shared`, `SafetyPolicyGate.shared`). Follow these invariants when authoring UI tests:

- Always annotate Swift Testing UI suites with `@Suite(.serialized)` and `@MainActor`.
- Prefer **isolated instances** (`DynamicIslandPanelController()`, `FocusTimerManager(...)`, etc.) for SwiftUI hosting tests instead of mutating `.shared` panel state or triggering `NSApp.activate` mid-suite.
- If a test must read or mutate `.shared` state, record previous values up front and restore everything deterministically inside `defer { ... }`.
- Never write empty assertions (`XCTAssertTrue(true)` alone); assert real `fittingSize`, pixel/alpha bounds, mode precedence, or state transitions.

## 2. Headless `NSHostingView` Multi-Configuration Harness

When adding unit tests under `OmniDeskTests/<Feature>Tests.swift`:
1. Exercise every visual enum/mode across both `.dark` and `.light` `colorScheme` (or `forceDarkSurface` values).
2. Host inside `NSHostingView` at realistic constrained target frames (e.g., `183×32`, `335×32`, `460×280`, `64×24`), call `host.layoutSubtreeIfNeeded()`, and verify:
   - Non-zero positive `fittingSize` (`> 0`).
   - Horizontal/vertical fit where overflow would clip (`fittingSize.width <= targetWidth` for bounded wing/pill badges).
3. Test pure state resolution helpers (`resolve(...)` precedence matrices, label length bounds, accessibility descriptions) without timers.

## 3. Build, Targeted Test & Full Serialized Run Commands

Run all commands from `/Users/dhruvilpatel/Desktop/OmniDesk`:

```bash
# 1. Fast compile verification of app + tests
xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' build-for-testing 2>&1 | tail -n 30

# 2. Targeted Swift Testing suite execution
xcodebuild test -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' -parallel-testing-enabled NO -only-testing:OmniDeskTests/<SuiteName>

# 3. Mandatory full serialized regression suite BEFORE commit
xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' -parallel-testing-enabled NO clean test -only-testing:OmniDeskTests 2>&1 | tee /tmp/omnidesk_test.log | grep -E "Executed [0-9]+ tests|Test run with|Suite .* passed|Suite .* failed|TEST SUCCEEDED|TEST FAILED|error:" | tail -n 50
```

> **CRITICAL:** Never omit `-parallel-testing-enabled NO` on full `OmniDeskTests` runs—parallel workers contend on CoreAudio hardware, Keychain, UserDefaults, and `DynamicIslandPanelController.shared`.

## 4. Visual Inspection Checklist (Optional Scratch Preview)

For non-trivial layout, bezel, or color-contrast changes, render light/dark comparison PNGs via a small standalone Swift `NSBitmapImageRep` script inside your scratch directory and visually inspect the image via `read_file` before writing `walkthrough.md`—never assume pixel crispness from code alone.
