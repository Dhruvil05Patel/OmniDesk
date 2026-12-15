---
name: macos-text-injection
description: Inserts dictated text or replaces highlighted text safely across native Cocoa and Chromium/Electron macOS applications using AXSelectedTextAttribute when settable, multi-UTI NSPasteboard snapshotting, CGEvent Cmd+V synthesis, race-free pasteboard restoration, and CGPreflightPostEventAccess checks.
---

# macOS Text Injection & Inline Rewrite Skill

Provides reliable, zero-clobber patterns for inserting speech or AI-rewritten text directly at the cursor in any macOS app (Mail, Slack, VS Code, Chrome, Arc, Notion, Terminal, Notes).

## 1. TCC Permissions Check

- Simulating `CGEvent` keystrokes and inspecting focused UI elements requires:
  - Accessibility trust: `AXIsProcessTrusted()` / `AXIsProcessTrustedWithOptions(...)`
  - Post-event permission: `CGPreflightPostEventAccess()` / `CGRequestPostEventAccess()`
- Always check without triggering OS dialogs during background probes; wrap real system calls behind a `Sendable` `TextInjectionProviding` protocol so unit tests never require live Accessibility trust.

## 2. Dual-Path Insertion Strategy

### Path A: Direct Accessibility Replacement (Zero Pasteboard Touch)
1. Reactivate target app (`NSRunningApplication(processIdentifier: pid)?.activate()`).
2. Read `kAXFocusedUIElementAttribute` on `AXUIElementCreateApplication(pid)` (enabling `"AXManualAccessibility"` for Chromium/Electron apps if needed).
3. Verify `AXUIElementIsAttributeSettable(focusedElement, kAXSelectedTextAttribute as CFString, &isSettable)`.
4. If `isSettable`, call `AXUIElementSetAttributeValue(focusedElement, kAXSelectedTextAttribute as CFString, text as CFTypeRef)`.

### Path B: Universal `NSPasteboard` Snapshot-Paste-Restore (Chrome / VS Code / Slack / Terminal)
Many Electron/Chromium/rich-text views return `false` for `kAXSelectedTextAttribute` or silently ignore AX writes:
1. **Snapshot ALL UTI representations**: Save every `NSPasteboardItem` as `[NSPasteboard.PasteboardType: Data]`, NOT just `.string` (preserves images, HTML, RTF, file URLs).
2. **Write & record changeCount**: `pasteboard.clearContents()`, `pasteboard.setString(text, forType: .string)`, capture `let injectedChangeCount = pasteboard.changeCount`.
3. **Synthesize `Cmd + V`**:
   - Use `CGEventSource(stateID: .combinedSessionState)` + `CGKeyCode(kVK_ANSI_V)` (`0x09`) with `.maskCommand`.
   - Post `keyDown` then `keyUp` to `.cghidEventTap`.
4. **Race-Free Asynchronous Restore (~250ms floor)**:
   - Electron/Chromium handles `Cmd+V` asynchronously on its own render loop; restoring immediately causes old clipboard contents to paste!
   - Sleep `250ms` off-main-thread, check on `@MainActor` that `pasteboard.changeCount == injectedChangeCount` (never overwrite if the user copied something else in the meantime), then restore saved `NSPasteboardItem`s cleanly.

## 3. Dictation Cleanup vs. Selection Rewrite Safety

- **Pure Dictation**: Clean filler words (*"um", "uh"*), capitalization, punctuation, and spoken self-corrections (*"3 pm actually 3 30"*) with zero preamble; optionally apply directly when `autoApproveCursorDictation` is enabled.
- **Inline Selection Rewrite**: Always display an explicit preview via `SafetyPolicyGate` (`text_replace_selection`, `.reversibleWrite`) so the user can approve, edit, or cancel before overwriting highlighted text.
