//
//  OpenAICompatibleToolTransport.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation

/// Unified multi-turn tool-calling transport for OpenAI, Gemini, Ollama, LM Studio, Groq, and custom OpenAI-compatible servers.
public nonisolated final class OpenAICompatibleToolTransport: LLMToolTransportProtocol, @unchecked Sendable {

    private let provider: LLMProviderKind
    private let baseURLString: String
    private let model: String
    private let apiKeyProvider: @Sendable () -> String?
    private let session: URLSession
    private let timeoutSeconds: TimeInterval

    public init(
        provider: LLMProviderKind,
        baseURLString: String,
        model: String,
        apiKeyProvider: @escaping @Sendable () -> String?,
        session: URLSession? = nil,
        timeoutSeconds: TimeInterval = 45.0
    ) {
        self.provider = provider
        self.baseURLString = baseURLString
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
        if provider.requiresAPIKey {
            guard let resolvedKey, !resolvedKey.isEmpty else {
                throw AgentTransportError.providerSpecific(
                    provider: provider.displayName,
                    reason: "\(provider.displayName) API key is missing. Add it securely in Settings -> Intelligence Engine."
                )
            }
        }

        let endpointURL = try Self.resolveChatCompletionsURL(baseURLString: baseURLString)
        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = timeoutSeconds
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("OmniDesk/1.0", forHTTPHeaderField: "User-Agent")
        if let resolvedKey, !resolvedKey.isEmpty {
            request.setValue("Bearer \(resolvedKey)", forHTTPHeaderField: "Authorization")
        }

        var serializedMessages = messages.map { Self.serializeCompatibleMessage($0) }
        if provider.isLocalOnDevice && !tools.isEmpty {
            // Append concise hint so smaller local models emit structured JSON when native function calling isn't triggered.
            serializedMessages = Self.injectLocalToolHintIfNeeded(into: serializedMessages, tools: tools)
        }

        var payload: [String: Any] = [
            "model": model,
            "messages": serializedMessages,
            "temperature": 0.2,
            "max_tokens": 1024
        ]
        if !tools.isEmpty {
            payload["tools"] = tools
            payload["tool_choice"] = "auto"
        }

        guard JSONSerialization.isValidJSONObject(payload),
              let bodyData = try? JSONSerialization.data(withJSONObject: payload) else {
            throw AgentTransportError.invalidResponse("Failed to serialize \(provider.displayName) request JSON payload.")
        }
        request.httpBody = bodyData

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let urlError as URLError where provider.isLocalOnDevice {
            throw AgentTransportError.offlineLocalServerUnavailable(
                "\(provider.displayName) is unreachable at \(baseURLString) (\(urlError.localizedDescription)). Start the local server or check your endpoint URL."
            )
        }

        guard let http = response as? HTTPURLResponse else {
            throw AgentTransportError.invalidResponse("\(provider.displayName) returned non-HTTP response.")
        }

        if http.statusCode != 200 {
            let errBody = String(data: data, encoding: .utf8) ?? ""
            // Some custom/local models reject `tools` or `tool_choice`; retry once text-only if tools triggered HTTP 400.
            if provider.isLocalOnDevice && http.statusCode == 400 && !tools.isEmpty && errBody.localizedCaseInsensitiveContains("tool") {
                return try await retryLocalWithoutNativeToolsSchema(
                    url: endpointURL,
                    apiKey: resolvedKey,
                    messages: serializedMessages,
                    tools: tools
                )
            }
            throw AgentTransportError.providerSpecific(
                provider: provider.displayName,
                reason: "HTTP \(http.statusCode): \(Self.extractErrorMessage(from: data, fallbackBody: errBody))"
            )
        }

        let parsed = try GroqToolTransport.parseTurnResponse(data: data, modelUsed: model)
        if parsed.toolCalls.isEmpty && !tools.isEmpty, let content = parsed.content {
            let extracted = Self.extractInlineToolCallsIfPresent(from: content, allowedToolNames: Self.extractToolNames(from: tools))
            if !extracted.isEmpty {
                return AgentTurnResponse(
                    content: nil,
                    toolCalls: extracted,
                    modelUsed: parsed.modelUsed,
                    finishReason: "tool_calls"
                )
            }
        }
        return parsed
    }

    // MARK: - Helpers

    /// Normalizes a provider base URL to `<base>/v1/chat/completions` (or `<base>/chat/completions` if `/v1`/`/v1beta` already present).
    public static func resolveChatCompletionsURL(baseURLString: String) throws -> URL {
        var trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty else {
            throw AgentTransportError.invalidURL
        }

        let fullString: String
        if trimmed.hasSuffix("/chat/completions") {
            fullString = trimmed
        } else if trimmed.hasSuffix("/v1") || trimmed.contains("/v1beta") || trimmed.hasSuffix("/openai") {
            fullString = trimmed + "/chat/completions"
        } else {
            fullString = trimmed + "/v1/chat/completions"
        }

        guard let url = URL(string: fullString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw AgentTransportError.invalidURL
        }
        return url
    }

    private func retryLocalWithoutNativeToolsSchema(
        url: URL,
        apiKey: String?,
        messages: [[String: Any]],
        tools: [[String: Any]]
    ) async throws -> AgentTurnResponse {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeoutSeconds
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let payload: [String: Any] = [
            "model": model,
            "messages": messages,
            "temperature": 0.2,
            "max_tokens": 1024
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            let errBody = String(data: data, encoding: .utf8) ?? ""
            throw AgentTransportError.providerSpecific(provider: provider.displayName, reason: "HTTP \(code): \(errBody)")
        }

        let parsed = try GroqToolTransport.parseTurnResponse(data: data, modelUsed: model)
        if let content = parsed.content {
            let extracted = Self.extractInlineToolCallsIfPresent(from: content, allowedToolNames: Self.extractToolNames(from: tools))
            if !extracted.isEmpty {
                return AgentTurnResponse(content: nil, toolCalls: extracted, modelUsed: parsed.modelUsed, finishReason: "tool_calls")
            }
        }
        return parsed
    }

    private static func serializeCompatibleMessage(_ message: AgentMessage) -> [String: Any] {
        var dict = GroqToolTransport.serializeMessage(message)
        // OpenAI / Gemini chat completions expect `role: "tool"` with `tool_call_id` + `content`; keep `name` optional cleanly.
        if message.role == .tool, dict["content"] == nil {
            dict["content"] = ""
        }
        return dict
    }

    private static func injectLocalToolHintIfNeeded(
        into messages: [[String: Any]],
        tools: [[String: Any]]
    ) -> [[String: Any]] {
        var updated = messages
        let toolNames = extractToolNames(from: tools).sorted().joined(separator: ", ")
        let hint = "\nWhen executing a local action, use OpenAI tool calling (or if unsupported by your runner, respond ONLY with JSON: {\"tool_calls\":[{\"name\":\"<tool>\",\"arguments\":{...}}]}). Available tools: \(toolNames)."
        if let firstSystemIdx = updated.firstIndex(where: { ($0["role"] as? String) == "system" }),
           let existing = updated[firstSystemIdx]["content"] as? String {
            updated[firstSystemIdx]["content"] = existing + hint
        }
        return updated
    }

    /// Parses fallback JSON tool envelopes emitted by small local models or headless CLIs when native `tool_calls` are absent.
    public static func extractInlineToolCallsIfPresent(
        from rawText: String,
        allowedToolNames: Set<String>
    ) -> [AgentToolCall] {
        let candidatePayloads = extractJSONObjects(from: rawText)
        for jsonText in candidatePayloads {
            guard let data = jsonText.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            if let callsArray = obj["tool_calls"] as? [[String: Any]] {
                let parsed = parseInlineToolArray(callsArray, allowedToolNames: allowedToolNames)
                if !parsed.isEmpty {
                    return parsed
                }
            }

            if let directName = obj["name"] as? String,
               allowedToolNames.contains(directName) {
                let args = (obj["arguments"] as? [String: Any]) ?? [:]
                return [AgentToolCall(id: "call_\(UUID().uuidString.prefix(8))", name: directName, foundationArguments: args)]
            }
        }
        return []
    }

    public static func extractToolNames(from tools: [[String: Any]]) -> Set<String> {
        var names: Set<String> = []
        for tool in tools {
            if let fn = tool["function"] as? [String: Any],
               let name = fn["name"] as? String {
                names.insert(name)
            } else if let name = tool["name"] as? String {
                names.insert(name)
            }
        }
        return names
    }

    private static func parseInlineToolArray(
        _ array: [[String: Any]],
        allowedToolNames: Set<String>
    ) -> [AgentToolCall] {
        var results: [AgentToolCall] = []
        for item in array {
            let name = (item["name"] as? String)
                ?? ((item["function"] as? [String: Any])?["name"] as? String)
            guard let name, allowedToolNames.contains(name) else { continue }

            var args: [String: Any] = [:]
            if let directArgs = item["arguments"] as? [String: Any] {
                args = directArgs
            } else if let argStr = item["arguments"] as? String,
                      let data = argStr.data(using: .utf8),
                      let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                args = parsed
            } else if let fnArgs = (item["function"] as? [String: Any])?["arguments"] as? [String: Any] {
                args = fnArgs
            }

            let callId = (item["id"] as? String) ?? "call_\(UUID().uuidString.prefix(8))"
            results.append(AgentToolCall(id: callId, name: name, foundationArguments: args))
        }
        return results
    }

    private static func extractJSONObjects(from text: String) -> [String] {
        var candidates: [String] = []

        // Check <tool_call>...</tool_call> blocks first
        var searchStart = text.startIndex
        while let open = text.range(of: "<tool_call>", options: [.caseInsensitive], range: searchStart..<text.endIndex),
              let close = text.range(of: "</tool_call>", options: [.caseInsensitive], range: open.upperBound..<text.endIndex) {
            let inner = String(text[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !inner.isEmpty {
                candidates.append(inner)
            }
            searchStart = close.upperBound
        }

        // Strip markdown fences if present
        var stripped = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if stripped.hasPrefix("```") {
            let lines = stripped.components(separatedBy: .newlines)
            if lines.count >= 3 {
                stripped = lines.dropFirst().dropLast().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if stripped.hasPrefix("{") && stripped.hasSuffix("}") {
            candidates.append(stripped)
        } else if let firstBrace = stripped.firstIndex(of: "{"),
                  let lastBrace = stripped.lastIndex(of: "}"),
                  firstBrace < lastBrace {
            candidates.append(String(stripped[firstBrace...lastBrace]))
        }

        return candidates
    }

    private static func extractErrorMessage(from data: Data, fallbackBody: String) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = json["error"] as? [String: Any],
           let message = err["message"] as? String,
           !message.isEmpty {
            return message
        }
        return String(fallbackBody.prefix(280))
    }
}
