---
name: cloud-ai-providers-and-claude-cli
description: Guides multi-provider Cloud AI integration (Anthropic Messages API, OpenAI, Gemini, Groq, Custom OpenAI-compatible) with Keychain secret storage and ToS-compliant headless Claude Code CLI invocation behind SafetyPolicyGate.
---

# Cloud AI Providers & Claude Code CLI Skill

## 1. Keychain Secret Storage (Zero Plaintext Rule)
- Never store API keys in `UserDefaults`, plists, logs, or `AuditLogger`.
- Store all user-supplied keys (`Anthropic`, `OpenAI`, `Gemini`, `Groq` override, `Custom`) in macOS Keychain via `SecItemAdd` / `SecItemCopyMatching` / `SecItemUpdate` / `SecItemDelete`:
  - Try `kSecUseDataProtectionKeychain: true` + `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` first.
  - Fall back to legacy login Keychain (`useDataProtection: false`) ONLY if macOS returns `errSecMissingEntitlement` (`-34018`), matching `ClipboardEncryptionStore.swift`.
  - Allow injected `ProviderKeychainStoring` mocks in tests so CI never touches the developer Keychain.

## 2. Anthropic Messages API (`POST https://api.anthropic.com/v1/messages`)
- Headers:
  - `x-api-key: <key>`
  - `anthropic-version: 2023-06-01`
  - `content-type: application/json`
- Payload & Turn Mapping:
  - Join `.system` messages into top-level `"system"` string (not inside `"messages"`).
  - Translate OpenAI `tools` (`{type:"function", function:{name, description, parameters}}`) into Anthropic `tools` (`{name, description, input_schema}`).
  - Translate `.assistant` tool calls into `"content": [{"type":"tool_use","id":call.id,"name":call.name,"input":argsObject}]`.
  - Translate `.tool` results into `"role": "user"` messages with `"content": [{"type":"tool_result","tool_use_id":toolCallId,"content":resultString}]`.

## 3. OpenAI & Google Gemini OpenAI-Compatible APIs
- **OpenAI**: `POST https://api.openai.com/v1/chat/completions` (`Authorization: Bearer <key>`).
- **Gemini**: `POST https://generativelanguage.googleapis.com/v1beta/openai/chat/completions` (`Authorization: Bearer <key>`).

## 4. Headless Claude Code CLI (`ClaudeCodeCLITransport`) — ToS Boundary
- **Allowed**: Spawn the user's unmodified local `claude` binary (`/Users/<user>/.local/bin/claude`, `/opt/homebrew/bin/claude`, `/usr/local/bin/claude`) via `TimeoutCommandRunning` (`SystemTimeoutCommandRunner`):
  ```text
  claude -p --output-format json --tools "" --no-session-persistence --system-prompt <system+tool_schemas> <conversation_prompt>
  ```
- Passing `--tools ""` disables all built-in Claude Code filesystem/Bash/MCP tools so OmniDesk remains in full control of `SafetyPolicyGate` and `ActionHandler`.
- **Forbidden**: NEVER read `~/.claude` consumer OAuth credentials, spoof official client headers, or replay subscription OAuth tokens into direct HTTP endpoints.
