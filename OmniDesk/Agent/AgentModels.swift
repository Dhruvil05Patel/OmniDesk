//
//  AgentModels.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 13/12/26.
//

import Foundation

/// Role of a message inside the multi-turn agent conversation history.
public nonisolated enum AgentMessageRole: String, Codable, Sendable, Equatable {
    case system
    case user
    case assistant
    case tool
}

/// Structured tool invocation emitted by an assistant turn.
public nonisolated struct AgentToolCall: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let arguments: [String: AnyCodableValue]
    public let rawArgumentsJSON: String?
    public let argumentParseError: String?
    
    public init(
        id: String = UUID().uuidString,
        name: String,
        arguments: [String: AnyCodableValue] = [:],
        rawArgumentsJSON: String? = nil,
        argumentParseError: String? = nil
    ) {
        self.id = id
        self.name = name
        self.arguments = arguments
        self.rawArgumentsJSON = rawArgumentsJSON
        self.argumentParseError = argumentParseError
    }
    
    /// Convenience initializer accepting Foundation `[String: Any]` dictionaries.
    public init(
        id: String = UUID().uuidString,
        name: String,
        foundationArguments: [String: Any],
        rawArgumentsJSON: String? = nil,
        argumentParseError: String? = nil
    ) {
        self.id = id
        self.name = name
        self.arguments = foundationArguments.mapValues { AnyCodableValue($0) }
        self.rawArgumentsJSON = rawArgumentsJSON
        self.argumentParseError = argumentParseError
    }
    
    /// Unwraps `AnyCodableValue` arguments to Foundation `[String: Any]` for connector dispatch.
    public var foundationArguments: [String: Any] {
        arguments.mapValues { $0.foundationValue }
    }
}

/// Single turn message exchanged between the orchestrator and the LLM transport.
public nonisolated struct AgentMessage: Codable, Sendable, Equatable {
    public let role: AgentMessageRole
    public let content: String?
    public let toolCalls: [AgentToolCall]?
    public let toolCallId: String?
    public let name: String?
    
    public init(
        role: AgentMessageRole,
        content: String? = nil,
        toolCalls: [AgentToolCall]? = nil,
        toolCallId: String? = nil,
        name: String? = nil
    ) {
        self.role = role
        self.content = content
        self.toolCalls = toolCalls
        self.toolCallId = toolCallId
        self.name = name
    }
    
    public static func system(_ content: String) -> AgentMessage {
        AgentMessage(role: .system, content: content)
    }
    
    public static func user(_ content: String) -> AgentMessage {
        AgentMessage(role: .user, content: content)
    }
    
    public static func assistant(_ content: String?, toolCalls: [AgentToolCall]? = nil) -> AgentMessage {
        AgentMessage(role: .assistant, content: content, toolCalls: toolCalls)
    }
    
    public static func tool(toolCallId: String, name: String, content: String) -> AgentMessage {
        AgentMessage(role: .tool, content: content, toolCallId: toolCallId, name: name)
    }
}

/// Observable execution step recorded for UI trace chips and diagnostics.
public nonisolated struct AgentToolTraceStep: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let toolName: String
    public let connectorId: String
    public let riskLevel: ActionRiskLevel
    public let success: Bool
    public let summary: String
    public let durationMs: Double
    
    public init(
        id: UUID = UUID(),
        toolName: String,
        connectorId: String,
        riskLevel: ActionRiskLevel,
        success: Bool,
        summary: String,
        durationMs: Double
    ) {
        self.id = id
        self.toolName = toolName
        self.connectorId = connectorId
        self.riskLevel = riskLevel
        self.success = success
        self.summary = summary
        self.durationMs = durationMs
    }
}

/// Final outcome returned by `AgentOrchestrator.execute(userInput:)`.
public nonisolated struct AgentExecutionResult: Sendable, Equatable {
    public let reply: String
    public let toolTrace: [AgentToolTraceStep]
    public let usedFallbackClassifier: Bool
    public let didModifyTasks: Bool
    
    public init(
        reply: String,
        toolTrace: [AgentToolTraceStep] = [],
        usedFallbackClassifier: Bool = false,
        didModifyTasks: Bool = false
    ) {
        self.reply = reply
        self.toolTrace = toolTrace
        self.usedFallbackClassifier = usedFallbackClassifier
        self.didModifyTasks = didModifyTasks
    }
}

/// Normalized response produced by a single LLM tool-calling completion turn.
public nonisolated struct AgentTurnResponse: Sendable, Equatable {
    public let content: String?
    public let toolCalls: [AgentToolCall]
    public let modelUsed: String
    public let finishReason: String?
    
    public init(
        content: String? = nil,
        toolCalls: [AgentToolCall] = [],
        modelUsed: String = "mock",
        finishReason: String? = nil
    ) {
        self.content = content
        self.toolCalls = toolCalls
        self.modelUsed = modelUsed
        self.finishReason = finishReason
    }
}

/// Typed errors thrown by `LLMToolTransportProtocol` implementations.
public nonisolated enum AgentTransportError: LocalizedError, Sendable, Equatable {
    case missingAPIKey
    case invalidURL
    case httpError(statusCode: Int, body: String)
    case invalidResponse(String)
    case providerSpecific(provider: String, reason: String)
    case offlineLocalServerUnavailable(String)
    case cliUnavailable(String)
    
    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "GROQ_API_KEY is missing."
        case .invalidURL:
            return "Invalid AI provider endpoint URL."
        case .httpError(let statusCode, let body):
            return "Provider HTTP \(statusCode): \(body)"
        case .invalidResponse(let reason):
            return "Invalid AI response: \(reason)"
        case .providerSpecific(let provider, let reason):
            return "\(provider): \(reason)"
        case .offlineLocalServerUnavailable(let reason):
            return reason
        case .cliUnavailable(let reason):
            return reason
        }
    }
}

/// Abstraction over OpenAI/Groq-compatible multi-turn tool-calling HTTP transports for testing isolation.
public protocol LLMToolTransportProtocol: Sendable {
    func completeTurn(
        messages: [AgentMessage],
        tools: [[String: Any]]
    ) async throws -> AgentTurnResponse
}
