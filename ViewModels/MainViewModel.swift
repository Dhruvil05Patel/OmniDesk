//
//  MainViewModel.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 31/03/26.
//

import Foundation
import Combine
import SwiftUI

enum AssistantStatus: Equatable {
    case idle
    case listening
    case processing
    case actionSuccess(String)
    case error(String)
}

@MainActor
public final class MainViewModel: ObservableObject {
    
    public static let shared = MainViewModel(isShared: true)
    
    private let storageKey = "omni_saved_tasks_v1"
    private let isSharedInstance: Bool
    
    @Published var tasks: [TodoTask] = [] {
        didSet {
            saveTasks()
        }
    }
    @Published var status: AssistantStatus = .idle
    @Published var lastRecognizedText: String = ""
    @Published public private(set) var latestAssistantReply: String = ""
    @Published public private(set) var latestToolTrace: [AgentToolTraceStep] = []
    @Published public private(set) var hasActiveConversation: Bool = false
    
    private var _orchestrator: AgentOrchestrator?
    private var orchestrator: AgentOrchestrator {
        if let existing = _orchestrator {
            return existing
        }
        let created = AgentOrchestrator()
        _orchestrator = created
        return created
    }
    
    public convenience init() {
        self.init(isShared: false, orchestrator: nil)
    }
    
    public convenience init(orchestrator: AgentOrchestrator) {
        self.init(isShared: false, orchestrator: orchestrator)
    }
    
    private init(isShared: Bool, orchestrator: AgentOrchestrator? = nil) {
        self.isSharedInstance = isShared
        self._orchestrator = orchestrator
        self.tasks = Self.loadStoredTasks()
        setupVoiceActivationEngine()
        setupSafetyGateVoiceBridge()
    }
    
    private func setupVoiceActivationEngine() {
        guard VoiceActivationEngine.shared.onCommandCaptured == nil || isSharedInstance else {
            return
        }
        VoiceActivationEngine.shared.onCommandCaptured = { [weak self] command in
            self?.processVoiceInput(command)
        }
    }
    
    private func setupSafetyGateVoiceBridge() {
        guard SafetyPolicyGate.shared.onConfirmationPromptRequested == nil || isSharedInstance else {
            return
        }
        SafetyPolicyGate.shared.onConfirmationPromptRequested = { [weak self] request in
            guard self != nil else { return }
            DynamicIslandPanelController.shared.setExpanded(true)
            VoiceActivationEngine.shared.transition(to: .awaitingApproval)
            
            let spokenPrompt = "Confirmation needed: \(request.descriptionText). Say yes to confirm or no to cancel."
            WakeAcknowledgementPlayer.shared.speakText(spokenPrompt) {
                // Re-arm recording so user can speak "yes" / "no"
                VoiceActivationEngine.shared.beginCommandRecording()
            }
        }
    }
    
    private static func loadStoredTasks() -> [TodoTask] {
        if let data = UserDefaults.standard.data(forKey: "omni_saved_tasks_v1"),
           let saved = try? JSONDecoder().decode([TodoTask].self, from: data) {
            return saved
        }
        return [
            TodoTask(title: "Welcome to OmniDesk! Try voice commands.", isCompleted: false)
        ]
    }
    
    private func saveTasks() {
        if let data = try? JSONEncoder().encode(tasks) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
    
    @discardableResult
    public func handleActiveVoiceApprovalInput(_ text: String) -> Bool {
        guard SafetyPolicyGate.shared.activeRequest != nil else { return false }
        let lowercased = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let affirmativeWords = ["yes", "confirm", "approve", "send it", "do it", "proceed", "send", "okay", "ok", "yes please", "close", "close it", "quit", "quit it", "terminate", "terminate it"]
        let negativeWords = ["no", "cancel", "abort", "reject", "don't send", "stop", "nope", "don't", "don't quit", "don't close"]
        
        if affirmativeWords.contains(where: { lowercased.contains($0) }) {
            VoiceService.shared.stopRecording()
            SafetyPolicyGate.shared.resolveActiveRequest(approved: true)
            showTemporaryStatus(.actionSuccess("Action approved by voice."))
            return true
        } else if negativeWords.contains(where: { lowercased.contains($0) }) {
            VoiceService.shared.stopRecording()
            SafetyPolicyGate.shared.resolveActiveRequest(approved: false)
            showTemporaryStatus(.error("Action cancelled by voice."))
            WakeAcknowledgementPlayer.shared.speakText("Action cancelled")
            VoiceActivationEngine.shared.transition(to: .listening)
            return true
        }
        return false
    }
    
    /// Clears multi-turn agent conversation context and resets displayed reply/trace state.
    public func resetConversation() {
        orchestrator.resetSession()
        latestAssistantReply = ""
        latestToolTrace = []
        hasActiveConversation = false
        if case .actionSuccess = status {
            status = .idle
        } else if case .error = status {
            status = .idle
        }
    }
    
    func processVoiceInput(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        lastRecognizedText = trimmed
        
        guard trimmed.count >= 3 else {
            status = .idle
            if VoiceActivationEngine.shared.state == .processing {
                VoiceActivationEngine.shared.transition(to: .listening)
            }
            return
        }
        
        let lowercased = trimmed.lowercased()
        
        // 1. Hands-Free Voice Confirmation Gate Resolver
        if handleActiveVoiceApprovalInput(lowercased) {
            return
        }
        
        // 2. Local Fast-Path (Zero cost, instant execution)
        if lowercased == "clear all tasks" || lowercased == "delete all tasks" || lowercased == "clear tasks" {
            tasks.removeAll()
            latestAssistantReply = "All tasks cleared."
            latestToolTrace = []
            showTemporaryStatus(.actionSuccess("All tasks cleared."))
            if VoiceActivationEngine.shared.state == .processing {
                VoiceActivationEngine.shared.transition(to: .listening)
            }
            return
        }
        
        status = .processing
        
        Task {
            let result = await orchestrator.execute(userInput: trimmed)
            
            self.latestToolTrace = result.toolTrace
            self.hasActiveConversation = orchestrator.hasActiveConversation
            
            if result.usedFallbackClassifier && result.reply.isEmpty && !result.didModifyTasks && result.toolTrace.isEmpty {
                // Resilient fallback: If AI network or parsing fails, always save user's voice dictation as a task
                let fallbackTask = TodoTask(title: trimmed)
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                    self.tasks.insert(fallbackTask, at: 0)
                }
                let feedback = "Added: \"\(fallbackTask.title)\""
                self.latestAssistantReply = feedback
                self.showTemporaryStatus(.actionSuccess(feedback))
                WakeAcknowledgementPlayer.shared.speakText(Self.conciseSpokenSummary(from: "Added task: \(fallbackTask.title)"))
                if !VoiceActivationEngine.shared.isMuted {
                    VoiceActivationEngine.shared.transition(to: .listening)
                }
                return
            }
            
            let reply = result.reply.trimmingCharacters(in: .whitespacesAndNewlines)
            self.latestAssistantReply = reply
            
            let allToolsFailed = !result.toolTrace.isEmpty && result.toolTrace.allSatisfy { !$0.success }
            let statusMessage = reply.isEmpty
                ? (result.toolTrace.last?.summary ?? "Done")
                : Self.conciseSpokenSummary(from: reply, maxLength: 100)
            
            if allToolsFailed {
                self.showTemporaryStatus(.error(statusMessage))
            } else {
                self.showTemporaryStatus(.actionSuccess(statusMessage))
            }
            
            let spoken = Self.conciseSpokenSummary(from: reply.isEmpty ? statusMessage : reply)
            WakeAcknowledgementPlayer.shared.speakText(spoken)
            if !VoiceActivationEngine.shared.isMuted {
                VoiceActivationEngine.shared.transition(to: .listening)
            }
        }
    }
    
    /// Produces a concise, TTS-friendly summary capped at `maxLength` characters (default: 220).
    public static func conciseSpokenSummary(from text: String, maxLength: Int = 220) -> String {
        let cleaned = text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        guard cleaned.count > maxLength else {
            return cleaned
        }
        
        let prefixSlice = String(cleaned.prefix(maxLength))
        if let lastSentenceEnd = prefixSlice.lastIndex(where: { $0 == "." || $0 == "!" || $0 == "?" }) {
            let candidate = String(prefixSlice[...lastSentenceEnd]).trimmingCharacters(in: .whitespaces)
            if candidate.count >= 24 {
                return candidate
            }
        }
        
        let safeCap = max(0, maxLength - 3)
        let truncatedSlice = String(cleaned.prefix(safeCap))
        if let lastSpace = truncatedSlice.lastIndex(of: " "),
           truncatedSlice.distance(from: truncatedSlice.startIndex, to: lastSpace) > safeCap / 2 {
            return String(truncatedSlice[..<lastSpace]) + "..."
        }
        return truncatedSlice + "..."
    }
    
    func toggleTask(id: UUID) {
        if let index = tasks.firstIndex(where: { $0.id == id }) {
            withAnimation(.easeInOut(duration: 0.2)) {
                tasks[index].isCompleted.toggle()
            }
        }
    }
    
    func deleteTask(id: UUID) {
        withAnimation(.easeInOut(duration: 0.25)) {
            tasks.removeAll { $0.id == id }
        }
    }
    
    func addManualTask(title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let task = TodoTask(title: trimmed)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            tasks.insert(task, at: 0)
        }
    }
    
    private func showTemporaryStatus(_ newStatus: AssistantStatus) {
        self.status = newStatus
        Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000) // 3.5 seconds
            if self.status == newStatus {
                withAnimation {
                    self.status = .idle
                }
            }
        }
    }
}
