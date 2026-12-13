# F1 Plan: Multi-Turn Tool-Calling `AgentOrchestrator`

- **Branch**: `feat/f1-agent-orchestrator` (branched from `main`)
- **Required Skills**:
  - `.agents/skills/groq-tool-orchestration/SKILL.md`
  - `.agents/skills/swift-mcp-engine/SKILL.md`
  - `.agents/skills/voice-task-pipeline/SKILL.md`
  - `.agents/skills/macos-security-tcc/SKILL.md`
  - `.agents/skills/audio-stability-debugging/SKILL.md`
  - `swift-test`
  - `.agents/skills/compact/SKILL.md`

## Phase Checklist & Subagent Owners

1. **Logic & Backend (`logic-backend`)**:
   - `Services/Safety/SafetyPolicyGate.swift`: Add `evaluatePolicyWithDecision(...) -> ApprovalDecisionResult` preserving `modifiedArguments` and low-impact local todo approval flag (`autoApproveLowImpactTaskTools: Bool = true` limited strictly to `com.omnidesk.tasks:tasks_create` & `com.omnidesk.tasks:tasks_complete`, still logged via `AuditLogger`). Keep `evaluatePolicy(...)` compatible.
   - `ActionRouters/ConnectorProtocol.swift` / `ActionRouters/ActionHandler.swift`: Add `ToolDefinition.toGroqToolDictionary()`, `ActionHandler.groqToolsPayload()`, `dispatchToolWithMetadata(named:arguments:)`, register `TaskConnector`, apply `decision.modifiedArguments ?? arguments`.
   - `Services/MCP/MCPBridge.swift`: Apply `evaluatePolicyWithDecision` so MCP edits work too.
   - `OmniDesk/Agent/AgentModels.swift`: Add `AgentMessageRole`, `AgentMessage`, `AgentToolCall`, `AgentToolTraceStep`, `AgentExecutionResult`, `AgentTurnResponse`, `LLMToolTransportProtocol`.
   - `OmniDesk/Agent/TaskConnector.swift`: Expose `tasks_list`, `tasks_create`, `tasks_complete`, `tasks_clear_all` (`Sendable`, `@MainActor` isolated closures defaulting to `MainViewModel.shared`).
   - `Services/AIService.swift`: Expose `resolveGroqApiKey()`, implement `GroqToolTransport` (`llama-3.3-70b-versatile` primary with HTTP `400`/`404` fallback to `llama-3.1-8b-instant`), keep `parseIntent(from:)` intact.
   - `OmniDesk/Agent/AgentOrchestrator.swift`: Multi-turn bounded ReAct loop (`maxSteps = 5`, `maxConversationMessages = 16`, `idleResetInterval = 300s`), `<tool_result>` wrapping (`<= 3500` chars), graceful fallback.
   - `ViewModels/MainViewModel.swift`: Add `@Published var latestAssistantReply`, `latestToolTrace`, `hasActiveConversation`, `resetConversation()`, update `processVoiceInput(_:)` while preserving `< 3`-char guard, active confirmation voice resolver, `"clear all tasks"` fast-path, TTS brevity, and offline `TodoTask` fallback.
2. **UI/UX (`ui`)**:
   - `Views/DynamicIslandContainerView.swift`: Add tool-trace chips + scrollable reply card (`maxHeight: 135`) + `"New Chat"` reset control inside `standardAssistantBody` using `DynamicIslandPalette` & `DesignTokens`.
   - `Controllers/DynamicIslandPanelController.swift`: Ensure dynamic expanded height cleanly clears notch + response card without clipping `DynamicIslandNotchShape`.
   - `Views/DashboardView.swift`: Add subtle reply + tool-trace card above `TaskListView` using `Color.omniCardSurface`, `Color.omniBorder`, `Color.omniTextPrimary` / `Color.omniTextSecondary`.
3. **Testing (`testing`)**:
   - `OmniDeskTests/AgentOrchestratorTests.swift`: Mock transport tests covering schema generation, multi-step chaining, edited arguments via `SafetyPolicyGate`, rejection handling, loop cap (`5`), prompt-injection sanitization, session reset, and backward compatibility.
   - Verify full suite: `xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' clean test -only-testing:OmniDeskTests`.
4. **GitHub (`github`)**:
   - Phase-wise Conventional Commits on `feat/f1-agent-orchestrator`; verify diff & secret safety; pause before push/PR for explicit confirmation.
