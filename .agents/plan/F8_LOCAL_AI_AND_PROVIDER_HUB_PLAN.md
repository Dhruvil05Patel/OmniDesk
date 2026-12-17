# Feature F8 Execution Plan — 100% Local AI Mode & Connected AI Provider Hub

- **Branch**: `feat/f8-local-ai-and-provider-hub` (branched off `main` `bc887c6`)
- **Primary Agents**: `logic-backend` -> `ui` -> `critics` -> `testing` -> `github`
- **Relevant Skills**:
  - `.agents/skills/local-ai-ollama-whisperkit/SKILL.md`
  - `.agents/skills/cloud-ai-providers-and-claude-cli/SKILL.md`
  - `.agents/skills/groq-tool-orchestration/SKILL.md`
  - `.agents/skills/local-stt-whisperkit/SKILL.md`

## Phase Breakdown

1. **SPM Integration (`OmniDesk.xcodeproj/project.pbxproj`)**:
   - Add `https://github.com/argmaxinc/WhisperKit.git` (`from: "1.1.0"`) and link `WhisperKit` to the `OmniDesk` app target.
   - Verify `xcodebuild -resolvePackageDependencies` and baseline build succeed cleanly.

2. **Core Backend & Provider Hub (`OmniDesk/LLM/` + `WhisperKitEngine` + Router)**:
   - `OmniDesk/LLM/AIProviderModels.swift`: `LLMProviderKind`, `AIProviderConfiguration`, `OllamaModelInfo`, `ProviderHealthStatus`.
   - `OmniDesk/LLM/ProviderKeychainStore.swift`: `ProviderKeychainStoring` + `SystemProviderKeychainStore` (TN3137 Data Protection + `-34018` fallback) + env/`Secrets.xcconfig` fallback.
   - `OmniDesk/LLM/OllamaDiscoveryService.swift`: `/api/tags`, `/v1/models`, and `/api/pull` helpers with URLSession injection.
   - `OmniDesk/LLM/OpenAICompatibleToolTransport.swift`: Unified OpenAI/Groq/Gemini/Ollama/LM Studio/Custom endpoint transport + local JSON tool-call fallback parser.
   - `OmniDesk/LLM/AnthropicMessagesTransport.swift`: Native `/v1/messages` (`x-api-key`, `anthropic-version: 2023-06-01`, `input_schema`, `tool_use` / `tool_result`).
   - `OmniDesk/LLM/ClaudeCodeCLITransport.swift`: ToS-compliant headless `claude -p --output-format json --tools "" --no-session-persistence` via `TimeoutCommandRunning`.
   - `OmniDesk/LLM/AIProviderManager.swift`: `@MainActor` manager + `Sendable` `AIProviderRouter` (`LLMToolTransportProtocol`) enforcing `offlineLocalOnlyMode` & opt-in `routeSensitiveDataLocally`.
   - Wire defaults in `AgentOrchestrator`, `DictationTransformService`, `ClipboardTextTransformer`, `AIService`, and `MainViewModel`.
   - Upgrade `WhisperKitConfig.swift` + `WhisperKitEngine.swift` + `VoiceActivationEngine.swift` + `VoiceService.swift` with real `WhisperKit` weight download/compilation/deletion + transcription while preserving `MockWhisperTranscriptStore`.

3. **UI/UX (`Views/DashboardView.swift` & `Views/VoiceView.swift`)**:
   - Dynamic provider status pill in Dashboard Header & `VoiceView`.
   - `SPEECH RECOGNITION` card: live WhisperKit cached weight badge + Download / Cancel / Delete controls with determinate progress bar.
   - `INTELLIGENCE ENGINE` -> **AI Provider Hub** card: `100% Offline Local-Only Mode` toggle, opt-in `Route Private Mail/Notes/Clipboard Locally` toggle, Provider Picker (`Groq`, `Ollama`, `LM Studio`, `Anthropic API`, `OpenAI`, `Gemini`, `Claude Code CLI`, `Custom`), conditional per-provider config (`Keychain` `SecureField`, Ollama `/api/tags` discovery + pull, Claude CLI detector + ToS notice, `Test Connection` button).

4. **Principal Critic Audit (`critics`)**:
   - Grounded audit against Apple HIG, WCAG 2.2 AA contrast & accessibility, Swift 6 `@MainActor` / `Sendable` rules, Keychain security, and Claude ToS compliance. Fix all `[BLOCKER]` and `[WARNING]` findings before tests.

5. **Unit Testing & QA (`testing`)**:
   - `OmniDeskTests/LocalAIAndProviderHubTests.swift` + expanded `OmniDeskTests/WhisperKitSTTTests.swift`.
   - All network/CLI/Keychain/Whisper tests strictly mocked and offline.
   - Run `xcodebuild clean test -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' -only-testing:OmniDeskTests` until 0 failures.
