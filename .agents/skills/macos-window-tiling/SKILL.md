---
name: macos-window-tiling
description: Positions and resizes macOS application windows across single and multi-monitor displays via AXUIElement (`kAXPositionAttribute`, `kAXSizeAttribute`), `NSScreen.visibleFrame` top-left coordinate inversion, temporary `AXEnhancedUserInterface` suppression, and 3-step `Size -> Position -> Size` clamping. Use when implementing window snapping, split-screen layouts, or multi-display window moves in Swift.
---

# macOS Accessibility Window Tiling Skill

Authoritative patterns for moving and resizing external macOS windows across single and multi-display setups on macOS 14–27 via the Accessibility API (`ApplicationServices`).

## 1. AppKit (`NSScreen`) vs. Accessibility (`AXUIElement`) Coordinate Spaces
- **AppKit (`NSScreen.visibleFrame`)**: Bottom-left origin on `NSScreen.screens.first` (Y increases upward). Accounts cleanly for Dock and Menu Bar reservations (and physical camera notch height on top bezel).
- **Accessibility (`AXUIElement`)**: Top-left origin on `NSScreen.screens.first` (Y increases downward).
- **Conversion Formula (Multi-Monitor Safe)**:
  ```swift
  let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
  let axX = appKitRect.origin.x
  let axY = primaryHeight - (appKitRect.origin.y + appKitRect.height)
  let axRect = CGRect(x: axX, y: axY, width: appKitRect.width, height: appKitRect.height)
  ```
- Never use `screen.frame.height` of a secondary monitor as the Y flip pivot — **always** flip against `NSScreen.screens[0].frame.height`.

## 2. Target Window Resolution & Subrole Filtering
1. Check `AXIsProcessTrusted()` before querying external apps; fail cleanly with actionable Accessibility guidance when untrusted.
2. If the request omits an app (`"active"` / `"frontmost"`), resolve `ActiveAppTracker.shared.lastExternalApp` so OmniDesk's own notch panel is never targeted.
3. Inspect `kAXFocusedWindowAttribute`, falling back to `kAXMainWindowAttribute` or the first element in `kAXWindowsAttribute` whose `kAXSubroleAttribute` is `kAXStandardWindowSubrole` (`"AXStandardWindow"`).
4. Check `kAXFullScreenAttribute`: reject native macOS fullscreen windows cleanly (`cannot tile native fullscreen Space window`) rather than corrupting state; un-minimize `kAXMinimizedAttribute == true` if needed, and verify `AXUIElementIsAttributeSettable` for both `kAXPositionAttribute` and `kAXSizeAttribute`.

## 3. Chromium/Electron `AXEnhancedUserInterface` & 3-Step Placement
- Chromium, Electron, and Firefox sometimes enable `AXEnhancedUserInterface` (`"AXEnhancedUserInterface"` on `appElement`), which makes macOS animate or reject rapid programmatic `setPosition`/`setSize` calls across displays.
- **Safe Suppression Pattern**:
  1. Read current `AXEnhancedUserInterface` boolean on `appElement`.
  2. Only when `wasEnhanced == true` **and** `!NSWorkspace.shared.isVoiceOverEnabled`, temporarily set `"AXEnhancedUserInterface"` to `kCFBooleanFalse`.
  3. Always restore `kCFBooleanTrue` in a `defer` block right after applying bounds.
- **3-Step Cross-Display Placement (`Size -> Position -> Size`)**:
  - Set `kAXSizeAttribute` first (if shrinking to fit target display), then `kAXPositionAttribute` (`CGPoint`), then `kAXSizeAttribute` (`CGSize`) again so macOS doesn't clamp width/height against the source screen's edges before crossing displays.

## 4. Undo & Deterministic Testing
- Keep an in-memory 1-level undo history (`pid + windowTitle -> previous AX CGRect`) for `"restore"`.
- Extract layout math (`targetAppKitRect(for:visibleFrame:currentFrame:gap:)`) and coordinate conversions into pure static `Sendable` functions operating on `ScreenFrameDescriptor` value structs so unit tests can cover all layouts and multi-monitor offsets deterministically with zero live AX/UI side effects.
