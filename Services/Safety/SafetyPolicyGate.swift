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
    public static let autoApproveSystemAndWindowControlsKey = "omni_auto_approve_system_window_controls"
    public static let autoApproveClipboardAndShelfKey = "omni_auto_approve_clipboard_shelf"
    public static let autoApproveSafeFileRevealKey = "omni_auto_approve_file_reveal"
    public static let autoApproveMeetingToolsKey = "omni_auto_approve_meeting_tools"
    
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
    /// Allows reversible window tiling (`window_arrange`) and safe appearance/audio/brightness controls without modal confirmation.
    /// High-impact power and connectivity actions (`system_power_and_connectivity`) are never covered and always require confirmation.
    @Published public var autoApproveSystemAndWindowControls: Bool {
        didSet {
            if isSharedInstance {
                UserDefaults.standard.set(autoApproveSystemAndWindowControls, forKey: Self.autoApproveSystemAndWindowControlsKey)
            }
        }
    }
    /// Allows reversible clipboard history actions (`clipboard_manage`) and notch shelf actions (`shelf_manage`) without modal confirmation.
    @Published public var autoApproveClipboardAndShelf: Bool {
        didSet {
            if isSharedInstance {
                UserDefaults.standard.set(autoApproveClipboardAndShelf, forKey: Self.autoApproveClipboardAndShelfKey)
            }
        }
    }
    /// Allows safe non-mutating Finder reveals (`finder_organize_or_move` with action `'reveal_in_finder'`) without modal confirmation.
    /// Organization, moves, batch renames, and folder creation remain gated unless session-whitelisted.
    @Published public var autoApproveSafeFileReveal: Bool {
        didSet {
            if isSharedInstance {
                UserDefaults.standard.set(autoApproveSafeFileReveal, forKey: Self.autoApproveSafeFileRevealKey)
            }
        }
    }
    /// Allows voice/AI-triggered meeting capture (`meeting_start_recording` / `meeting_stop_and_summarize`) without modal confirmation.
    /// Defaults to `false` so ambient voice/AI invocations always require explicit confirmation unless opted in.
    @Published public var autoApproveMeetingTools: Bool {
        didSet {
            if isSharedInstance {
                UserDefaults.standard.set(autoApproveMeetingTools, forKey: Self.autoApproveMeetingToolsKey)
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
    private static let systemAndWindowAutoApproveToolKeys: Set<String> = [
        "com.omnidesk.windows:window_arrange",
        "com.omnidesk.system:system_set_appearance",
        "com.omnidesk.system:system_audio_control",
        "com.omnidesk.system:system_display_brightness"
    ]
    private static let autoApprovableClipboardActions: Set<String> = [
        "copy_item",
        "pin",
        "unpin",
        "transform"
    ]
    private static let autoApprovableShelfActions: Set<String> = [
        "add_paths",
        "reveal_in_finder",
        "remove_item"
    ]
    private static let meetingToolKeys: Set<String> = [
        "com.omnidesk.meetings:meeting_start_recording",
        "com.omnidesk.meetings:meeting_stop_and_summarize"
    ]
    
    private static func isAutoApprovableClipboardOrShelfAction(
        connectorId: String,
        toolName: String,
        arguments: [String: Any]
    ) -> Bool {
        let action = (arguments["action"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        
        if connectorId == "com.omnidesk.clipboard" && toolName == "clipboard_manage" {
            return autoApprovableClipboardActions.contains(action)
        }
        if connectorId == "com.omnidesk.shelf" && toolName == "shelf_manage" {
            return autoApprovableShelfActions.contains(action)
        }
        return false
    }
    
    private static func isAutoApprovableFinderReveal(
        connectorId: String,
        toolName: String,
        arguments: [String: Any]
    ) -> Bool {
        guard connectorId == "com.omnidesk.files" && toolName == "finder_organize_or_move" else {
            return false
        }
        let action = (arguments["action"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        return action == "reveal_in_finder"
    }
    
    private let isSharedInstance: Bool
    private var countdownTimer: Timer?
    private var requestQueue: [() -> Void] = []
    
    public convenience init(
        autoApproveCursorDictation: Bool? = nil,
        autoApproveLiveActivityTools: Bool? = nil,
        autoApproveSystemAndWindowControls: Bool? = nil,
        autoApproveClipboardAndShelf: Bool? = nil,
        autoApproveSafeFileReveal: Bool? = nil,
        autoApproveMeetingTools: Bool? = nil
    ) {
        self.init(
            isShared: false,
            autoApproveCursorDictation: autoApproveCursorDictation,
            autoApproveLiveActivityTools: autoApproveLiveActivityTools,
            autoApproveSystemAndWindowControls: autoApproveSystemAndWindowControls,
            autoApproveClipboardAndShelf: autoApproveClipboardAndShelf,
            autoApproveSafeFileReveal: autoApproveSafeFileReveal,
            autoApproveMeetingTools: autoApproveMeetingTools
        )
    }
    
    private init(
        isShared: Bool,
        autoApproveCursorDictation: Bool? = nil,
        autoApproveLiveActivityTools: Bool? = nil,
        autoApproveSystemAndWindowControls: Bool? = nil,
        autoApproveClipboardAndShelf: Bool? = nil,
        autoApproveSafeFileReveal: Bool? = nil,
        autoApproveMeetingTools: Bool? = nil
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
        
        if let autoApproveSystemAndWindowControls {
            self.autoApproveSystemAndWindowControls = autoApproveSystemAndWindowControls
        } else if let persisted = UserDefaults.standard.object(forKey: Self.autoApproveSystemAndWindowControlsKey) as? Bool {
            self.autoApproveSystemAndWindowControls = persisted
        } else {
            self.autoApproveSystemAndWindowControls = true
        }
        
        if let autoApproveClipboardAndShelf {
            self.autoApproveClipboardAndShelf = autoApproveClipboardAndShelf
        } else if let persisted = UserDefaults.standard.object(forKey: Self.autoApproveClipboardAndShelfKey) as? Bool {
            self.autoApproveClipboardAndShelf = persisted
        } else {
            self.autoApproveClipboardAndShelf = true
        }
        
        if let autoApproveSafeFileReveal {
            self.autoApproveSafeFileReveal = autoApproveSafeFileReveal
        } else if let persisted = UserDefaults.standard.object(forKey: Self.autoApproveSafeFileRevealKey) as? Bool {
            self.autoApproveSafeFileReveal = persisted
        } else {
            self.autoApproveSafeFileReveal = true
        }
        
        if let autoApproveMeetingTools {
            self.autoApproveMeetingTools = autoApproveMeetingTools
        } else if let persisted = UserDefaults.standard.object(forKey: Self.autoApproveMeetingToolsKey) as? Bool {
            self.autoApproveMeetingTools = persisted
        } else {
            self.autoApproveMeetingTools = false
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
            if autoApproveSystemAndWindowControls && Self.systemAndWindowAutoApproveToolKeys.contains(key) {
                return ApprovalDecisionResult(status: .autoApproved)
            }
            if autoApproveClipboardAndShelf && Self.isAutoApprovableClipboardOrShelfAction(
                connectorId: connector.id,
                toolName: tool.name,
                arguments: arguments
            ) {
                return ApprovalDecisionResult(status: .autoApproved)
            }
            if autoApproveSafeFileReveal && Self.isAutoApprovableFinderReveal(
                connectorId: connector.id,
                toolName: tool.name,
                arguments: arguments
            ) {
                return ApprovalDecisionResult(status: .autoApproved)
            }
            if autoApproveMeetingTools && Self.meetingToolKeys.contains(key) {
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
            
        case "window_list_windows":
            let rawApp = (arguments["app_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let rawApp, !rawApp.isEmpty {
                return "Inspect open windows for '\(rawApp)'."
            }
            return "Inspect visible application windows across desktop displays."
            
        case "window_arrange":
            let layout = (arguments["layout"] as? String ?? "tile").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawApp = (arguments["app_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let rawApp, !rawApp.isEmpty {
                return "Arrange '\(rawApp)' window using layout '\(layout)'."
            }
            return "Arrange active window using layout '\(layout)'."
            
        case "system_get_status":
            return "Inspect macOS appearance, audio output, Wi-Fi, and Bluetooth status."
            
        case "system_set_appearance":
            let mode = (arguments["mode"] as? String ?? "toggle").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return "Set macOS appearance to '\(mode)' mode."
            
        case "system_audio_control":
            let action = (arguments["action"] as? String ?? "status").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch action {
            case "set_volume":
                let vol = (arguments["volume_percent"] as? Int)
                    ?? (arguments["volume_percent"] as? Double).map { Int($0.rounded()) }
                    ?? 0
                return "Set system audio volume to \(max(0, min(100, vol)))%."
            case "adjust_volume":
                let delta = (arguments["delta_percent"] as? Int)
                    ?? (arguments["delta_percent"] as? Double).map { Int($0.rounded()) }
                    ?? 0
                let clampedDelta = max(-100, min(100, delta))
                return "Adjust system audio volume by \(clampedDelta)%."
            case "mute":
                return "Mute system audio output."
            case "unmute":
                return "Unmute system audio output."
            case "toggle_mute":
                return "Toggle system audio mute state."
            case "list_outputs":
                return "List available audio output devices."
            case "switch_output":
                let device = (arguments["device_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "output device"
                return "Switch default audio output device to '\(device)'."
            default:
                return "Control system audio: \(action)."
            }
            
        case "system_display_brightness":
            let action = (arguments["action"] as? String ?? "up").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let steps = (arguments["steps"] as? Int)
                ?? (arguments["steps"] as? Double).map { Int($0.rounded()) }
                ?? 2
            return "Adjust display brightness \(action) by \(max(1, min(16, steps))) step(s)."
            
        case "system_power_and_connectivity":
            let action = (arguments["action"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch action {
            case "lock_screen":
                return "Lock the Mac screen immediately."
            case "sleep_display":
                return "Put the display to sleep."
            case "sleep_mac":
                return "Put Mac to sleep."
            case "wifi_on":
                return "Turn Wi-Fi ON."
            case "wifi_off":
                return "Turn Wi-Fi OFF."
            case "toggle_focus":
                let shortcut = (arguments["shortcut_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let shortcut, !shortcut.isEmpty {
                    return "Toggle Focus mode using shortcut '\(shortcut)'."
                }
                return "Toggle Focus mode or open macOS Focus Settings."
            case "open_bluetooth_settings":
                return "Open macOS Bluetooth Settings."
            case "open_focus_settings":
                return "Open macOS Focus Settings."
            default:
                return "Execute system power or connectivity action: \(action)."
            }
            
        case "clipboard_search":
            let query = (arguments["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let query, !query.isEmpty {
                return "Search clipboard history for '\(query)'."
            }
            let pinnedOnly = arguments["pinned_only"] as? Bool ?? false
            return pinnedOnly
                ? "Inspect pinned clipboard history items."
                : "Inspect recent clipboard history items."
            
        case "clipboard_manage":
            let action = (arguments["action"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch action {
            case "copy_item":
                return "Copy selected clipboard history entry back to the pasteboard."
            case "paste_item":
                let rawApp = (arguments["app_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let app = (rawApp?.isEmpty == false ? rawApp : nil) ?? "active app"
                return "Paste selected clipboard history entry into '\(app)'."
            case "pin":
                return "Pin clipboard history entry."
            case "unpin":
                return "Unpin clipboard history entry."
            case "delete_item":
                return "Delete selected entry from clipboard history."
            case "transform":
                let preset = (arguments["preset"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let label = (preset?.isEmpty == false ? preset : nil) ?? "custom instruction"
                return "Transform clipboard text using '\(label)'."
            default:
                return "Manage clipboard history entry: \(action)."
            }
            
        case "shelf_list":
            return "Inspect files and snippets staged on the Notch Drop Shelf."
            
        case "shelf_manage":
            let action = (arguments["action"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch action {
            case "add_paths":
                let count = (arguments["paths"] as? [Any])?.count ?? ((arguments["paths"] as? String) != nil ? 1 : 0)
                return "Stage \(count) file(s) onto the Notch Drop Shelf."
            case "remove_item":
                return "Remove staged item from the Notch Drop Shelf."
            case "clear":
                return "Clear all staged items from the Notch Drop Shelf."
            case "reveal_in_finder":
                return "Reveal staged Notch Shelf item in Finder."
            default:
                return "Manage Notch Drop Shelf: \(action)."
            }
            
        case "shortcuts_list":
            let folder = (arguments["folder"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let folder, !folder.isEmpty {
                return "List Apple Shortcuts in folder '\(folder)'."
            }
            let query = (arguments["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let query, !query.isEmpty {
                return "Search installed Apple Shortcuts matching '\(query)'."
            }
            return "List installed Apple Shortcuts."
            
        case "shortcuts_run":
            let action = (arguments["action"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() ?? "run"
            let rawName = (arguments["shortcut_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (rawName?.isEmpty == false ? rawName : nil) ?? "Shortcut"
            if action == "view" {
                return "Open Apple Shortcut '\(name)' in the Shortcuts app."
            }
            let hasInputText = (arguments["input_text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            let inputPaths = extractPathStrings(from: arguments["input_paths"])
            let fileNames = inputPaths.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).lastPathComponent }
            if !fileNames.isEmpty {
                let preview = fileNames.prefix(3).joined(separator: ", ")
                let extra = fileNames.count > 3 ? " (+\(fileNames.count - 3) more)" : ""
                if hasInputText {
                    return "Run Apple Shortcut '\(name)' with text input and \(fileNames.count) file(s): \(preview)\(extra)."
                }
                return "Run Apple Shortcut '\(name)' with \(fileNames.count) file(s): \(preview)\(extra)."
            }
            if hasInputText {
                return "Run Apple Shortcut '\(name)' with text input."
            }
            return "Run Apple Shortcut '\(name)'."
            
        case "finder_search_and_inspect":
            let mode = (arguments["mode"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() ?? "inspect"
            let rawDir = (arguments["directory"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let dir = (rawDir?.isEmpty == false ? rawDir : nil) ?? "downloads"
            switch mode {
            case "search":
                let query = (arguments["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let query, !query.isEmpty {
                    return "Search files in '\(dir)' matching '\(query)'."
                }
                return "Search files in '\(dir)'."
            case "list_directory":
                return "List files in '\(dir)'."
            case "largest_files":
                return "Find largest files in '\(dir)'."
            case "stale_files":
                return "Find stale files in '\(dir)'."
            case "disk_usage":
                return "Analyze disk usage in '\(dir)'."
            case "preview_organize":
                let strategy = (arguments["strategy"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "by_type"
                return "Preview organizing '\(dir)' using '\(strategy)' strategy."
            default:
                return "Inspect files in '\(dir)'."
            }
            
        case "finder_organize_or_move":
            let action = (arguments["action"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() ?? ""
            let rawDir = (arguments["directory"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let dir = (rawDir?.isEmpty == false ? rawDir : nil) ?? "downloads"
            switch action {
            case "organize_directory":
                let rawStrategy = (arguments["strategy"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let strategy = (rawStrategy?.isEmpty == false ? rawStrategy : nil) ?? "by_type"
                let maxMoves = (arguments["max_moves"] as? Int)
                    ?? (arguments["max_moves"] as? Double).map { Int($0.rounded()) }
                    ?? 50
                let clampedMoves = max(1, min(50, maxMoves))
                return "Organize files in '\(dir)' using '\(strategy)' strategy (up to \(clampedMoves) move(s))."
            case "move_files":
                let count = (arguments["paths"] as? [Any])?.count
                    ?? ((arguments["paths"] as? String)?.isEmpty == false ? 1 : 0)
                let dest = (arguments["destination_directory"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "destination folder"
                return "Move \(count) item(s) to '\(dest)'."
            case "batch_rename":
                let count = (arguments["paths"] as? [Any])?.count
                    ?? ((arguments["paths"] as? String)?.isEmpty == false ? 1 : 0)
                return "Batch rename \(count) item(s) in Finder."
            case "create_folder":
                let folderName = (arguments["folder_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "New Folder"
                return "Create folder '\(folderName)' inside '\(dir)'."
            case "reveal_in_finder":
                let count = (arguments["paths"] as? [Any])?.count
                    ?? ((arguments["paths"] as? String)?.isEmpty == false ? 1 : 0)
                return "Reveal \(count) item(s) in Finder."
            default:
                return "Execute Finder file action: \(action)."
            }
            
        case "finder_trash_files":
            let cleaned = extractPathStrings(from: arguments["paths"])
            if cleaned.count == 1, let onlyPath = cleaned.first {
                let info = FinderFileService.inspectSymlinkForDisplay(rawPath: onlyPath)
                if info.isSymlink, let targetPath = info.targetPath, !targetPath.isEmpty {
                    return "Move symlink '\(info.displayName)' (pointing to '\(targetPath)') to Finder Trash (reversible)."
                }
                return "Move '\(info.displayName)' to Finder Trash (reversible)."
            }
            let symlinkDescriptions: [String] = cleaned.compactMap { raw in
                let info = FinderFileService.inspectSymlinkForDisplay(rawPath: raw)
                guard info.isSymlink, let targetPath = info.targetPath, !targetPath.isEmpty else {
                    return nil
                }
                return "'\(info.displayName)' → '\(targetPath)'"
            }
            if !symlinkDescriptions.isEmpty {
                let preview = symlinkDescriptions.prefix(2).joined(separator: ", ")
                let extra = symlinkDescriptions.count > 2 ? " (+\(symlinkDescriptions.count - 2) more)" : ""
                return "Move \(cleaned.count) item(s) to Finder Trash (reversible; includes symlink(s): \(preview)\(extra))."
            }
            return "Move \(cleaned.count) item(s) to Finder Trash (reversible)."
            
        case "meeting_start_recording":
            let title = (arguments["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let title, !title.isEmpty {
                return "Start local call + mic recording for meeting '\(title)' (a pulsing red REC badge will stay visible in the Notch)."
            }
            return "Start local call + mic recording for meeting notes (a pulsing red REC badge will stay visible in the Notch)."
            
        case "meeting_stop_and_summarize":
            return "Stop local meeting recording and generate a structured summary and action items."
            
        case "gmail_create_draft":
            let recipient = (arguments["recipient"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown recipient"
            let subject = (arguments["subject"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "(no subject)"
            return "Create an unsent Gmail draft to '\(recipient)' with subject '\(subject)'."
            
        case "gmail_send_message":
            let recipient = (arguments["recipient"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown recipient"
            let subject = (arguments["subject"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "(no subject)"
            return "Send outbound email via Gmail to '\(recipient)' with subject '\(subject)'."
            
        default:
            return "Execute \(tool.name): \(tool.description)"
        }
    }
    
    private static func extractPathStrings(from raw: Any?) -> [String] {
        if let strPaths = raw as? [String] {
            return strPaths.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if let anyPaths = raw as? [Any] {
            return anyPaths.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if let single = raw as? String {
            let trimmed = single.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? [] : [trimmed]
        }
        return []
    }
}
