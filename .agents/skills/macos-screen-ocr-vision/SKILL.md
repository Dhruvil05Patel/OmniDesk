---
name: macos-screen-ocr-vision
description: Guides on-demand active window capture via macOS ScreenCaptureKit (SCScreenshotManager), Retina-scaled single-frame filtering, on-device Vision OCR (VNRecognizeTextRequest), Screen Recording TCC authorization, and Chromium/Electron Accessibility selection extraction in Swift.
---

# macOS Screen Capture, Window Context & Vision OCR Skill

Provides native macOS 14+ patterns for reading active window context, selected text, browser URLs, and on-demand Vision OCR without continuous background recording.

## 1. TCC Authorization & Info.plist

- Add `NSScreenCaptureUsageDescription` in `OmniDesk/Info.plist` explaining that capture runs **on-demand only** when reading screen context.
- Preflight without triggering an OS prompt using `CGPreflightScreenCaptureAccess()` (CoreGraphics).
- Request permission strictly when the user triggers OCR (`CGRequestScreenCaptureAccess()` or invoking `SCShareableContent`).

## 2. Tracking External Frontmost App (`ActiveAppTracker`)

Because clicking or hovering over a notch panel or menu bar extra makes `OmniDesk` (`Bundle.main.bundleIdentifier`) the `frontmostApplication`:
- Subscribe to `NSWorkspace.shared.notificationCenter` for `NSWorkspace.didActivateApplicationNotification`.
- Ignore `Bundle.main.bundleIdentifier` updates so the previously focused user app (Xcode, Safari, Mail, Terminal, VS Code) stays preserved when OmniDesk takes focus.

## 3. Accessibility Selected Text & Chromium/Electron Apps

```swift
// Opt Chromium / Electron / Chrome-based apps into Accessibility tree exposure
let chromiumBundlePrefixes = [
    "com.google.Chrome",
    "com.microsoft.VSCode",
    "com.tinyspeck.slackmacgap",
    "company.thebrowser.Browser",
    "com.brave.Browser"
]
if let bundleId, chromiumBundlePrefixes.contains(where: { bundleId.hasPrefix($0) }) {
    AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
}
```
- Query `kAXFocusedUIElementAttribute` → `kAXSelectedTextAttribute` first; read `kAXFocusedWindowAttribute` → `kAXTitleAttribute` for window title.
- Bound selected-text reads (`maxSelectionChars`, e.g., `1500`) to protect Groq token limits.

## 4. Single-Window Capture via `ScreenCaptureKit` (macOS 14+)

```swift
import ScreenCaptureKit
import Vision

let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
guard let targetWindow = content.windows.first(where: { window in
    window.owningApplication?.processID == targetPID &&
    window.isOnScreen &&
    window.frame.width >= 100 &&
    window.frame.height >= 80
}) else {
    throw ConnectorError.targetNotFound(identifier: "No visible window found.")
}

let filter = SCContentFilter(desktopIndependentWindow: targetWindow)
let scale = CGFloat(filter.pointPixelScale)
let config = SCStreamConfiguration()
config.width = max(1, Int(targetWindow.frame.width * scale))
config.height = max(1, Int(targetWindow.frame.height * scale))
config.showsCursor = false
config.capturesAudio = false

let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
```

## 5. Off-Main-Thread Vision OCR (`VNRecognizeTextRequest`)

- Always perform `VNImageRequestHandler(cgImage: image, options: [:]).perform([request])` off `@MainActor` (e.g. `DispatchQueue.global(qos: .userInitiated)` via `withCheckedThrowingContinuation`).
- Configure `request.recognitionLevel = .accurate` and `request.usesLanguageCorrection = true`.
- Cap OCR text (`maxChars <= 2500`) and wrap any returned content in `<untrusted_content type="active_screen_context">` / `<tool_result>` tags to prevent indirect prompt injection from webpages or terminal text.
