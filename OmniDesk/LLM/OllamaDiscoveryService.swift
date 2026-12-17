//
//  OllamaDiscoveryService.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation

/// Discovers installed models and health for local Ollama and OpenAI-compatible runtime servers (e.g. LM Studio).
public nonisolated final class OllamaDiscoveryService: Sendable {

    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 300
            self.session = URLSession(configuration: config)
        }
    }

    /// Queries Ollama's `GET /api/tags` endpoint and decodes installed local models.
    public func fetchOllamaModels(baseURLString: String = "http://localhost:11434") async throws -> [OllamaModelInfo] {
        let url = try buildURL(baseURLString: baseURLString, pathSuffix: "/api/tags")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 4.0
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AgentTransportError.invalidResponse("Ollama returned non-HTTP response.")
        }
        guard http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AgentTransportError.httpError(statusCode: http.statusCode, body: body)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawModels = json["models"] as? [[String: Any]] else {
            throw AgentTransportError.invalidResponse("Invalid Ollama /api/tags JSON payload.")
        }

        return rawModels.compactMap { entry -> OllamaModelInfo? in
            guard let name = entry["name"] as? String, !name.isEmpty else { return nil }
            let sizeBytes = (entry["size"] as? NSNumber)?.int64Value
            let modifiedAt = entry["modified_at"] as? String
            let details = entry["details"] as? [String: Any]
            let paramSize = details?["parameter_size"] as? String
            let quant = details?["quantization_level"] as? String
            return OllamaModelInfo(
                name: name,
                sizeBytes: sizeBytes,
                modifiedAt: modifiedAt,
                parameterSize: paramSize,
                quantizationLevel: quant
            )
        }
    }

    /// Queries `/v1/models` (or `<base>/models`) on OpenAI-compatible local or cloud endpoints such as LM Studio.
    public func fetchOpenAICompatibleModels(
        baseURLString: String,
        apiKey: String? = nil
    ) async throws -> [String] {
        let url = try buildOpenAIModelsURL(baseURLString: baseURLString)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 6.0
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AgentTransportError.invalidResponse("Server returned non-HTTP response for /models.")
        }
        guard http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AgentTransportError.httpError(statusCode: http.statusCode, body: body)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = json["data"] as? [[String: Any]] else {
            throw AgentTransportError.invalidResponse("Invalid /models JSON payload.")
        }

        return entries.compactMap { ($0["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Requests Ollama to pull a model (`POST /api/pull` with `stream: false`).
    public func pullOllamaModel(
        name: String,
        baseURLString: String = "http://localhost:11434"
    ) async throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AgentTransportError.providerSpecific(provider: "Ollama", reason: "Model name cannot be empty.")
        }

        let url = try buildURL(baseURLString: baseURLString, pathSuffix: "/api/pull")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "name": trimmed,
            "stream": false
        ])

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AgentTransportError.invalidResponse("Ollama pull returned non-HTTP response.")
        }
        guard http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AgentTransportError.httpError(statusCode: http.statusCode, body: body)
        }
    }

    /// Quick health probe returning `true` when Ollama or LM Studio responds with HTTP 200.
    public func isServerReachable(baseURLString: String, provider: LLMProviderKind, apiKey: String? = nil) async -> Bool {
        do {
            switch provider {
            case .ollama:
                _ = try await fetchOllamaModels(baseURLString: baseURLString)
                return true
            case .lmStudio, .customOpenAI, .openAI, .groq, .gemini:
                _ = try await fetchOpenAICompatibleModels(baseURLString: baseURLString, apiKey: apiKey)
                return true
            case .anthropicAPI, .claudeCodeCLI:
                return false
            }
        } catch {
            return false
        }
    }

    // MARK: - URL Normalization

    private func buildURL(baseURLString: String, pathSuffix: String) throws -> URL {
        var trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        if trimmed.hasSuffix("/v1") {
            trimmed.removeLast(3)
        }
        guard let url = URL(string: trimmed + pathSuffix),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw AgentTransportError.invalidURL
        }
        return url
    }

    private func buildOpenAIModelsURL(baseURLString: String) throws -> URL {
        var trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        let suffix = trimmed.hasSuffix("/v1") || trimmed.contains("/v1beta") ? "/models" : "/v1/models"
        guard let url = URL(string: trimmed + suffix),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw AgentTransportError.invalidURL
        }
        return url
    }
}
