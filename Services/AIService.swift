//
//  AIService.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 31/03/26.
//

import Foundation

class AIService {
    
    /// Parses user speech text into structured intent and parameters via Groq API.
    /// Returns nil if input is empty, too short, or if parsing fails.
    func parseIntent(from text: String) async -> AIResponse? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Zero-cost pre-flight guard: Skip network call for empty or noise utterances
        guard trimmed.count >= 3 else {
            print("ℹ️ Voice input too short (\(trimmed.count) chars). Skipping API call.")
            return nil
        }
        
        let routerSnapshot = AIProviderRouter.shared.currentConfigurationSnapshot()
        let apiKey = resolveApiKey()
        if apiKey == nil && !routerSnapshot.offlineLocalOnlyMode && routerSnapshot.activeProvider == .groq {
            print("❌ GROQ_API_KEY is missing. Please set it in Settings, Secrets.xcconfig, or environment.")
            return nil
        }
        
        guard let url = URL(string: "https://api.groq.com/openai/v1/chat/completions") else {
            return nil
        }
        
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = .current
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let currentDateStr = dateFormatter.string(from: Date())
        
        // Compact System Prompt with schema definition
        let systemPrompt = """
        You are an intelligent macOS action classifier and router. Current local date: \(currentDateStr).
        Output ONLY valid JSON matching this schema:
        {
          "intent": "create_task" | "create_calendar_event" | "send_email" | "create_email_draft" | "search_email" | "launch_app" | "close_app" | "search_notes" | "create_note" | "unknown",
          "title": "concise summary string or null",
          "date": "YYYY-MM-DD or null",
          "time": "HH:mm or null",
          "recipient": "recipient email address or null",
          "subject": "email subject or null",
          "body": "email body or note content or null",
          "appName": "target macOS application name like Safari, Slack, Mail, Notes or null"
        }
        Rules:
        - If user asks to send an email ("send email to...", "email john about...") -> "send_email".
        - If user asks to draft an email ("draft email...", "write email...") -> "create_email_draft".
        - If user asks to quit, terminate, or close an app ("quit Slack", "close Safari", "terminate Notes") -> "close_app".
        - If user asks to open or switch to an app ("open Safari", "launch Slack") -> "launch_app".
        - If user asks to search or take notes in Obsidian ("create note...", "write note...") -> "create_note".
        - If user mentions specific date or time to schedule an event -> "create_calendar_event".
        - Otherwise, if it's a general to-do item -> "create_task".
        - Output strictly JSON without explanations or markdown backticks.
        """
        
        if routerSnapshot.offlineLocalOnlyMode || routerSnapshot.activeProvider != .groq {
            return await parseIntentViaRouter(systemPrompt: systemPrompt, userText: trimmed)
        }
        
        guard let apiKey, !apiKey.isEmpty else {
            return await parseIntentViaRouter(systemPrompt: systemPrompt, userText: trimmed)
        }
        
        let primaryModel = "qwen/qwen3.8-27b"
        let fallbackModel = "openai/gpt-oss-120b"
        
        let primaryResult = await executeCompletion(
            url: url,
            apiKey: apiKey,
            model: primaryModel,
            systemPrompt: systemPrompt,
            userText: trimmed
        )
        
        if let parsed = primaryResult.response {
            return parsed
        }
        
        if primaryResult.shouldFallbackModel {
            print("ℹ️ Retrying Groq intent parsing with fallback model '\(fallbackModel)'.")
            return await executeCompletion(
                url: url,
                apiKey: apiKey,
                model: fallbackModel,
                systemPrompt: systemPrompt,
                userText: trimmed
            ).response
        }
        
        return nil
    }
    
    private func parseIntentViaRouter(
        systemPrompt: String,
        userText: String
    ) async -> AIResponse? {
        do {
            let response = try await AIProviderRouter.shared.completeTurn(
                messages: [
                    .system(systemPrompt),
                    .user(userText)
                ],
                tools: []
            )
            let content = GroqToolTransport.stripReasoningTags(from: response.content ?? "")
            let cleanJSON = extractJSONString(from: content)
            guard let jsonData = cleanJSON.data(using: .utf8) else {
                return nil
            }
            return try JSONDecoder().decode(AIResponse.self, from: jsonData)
        } catch {
            print("ℹ️ Routed intent parsing unavailable: \(error.localizedDescription)")
            return nil
        }
    }

    private func executeCompletion(
        url: URL,
        apiKey: String,
        model: String,
        systemPrompt: String,
        userText: String
    ) async -> (response: AIResponse?, shouldFallbackModel: Bool) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("OmniDesk/1.0", forHTTPHeaderField: "User-Agent")
        
        let body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userText]
            ],
            "response_format": [
                "type": "json_object"
            ],
            "max_tokens": 250,
            "temperature": 0.1
        ]
        
        guard let httpBody = try? JSONSerialization.data(withJSONObject: body) else {
            return (nil, false)
        }
        request.httpBody = httpBody
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                let errBody = String(data: data, encoding: .utf8) ?? ""
                print("❌ Groq API error status: \(http.statusCode) - \(errBody)")
                let modelRejected = (http.statusCode == 400 || http.statusCode == 404)
                    && (errBody.localizedCaseInsensitiveContains("model") || errBody.localizedCaseInsensitiveContains("not_found"))
                return (nil, modelRejected)
            }
            
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any],
                  let content = message["content"] as? String else {
                return (nil, false)
            }
            
            // Extract pure JSON substring in case of unexpected wrappers
            let cleanJSON = extractJSONString(from: content)
            guard let jsonData = cleanJSON.data(using: .utf8) else {
                return (nil, false)
            }
            
            return (try JSONDecoder().decode(AIResponse.self, from: jsonData), false)
            
        } catch {
            print("❌ AIService error: \(error.localizedDescription)")
            return (nil, false)
        }
    }
    
    /// Legacy completion-handler bridge for backward compatibility
    func parseIntent(from text: String, completion: @escaping (AIResponse?) -> Void) {
        Task {
            let result = await parseIntent(from: text)
            await MainActor.run {
                completion(result)
            }
        }
    }
    
    private func extractJSONString(from text: String) -> String {
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}") else {
            return text
        }
        return String(text[start...end])
    }
    
    private func resolveApiKey() -> String? {
        SystemProviderKeychainStore.shared.resolveCredential(for: .groq)
    }
    
    /// Resolves the Groq API key from Info.plist, environment variables, or local Secrets.xcconfig.
    public nonisolated static func resolveGroqApiKey() -> String? {
        // 1. Info.plist from Bundle.main or Bundle(for: AIService.self)
        let mainBundleKey = Bundle.main.object(forInfoDictionaryKey: "GROQ_API_KEY") as? String
        if let key = mainBundleKey, !key.isEmpty, !key.hasPrefix("$(") {
            return key
        }
        
        let frameworkBundleKey = Bundle(for: AIService.self).object(forInfoDictionaryKey: "GROQ_API_KEY") as? String
        if let key = frameworkBundleKey, !key.isEmpty, !key.hasPrefix("$(") {
            return key
        }
        
        // 2. Process Environment
        if let envKey = ProcessInfo.processInfo.environment["GROQ_API_KEY"], !envKey.isEmpty {
            return envKey
        }
        
        // 3. Fallback: Parse Secrets.xcconfig in bundle or source directory
        if let bundlePath = Bundle.main.path(forResource: "Secrets", ofType: "xcconfig"),
           let key = parseKeyFromConfig(path: bundlePath) {
            return key
        }
        
        // 4. Fallback for testing / dev environment
        let devPath = URL(fileURLWithPath: #file)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Secrets.xcconfig").path
        if let key = parseKeyFromConfig(path: devPath) {
            return key
        }
        
        return nil
    }
    
    private nonisolated static func parseKeyFromConfig(path: String) -> String? {
        guard let content = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("GROQ_API_KEY") {
                let parts = trimmed.components(separatedBy: "=")
                if parts.count >= 2 {
                    let val = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !val.isEmpty { return val }
                }
            }
        }
        return nil
    }
}

/// Groq OpenAI-compatible multi-turn tool-calling HTTP transport.
public nonisolated final class GroqToolTransport: LLMToolTransportProtocol, @unchecked Sendable {
    
    public static let defaultPrimaryModel = "qwen/qwen3.8-27b"
    public static let defaultFallbackModel = "openai/gpt-oss-120b"
    public static let defaultCandidateModels = [
        "qwen/qwen3.8-27b",
        "openai/gpt-oss-120b",
        "openai/gpt-oss-20b"
    ]
    public static let defaultEndpointString = "https://api.groq.com/openai/v1/chat/completions"
    
    public let primaryModel: String
    public let fallbackModel: String
    private let candidateModels: [String]
    private let cooldownLock = NSLock()
    private var modelCooldownUntil: [String: CFAbsoluteTime] = [:]
    private let endpointURL: URL?
    private let session: URLSession
    private let apiKeyProvider: @Sendable () -> String?
    
    public init(
        primaryModel: String? = nil,
        fallbackModel: String = GroqToolTransport.defaultFallbackModel,
        endpointURL: URL? = URL(string: GroqToolTransport.defaultEndpointString),
        session: URLSession = .shared,
        apiKeyProvider: (@Sendable () -> String?)? = nil
    ) {
        let envOrDefaultsModel = primaryModel
            ?? ProcessInfo.processInfo.environment["OMNI_GROQ_TOOL_MODEL"]
            ?? UserDefaults.standard.string(forKey: "omni_groq_tool_model")
        if let configured = envOrDefaultsModel?.trimmingCharacters(in: .whitespacesAndNewlines), !configured.isEmpty {
            self.primaryModel = configured
        } else {
            self.primaryModel = Self.defaultPrimaryModel
        }
        self.fallbackModel = fallbackModel
        var ordered: [String] = []
        for candidate in [self.primaryModel, fallbackModel] + Self.defaultCandidateModels {
            if !candidate.isEmpty && !ordered.contains(candidate) {
                ordered.append(candidate)
            }
        }
        self.candidateModels = ordered
        self.endpointURL = endpointURL
        self.session = session
        self.apiKeyProvider = apiKeyProvider ?? { AIService.resolveGroqApiKey() }
    }
    
    public func completeTurn(
        messages: [AgentMessage],
        tools: [[String: Any]]
    ) async throws -> AgentTurnResponse {
        guard let apiKey = apiKeyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines), !apiKey.isEmpty else {
            throw AgentTransportError.missingAPIKey
        }
        guard let url = endpointURL ?? URL(string: Self.defaultEndpointString) else {
            throw AgentTransportError.invalidURL
        }
        
        var rateLimitedModels: [(model: String, body: String, delaySeconds: Double?)] = []
        var lastNon404Error: Error?
        var lastAnyError: Error?
        
        for model in orderedModelsForAttempt() {
            do {
                let response = try await performRequest(
                    url: url,
                    apiKey: apiKey,
                    model: model,
                    messages: messages,
                    tools: tools
                )
                clearCooldown(for: model)
                return response
            } catch let AgentTransportError.httpError(statusCode, body) {
                lastAnyError = AgentTransportError.httpError(statusCode: statusCode, body: body)
                if statusCode == 429 {
                    let delay = Self.parseRetryDelaySeconds(from: body)
                    recordRateLimitCooldown(for: model, delaySeconds: delay)
                    print("ℹ️ Groq model '\(model)' returned HTTP 429. Rotating to next available model.")
                    rateLimitedModels.append((model: model, body: body, delaySeconds: delay))
                    lastNon404Error = AgentTransportError.httpError(statusCode: statusCode, body: body)
                    continue
                } else if statusCode == 400 || statusCode == 404 {
                    print("ℹ️ Groq model '\(model)' returned HTTP \(statusCode). Rotating to next available model.")
                    if statusCode == 400 {
                        lastNon404Error = AgentTransportError.httpError(statusCode: statusCode, body: body)
                    }
                    continue
                } else {
                    throw AgentTransportError.httpError(statusCode: statusCode, body: body)
                }
            }
        }
        
        if let retryCandidate = rateLimitedModels.min(by: { ($0.delaySeconds ?? .infinity) < ($1.delaySeconds ?? .infinity) }) ?? rateLimitedModels.first {
            let shortestDelay = retryCandidate.delaySeconds ?? 2.2
            let boundedDelay = min(max(shortestDelay, 0.5), 4.5)
            print("⏳ Groq rate-limited across available candidates; waiting \(String(format: "%.2f", boundedDelay))s before retrying '\(retryCandidate.model)'.")
            try? await Task.sleep(nanoseconds: UInt64((boundedDelay + 0.15) * 1_000_000_000))
            do {
                let response = try await performRequest(
                    url: url,
                    apiKey: apiKey,
                    model: retryCandidate.model,
                    messages: messages,
                    tools: tools
                )
                clearCooldown(for: retryCandidate.model)
                return response
            } catch let AgentTransportError.httpError(statusCode, body) where statusCode == 429 {
                recordRateLimitCooldown(for: retryCandidate.model, delaySeconds: Self.parseRetryDelaySeconds(from: body))
                throw AgentTransportError.httpError(
                    statusCode: statusCode,
                    body: Self.friendlyRateLimitMessage(from: body)
                )
            }
        }
        
        throw lastNon404Error ?? lastAnyError ?? AgentTransportError.invalidResponse("All candidate Groq models failed.")
    }

    private func orderedModelsForAttempt() -> [String] {
        let now = CFAbsoluteTimeGetCurrent()
        cooldownLock.lock()
        let snapshot = modelCooldownUntil
        cooldownLock.unlock()

        let available = candidateModels.filter { (snapshot[$0] ?? 0) <= now }
        let cooledDown = candidateModels
            .filter { (snapshot[$0] ?? 0) > now }
            .sorted { (snapshot[$0] ?? 0) < (snapshot[$1] ?? 0) }
        return available + cooledDown
    }

    private func recordRateLimitCooldown(for model: String, delaySeconds: Double?) {
        let cooldown = min(max((delaySeconds ?? 3.0) + 0.5, 2.0), 15.0)
        cooldownLock.lock()
        modelCooldownUntil[model] = CFAbsoluteTimeGetCurrent() + cooldown
        cooldownLock.unlock()
    }

    private func clearCooldown(for model: String) {
        cooldownLock.lock()
        modelCooldownUntil.removeValue(forKey: model)
        cooldownLock.unlock()
    }
    
    /// Extracts a short wait duration (in seconds) from Groq rate-limit error text such as "Please try again in 2.04s."
    public static func parseRetryDelaySeconds(from errorBody: String) -> Double? {
        guard let range = errorBody.range(of: #"try again in ([0-9]+(?:\.[0-9]+)?)s"#, options: .regularExpression) else {
            return nil
        }
        let match = String(errorBody[range])
        let numberPart = match
            .replacingOccurrences(of: "try again in ", with: "")
            .replacingOccurrences(of: "s", with: "")
        return Double(numberPart)
    }
    
    private static func friendlyRateLimitMessage(from errorBody: String) -> String {
        if let delay = parseRetryDelaySeconds(from: errorBody) {
            return "Groq rate limit reached. Please wait ~\(Int(ceil(delay)))s and try again."
        }
        return "Groq rate limit reached. Please wait a few seconds and try again."
    }
    
    private func performRequest(
        url: URL,
        apiKey: String,
        model: String,
        messages: [AgentMessage],
        tools: [[String: Any]]
    ) async throws -> AgentTurnResponse {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("OmniDesk/1.0", forHTTPHeaderField: "User-Agent")
        
        var body: [String: Any] = [
            "model": model,
            "messages": messages.map { Self.serializeMessage($0) },
            "max_tokens": 700,
            "temperature": 0.2
        ]
        if !tools.isEmpty {
            body["tools"] = tools
            body["tool_choice"] = "auto"
        }
        
        guard JSONSerialization.isValidJSONObject(body),
              let httpBody = try? JSONSerialization.data(withJSONObject: body) else {
            throw AgentTransportError.invalidResponse("Failed to serialize request JSON payload.")
        }
        request.httpBody = httpBody
        
        let (data, response) = try await session.data(for: request)
        
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            let errBody = String(data: data, encoding: .utf8) ?? ""
            throw AgentTransportError.httpError(statusCode: http.statusCode, body: errBody)
        }
        
        return try Self.parseTurnResponse(data: data, modelUsed: model)
    }
    
    public static func serializeMessage(_ message: AgentMessage) -> [String: Any] {
        var dict: [String: Any] = [
            "role": message.role.rawValue
        ]
        
        switch message.role {
        case .system, .user:
            dict["content"] = message.content ?? ""
            
        case .assistant:
            dict["content"] = message.content ?? ""
            if let toolCalls = message.toolCalls, !toolCalls.isEmpty {
                dict["tool_calls"] = toolCalls.map { call -> [String: Any] in
                    let argsJSON: String
                    if let raw = call.rawArgumentsJSON, !raw.isEmpty {
                        argsJSON = raw
                    } else if JSONSerialization.isValidJSONObject(call.foundationArguments),
                              let data = try? JSONSerialization.data(withJSONObject: call.foundationArguments, options: [.sortedKeys]),
                              let str = String(data: data, encoding: .utf8) {
                        argsJSON = str
                    } else {
                        argsJSON = "{}"
                    }
                    return [
                        "id": call.id,
                        "type": "function",
                        "function": [
                            "name": call.name,
                            "arguments": argsJSON
                        ]
                    ]
                }
            }
            
        case .tool:
            dict["content"] = message.content ?? ""
            if let toolCallId = message.toolCallId {
                dict["tool_call_id"] = toolCallId
            }
            if let name = message.name {
                dict["name"] = name
            }
        }
        
        return dict
    }
    
    public static func parseTurnResponse(data: Data, modelUsed: String) throws -> AgentTurnResponse {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let firstChoice = choices.first,
              let message = firstChoice["message"] as? [String: Any] else {
            throw AgentTransportError.invalidResponse("Missing choices[0].message in Groq response.")
        }
        
        let finishReason = firstChoice["finish_reason"] as? String
        let rawContent = message["content"] as? String
        let strippedContent = rawContent.map { Self.stripReasoningTags(from: $0) }
        let trimmedContent = strippedContent?.trimmingCharacters(in: .whitespacesAndNewlines)
        let content = (trimmedContent?.isEmpty == false) ? trimmedContent : nil
        
        var parsedCalls: [AgentToolCall] = []
        if let rawToolCalls = message["tool_calls"] as? [[String: Any]] {
            for rawCall in rawToolCalls {
                guard let function = rawCall["function"] as? [String: Any],
                      let name = function["name"] as? String,
                      !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    continue
                }
                let rawCallId = (rawCall["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedId: String
                if let rawCallId, !rawCallId.isEmpty {
                    resolvedId = rawCallId
                } else {
                    resolvedId = UUID().uuidString
                }
                
                var parsedArgs: [String: AnyCodableValue] = [:]
                var rawArgsString: String? = nil
                var parseError: String? = nil
                
                if let argString = function["arguments"] as? String {
                    rawArgsString = argString
                    let trimmedArgs = argString.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedArgs.isEmpty {
                        if let argData = trimmedArgs.data(using: .utf8),
                           let argObj = try? JSONSerialization.jsonObject(with: argData) as? [String: Any] {
                            parsedArgs = argObj.mapValues { AnyCodableValue($0) }
                        } else {
                            parseError = "Malformed JSON arguments object."
                        }
                    }
                } else if let argDict = function["arguments"] as? [String: Any] {
                    parsedArgs = argDict.mapValues { AnyCodableValue($0) }
                    if JSONSerialization.isValidJSONObject(argDict),
                       let data = try? JSONSerialization.data(withJSONObject: argDict, options: [.sortedKeys]),
                       let str = String(data: data, encoding: .utf8) {
                        rawArgsString = str
                    }
                }
                
                parsedCalls.append(
                    AgentToolCall(
                        id: resolvedId,
                        name: name,
                        arguments: parsedArgs,
                        rawArgumentsJSON: rawArgsString,
                        argumentParseError: parseError
                    )
                )
            }
        }
        
        return AgentTurnResponse(
            content: content,
            toolCalls: parsedCalls,
            modelUsed: modelUsed,
            finishReason: finishReason
        )
    }
    
    /// Strips `<think>...</think>` reasoning blocks emitted by reasoning-capable models before UI/TTS display.
    public static func stripReasoningTags(from text: String) -> String {
        var result = text
        while let openRange = result.range(of: "<think>", options: [.caseInsensitive]),
              let closeRange = result.range(of: "</think>", options: [.caseInsensitive], range: openRange.upperBound..<result.endIndex) {
            result.removeSubrange(openRange.lowerBound..<closeRange.upperBound)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

