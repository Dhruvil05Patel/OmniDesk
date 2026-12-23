# Phase 2 Master Sequential Roadmap — Liquid Titanium HUD & Dashboard Overhaul

- **Prerequisite Baseline:** Phase 1 merged into `main` at `364149b` (PR #21).
- **Phase 2 Branch:** `feat/phase-2` (all Steps 1–5 completed and pushed; ready for PR into `main`).
- **Governing Instructions & Rules:**
  - [`AGENTS.md`](file:///Users/dhruvilpatel/Desktop/OmniDesk/AGENTS.md)
  - [`.agents/rules/phase2-ui-engineering.md`](file:///Users/dhruvilpatel/Desktop/OmniDesk/.agents/rules/phase2-ui-engineering.md)
  - [`.agents/agents/ui.md`](file:///Users/dhruvilpatel/Desktop/OmniDesk/.agents/agents/ui.md) · [`critics.md`](file:///Users/dhruvilpatel/Desktop/OmniDesk/.agents/agents/critics.md) · [`testing.md`](file:///Users/dhruvilpatel/Desktop/OmniDesk/.agents/agents/testing.md) · [`orchestrator.md`](file:///Users/dhruvilpatel/Desktop/OmniDesk/.agents/agents/orchestrator.md)

---

## Completed Sequential Steps (`feat/phase-2`)

| Step | Scope & Delivered Components | Verification & Commit | Status |
| :---: | :--- | :--- | :---: |
| **Step 1** | **Inlet Liquid Tab Switcher**: [`OmniDesk/UI/InletTabSwitcher.swift`](file:///Users/dhruvilpatel/Desktop/OmniDesk/OmniDesk/UI/InletTabSwitcher.swift) integrated into [`DynamicIslandContainerView.swift`](file:///Users/dhruvilpatel/Desktop/OmniDesk/Views/DynamicIslandContainerView.swift) (`matchedGeometryEffect`, `"99+"` badges, WCAG 2.2 AA) | `critics` `APPROVED` · `178/178` serialized · `e60c425` | **Completed** |
| **Step 2** | **Relay & Voice Mode Strip**: [`OmniDesk/UI/RelayVoiceStrip.swift`](file:///Users/dhruvilpatel/Desktop/OmniDesk/OmniDesk/UI/RelayVoiceStrip.swift) integrated across [`DynamicIslandContainerView.swift`](file:///Users/dhruvilpatel/Desktop/OmniDesk/Views/DynamicIslandContainerView.swift) and [`VoiceView.swift`](file:///Users/dhruvilpatel/Desktop/OmniDesk/Views/VoiceView.swift) (`OmniMarkView`, 17-bar cobalt-indigo visualizer) | `critics` `APPROVED` · `181/181` serialized · `a23313d` | **Completed** |
| **Step 3** | **Vellum Pocket Drop Shelf**: [`OmniDesk/UI/VellumDropShelfViews.swift`](file:///Users/dhruvilpatel/Desktop/OmniDesk/OmniDesk/UI/VellumDropShelfViews.swift) integrated into [`NotchClipboardAndShelfViews.swift`](file:///Users/dhruvilpatel/Desktop/OmniDesk/Views/NotchClipboardAndShelfViews.swift) preserving AppKit `NSDraggingSource` | `critics` `APPROVED` · `184/184` serialized · `9e5a036` | **Completed** |
| **Step 4** | **Obsidian Node Trace, *Today* Header & Settings Sidebar**: [`ObsidianNodeTrace.swift`](file:///Users/dhruvilpatel/Desktop/OmniDesk/OmniDesk/UI/ObsidianNodeTrace.swift), [`DashboardTodayHeader.swift`](file:///Users/dhruvilpatel/Desktop/OmniDesk/OmniDesk/UI/DashboardTodayHeader.swift), [`SettingsSidebarNavigation.swift`](file:///Users/dhruvilpatel/Desktop/OmniDesk/OmniDesk/UI/SettingsSidebarNavigation.swift), [`DashboardView.swift`](file:///Users/dhruvilpatel/Desktop/OmniDesk/Views/DashboardView.swift), [`SettingsWindowController.swift`](file:///Users/dhruvilpatel/Desktop/OmniDesk/OmniDesk/Controllers/SettingsWindowController.swift) | `critics` `APPROVED` · `189/189` serialized · `7654132` | **Completed** |
| **Step 5** | **Safety Authorization Modal & Task Surface**: [`SafetyAuthorizationCard.swift`](file:///Users/dhruvilpatel/Desktop/OmniDesk/OmniDesk/UI/SafetyAuthorizationCard.swift), [`ActionConfirmationModalView.swift`](file:///Users/dhruvilpatel/Desktop/OmniDesk/Views/ActionConfirmationModalView.swift), [`TaskListView.swift`](file:///Users/dhruvilpatel/Desktop/OmniDesk/Views/TaskListView.swift) (`OmniMarkView(.approvalRequired)`, unclipped focus rings, resting delete contrast) | `critics` `APPROVED` · `193/193` serialized · `b9dc370` | **Completed** |
