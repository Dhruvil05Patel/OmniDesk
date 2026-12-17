//
//  AnthropicMessagesTransport.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation

/// Native multi-turn tool-calling transport over Anthropic's Messages API (`POST /v1/messages`).
public nonisolated final class AnthropicMessagesTransport: LLMToolTransportProtocol, @unchecked Sendable {

    public static let defaultEndpointURLString = "https://api.anthropic.com/v1/messages"
    public static let anthropicAPIVersion = "2023-06-01"

    private let endpointURLString: String
    private let model: String
    private let apiKeyProvider: @Sendable () -> String?
    private let session: URLSession
    private let timeoutSeconds: TimeInterval

    public init(
        endpointURLString: String = AnthropicMessagesTransport.defaultEndpointURLString,
        model: String = LLMProviderKind.anthropicAPI.defaultModel,
        apiKeyProvider: @escaping @Sendable () -> String?,
        session: URLSession? = nil,
        timeoutSeconds: TimeInterval = 45.0
    ) {
        self.endpointURLString = endpointURLString
        self.model = model
        self.apiKeyProvider = apiKeyProvider
        self.timeoutSeconds = max(5.0, timeoutSeconds)

        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = self.timeoutSeconds
            config.timeoutIntervalForResource = max(self.timeoutSeconds * 2.0, 90.0)
            self.session = URLSession(configuration: config)
        }
    }

    public func completeTurn(
        messages: [AgentMessage],
        tools: [[String: Any]]
    ) async throws -> AgentTurnResponse {
        let resolvedKey = apiKeyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let resolvedKey, !resolvedKey.isEmpty else {
            throw AgentTransportError.providerSpecific(
                provider: LLMProviderKind.anthropicAPI.displayName,
                reason: "Anthropic API key is missing. Add your Console key (`sk-ant-...`) in Settings -> Intelligence Engine."
            )
        }

        guard let url = URL(string: endpointURLString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw AgentTransportError.invalidURL
        }

        let (systemPrompt, translatedMessages) = Self.translateMessages(messages)
        let translatedTools = Self.translateTools(tools)

        var payload: [String: Any] = [
            "model": model,
            "max_tokens": 1024,
            "messages": translatedMessages
        ]
        if let systemPrompt, !systemPrompt.isEmpty {
            payload["system"] = systemPrompt
        }
        if !translatedTools.isEmpty {
            payload["tools"] = translatedTools
        }

        guard JSONSerialization.isValidJSONObject(payload),
              let bodyData = try? JSONSerialization.data(withJSONObject: payload) else {
            throw AgentTransportError.invalidResponse("Failed to serialize Anthropic Messages JSON payload.")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeoutSeconds
        request.setValue(resolvedKey, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.anthropicAPIVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("OmniDesk/1.0", forHTTPHeaderField: "User-Agent")
        request.httpBody = bodyData

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AgentTransportError.invalidResponse("Anthropic API returned non-HTTP response.")
        }

        if http.statusCode != 200 {
            let errBody = String(data: data, encoding: .utf8) ?? ""
            throw AgentTransportError.providerSpecific(
                provider: LLMProviderKind.anthropicAPI.displayName,
                reason: "HTTP \(http.statusCode): \(Self.extractErrorMessage(from: data, fallback: errBody))"
            )
        }

        return try Self.parseResponse(data: data, fallbackModel: model)
    }

    // MARK: - Translation Helpers

    /// Converts OpenAI-style tool definitions into Anthropic's `{name, description, input_schema}` objects.
    public static func translateTools(_ openAITools: [[String: Any]]) -> [[String: Any]] {
        openAITools.compactMap { entry -> [String: Any]? in
            guard let function = entry["function"] as? [String: Any],
                  let name = function["name"] as? String,
                  !name.isEmpty else {
                return nil
            }
            let description = (function["description"] as? String) ?? ""
            let parameters = (function["parameters"] as? [String: Any]) ?? [
                "type": "object",
                "properties": [String: Any]()
            ]
            return [
                "name": name,
                "description": description,
                "input_schema": parameters
            ]
        }
    }

    /// Extracts system prompts and maps messages while coalescing consecutive `.tool` / `.user` blocks to satisfy Anthropic's strict role alternation.
    public static func translateMessages(_ messages: [AgentMessage]) -> (system: String?, messages: [[String: Any]]) {
        var systemParts: [String] = []
        var converted: [[String: Any]] = []

        func appendContentBlocks(_ blocks: [[String: Any]], role: String) {
            guard !blocks.isEmpty else { return }
            if var last = converted.last,
               (last["role"] as? String) == role,
               var existingBlocks = last["content"] as? [[String: Any]] {
                existingBlocks.append(contentsOf: blocks)
                if role == "user" {
                    // Anthropic requires `tool_result` blocks to precede `text` blocks inside any coalesced user message.
                    let toolResults = existingBlocks.filter { ($0["type"] as? String) == "tool_result" }
                    let others = existingBlocks.filter { ($0["type"] as? String) != "tool_result" }
                    existingBlocks = toolResults + others
                }
                last["content"] = existingBlocks
                converted[converted.count - 1] = last
            } else {
                converted.append([
                    "role": role,
                    "content": blocks
                ])
            }
        }

        for msg in messages {
            switch msg.role {
            case .system:
                if let text = msg.content?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                    systemParts.append(text)
                }

            case .user:
                let text = (msg.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    appendContentBlocks([["type": "text", "text": text]], role: "user")
                }

            case .assistant:
                var blocks: [[String: Any]] = []
                if let text = msg.content?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                    blocks.append(["type": "text", "text": text])
                }
                if let toolCalls = msg.toolCalls, !toolCalls.isEmpty {
                    for call in toolCalls {
                        blocks.append([
                            "type": "tool_use",
                            "id": call.id,
                            "name": call.name,
                            "input": call.foundationArguments
                        ])
                    }
                }
                if !blocks.isEmpty {
                    appendContentBlocks(blocks, role: "assistant")
                }

            case .tool:
                let toolId = msg.toolCallId ?? UUID().uuidString
                let toolContent = msg.content ?? ""
                appendContentBlocks([
                    [
                        "type": "tool_result",
                        "tool_use_id": toolId,
                        "content": toolContent
                    ]
                ], role: "user")
            }
        }

        // Anthropic Messages API strictly requires the first turn to use role `"user"` (and never orphaned leading `tool_result`).
        while let first = converted.first {
            let role = first["role"] as? String
            let blocks = first["content"] as? [[String: Any]] ?? []
            let hasText = blocks.contains { ($0["type"] as? String) == "text" }
            if role == "user" && hasText {
                break
            }
            converted.removeFirst()
        }

        let combinedSystem = systemParts.isEmpty ? nil : systemParts.joined(separator: "\n\n")
        return (combinedSystem, converted)
    }

    public static func parseResponse(data: Data, fallbackModel: String) throws -> AgentTurnResponse {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let contentBlocks = json["content"] as? [[String: Any]] else {
            throw AgentTransportError.invalidResponse("Missing content blocks in Anthropic Messages response.")
        }

        let modelUsed = (json["model"] as? String) ?? fallbackModel
        let stopReason = json["stop_reason"] as? String

        var textSegments: [String] = []
        var toolCalls: [AgentToolCall] = []

        for block in contentBlocks {
            guard let blockType = block["type"] as? String else { continue }
            switch blockType {
            case "text":
                if let text = block["text"] as? String {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        textSegments.append(trimmed)
                    }
                }
            case "tool_use":
                guard let name = block["name"] as? String, !name.isEmpty else { continue }
                let id = (block["id"] as? String) ?? "toolu_\(UUID().uuidString.prefix(8))"
                let input = (block["input"] as? [String: Any]) ?? [:]
                var rawJSON: String?
                if JSONSerialization.isValidJSONObject(input),
                   let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]),
                   let str = String(data: data, encoding: .utf8) {
                    rawJSON = str
                }
                toolCalls.append(
                    AgentToolCall(
                        id: id,
                        name: name,
                        foundationArguments: input,
                        rawArgumentsJSON: rawJSON
                    )
                )
            default:
                continue
            }
        }

        let combinedText = textSegments.isEmpty ? nil : textSegments.joined(separator: "\n")
        return AgentTurnResponse(
            content: combinedText,
            toolCalls: toolCalls,
            modelUsed: modelUsed,
            finishReason: stopReason
        )
    }

    private static func extractErrorMessage(from data: Data, fallback: String) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = json["error"] as? [String: Any],
           let message = err["message"] as? String,
           !message.isEmpty {
            return message
        }
        return String(fallback.prefix(280))
    }
}
