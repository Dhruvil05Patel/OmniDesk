---
name: macos-notch-fullscreen
description: Manages flush MacBook hardware notch geometry, symmetrical Live Activity wings, and notch-aware fullscreen Space detection on macOS 14–27. Use when resizing NSPanel notch HUDs, computing auxiliaryTopLeftArea/auxiliaryTopRightArea wing budgets, or auto-hiding overlays during fullscreen apps and videos.
---

# macOS Notch Geometry & Fullscreen Space Detection Skill

Provides verified geometry constraints and multi-signal fullscreen Space detection rules for OmniDesk's notch-resident `DynamicIslandPanel`.

## 1. Flush Notch Bounds & Symmetrical Wing Budgeting
- On notched MacBooks (`screen.hasHardwareNotch`), idle stealth width MUST remain strictly flush (`max(168, ceil(notchW + 4)) × ceil(notchH)`, fitting `183×32pt` on MacBook Air M3) so zero dark bezel leaks outside the physical camera housing.
- Only expand horizontally into left/right "wings" while a Live Activity is actively displayed AND compact wings are enabled.
- Strictly clamp each symmetrical wing width using `NSScreen.auxiliaryTopLeftArea` and `NSScreen.auxiliaryTopRightArea`:
  ```swift
  let maxSafeSide = floor(min(left.width, right.width) * 0.35)
  let clamped = min(requested, min(82, max(28, maxSafeSide)))
  ```
  Wait: always place an explicit matte-black spacer matching `activeNotchRect.width` in the center of the collapsed SwiftUI `HStack` so the physical camera cutout sits cleanly between wings with zero clipped glyphs.

## 2. Notch-Aware Multi-Signal Fullscreen Detection
Do not rely on private symbols (`CGSCopyManagedDisplaySpaces`). Combine three public, testable signals:

1. **System Presentation Options**:
   Check `NSApplication.shared.currentSystemPresentationOptions` for `.fullScreen` or `.hideMenuBar`.
2. **Accessibility `AXFullScreen` Attribute** (when `AXIsProcessTrusted()`):
   Inspect `NSWorkspace.shared.frontmostApplication` -> `kAXFocusedWindowAttribute` (or `kAXMainWindowAttribute`) -> `AXUIElementCopyAttributeValue(window, CFSTR("AXFullScreen"), &val)`.
3. **Notch-Aware `CGWindowListCopyWindowInfo` Coordinate Normalization**:
   - `CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)` returns bounds in **CoreGraphics top-left primary-screen coordinates**, whereas `NSScreen.frame` uses **AppKit bottom-left coordinates**.
   - On notched displays, macOS fullscreen apps span strictly **below** the notch/menu strip (`windowRect.height >= screen.frame.height - notchHeight - 6`), NOT the full `screen.frame.height`!
   - Always normalize coordinates relative to the primary display's `maxY` (`let primaryMaxY = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.maxY ?? targetScreen.frame.maxY`) and ignore `OmniDesk` (`pid == ProcessInfo.processInfo.processIdentifier`), non-layer-0 windows, and tiny overlay windows.

## 3. Space Transition Settling & Explicit User Summon Override
- Listen to `NSWorkspace.activeSpaceDidChangeNotification`, `NSWorkspace.didActivateApplicationNotification`, and `NSApplication.didChangeScreenParametersNotification`.
- Debounce Space transitions by `0.35s` so macOS swipe animations complete before reading window bounds.
- When `autoHide` hides the panel (`orderOut(nil)`), explicit user invokes (hotkeys `⌥Space`, `⌘⌥O`, `⌥⇧D`, `⌥⇧R`, wake word `"Nexus"`, Menu Bar click, or `SafetyPolicyGate.activeRequest != nil`) MUST temporarily reveal the panel (`makeKeyAndOrderFront` / `orderFrontRegardless`), returning seamlessly to auto-hidden upon collapse while fullscreen remains active.
