# OmniDesk Documentation

In-depth reference moved out of the root [`README.md`](../README.md) so the main landing page stays concise while full architectural and contributor details remain easy to explore.

| Guide | Contents |
| :--- | :--- |
| [`ARCHITECTURE.md`](ARCHITECTURE.md) | System overview, Mermaid architecture & data-flow diagram, and detailed breakdown of all implemented subsystems (`F0`–`F9` + Liquid Titanium Phase 1 & Phase 2 UI). |
| [`FILE_MAP.md`](FILE_MAP.md) | Complete repository file catalog across app lifecycle, controllers, connectors, voice/audio, UI views, `193` tests (`6` XCTest + `16` Swift Testing suites), and `.agents/`. |
| [`SETUP_AND_SHORTCUTS.md`](SETUP_AND_SHORTCUTS.md) | Prerequisites (`macOS 26.3+`), `Secrets.xcconfig` & TCC setup, optional Groq Orpheus / Apple Premium voices, build & serialized test commands, and full keyboard shortcuts. |
| [`ROADMAP.md`](ROADMAP.md) | Completed milestones from core HUD & `F1`–`F9` through Phase 1 (PR #21), Phase 2 (PR #22), and final release polish (PR #23). |

For compiler flags, multi-agent workflow rules, and security invariants, see [`AGENTS.md`](../AGENTS.md).
