//
//  SafetyPolicyGate.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 30/10/26.
//

import Foundation
import Combine
import SwiftUI

/// Holds state for an action awaiting user approval.
public struct PendingConfirmationRequest: Identifiable {
    public let id: UUID
    public let connectorId: String
    public let toolName: String
    public var arguments: [String: Any]
    public let riskLevel: ActionRiskLevel
    public let descriptionText: String
    public let timestamp: Date
    public let allowsSessionWhitelist: Bool
    public var timeoutRemaining: Int
    public let timeoutTotal: Int
    fileprivate let continuation: CheckedContinuation<ApprovalDecisionResult, Never>
    
    public init(
        id: UUID = UUID(),
        connectorId: String,
        toolName: String,
        arguments: [String: Any],
        riskLevel: ActionRiskLevel,
        descriptionText: String,
        timestamp: Date = Date(),
        allowsSessionWhitelist: Bool = false,
        timeoutTotal: Int = 60,
        continuation: CheckedContinuation<ApprovalDecisionResult, Never>
    ) {
        self.id = id
        self.connectorId = connectorId
        self.toolName = toolName
        self.arguments = arguments
        self.riskLevel = riskLevel
        self.descriptionText = descriptionText
        self.timestamp = timestamp
        self.allowsSessionWhitelist = allowsSessionWhitelist
        self.timeoutTotal = timeoutTotal
        self.timeoutRemaining = timeoutTotal
        self.continuation = continuation
    }
}

/// The result returned from the SafetyPolicyGate approval decision.
public struct ApprovalDecisionResult: Sendable {
    public let status: ActionApprovalStatus
    public let modifiedArguments: [String: Any]?
    
    public init(status: ActionApprovalStatus, modifiedArguments: [String: Any]? = nil) {
        self.status = status
        self.modifiedArguments = modifiedArguments
    }
}

/// Central Zero-Trust Policy Gate that halts execution and prompts the user
/// before any destructive, outbound, or high-risk tool action is performed.
@MainActor
public final class SafetyPolicyGate: ObservableObject {
    
    public static let shared = SafetyPolicyGate(isShared: true)
    public static let autoApproveCursorDictationKey = "omni_auto_approve_dictation"
    public static let autoApproveLiveActivityToolsKey = "omni_auto_approve_live_activity_tools"
    
    @Published public var activeRequest: PendingConfirmationRequest? = nil
    @Published public private(set) var sessionWhitelist: Set<String> = []
    
    public var autoApproveReversibleActions: Bool = false
    /// Allows low-impact local OmniDesk task creation and completion tools without modal confirmation.
    /// Destructive task clearing (`tasks_clear_all`) is never covered and always requires confirmation.
    public var autoApproveLowImpactTaskTools: Bool = true
    /// Allows fast cursor dictation insertion (`text_insert_at_cursor`) without modal confirmation.
    /// Inline selection replacement (`text_replace_selection`) is never covered and always requires confirmation unless session-whitelisted.
    @Published public var autoApproveCursorDictation: Bool {
        didSet {
            if isSharedInstance {
                UserDefaults.standard.set(autoApproveCursorDictation, forKey: Self.autoApproveCursorDictationKey)
            }
        }
    }
    /// Allows local notch live activity focus timers and media playback controls without modal confirmation.
    @Published public var autoApproveLiveActivityTools: Bool {
        didSet {
            if isSharedInstance {
                UserDefaults.standard.set(autoApproveLiveActivityTools, forKey: Self.autoApproveLiveActivityToolsKey)
            }
        }
    }
    public var defaultTimeoutSeconds: Int = 60
    public var onConfirmationPromptRequested: ((PendingConfirmationRequest) -> Void)?
    
    private static let lowImpactTaskToolKeys: Set<String> = [
        "com.omnidesk.tasks:tasks_create",
        "com.omnidesk.tasks:tasks_complete"
    ]
    private static let cursorDictationToolKey = "com.omnidesk.text:text_insert_at_cursor"
    private static let liveActivityToolKeys: Set<String> = [
        "com.omnidesk.live_activities:live_activity_timer_start",
        "com.omnidesk.live_activities:live_activity_timer_control",
        "com.omnidesk.live_activities:live_activity_media_control"
    ]
    
    private let isSharedInstance: Bool
    private var countdownTimer: Timer?
    private var requestQueue: [() -> Void] = []
    
    public convenience init(
        autoApproveCursorDictation: Bool? = nil,
        autoApproveLiveActivityTools: Bool? = nil
    ) {
        self.init(
            isShared: false,
            autoApproveCursorDictation: autoApproveCursorDictation,
            autoApproveLiveActivityTools: autoApproveLiveActivityTools
        )
    }
    
    private init(
        isShared: Bool,
        autoApproveCursorDictation: Bool? = nil,
        autoApproveLiveActivityTools: Bool? = nil
    ) {
        self.isSharedInstance = isShared
        if let autoApproveCursorDictation {
            self.autoApproveCursorDictation = autoApproveCursorDictation
        } else if let persisted = UserDefaults.standard.object(forKey: Self.autoApproveCursorDictationKey) as? Bool {
            self.autoApproveCursorDictation = persisted
        } else {
            self.autoApproveCursorDictation = true
        }
        
        if let autoApproveLiveActivityTools {
            self.autoApproveLiveActivityTools = autoApproveLiveActivityTools
        } else if let persisted = UserDefaults.standard.object(forKey: Self.autoApproveLiveActivityToolsKey) as? Bool {
            self.autoApproveLiveActivityTools = persisted
        } else {
            self.autoApproveLiveActivityTools = true
        }
    }
    
    /// Evaluates action risk and returns both approval status and any user-edited arguments.
    public func evaluatePolicyWithDecision(
        connector: any Connector,
        tool: ToolDefinition,
        arguments: [String: Any]
    ) async -> ApprovalDecisionResult {
        let key = "\(connector.id):\(tool.name)"
        
        switch tool.riskLevel {
        case .safeReadOnly:
            return ApprovalDecisionResult(status: .autoApproved)
            
        case .reversibleWrite:
            if autoApproveLowImpactTaskTools && Self.lowImpactTaskToolKeys.contains(key) {
                return ApprovalDecisionResult(status: .autoApproved)
            }
            if autoApproveCursorDictation && key == Self.cursorDictationToolKey {
                return ApprovalDecisionResult(status: .autoApproved)
            }
            if autoApproveLiveActivityTools && Self.liveActivityToolKeys.contains(key) {
                return ApprovalDecisionResult(status: .autoApproved)
            }
            if autoApproveReversibleActions || sessionWhitelist.contains(key) {
                return ApprovalDecisionResult(status: .sessionWhitelisted)
            }
            return await promptUserConfirmation(connector: connector, tool: tool, arguments: arguments)
            
        case .destructiveOrOutbound:
            // Mandatory confirmation gate (session whitelist strictly forbidden)
            return await promptUserConfirmation(connector: connector, tool: tool, arguments: arguments)
        }
    }
    
    /// Evaluates action risk and prompts the user if required.
    public func evaluatePolicy(
        connector: any Connector,
        tool: ToolDefinition,
        arguments: [String: Any]
    ) async -> ActionApprovalStatus {
        await evaluatePolicyWithDecision(connector: connector, tool: tool, arguments: arguments).status
    }
    
    /// Presents a modal confirmation dialog to the user and awaits their decision.
    private func promptUserConfirmation(
        connector: any Connector,
        tool: ToolDefinition,
        arguments: [String: Any]
    ) async -> ApprovalDecisionResult {
        let description = Self.formatActionDescription(tool: tool, arguments: arguments)
        let allowsSession = (tool.riskLevel == .reversibleWrite)
        
        // Cancel any existing pending confirmation to guarantee continuations never hang
        if let existing = self.activeRequest {
            stopTimer()
            self.activeRequest = nil
            existing.continuation.resume(returning: ApprovalDecisionResult(status: .userRejected))
        }
        
        let result = await withCheckedContinuation { continuation in
            let request = PendingConfirmationRequest(
                connectorId: connector.id,
                toolName: tool.name,
                arguments: arguments,
                riskLevel: tool.riskLevel,
                descriptionText: description,
                allowsSessionWhitelist: allowsSession,
                timeoutTotal: defaultTimeoutSeconds,
                continuation: continuation
            )
            self.activeRequest = request
            self.startTimer()
            self.onConfirmationPromptRequested?(request)
        }
        
        stopTimer()
        self.activeRequest = nil
        return result
    }
    
    // MARK: - Timer & Timeout
    
    private func startTimer() {
        stopTimer()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                guard var req = self.activeRequest else {
                    self.stopTimer()
                    return
                }
                if req.timeoutRemaining > 1 {
                    req.timeoutRemaining -= 1
                    self.activeRequest = req
                } else {
                    self.rejectActiveRequest(timedOut: true)
                }
            }
        }
    }
    
    private func stopTimer() {
        countdownTimer?.invalidate()
        countdownTimer = nil
    }
    
    // MARK: - Decision Handlers
    
    /// Resolves the active request with either approval or rejection.
    public func resolveActiveRequest(approved: Bool) {
        if approved {
            approveActiveRequest()
        } else {
            rejectActiveRequest(timedOut: false)
        }
    }
    
    /// Resolves the active request with modified arguments.
    public func resolveActiveRequestWithEdit(newArguments: [String: Any]) {
        guard let req = activeRequest else { return }
        stopTimer()
        activeRequest = nil
        req.continuation.resume(returning: ApprovalDecisionResult(status: .editedAndApproved, modifiedArguments: newArguments))
    }
    
    /// Called when the user clicks 'Authorize Action' in the confirmation modal.
    public func approveActiveRequest() {
        guard let req = activeRequest else { return }
        stopTimer()
        activeRequest = nil
        req.continuation.resume(returning: ApprovalDecisionResult(status: .userApproved))
    }
    
    /// Authorizes the action and caches approval for this tool for the remainder of the session.
    public func allowForSession() {
        guard let req = activeRequest else { return }
        if req.allowsSessionWhitelist {
            sessionWhitelist.insert("\(req.connectorId):\(req.toolName)")
            stopTimer()
            activeRequest = nil
            req.continuation.resume(returning: ApprovalDecisionResult(status: .sessionWhitelisted))
        } else {
            // Outbound or destructive actions cannot be session-whitelisted; standard approval only
            approveActiveRequest()
        }
    }
    
    /// Clears the ephemeral session approval cache.
    public func clearSessionWhitelist() {
        sessionWhitelist.removeAll()
    }
    
    /// Called when the user clicks 'Cancel' or the countdown timer expires.
    public func rejectActiveRequest(timedOut: Bool = false) {
        guard let req = activeRequest else { return }
        stopTimer()
        activeRequest = nil
        let status: ActionApprovalStatus = timedOut ? .timedOut : .userRejected
        req.continuation.resume(returning: ApprovalDecisionResult(status: status))
    }
    
    /// Aborts all active requests on application shutdown.
    public func abortAllPendingRequests() {
        stopTimer()
        if let req = activeRequest {
            activeRequest = nil
            req.continuation.resume(returning: ApprovalDecisionResult(status: .userRejected))
        }
    }
    
    public static func formatActionDescription(tool: ToolDefinition, arguments: [String: Any]) -> String {
        switch tool.name {
        case "mail_send_message":
            let to = arguments["recipient"] as? String ?? "unknown"
            let subject = arguments["subject"] as? String ?? ""
            return "Send outbound email to '\(to)' with subject '\(subject)'."
            
        case "apps_terminate":
            let app = arguments["app_name"] as? String ?? "target application"
            return "Terminate and close '\(app)'."
            
        case "apps_perform_ui_action":
            let app = arguments["app_name"] as? String ?? "target application"
            let control = arguments["element_title"] as? String ?? "control"
            return "Perform synthetic click on '\(control)' inside '\(app)'."
            
        case "tasks_clear_all":
            let completedOnly = arguments["completed_only"] as? Bool ?? false
            return completedOnly
                ? "Clear all completed tasks from OmniDesk."
                : "Delete all tasks from OmniDesk."
            
        case "text_insert_at_cursor":
            let rawApp = (arguments["app_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let app = (rawApp?.isEmpty == false ? rawApp : nil) ?? "active app"
            let rawText = (arguments["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let preview = rawText.count > 120 ? String(rawText.prefix(120)) + "..." : rawText
            return "Insert text into '\(app)': \"\(preview)\""
            
        case "text_replace_selection":
            let rawApp = (arguments["app_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let app = (rawApp?.isEmpty == false ? rawApp : nil) ?? "active app"
            let rawText = (arguments["new_text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let preview = rawText.count > 120 ? String(rawText.prefix(120)) + "..." : rawText
            return "Replace selected text in '\(app)' with: \"\(preview)\""
            
        case "live_activity_status":
            return "Inspect active notch live activities (timer, media playback, and upcoming meeting)."
            
        case "live_activity_timer_start":
            let rawLabel = (arguments["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = (rawLabel?.isEmpty == false ? rawLabel : nil) ?? "Focus"
            if let secs = arguments["duration_seconds"] as? Int {
                return "Start '\(label)' focus timer for \(secs)s."
            }
            if let mins = (arguments["duration_minutes"] as? Double) ?? (arguments["duration_minutes"] as? Int).map(Double.init) {
                let minsText = mins.rounded() == mins ? "\(Int(mins))m" : String(format: "%.1fm", mins)
                return "Start '\(label)' focus timer for \(minsText)."
            }
            return "Start '\(label)' focus timer."
            
        case "live_activity_timer_control":
            let action = (arguments["action"] as? String ?? "update").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if action == "add_minutes",
               let mins = (arguments["minutes"] as? Double) ?? (arguments["minutes"] as? Int).map(Double.init) {
                let minsText = mins.rounded() == mins ? "\(Int(mins))" : String(format: "%.1f", mins)
                return "Add \(minsText) minute(s) to the active focus timer."
            }
            return "Control active focus timer: \(action)."
            
        case "live_activity_media_control":
            let action = (arguments["action"] as? String ?? "play_pause").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let readable: String
            switch action {
            case "play_pause": readable = "Play / Pause"
            case "play": readable = "Play"
            case "pause": readable = "Pause"
            case "next": readable = "Next Track"
            case "previous": readable = "Previous Track"
            case "sync_metadata": readable = "Sync Now Playing Metadata"
            default: readable = action
            }
            return "Control media playback: \(readable)."
            
        default:
            return "Execute \(tool.name): \(tool.description)"
        }
    }
}
