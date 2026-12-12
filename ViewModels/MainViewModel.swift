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
    
    public static let shared = MainViewModel()
    
    private let storageKey = "omni_saved_tasks_v1"
    
    @Published var tasks: [TodoTask] = [] {
        didSet {
            saveTasks()
        }
    }
    @Published var status: AssistantStatus = .idle
    @Published var lastRecognizedText: String = ""
    
    private let aiService = AIService()
    
    public init() {
        self.tasks = Self.loadStoredTasks()
        setupVoiceActivationEngine()
        setupSafetyGateVoiceBridge()
    }
    
    private func setupVoiceActivationEngine() {
        guard VoiceActivationEngine.shared.onCommandCaptured == nil || Self.isInitializingShared(self) else {
            return
        }
        VoiceActivationEngine.shared.onCommandCaptured = { [weak self] command in
            self?.processVoiceInput(command)
        }
    }
    
    private func setupSafetyGateVoiceBridge() {
        guard SafetyPolicyGate.shared.onConfirmationPromptRequested == nil || Self.isInitializingShared(self) else {
            return
        }
        SafetyPolicyGate.shared.onConfirmationPromptRequested = { [weak self] request in
            guard let self = self else { return }
            DynamicIslandPanelController.shared.setExpanded(true)
            VoiceActivationEngine.shared.transition(to: .awaitingApproval)
            
            let spokenPrompt = "Confirmation needed: \(request.descriptionText). Say yes to confirm or no to cancel."
            WakeAcknowledgementPlayer.shared.speakText(spokenPrompt) {
                // Re-arm recording so user can speak "yes" / "no"
                VoiceActivationEngine.shared.beginCommandRecording()
            }
        }
    }
    
    private static var hasCreatedSharedInstance = false
    private static func isInitializingShared(_ instance: MainViewModel) -> Bool {
        if !hasCreatedSharedInstance {
            hasCreatedSharedInstance = true
            return true
        }
        return instance === shared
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
            showTemporaryStatus(.actionSuccess("All tasks cleared."))
            if VoiceActivationEngine.shared.state == .processing {
                VoiceActivationEngine.shared.transition(to: .listening)
            }
            return
        }
        
        status = .processing
        
        Task {
            if let response = await aiService.parseIntent(from: trimmed) {
                let parsedTitle = response.title?.trimmingCharacters(in: .whitespacesAndNewlines)
                let finalTitle = (parsedTitle?.isEmpty == false ? parsedTitle! : trimmed)
                
                // If intent is create_task, add to tasks list
                if response.intent == "create_task" {
                    let task = TodoTask(
                        title: finalTitle,
                        date: response.date,
                        time: response.time
                    )
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                        tasks.insert(task, at: 0)
                    }
                    showTemporaryStatus(.actionSuccess("Added: \"\(task.title)\""))
                    WakeAcknowledgementPlayer.shared.speakText("Added task: \(task.title)")
                    VoiceActivationEngine.shared.transition(to: .listening)
                }
                
                // Dispatch live connector tool
                do {
                    if let result = try await ActionHandler.handle(response: response) {
                        let feedback = result.message ?? "Action completed"
                        showTemporaryStatus(.actionSuccess(feedback))
                        WakeAcknowledgementPlayer.shared.speakText(feedback)
                        VoiceActivationEngine.shared.transition(to: .listening)
                    } else if response.intent != "create_task" {
                        let fallback = TodoTask(title: finalTitle)
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                            tasks.insert(fallback, at: 0)
                        }
                        showTemporaryStatus(.actionSuccess("Added: \"\(fallback.title)\""))
                        WakeAcknowledgementPlayer.shared.speakText("Added task: \(fallback.title)")
                        VoiceActivationEngine.shared.transition(to: .listening)
                    }
                } catch {
                    let feedback: String
                    if case ConnectorError.destructiveActionRejectedByUser = error {
                        showTemporaryStatus(.error("Action cancelled by user"))
                        feedback = "Action cancelled"
                    } else if case ConnectorError.targetNotFound(let id) = error {
                        showTemporaryStatus(.error(id))
                        feedback = id
                    } else {
                        showTemporaryStatus(.error(error.localizedDescription))
                        feedback = "Error: \(error.localizedDescription)"
                    }
                    WakeAcknowledgementPlayer.shared.speakText(feedback)
                    VoiceActivationEngine.shared.transition(to: .listening)
                }
            } else {
                // Resilient fallback: If AI network or parsing fails, always save user's voice dictation as a task
                let fallbackTask = TodoTask(title: trimmed)
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                    tasks.insert(fallbackTask, at: 0)
                }
                showTemporaryStatus(.actionSuccess("Added: \"\(fallbackTask.title)\""))
                WakeAcknowledgementPlayer.shared.speakText("Added task: \(fallbackTask.title)")
                VoiceActivationEngine.shared.transition(to: .listening)
            }
        }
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
