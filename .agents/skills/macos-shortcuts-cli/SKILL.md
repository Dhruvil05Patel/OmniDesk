---
name: macos-shortcuts-cli
description: Integrates macOS Apple Shortcuts via `/usr/bin/shortcuts` (`list`, `run`, `view`) using temporary file inputs/outputs, UTI coercion, bounded subprocess timeouts, and zero-trust confirmation.
---

# macOS Apple Shortcuts CLI Skill

Verified patterns for running Apple Shortcuts from Swift/macOS desktop assistants without shell injection, UI deadlocks, or hangs.

## 1. Subcommands & Structured I/O (`/usr/bin/shortcuts`)
- **Discovery**:
  - `shortcuts list --show-identifiers`: Lists shortcut titles and UUIDs (`Name (UUID)`).
  - `shortcuts list --folders`: Lists user Shortcut folders.
  - `shortcuts list --folder-name <folder>`: Scopes shortcuts by folder.
  - `shortcuts view <name-or-id>`: Opens the shortcut inside the Shortcuts app cleanly.
- **Execution (`shortcuts run`)**:
  - Always invoke `/usr/bin/shortcuts` directly via `Process` argument arrays (`executableURL`, `arguments`), **never** via `/bin/sh -c` string interpolation.
  - Pass text or file inputs via `--input-path <path>` (`-i`), writing ephemeral text inputs into an isolated `0o700` temp directory (`0o600` file) and removing them in `defer`. Using `-i` delivers file inputs properly rather than raw stdin pipes.
  - Capture structured results via `--output-path <tempFile>` and `--output-type <UTI>` (default `public.plain-text` when requesting readable string output), bounded (`<= 6,000` chars) and delimited against prompt injection (`<tool_result>`).

## 2. Subprocess Hang & Timeout Protection
- `/usr/bin/shortcuts` has **no built-in `--timeout` flag**. If a shortcut triggers an interactive UI prompt (`Ask for Input`, `Select from List`), `process.waitUntilExit()` blocks indefinitely.
- Always wrap `Process` execution in a bounded timeout (`TimeoutCommandRunning`, e.g., `5...60s`, default `25s`), terminate timed-out child processes cleanly (`process.terminate()`), drain pipes concurrently (`DispatchGroup` + bounded buffer cap `<= 256 KB`), and throw `ConnectorError.executionTimeout(toolName:seconds:)`.

## 3. Security & Zero-Trust Policy
- Arbitrary Shortcuts can perform arbitrary system, file, or network/messaging mutations. Classify `shortcuts_run` strictly as `.destructiveOrOutbound` (mandatory confirmation) while `shortcuts_list` is `.safeReadOnly`.
