//
//  ActionHandler.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 31/03/26.
//

import Foundation
import Combine

/// Structured tool execution outcome carrying connector provenance and risk metadata.
public struct ToolExecutionOutcome: Sendable {
    public let result: ToolResult
    public let connectorId: String
    public let riskLevel: ActionRiskLevel
    
    public init(result: ToolResult, connectorId: String, riskLevel: ActionRiskLevel) {
        self.result = result
        self.connectorId = connectorId
        self.riskLevel = riskLevel
    }
}

/// Central coordinator that routes user intents and agent tool dispatches to registered connectors.
public final class ActionHandler: @unchecked Sendable {
    
    public static let shared = ActionHandler()
    
    public let policyGate: SafetyPolicyGate
    public let auditLogger: AuditLogger
    private var connectors: [String: any Connector] = [:]
    private let lock = NSLock()
    
    public init(
        policyGate: SafetyPolicyGate = .shared,
        auditLogger: AuditLogger = .shared
    ) {
        self.policyGate = policyGate
        self.auditLogger = auditLogger
        registerDefaultConnectors()
    }
    
    private func registerDefaultConnectors() {
        let calendar = CalendarConnector()
        register(connector: calendar)
        
        let obsidian = ObsidianConnector()
        register(connector: obsidian)
        
        let mail = MailConnector()
        register(connector: mail)
        
        let apps = AppControlConnector()
        register(connector: apps)
        
        let tasks = TaskConnector()
        register(connector: tasks)
        
        let screen = ScreenContextConnector()
        register(connector: screen)
        
        let textInjection = TextInjectionConnector()
        register(connector: textInjection)
        
        let liveActivities = LiveActivitiesConnector()
        register(connector: liveActivities)
    }
    
    public func register(connector: any Connector) {
        lock.lock()
        defer { lock.unlock() }
        self.connectors[connector.id] = connector
    }
    
    public func connector(for id: String) -> (any Connector)? {
        lock.lock()
        defer { lock.unlock() }
        return self.connectors[id]
    }
    
    public var allConnectors: [any Connector] {
        lock.lock()
        defer { lock.unlock() }
        return Array(self.connectors.values)
    }
    
    /// Builds the deterministic OpenAI / Groq `tools` JSON array across all registered connectors.
    public func groqToolsPayload() -> [[String: Any]] {
        allConnectors
            .sorted { $0.id < $1.id }
            .flatMap { $0.tools }
            .map { $0.toGroqToolDictionary() }
    }
    
    /// Looks up the owning connector ID and risk classification for a globally registered tool name.
    public func toolMetadata(named toolName: String) -> (connectorId: String, riskLevel: ActionRiskLevel)? {
        for connector in allConnectors {
            if let toolDef = connector.tools.first(where: { $0.name == toolName }) {
                return (connector.id, toolDef.riskLevel)
            }
        }
        return nil
    }
    
    /// Executes a tool on a specific connector by ID and returns full execution metadata.
    public func executeToolWithOutcome(connectorId: String, toolName: String, arguments: [String: Any]) async throws -> ToolExecutionOutcome {
        guard let connector = connector(for: connectorId) else {
            throw ConnectorError.targetNotFound(identifier: "Connector '\(connectorId)' is not registered.")
        }
        guard let toolDef = connector.tools.first(where: { $0.name == toolName }) else {
            throw ConnectorError.targetNotFound(identifier: "Tool '\(toolName)' not found in connector '\(connectorId)'.")
        }
        return try await executeWithPolicyOutcome(connector: connector, tool: toolDef, arguments: arguments)
    }
    
    /// Executes a tool on a specific connector by ID.
    public func executeTool(connectorId: String, toolName: String, arguments: [String: Any]) async throws -> ToolResult {
        try await executeToolWithOutcome(connectorId: connectorId, toolName: toolName, arguments: arguments).result
    }
    
    /// Dispatches a tool by its global name across all registered connectors and returns full execution metadata.
    public func dispatchToolWithOutcome(named toolName: String, arguments: [String: Any]) async throws -> ToolExecutionOutcome {
        let active = allConnectors
        for connector in active {
            if let toolDef = connector.tools.first(where: { $0.name == toolName }) {
                return try await executeWithPolicyOutcome(connector: connector, tool: toolDef, arguments: arguments)
            }
        }
        throw ConnectorError.targetNotFound(identifier: "No connector provides tool '\(toolName)'")
    }
    
    /// Dispatches a tool by its global name across all registered connectors.
    public func dispatchTool(named toolName: String, arguments: [String: Any]) async throws -> ToolResult {
        try await dispatchToolWithOutcome(named: toolName, arguments: arguments).result
    }
    
    private func executeWithPolicyOutcome(
        connector: any Connector,
        tool: ToolDefinition,
        arguments: [String: Any]
    ) async throws -> ToolExecutionOutcome {
        let startTime = CFAbsoluteTimeGetCurrent()
        
        let decision = await policyGate.evaluatePolicyWithDecision(
            connector: connector,
            tool: tool,
            arguments: arguments
        )
        let effectiveArguments = decision.modifiedArguments ?? arguments
        
        guard decision.status.isApproved else {
            let duration = (CFAbsoluteTimeGetCurrent() - startTime) * 1000
            auditLogger.record(
                connectorId: connector.id,
                toolName: tool.name,
                arguments: effectiveArguments,
                riskLevel: tool.riskLevel,
                approvalStatus: decision.status,
                durationMs: duration,
                success: false,
                errorMessage: "Action rejected by user."
            )
            throw ConnectorError.destructiveActionRejectedByUser
        }
        
        do {
            let result = try await connector.execute(toolName: tool.name, arguments: effectiveArguments)
            let duration = (CFAbsoluteTimeGetCurrent() - startTime) * 1000
            auditLogger.record(
                connectorId: connector.id,
                toolName: tool.name,
                arguments: effectiveArguments,
                riskLevel: tool.riskLevel,
                approvalStatus: decision.status,
                durationMs: duration,
                success: result.success,
                errorMessage: result.error
            )
            return ToolExecutionOutcome(result: result, connectorId: connector.id, riskLevel: tool.riskLevel)
        } catch {
            let duration = (CFAbsoluteTimeGetCurrent() - startTime) * 1000
            auditLogger.record(
                connectorId: connector.id,
                toolName: tool.name,
                arguments: effectiveArguments,
                riskLevel: tool.riskLevel,
                approvalStatus: decision.status,
                durationMs: duration,
                success: false,
                errorMessage: error.localizedDescription
            )
            throw error
        }
    }
    
    // MARK: - Voice & AI Intent Dispatch Bridge
    
    @discardableResult
    public static func handle(response: AIResponse, handler: ActionHandler = .shared) async throws -> ToolResult? {
        switch response.intent {
        case "send_email":
            let recipient = response.recipient ?? "user@example.com"
            let subject = response.subject ?? response.title ?? "Message from OmniDesk"
            let body = response.body ?? response.title ?? ""
            return try await handler.dispatchTool(
                named: "mail_send_message",
                arguments: [
                    "recipient": recipient,
                    "subject": subject,
                    "body": body
                ]
            )
            
        case "create_email_draft":
            let recipient = response.recipient ?? "user@example.com"
            let subject = response.subject ?? response.title ?? "Draft"
            let body = response.body ?? ""
            return try await handler.dispatchTool(
                named: "mail_create_draft",
                arguments: [
                    "recipient": recipient,
                    "subject": subject,
                    "body": body
                ]
            )
            
        case "search_email":
            let query = response.subject ?? response.recipient ?? response.title ?? ""
            return try await handler.dispatchTool(
                named: "mail_search_messages",
                arguments: ["query": query]
            )
            
        case "close_app", "terminate_app":
            var app = response.appName ?? ""
            if app.isEmpty, let title = response.title {
                let lower = title.lowercased()
                if lower.hasPrefix("quit ") {
                    app = String(title.dropFirst(5))
                } else if lower.hasPrefix("close ") {
                    app = String(title.dropFirst(6))
                } else if lower.hasPrefix("terminate ") {
                    app = String(title.dropFirst(10))
                } else {
                    app = title
                }
            }
            app = AppControlConnector.sanitizeAppName(app)
            return try await handler.dispatchTool(
                named: "apps_terminate",
                arguments: ["app_name": app]
            )
            
        case "launch_app":
            var app = response.appName ?? ""
            if app.isEmpty, let title = response.title {
                let lower = title.lowercased()
                if lower.hasPrefix("open ") {
                    app = String(title.dropFirst(5))
                } else if lower.hasPrefix("launch ") {
                    app = String(title.dropFirst(7))
                } else {
                    app = title
                }
            }
            app = AppControlConnector.sanitizeAppName(app)
            return try await handler.dispatchTool(
                named: "apps_launch_or_focus",
                arguments: ["app_name": app]
            )
            
        case "search_notes":
            let query = response.title ?? ""
            return try await handler.dispatchTool(
                named: "obsidian_search_notes",
                arguments: ["query": query]
            )
            
        case "create_calendar_event":
            let title = response.title ?? "New Event"
            var args: [String: Any] = ["title": title]
            if let date = response.date {
                let time = response.time ?? "09:00"
                args["start_time"] = "\(date)T\(time):00"
            }
            return try await handler.dispatchTool(
                named: "calendar_create_event",
                arguments: args
            )
            
        case "create_note":
            let title = response.title ?? "Note"
            let body = response.body ?? response.title ?? ""
            return try await handler.dispatchTool(
                named: "obsidian_create_note",
                arguments: [
                    "path": "\(title).md",
                    "content": body
                ]
            )
            
        case "create_task":
            return ToolResult.success(message: "Stored as task: \(response.title ?? "")")
            
        default:
            print("Unhandled intent:", response.intent)
            return nil
        }
    }
}
