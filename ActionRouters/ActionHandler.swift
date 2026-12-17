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
        
        let systemControls = SystemControlConnector()
        register(connector: systemControls)
        
        let windowManagement = WindowManagementConnector(
            gapProvider: {
                if let stored = UserDefaults.standard.object(forKey: MainViewModel.windowTilingGapDefaultsKey) as? Double {
                    return CGFloat(min(max(stored, 0), 24))
                }
                if let storedInt = UserDefaults.standard.object(forKey: MainViewModel.windowTilingGapDefaultsKey) as? Int {
                    return CGFloat(min(max(Double(storedInt), 0), 24))
                }
                return 8
            }
        )
        register(connector: windowManagement)
        
        let clipboard = ClipboardConnector()
        register(connector: clipboard)
        
        let shelf = NotchShelfConnector()
        register(connector: shelf)
        
        let shortcuts = ShortcutsConnector(
            defaultTimeoutProvider: {
                if let stored = UserDefaults.standard.object(forKey: MainViewModel.shortcutExecutionTimeoutSecondsDefaultsKey) as? Double {
                    return min(max(stored, 5), 60)
                }
                if let storedInt = UserDefaults.standard.object(forKey: MainViewModel.shortcutExecutionTimeoutSecondsDefaultsKey) as? Int {
                    return min(max(Double(storedInt), 5), 60)
                }
                return 25
            }
        )
        register(connector: shortcuts)
        
        let finderFiles = FinderFileConnector(
            includeHiddenProvider: {
                UserDefaults.standard.bool(forKey: MainViewModel.finderIncludeHiddenFilesDefaultsKey)
            }
        )
        register(connector: finderFiles)
        register(connector: MeetingNotesConnector())
        register(connector: GmailConnector())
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
    
    /// Builds a prompt-scoped, token-compacted Groq `tools` JSON array so multi-step loops fit cleanly within ITPM quotas.
    public func groqToolsPayload(
        forPrompt prompt: String,
        conversationTexts: [String] = [],
        priorToolNames: [String] = [],
        includeScreenTools: Bool = false
    ) -> [[String: Any]] {
        let selectedIds = Self.selectRelevantConnectorIds(
            prompt: prompt,
            conversationTexts: conversationTexts,
            priorToolNames: priorToolNames,
            includeScreenTools: includeScreenTools,
            registeredConnectors: allConnectors
        )
        return allConnectors
            .filter { selectedIds.contains($0.id) }
            .sorted { $0.id < $1.id }
            .flatMap { $0.tools }
            .map { $0.toGroqToolDictionary(compact: true) }
    }
    
    private static let builtInDomainKeywords: [(connectorId: String, keywords: [String])] = [
        ("com.omnidesk.calendar", [
            "calendar", "schedule", "event", "events", "meeting", "meetings", "appointment",
            "free slot", "free time", "busy", "availability", "available", "reminder", "reminders",
            "reschedule", "today", "tomorrow", "tonight", "yesterday", "next week",
            "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
            "o'clock", "afternoon", "morning", "evening"
        ]),
        ("com.omnidesk.mail", [
            "email", "e-mail", "mail", "inbox", "unread", "draft", "reply", "forward",
            "subject", "recipient", "send message", "send a message", "gmail", "@"
        ]),
        ("com.omnidesk.obsidian", [
            "obsidian", "vault", "note", "notes", "markdown", "daily note", "journal",
            "knowledge base", "backlink"
        ]),
        ("com.omnidesk.apps", [
            "open ", "launch ", "quit ", "close ", "terminate", "kill ", "app ", "apps",
            "application", "window", "safari", "chrome", "slack", "finder", "terminal",
            "xcode", "switch to", "focus on", "click ", "press ", "button",
            "accessibility", "running app"
        ]),
        ("com.omnidesk.screen", [
            "screen", "ocr", "on my screen", "active window", "this page", "this window",
            "this code", "this error", "what's open", "what is open", "selected text",
            "selection", "highlighted", "active tab", "current tab", "url", "browser",
            "frontmost", "look at this", "summarize this", "read this", "explain this"
        ]),
        ("com.omnidesk.text", [
            "dictate", "dictation", "insert text", "type ", "paste", "replace text",
            "selected text", "rewrite", "rephrase", "proofread", "fix grammar", "polish"
        ]),
        ("com.omnidesk.live_activities", [
            "timer", "pomodoro", "countdown", "stopwatch", "focus timer", "focus session",
            "start a focus", "focus for ", "music", "song", "track", "now playing", "playing",
            "spotify", "apple music", "pause ", "resume ", "skip ", "next track", "previous track",
            "mute", "unmute", "live activity", "notch"
        ]),
        ("com.omnidesk.system", [
            "dark mode", "light mode", "appearance", "theme", "volume", "mute", "unmute",
            "loud", "quieter", "speaker", "speakers", "airpods", "headphone", "audio output",
            "sound output", "brightness", "brighten", "increase brightness", "decrease brightness",
            "dim screen", "dim the screen", "dim display", "brighter", "wi-fi", "wifi", "bluetooth",
            "do not disturb", "dnd", "focus mode", "toggle focus", "turn on focus", "turn off focus",
            "lock screen", "lock the screen", "lock my screen", "lock my mac",
            "sleep display", "sleep the display", "display to sleep", "sleep the screen",
            "sleep mac", "sleep my mac", "mac to sleep", "system status"
        ]),
        ("com.omnidesk.windows", [
            "tile", "snap", "window", "windows", "left half", "right half", "top half",
            "bottom half", "top left", "top right", "bottom left", "bottom right", "quarter",
            "two thirds", "one third", "maximize", "fill screen", "center window",
            "next display", "previous display", "other display", "other monitor", "second monitor",
            "second screen", "move window", "resize", "split screen", "restore window",
            "restore position", "undo window", "undo tile"
        ]),
        ("com.omnidesk.clipboard", [
            "clipboard", "copied", "copy history", "paste history", "pasteboard",
            "recent copy", "last copied", "copied earlier", "pinned clip", "snippet",
            "summarize clipboard", "format json", "clean clipboard"
        ]),
        ("com.omnidesk.shelf", [
            "shelf", "notch shelf", "drop shelf", "staged file", "staged files",
            "dragged file", "file shelf", "stage file", "reveal in finder", "clear shelf"
        ]),
        ("com.omnidesk.shortcuts", [
            "shortcut", "shortcuts", "run shortcut", "list shortcuts", "my shortcuts",
            "apple shortcut", "workflow", "automation", "macro"
        ]),
        ("com.omnidesk.files", [
            "downloads", "desktop", "documents", "finder", "folder", "folders",
            "organize", "clean up downloads", "tidy", "largest file", "old files",
            "stale files", "disk usage", "rename", "move file", "trash", "spotlight",
            "mdfind", "pdf", "screenshots"
        ]),
        ("com.omnidesk.meetings", [
            "meeting", "meetings", "record meeting", "recording", "transcript",
            "transcribe", "meeting notes", "minutes", "action items", "summarize meeting",
            "call audio", "zoom", "google meet", "slack huddle"
        ]),
        ("com.omnidesk.gmail", [
            "gmail", "google mail", "email", "e-mail", "mail", "inbox",
            "unread", "draft", "reply", "send email", "compose"
        ])
    ]
    
    private static let builtInToolPrefixes: [(prefix: String, connectorId: String)] = [
        ("tasks_", "com.omnidesk.tasks"),
        ("calendar_", "com.omnidesk.calendar"),
        ("mail_", "com.omnidesk.mail"),
        ("obsidian_", "com.omnidesk.obsidian"),
        ("apps_", "com.omnidesk.apps"),
        ("ax_", "com.omnidesk.apps"),
        ("screen_", "com.omnidesk.screen"),
        ("text_", "com.omnidesk.text"),
        ("live_activity_", "com.omnidesk.live_activities"),
        ("system_", "com.omnidesk.system"),
        ("window_", "com.omnidesk.windows"),
        ("clipboard_", "com.omnidesk.clipboard"),
        ("shelf_", "com.omnidesk.shelf"),
        ("shortcuts_", "com.omnidesk.shortcuts"),
        ("finder_", "com.omnidesk.files"),
        ("meeting_", "com.omnidesk.meetings"),
        ("gmail_", "com.omnidesk.gmail")
    ]
    
    /// Selects relevant built-in connectors (plus any custom/test connectors) using prompt and recent session signals.
    public static func selectRelevantConnectorIds(
        prompt: String,
        conversationTexts: [String] = [],
        priorToolNames: [String] = [],
        includeScreenTools: Bool = false,
        registeredConnectors: [any Connector]
    ) -> Set<String> {
        let knownIds = Set(builtInDomainKeywords.map(\.connectorId) + ["com.omnidesk.tasks"])
        var selected = Set<String>()
        
        // Always include custom/non-built-in connectors and lightweight core Tasks connector
        for connector in registeredConnectors {
            if !knownIds.contains(connector.id) || connector.id == "com.omnidesk.tasks" {
                selected.insert(connector.id)
            }
        }
        
        let corpus = ([prompt] + conversationTexts.suffix(6))
            .joined(separator: " \n ")
            .lowercased()
        
        var matchedDomain = false
        for entry in builtInDomainKeywords {
            if entry.keywords.contains(where: { corpus.contains($0) }) {
                selected.insert(entry.connectorId)
                matchedDomain = true
            }
        }
        
        // Match clock times ("9 am", "12:30pm", "4 PM") cleanly without false-matching "I am ..."
        if corpus.range(of: #"\b\d{1,2}(?::\d{2})?\s?(?:am|pm)\b"#, options: .regularExpression) != nil {
            selected.insert("com.omnidesk.calendar")
            matchedDomain = true
        }
        
        // Match focus durations ("start a 15 minute focus") cleanly
        if corpus.contains("focus"),
           corpus.range(of: #"\b\d+\s?(?:m|min|mins|minute|minutes|sec|secs|second|seconds)\b"#, options: .regularExpression) != nil {
            selected.insert("com.omnidesk.live_activities")
            matchedDomain = true
        }
        
        // Match standalone "file" / "files" cleanly without false-matching words like "profile"
        if corpus.range(of: #"\bfiles?\b"#, options: .regularExpression) != nil {
            selected.insert("com.omnidesk.files")
            matchedDomain = true
        }
        
        if includeScreenTools {
            selected.insert("com.omnidesk.screen")
            matchedDomain = true
        }
        
        for toolName in priorToolNames {
            let lowerTool = toolName.lowercased()
            if let match = builtInToolPrefixes.first(where: { lowerTool.hasPrefix($0.prefix) }) {
                selected.insert(match.connectorId)
                matchedDomain = true
            }
        }
        
        // Keep Calendar available on completely open-ended greetings/questions
        if !matchedDomain {
            selected.insert("com.omnidesk.calendar")
        }
        
        return selected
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
