//
//  ClaudeCodeCLITransport.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation

/// Diagnostics describing local `claude` CLI availability without touching OAuth credentials.
public nonisolated struct ClaudeCLIAvailability: Sendable, Equatable {
    public let executablePath: String?
    public let versionString: String?
    public let isAvailable: Bool

    public init(executablePath: String?, versionString: String?, isAvailable: Bool) {
        self.executablePath = executablePath
        self.versionString = versionString
        self.isAvailable = isAvailable
    }
}

/// ToS-compliant headless transport executing the user's unmodified local `claude` binary (`claude -p --output-format json --tools ""`).
///
/// Security & Safety invariants:
/// - Disables Claude Code's built-in file/bash tools (`--tools ""`) so every desktop side effect stays behind OmniDesk's `SafetyPolicyGate`.
/// - Never inspects `~/.claude` auth/OAuth tokens or proxies subscription headers into HTTP clients.
public nonisolated final class ClaudeCodeCLITransport: LLMToolTransportProtocol, @unchecked Sendable {

    private let configuredPath: String
    private let modelOverride: String
    private let commandRunner: any TimeoutCommandRunning
    private let timeoutSeconds: TimeInterval

    public init(
        configuredPath: String = "",
        modelOverride: String = "",
        commandRunner: any TimeoutCommandRunning = SystemTimeoutCommandRunner(),
        timeoutSeconds: TimeInterval = 60.0
    ) {
        self.configuredPath = configuredPath
        self.modelOverride = modelOverride
        self.commandRunner = commandRunner
        self.timeoutSeconds = max(10.0, timeoutSeconds)
    }

    public static func candidateExecutablePaths(configuredPath: String = "") -> [String] {
        var candidates: [String] = []
        let trimmed = configuredPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            candidates.append((trimmed as NSString).expandingTildeInPath)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        candidates.append("\(home)/.local/bin/claude")
        candidates.append("/opt/homebrew/bin/claude")
        candidates.append("/usr/local/bin/claude")
        return candidates
    }

    public static func detectExecutable(configuredPath: String = "") -> String? {
        let fm = FileManager.default
        for path in candidateExecutablePaths(configuredPath: configuredPath) {
            if fm.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    public func probeAvailability() async -> ClaudeCLIAvailability {
        guard let executable = Self.detectExecutable(configuredPath: configuredPath) else {
            return ClaudeCLIAvailability(executablePath: nil, versionString: nil, isAvailable: false)
        }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let result = try self.commandRunner.run(
                        executablePath: executable,
                        arguments: ["--version"],
                        timeoutSeconds: 5.0,
                        toolNameForError: "Claude Code CLI"
                    )
                    let version = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.resume(
                        returning: ClaudeCLIAvailability(
                            executablePath: executable,
                            versionString: version.isEmpty ? nil : version,
                            isAvailable: result.exitCode == 0
                        )
                    )
                } catch {
                    continuation.resume(
                        returning: ClaudeCLIAvailability(executablePath: executable, versionString: nil, isAvailable: false)
                    )
                }
            }
        }
    }

    public func completeTurn(
        messages: [AgentMessage],
        tools: [[String: Any]]
    ) async throws -> AgentTurnResponse {
        let executable: String
        if let resolved = Self.detectExecutable(configuredPath: configuredPath) {
            executable = resolved
        } else if !configuredPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // Allow custom/mock runner tests where configured path is virtual.
            executable = configuredPath.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            throw AgentTransportError.cliUnavailable(
                "Claude Code CLI binary not found. Install Claude Code or set its path in Settings -> Intelligence Engine."
            )
        }

        let (systemPrompt, userConversationPrompt) = Self.buildHeadlessPrompts(messages: messages, tools: tools)
        var args: [String] = [
            "-p",
            "--output-format", "json",
            "--tools", "",
            "--strict-mcp-config",
            "--disable-slash-commands",
            "--no-session-persistence",
            "--system-prompt", systemPrompt
        ]

        let trimmedModel = modelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedModel.isEmpty && trimmedModel.lowercased() != "default" {
            args.append(contentsOf: ["--model", trimmedModel])
        }
        // Separate options from prompt content cleanly so untrusted text beginning with `-` is never parsed as flags.
        args.append("--")
        args.append(userConversationPrompt)

        let runner = commandRunner
        let timeout = timeoutSeconds
        let result: (exitCode: Int32, stdout: String, stderr: String)
        do {
            result = try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        let output = try runner.run(
                            executablePath: executable,
                            arguments: args,
                            timeoutSeconds: timeout,
                            toolNameForError: "Claude Code CLI"
                        )
                        continuation.resume(returning: output)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } catch {
            if !FileManager.default.isExecutableFile(atPath: executable) {
                throw AgentTransportError.cliUnavailable("Claude Code binary not executable at '\(executable)': \(error.localizedDescription)")
            }
            throw error
        }

        if result.exitCode != 0 {
            let errDetail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let stdoutDetail = Self.extractResultText(from: result.stdout)
            let message = [errDetail, stdoutDetail].first(where: { !$0.isEmpty }) ?? "Exit code \(result.exitCode)."
            throw AgentTransportError.cliUnavailable("Claude Code CLI failed: \(message)")
        }

        let parsedOutput = Self.parseHeadlessJSONEnvelope(stdout: result.stdout)
        if parsedOutput.isError {
            throw AgentTransportError.providerSpecific(
                provider: LLMProviderKind.claudeCodeCLI.displayName,
                reason: parsedOutput.text
            )
        }

        let allowedNames = OpenAICompatibleToolTransport.extractToolNames(from: tools)
        if !allowedNames.isEmpty {
            let toolCalls = OpenAICompatibleToolTransport.extractInlineToolCallsIfPresent(
                from: parsedOutput.text,
                allowedToolNames: allowedNames
            )
            if !toolCalls.isEmpty {
                return AgentTurnResponse(
                    content: nil,
                    toolCalls: toolCalls,
                    modelUsed: parsedOutput.model ?? "claude-code-cli",
                    finishReason: "tool_calls"
                )
            }
        }

        let cleanedText = GroqToolTransport.stripReasoningTags(from: parsedOutput.text)
        return AgentTurnResponse(
            content: cleanedText,
            toolCalls: [],
            modelUsed: parsedOutput.model ?? "claude-code-cli",
            finishReason: "stop"
        )
    }

    // MARK: - Prompt & JSON Envelope Helpers

    public static func buildHeadlessPrompts(
        messages: [AgentMessage],
        tools: [[String: Any]]
    ) -> (systemPrompt: String, conversationPrompt: String) {
        let baseSystem = messages
            .filter { $0.role == .system }
            .compactMap(\.content)
            .joined(separator: "\n\n")

        var toolInstructions = ""
        if !tools.isEmpty {
            var schemaLines: [String] = []
            for tool in tools {
                guard let fn = tool["function"] as? [String: Any],
                      let name = fn["name"] as? String else { continue }
                let desc = (fn["description"] as? String) ?? ""
                var argSummary = "{}"
                if let params = fn["parameters"] as? [String: Any],
                   let props = params["properties"] as? [String: Any],
                   !props.isEmpty {
                    argSummary = props.keys.sorted().joined(separator: ", ")
                }
                schemaLines.append("- \(name)(\(argSummary)): \(desc)")
            }
            toolInstructions = """

            EXTERNAL TOOL PROTOCOL (STRICT):
            Built-in CLI file/shell tools are disabled. To execute an OmniDesk desktop action, respond ONLY with valid JSON:
            {"tool_calls":[{"name":"<exact_tool_name>","arguments":{...}}]}
            If no tool call is required (or after `<tool_result>` answers the request), respond concisely in plain text.
            Available OmniDesk tools:
            \(schemaLines.joined(separator: "\n"))
            """
        }

        var transcriptLines: [String] = []
        for msg in messages where msg.role != .system {
            switch msg.role {
            case .user:
                if let text = msg.content, !text.isEmpty {
                    transcriptLines.append("User: \(text)")
                }
            case .assistant:
                if let text = msg.content, !text.isEmpty {
                    transcriptLines.append("Assistant: \(text)")
                }
                if let calls = msg.toolCalls, !calls.isEmpty {
                    let callSummary = calls.map { "\($0.name)(\($0.rawArgumentsJSON ?? "{}"))" }.joined(separator: "; ")
                    transcriptLines.append("Assistant requested tools: \(callSummary)")
                }
            case .tool:
                let toolName = msg.name ?? "tool"
                transcriptLines.append("Tool [\(toolName)]: \(msg.content ?? "")")
            case .system:
                break
            }
        }

        let systemPrompt = (baseSystem + toolInstructions).trimmingCharacters(in: .whitespacesAndNewlines)
        let conversationPrompt = transcriptLines.joined(separator: "\n\n")
        return (systemPrompt, conversationPrompt)
    }

    public static func parseHeadlessJSONEnvelope(stdout: String) -> (text: String, isError: Bool, model: String?) {
        let trimmed = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ("", false, nil)
        }

        if let data = trimmed.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let isError = (json["is_error"] as? Bool) ?? false
            var resolvedModel: String?
            if let usage = json["modelUsage"] as? [String: Any] {
                resolvedModel = usage.keys.first
            }

            if let structured = json["structured_output"],
               JSONSerialization.isValidJSONObject(structured),
               let structuredData = try? JSONSerialization.data(withJSONObject: structured),
               let structuredText = String(data: structuredData, encoding: .utf8) {
                return (structuredText, isError, resolvedModel)
            }

            if let resultText = json["result"] as? String {
                return (resultText.trimmingCharacters(in: .whitespacesAndNewlines), isError, resolvedModel)
            }
        }

        return (trimmed, false, nil)
    }

    private static func extractResultText(from stdout: String) -> String {
        parseHeadlessJSONEnvelope(stdout: stdout).text
    }
}
