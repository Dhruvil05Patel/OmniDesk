# Phase 1 · Step 1 Implementation Plan — Liquid Titanium Notch Prism App Icon

- **Branch**: `feat/phase1-brand-notch-icon` (created from `feat/f9-meeting-notes-permissions-gmail` @ `5c0a4cd`)
- **Artifact Plan**: [`phase1_step1_app_icon_plan.md`](file:///Users/dhruvilpatel/.gemini/antigravity-cli/brain/445c43d6-1f54-4277-9f30-186a6815ca9a/phase1_step1_app_icon_plan.md)
- **Scope**: Phase 1 · Step 1 ONLY (App Icon & Master Brand SVG). Steps 2 (Morphing Notch/Menu Bar Mark) and 3 (Collapsed Edge Light & Wings) will each receive dedicated plans after Step 1 passes verification.
- **Agents & Skills**: `ui` (with `logo-design` workflow) -> `critics` -> `testing`

## Goal
Replace the empty `OmniDesk/Assets.xcassets/AppIcon.appiconset/Contents.json` placeholder with an eye-catching **"Liquid Titanium Notch Prism"** macOS app icon delivering crisp legibility across Dark/Light macOS Docks, Spotlight, Finder, and System Settings.

## Execution Checklist (Step 1 Only)
1. **Master Vectors (`.agents/brand/`)**:
   - `[NEW] .agents/brand/omnidesk-app-icon.svg`: Pure vector `1024 × 1024` transparent canvas with centered `824 × 824` continuous macOS squircle (`~185.4 px` curvature, baked ambient shadow, `#0B0D14` -> `#050609` obsidian base, `1.5 px` brushed-titanium perimeter highlight, top hardware notch cutout, and `<g id="icon">` swept liquid-titanium ribbon + `#8A94FF` / `#34D399` prism core).
   - `[NEW] .agents/brand/omnidesk-app-icon-fullbleed.svg`: Opaque `1024 × 1024` variant for universal/iOS catalog slots.
   - Validate SVG hygiene and contrast via `logo-design/scripts/validate_svg.py`, and export SVG suite + `.icns` + `USAGE.md` via `logo-design/scripts/export_logo.py` into `.agents/brand/`.
2. **Xcode Asset Catalog (`OmniDesk/Assets.xcassets/AppIcon.appiconset/`)**:
   - `[NEW]` Render and visually inspect all `10` macOS PNGs (`icon_16x16.png` ... `icon_512x512@2x.png`) plus `3` full-bleed `1024 × 1024` iOS slots (`icon_ios_1024.png`, `icon_ios_1024_dark.png`, `icon_ios_1024_tinted.png`) so `actool` produces zero missing-slot warnings across `SUPPORTED_PLATFORMS`.
   - `[MODIFY] OmniDesk/Assets.xcassets/AppIcon.appiconset/Contents.json`: Map `"filename"` for every slot. (`OmniDesk/` uses `PBXFileSystemSynchronizedRootGroup`, so no `.pbxproj` edit is required.)
3. **Critic & Verification (`OmniDeskTests/AppIconAssetTests.swift`)**:
   - `[NEW] OmniDeskTests/AppIconAssetTests.swift`: Verify `AppIcon.icns` compiles into the `OmniDesk.app` host bundle with multi-resolution `NSImage` representations (`>= 512px`) and populated `NSApplication.shared.applicationIconImage`.
   - Run `xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' build` and serialized `xcodebuild ... -parallel-testing-enabled NO clean test -only-testing:OmniDeskTests`.
