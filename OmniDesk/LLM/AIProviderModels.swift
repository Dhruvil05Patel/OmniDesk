//
//  AIProviderModels.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation

/// Supported local and cloud AI inference providers selectable in OmniDesk.
public nonisolated enum LLMProviderKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case groq = "groq"
    case ollama = "ollama"
    case lmStudio = "lm_studio"
    case anthropicAPI = "anthropic_api"
    case openAI = "openai"
    case gemini = "gemini"
    case claudeCodeCLI = "claude_code_cli"
    case customOpenAI = "custom_openai"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .groq:
            return "Groq Cloud"
        case .ollama:
            return "Ollama (Local)"
        case .lmStudio:
            return "LM Studio (Local)"
        case .anthropicAPI:
            return "Anthropic API (Claude)"
        case .openAI:
            return "OpenAI API"
        case .gemini:
            return "Google Gemini API"
        case .claudeCodeCLI:
            return "Claude Code CLI (Local)"
        case .customOpenAI:
            return "Custom OpenAI-Compatible"
        }
    }

    public var shortBadgeName: String {
        switch self {
        case .groq:
            return "Groq"
        case .ollama:
            return "Ollama"
        case .lmStudio:
            return "LM Studio"
        case .anthropicAPI:
            return "Claude API"
        case .openAI:
            return "OpenAI"
        case .gemini:
            return "Gemini"
        case .claudeCodeCLI:
            return "Claude CLI"
        case .customOpenAI:
            return "Custom AI"
        }
    }

    public var symbolName: String {
        switch self {
        case .groq:
            return "bolt.horizontal.fill"
        case .ollama:
            return "desktopcomputer"
        case .lmStudio:
            return "cpu.fill"
        case .anthropicAPI:
            return "sparkles"
        case .openAI:
            return "circle.hexagongrid.fill"
        case .gemini:
            return "wand.and.stars"
        case .claudeCodeCLI:
            return "terminal.fill"
        case .customOpenAI:
            return "server.rack"
        }
    }

    /// True when the provider runs strictly on the local Mac over loopback or subprocess without internet uploads.
    public var isLocalOnDevice: Bool {
        switch self {
        case .ollama, .lmStudio:
            return true
        case .groq, .anthropicAPI, .openAI, .gemini, .claudeCodeCLI, .customOpenAI:
            return false
        }
    }

    /// True when this provider requires an explicit Keychain/env API credential before network dispatch.
    public var requiresAPIKey: Bool {
        switch self {
        case .groq, .anthropicAPI, .openAI, .gemini:
            return true
        case .ollama, .lmStudio, .claudeCodeCLI, .customOpenAI:
            return false
        }
    }

    /// True when the provider exposes an optional API key field in Settings.
    public var supportsOptionalAPIKey: Bool {
        switch self {
        case .customOpenAI, .lmStudio:
            return true
        case .groq, .ollama, .anthropicAPI, .openAI, .gemini, .claudeCodeCLI:
            return false
        }
    }

    public var defaultBaseURL: String? {
        switch self {
        case .groq:
            return "https://api.groq.com/openai/v1"
        case .ollama:
            return "http://localhost:11434"
        case .lmStudio:
            return "http://localhost:1234/v1"
        case .anthropicAPI:
            return "https://api.anthropic.com/v1"
        case .openAI:
            return "https://api.openai.com/v1"
        case .gemini:
            return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .claudeCodeCLI:
            return nil
        case .customOpenAI:
            return "http://localhost:8000/v1"
        }
    }

    public var defaultModel: String {
        switch self {
        case .groq:
            return "qwen/qwen3.8-27b"
        case .ollama:
            return "qwen2.5:7b"
        case .lmStudio:
            return "local-model"
        case .anthropicAPI:
            return "claude-sonnet-4-20250514"
        case .openAI:
            return "gpt-4.1-mini"
        case .gemini:
            return "gemini-2.5-flash"
        case .claudeCodeCLI:
            return "default"
        case .customOpenAI:
            return "gpt-4o-mini"
        }
    }

    public var suggestedModels: [String] {
        switch self {
        case .groq:
            return [
                "qwen/qwen3.8-27b",
                "openai/gpt-oss-120b",
                "openai/gpt-oss-20b"
            ]
        case .ollama:
            return [
                "qwen2.5:7b",
                "llama3.2:3b",
                "llama3.1:8b",
                "mistral:7b"
            ]
        case .lmStudio:
            return ["local-model"]
        case .anthropicAPI:
            return [
                "claude-sonnet-4-20250514",
                "claude-3-7-sonnet-latest",
                "claude-3-5-haiku-latest",
                "claude-opus-4-20250514"
            ]
        case .openAI:
            return [
                "gpt-4.1-mini",
                "gpt-4.1",
                "gpt-4o",
                "gpt-4o-mini"
            ]
        case .gemini:
            return [
                "gemini-2.5-flash",
                "gemini-2.5-pro",
                "gemini-2.0-flash"
            ]
        case .claudeCodeCLI:
            return ["default", "sonnet", "opus", "haiku"]
        case .customOpenAI:
            return ["gpt-4o-mini"]
        }
    }

    public var apiKeyPlaceholder: String {
        switch self {
        case .groq:
            return "gsk_... (or use Secrets.xcconfig)"
        case .anthropicAPI:
            return "sk-ant-api03-..."
        case .openAI:
            return "sk-proj-..."
        case .gemini:
            return "AIza..."
        case .customOpenAI, .lmStudio:
            return "Optional Bearer token"
        case .ollama, .claudeCodeCLI:
            return ""
        }
    }
}

/// Non-secret user preferences controlling multi-provider routing and local offline locks.
public nonisolated struct AIProviderConfiguration: Codable, Sendable, Equatable {
    public static let storageKey = "omni_ai_provider_config_v1"

    public var activeProvider: LLMProviderKind
    public var offlineLocalOnlyMode: Bool
    public var routeSensitiveDataLocally: Bool
    public var selectedModels: [String: String]
    public var ollamaBaseURL: String
    public var lmStudioBaseURL: String
    public var customEndpointURL: String
    public var claudeCLIPath: String
    public var requestTimeoutSeconds: TimeInterval

    public static let `default` = AIProviderConfiguration()

    public init(
        activeProvider: LLMProviderKind = .groq,
        offlineLocalOnlyMode: Bool = false,
        routeSensitiveDataLocally: Bool = false,
        selectedModels: [String: String] = [:],
        ollamaBaseURL: String = "http://localhost:11434",
        lmStudioBaseURL: String = "http://localhost:1234/v1",
        customEndpointURL: String = "http://localhost:8000/v1",
        claudeCLIPath: String = "",
        requestTimeoutSeconds: TimeInterval = 45.0
    ) {
        self.activeProvider = activeProvider
        self.offlineLocalOnlyMode = offlineLocalOnlyMode
        self.routeSensitiveDataLocally = routeSensitiveDataLocally
        self.selectedModels = selectedModels
        self.ollamaBaseURL = ollamaBaseURL
        self.lmStudioBaseURL = lmStudioBaseURL
        self.customEndpointURL = customEndpointURL
        self.claudeCLIPath = claudeCLIPath
        self.requestTimeoutSeconds = requestTimeoutSeconds
    }

    public func model(for provider: LLMProviderKind) -> String {
        let configured = selectedModels[provider.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let configured, !configured.isEmpty {
            return configured
        }
        return provider.defaultModel
    }

    public mutating func setModel(_ model: String, for provider: LLMProviderKind) {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            selectedModels.removeValue(forKey: provider.rawValue)
        } else {
            selectedModels[provider.rawValue] = trimmed
        }
    }

    public func baseURLString(for provider: LLMProviderKind) -> String? {
        switch provider {
        case .ollama:
            let trimmed = ollamaBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? provider.defaultBaseURL : trimmed
        case .lmStudio:
            let trimmed = lmStudioBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? provider.defaultBaseURL : trimmed
        case .customOpenAI:
            let trimmed = customEndpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? provider.defaultBaseURL : trimmed
        case .groq, .anthropicAPI, .openAI, .gemini:
            return provider.defaultBaseURL
        case .claudeCodeCLI:
            return nil
        }
    }

    /// Resolves the effective primary provider after applying offline-only lock rules.
    public var effectiveProvider: LLMProviderKind {
        if offlineLocalOnlyMode && !activeProvider.isLocalOnDevice {
            return .ollama
        }
        return activeProvider
    }

    /// True only when `urlString` points to a local loopback host (`localhost`, `127.0.0.1`, `::1`).
    public static func isLoopbackURL(_ urlString: String) -> Bool {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.lowercased() else {
            return false
        }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]"
    }

    public static func loadPersisted(userDefaults: UserDefaults = .standard) -> AIProviderConfiguration {
        guard let data = userDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(AIProviderConfiguration.self, from: data) else {
            return .default
        }
        return decoded
    }

    public func persist(userDefaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        userDefaults.set(data, forKey: Self.storageKey)
    }
}

/// Discovered local Ollama model metadata parsed from `GET /api/tags`.
public nonisolated struct OllamaModelInfo: Identifiable, Codable, Sendable, Equatable {
    public var id: String { name }
    public let name: String
    public let sizeBytes: Int64?
    public let modifiedAt: String?
    public let parameterSize: String?
    public let quantizationLevel: String?

    public init(
        name: String,
        sizeBytes: Int64? = nil,
        modifiedAt: String? = nil,
        parameterSize: String? = nil,
        quantizationLevel: String? = nil
    ) {
        self.name = name
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
        self.parameterSize = parameterSize
        self.quantizationLevel = quantizationLevel
    }

    public var formattedSize: String {
        guard let sizeBytes, sizeBytes > 0 else { return "" }
        return ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }

    public var summaryLabel: String {
        var parts: [String] = []
        if let parameterSize, !parameterSize.isEmpty {
            parts.append(parameterSize)
        }
        if let quantizationLevel, !quantizationLevel.isEmpty {
            parts.append(quantizationLevel)
        }
        if !formattedSize.isEmpty {
            parts.append(formattedSize)
        }
        return parts.joined(separator: " • ")
    }
}

/// Observable verification state returned when testing a provider connection.
public nonisolated enum ProviderHealthStatus: Equatable, Sendable {
    case unknown
    case checking
    case ready(String)
    case warning(String)
    case unavailable(String)

    public var message: String {
        switch self {
        case .unknown:
            return "Not tested yet"
        case .checking:
            return "Checking connection..."
        case .ready(let msg), .warning(let msg), .unavailable(let msg):
            return msg
        }
    }

    public var isHealthy: Bool {
        if case .ready = self { return true }
        return false
    }
}
