---
name: macos-drag-drop-shelf
description: Implements a non-activating macOS Dynamic Island drop shelf using AppKit NSDraggingDestination, NSDraggingSource beginDraggingSession drag-out, temporary file materialization, and fullscreen-safe drag-near-notch expansion.
---

# macOS Drag-and-Drop Notch Shelf Skill

Verified SwiftUI + AppKit hybrid patterns for a floating notch-resident file shelf on macOS 14–27.

## 1. Hybrid Non-Activating `NSPanel` + `NSDraggingDestination`
- SwiftUI `.onDrop` alone inside a borderless `.nonactivatingPanel` frequently misses early hover transitions while another app (Finder, Safari) holds an active drag session.
- Register `registerForDraggedTypes([.fileURL, .URL, .png, .tiff, .utf8PlainText])` directly in AppKit (`NSView` implementing `draggingEntered`, `draggingUpdated`, `draggingExited`, `performDragOperation` via `NSDraggingDestination`) inside/above the island content hierarchy.
- Keep `NSPanel` non-activating during hover/drag transitions (`orderFrontRegardless()`) so users never lose Finder window focus while dragging into the notch.

## 2. Zero-Idle-CPU Drag-to-Notch Auto-Expand
- Reuse `DynamicIslandPanelController`'s existing `[.mouseMoved, .leftMouseDragged]` monitor (zero polling timers when idle).
- Detect external drag approach ONLY when:
  1. `NSEvent.pressedMouseButtons & 1 != 0` and `(NSPasteboard(name: .drag).types?.isEmpty == false)`, AND
  2. Cursor enters the top notch trigger band (`triggerRect`), AND
  3. `!isFullscreenSpaceActive || fullscreenBehavior == .alwaysShow` (never pop open over fullscreen videos or games when Auto-Hide is active).
- Auto-expand smoothly via `setExpanded(true, reason: .hover)` switching `activeIslandTab = .shelf` and exposing visual drop target feedback; collapse after `draggingExited` / `leftMouseUp` if not pinned or dropped.

## 3. Reliable Drag-Out (`NSDraggingSource` + Batch Drag)
- Use AppKit `NSView.mouseDown` + `mouseDragged` calling `beginDraggingSession(with: [NSDraggingItem], event: event, source: self)` rather than SwiftUI `.onDrag` alone, ensuring:
  - Genuine Finder file icons (`NSWorkspace.shared.icon(forFile: url.path)`) in the drag ghost image.
  - Multi-file batch drag-out (`"Drag All (N)"`) by passing one `NSDraggingItem(pasteboardWriter: url as NSURL)` per staged existing file URL.
  - Clean `NSURL` drag writers so Finder, Mail, Messages, Slack, and Xcode accept dropped files without duplicating large assets.

## 4. Temporary Cache Materialization & Cleanup
- Keep Finder file URLs by reference only (never copy user files into App Support).
- When the user drops raw non-file content (clipboard text snippet, web URL, or clipboard/browser image data), write a sanitized temp file inside `~/Library/Caches/OmniDesk/NotchShelf/<uuid>_<name>` and track `isTemporaryMaterializedFile = true`.
- Delete materialized cache files cleanly when the item is removed or the shelf is cleared; never delete or mutate original user files referenced by path.
