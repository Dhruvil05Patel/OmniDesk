---
name: macos-finder-automation
description: Automates macOS Spotlight (`mdfind`) search, bounded directory inspection, dry-run organization previews, collision-safe moves/renames, and Trash-only deletion inside symlink-verified allowlisted folders.
---

# macOS Finder & File Automation Skill

Verified security, TCC, and FileManager best practices for Finder automation on macOS 14–27.

## 1. TCC Protected Folders & `Info.plist` (`ENABLE_APP_SANDBOX = NO`)
- Programmatic enumeration of `~/Desktop`, `~/Downloads`, and `~/Documents` triggers macOS TCC prompts on first access.
- Declare clear usage strings in `OmniDesk/Info.plist`:
  - `NSDesktopFolderUsageDescription`
  - `NSDocumentsFolderUsageDescription`
  - `NSDownloadsFolderUsageDescription`
- Wrap every `FileManager` read/write in `do/catch` and convert `NSFileReadNoPermissionError`, `NSFileWriteNoPermissionError`, `EACCES`, and `EPERM` into actionable `ConnectorError.permissionDenied(reason:)` pointing to **System Settings → Privacy & Security → Files and Folders**.
- Support additional user-approved folders safely via `NSOpenPanel` + Security-Scoped Bookmarks (`security-scoped-bookmarks` skill).

## 2. Symlink-Resolved Root Jail (Prevent Traversal Escapes)
- Before **every** inspect, search, move, rename, organize, or trash operation:
  1. Resolve both the candidate URL and each allowed root via `.resolvingSymlinksInPath().standardized` (handling macOS `/private/var` / `/private/tmp` symlinks accurately).
  2. Verify strict containment: `candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/")`.
  3. Reject system/sensitive paths (`/System`, `/Library`, `/Applications`, `/usr`, `~/.ssh`, `~/.Trash`, OmniDesk App Support encrypted files) and forbid mutating inside `.app` packages.

## 3. Spotlight Search (`mdfind`) & Bounded Enumeration
- Prefer `/usr/bin/mdfind -onlyin <canonicalRoot> <escapedQuery>` (escaping `\`, `"`, `'` and capping results/output bytes) with a pure `FileManager` filename/extension fallback when Spotlight indexing is disabled (e.g., `/tmp` in tests or unindexed volumes).
- Bound directory scans (`maxScanned <= 2,000`, `maxReturned <= 40`, `skipsPackageDescendants`).

## 4. Preview-First Mutations & Reversible Trash
- Always provide dry-run previews (`preview_organize`) before organizing/moving files.
- Never overwrite existing destinations (`"File (2).pdf"` collision naming); validate batch renames against `/`, `:`, `..`, and empty names; cap batch mutations (`<= 50` operations).
- **NEVER call `FileManager.removeItem(at:)`** — strictly use `FileManager.default.trashItem(at:resultingItemURL:)` (`finder_trash_files` marked `.destructiveOrOutbound`).
