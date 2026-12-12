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
        
        guard let apiKey = resolveApiKey(), !apiKey.isEmpty else {
            print("❌ GROQ_API_KEY is missing. Please set it in Secrets.xcconfig or environment.")
            return nil
        }
        
        guard let url = URL(string: "https://api.groq.com/openai/v1/chat/completions") else {
            return nil
        }
        
        // Compact System Prompt with schema definition
        let systemPrompt = """
        You are an intelligent macOS action classifier and router. Output ONLY valid JSON matching this schema:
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
        
        let primaryModel = "qwen/qwen3.8-27b"
        let fallbackModel = "llama-3.1-8b-instant"
        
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
    
    private func parseKeyFromConfig(path: String) -> String? {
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

