//
//  VoiceActivationEngine.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 01/11/26.
//

import Foundation
import Combine
@preconcurrency import AVFoundation
import AppKit

/// Comprehensive state of the Voice Assistant Subsystem.
public enum ActivationState: Equatable, Sendable {
    case muted
    case listening
    case awake
    case recording
    case processing
    case awaitingApproval
    case executing
    case error(String)
}

/// Central orchestrator for on-demand hotkey voice activation (⌘⌥O), instant spoken acknowledgement ("Yes Boss"),
/// speech command capture, and resident Dynamic Island status synchronization.
@MainActor
public final class VoiceActivationEngine: ObservableObject {
    
    public static let shared = VoiceActivationEngine()
    
    private static let wakeWordEnabledKey = "omni_wake_word_enabled"
    private static let activeKeywordKey = "omni_active_keyword"
    private static let sensitivityKey = "omni_wake_word_sensitivity"
    
    // MARK: - Published State
    
    @Published public private(set) var state: ActivationState = .listening
    @Published public private(set) var audioLevel: Float = 0.0
    @Published public private(set) var lastCapturedCommand: String = ""
    @Published public private(set) var lastErrorMessage: String?
    @Published public var isMuted: Bool = false {
        didSet {
            handleMuteStateChanged()
        }
    }
    @Published public var isWakeWordEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isWakeWordEnabled, forKey: Self.wakeWordEnabledKey)
            handleWakeWordSettingChanged()
        }
    }
    
    // MARK: - Subsystems
    
    public let ringBuffer = AudioRingBuffer(sampleRate: 16000.0, windowDuration: 3.0)
    public let wakeDetector = ZipformerWakeWordDetector(config: .default)
    public let ackPlayer = WakeAcknowledgementPlayer.shared
    let voiceService = VoiceService.shared
    
    // Command Capture State
    private var commandRecordingStartTime: Date?
    private var silenceDuration: TimeInterval = 0.0
    private var lastSpeechDetectedTime: Date?
    private let maxCommandDuration: TimeInterval = 10.0
    private let silenceCutoffThreshold: TimeInterval = 1.2
    private var hasDetectedSpeech: Bool = false
    private var silenceTimer: Timer?
    private var wakeDetectionTimer: Timer?
    private var consecutiveWakeHits: Int = 0
    private var lastWakeActivationDate: Date = .distantPast
    
    // Callbacks
    public var onCommandCaptured: ((String) -> Void)?
    public var onStateChanged: ((ActivationState) -> Void)?
    
    private var cancellables = Set<AnyCancellable>()
    
    // MARK: - Initialization & Lifecycle
    
    public init() {
        self.isWakeWordEnabled = UserDefaults.standard.bool(forKey: Self.wakeWordEnabledKey)
        
        // Restore saved active keyword if configured
        if let savedKeyword = UserDefaults.standard.string(forKey: Self.activeKeywordKey) {
            var cfg = wakeDetector.config
            cfg.setActiveKeyword(savedKeyword)
            wakeDetector.updateConfig(cfg)
        }
        
        // Restore saved sensitivity if configured
        if let savedSensitivityStr = UserDefaults.standard.string(forKey: Self.sensitivityKey),
           let savedSensitivity = WakeWordSensitivity(rawValue: savedSensitivityStr) {
            var cfg = wakeDetector.config
            cfg.setSensitivity(savedSensitivity)
            wakeDetector.updateConfig(cfg)
        }
        
        setupVoiceServiceBinding()
        setupLifecycleObservers()
        voiceService.attachWakeRingBuffer(self.ringBuffer)
        
        if isWakeWordEnabled && !isMuted {
            startBackgroundWakeWordListening()
        }
    }
    
    deinit {
        silenceTimer?.invalidate()
        wakeDetectionTimer?.invalidate()
    }
    
    private func setupVoiceServiceBinding() {
        // Forward live audio level to visualizer
        voiceService.$audioLevel
            .receive(on: DispatchQueue.main)
            .sink { [weak self] level in
                guard let self = self, self.state == .recording else { return }
                self.audioLevel = level
                self.evaluateSpeechEnergy(level: level)
            }
            .store(in: &cancellables)
        
        // Forward recognized transcript
        voiceService.$recognizedText
            .receive(on: DispatchQueue.main)
            .sink { [weak self] transcript in
                guard let self = self else { return }
                if !transcript.isEmpty {
                    self.lastCapturedCommand = transcript
                    self.hasDetectedSpeech = true
                    self.lastSpeechDetectedTime = Date()
                    self.silenceDuration = 0.0 // Reset silence counter when text is actively updating
                }
            }
            .store(in: &cancellables)
            
        // Forward voice service permission or audio errors cleanly without desynchronizing isMuted
        voiceService.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] voiceState in
                guard let self = self else { return }
                switch voiceState {
                case .recording:
                    // Reset start timestamp once hardware recording actually starts (prevents first-launch permission prompt from eating the 10s budget)
                    self.commandRecordingStartTime = Date()
                case .permissionDenied(let reason):
                    print("⚠️ [VoiceActivationEngine] Audio/Permission error: \(reason)")
                    self.silenceTimer?.invalidate()
                    self.silenceTimer = nil
                    self.audioLevel = 0.0
                    self.lastErrorMessage = reason
                    self.transition(to: .error(reason))
                default:
                    break
                }
            }
            .store(in: &cancellables)
    }
    
    // MARK: - Primary Hotkey Activation (⌘⌥O)
    
    /// Triggered by ⌘⌥O: Expands the island, speaks the acknowledgement ("Yes Boss"), then listens for the command.
    public func triggerHotkeyActivation() {
        guard !isExternalCaptureActive else {
            lastErrorMessage = "Stop active meeting capture before using voice commands."
            DynamicIslandPanelController.shared.setExpanded(true)
            return
        }
        if isMuted {
            isMuted = false
        }
        
        // If already recording, pressing hotkey again concludes and submits immediately
        if state == .recording {
            concludeCommandRecording()
            return
        }
        
        guard state != .awake && state != .processing else { return }
        
        // 1. Expand Resident Notch / Menu Bar Island
        DynamicIslandPanelController.shared.setExpanded(true)
        transition(to: .awake)
        
        // 2. Play instantaneous wake acknowledgement ("Yes boss")
        ackPlayer.playWakeAcknowledgement { [weak self] in
            guard let self = self, self.state == .awake else { return }
            self.beginCommandRecording()
        }
    }
    
    // MARK: - Wake-Word Activation ("Nexus")
    
    /// Triggered when the wake word "Nexus" is spotted from continuous audio evaluation.
    public func triggerWakeWordActivation(keyword: String = "NEXUS") {
        guard !isExternalCaptureActive else { return }
        if isMuted {
            isMuted = false
        }
        
        guard state != .awake && state != .recording && state != .processing && state != .awaitingApproval else { return }
        
        // Strict Zero-Trust Safety Lock: Never trigger or alter an in-flight confirmation prompt
        guard SafetyPolicyGate.shared.activeRequest == nil else {
            print("🛡️ [SafetyPolicyGate] Wake word '\(keyword)' locked out during active confirmation window.")
            return
        }
        
        lastWakeActivationDate = Date()
        consecutiveWakeHits = 0
        ringBuffer.clear()
        
        print("🎙️ Wake word detected: '\(keyword)' — expanding island and playing acknowledgement")
        
        // 1. Expand Resident Notch / Menu Bar Island
        DynamicIslandPanelController.shared.setExpanded(true)
        transition(to: .awake)
        
        // 2. Play instantaneous wake acknowledgement ("Yes boss")
        ackPlayer.playWakeAcknowledgement { [weak self] in
            guard let self = self, self.state == .awake else { return }
            self.beginCommandRecording()
        }
    }
    
    // MARK: - Background Wake Word Streaming
    
    private func handleWakeWordSettingChanged() {
        if isWakeWordEnabled {
            if !isMuted {
                startBackgroundWakeWordListening()
            }
        } else {
            stopBackgroundWakeWordListening()
        }
    }
    
    public func startBackgroundWakeWordListening() {
        guard isWakeWordEnabled, !isMuted, !isExternalCaptureActive else { return }
        voiceService.startIdleListening()
        startWakeDetectionTimer()
    }
    
    public func stopBackgroundWakeWordListening() {
        stopWakeDetectionTimer()
        if state != .recording {
            voiceService.stopIdleListening()
        }
    }

    @Published public private(set) var isExternalCaptureActive: Bool = false
    private var wasWakeSuspendedForExternalCapture: Bool = false

    /// Unconditionally releases `AVAudioEngine` mic ownership while external `SCStream` meeting capture owns hardware audio.
    public func suspendWakeWordForExternalCapture() {
        isExternalCaptureActive = true
        if !wasWakeSuspendedForExternalCapture {
            wasWakeSuspendedForExternalCapture = isWakeWordEnabled && !isMuted
        }
        stopWakeDetectionTimer()
        silenceTimer?.invalidate()
        silenceTimer = nil
        voiceService.releaseMicrophoneForExternalCapture()
        if state == .recording || state == .awaitingApproval || state == .awake {
            transition(to: .listening)
        }
    }

    /// Restores background wake-word listening after external meeting capture releases hardware audio.
    public func resumeWakeWordAfterExternalCapture() {
        guard isExternalCaptureActive else { return }
        isExternalCaptureActive = false
        let shouldResume = wasWakeSuspendedForExternalCapture
        wasWakeSuspendedForExternalCapture = false
        if shouldResume && isWakeWordEnabled && !isMuted {
            startBackgroundWakeWordListening()
        }
    }
    
    private func startWakeDetectionTimer() {
        wakeDetectionTimer?.invalidate()
        consecutiveWakeHits = 0
        let timer = Timer.scheduledTimer(withTimeInterval: 0.20, repeats: true) { [weak self] _ in
            self?.evaluateBackgroundAudioForWakeWord()
        }
        timer.tolerance = 0.05
        wakeDetectionTimer = timer
    }
    
    private func stopWakeDetectionTimer() {
        wakeDetectionTimer?.invalidate()
        wakeDetectionTimer = nil
        consecutiveWakeHits = 0
    }
    
    public func evaluateBackgroundAudioForWakeWord() {
        guard isWakeWordEnabled, !isMuted else {
            consecutiveWakeHits = 0
            return
        }
        guard state == .listening else {
            consecutiveWakeHits = 0
            return
        }
        guard !ackPlayer.isAudioOutputPlaying else {
            consecutiveWakeHits = 0
            return
        }
        guard SafetyPolicyGate.shared.activeRequest == nil else {
            consecutiveWakeHits = 0
            return
        }
        guard Date().timeIntervalSince(lastWakeActivationDate) >= 3.0 else {
            return
        }
        
        // Zero-allocation gate aligned with ZipformerWakeWordDetector threshold (0.015) over contiguous 200ms window
        guard ringBuffer.currentCount >= 512 else {
            consecutiveWakeHits = 0
            return
        }
        guard ringBuffer.rawRMS(windowSamples: 3200) > 0.015 else {
            consecutiveWakeHits = 0
            return
        }
        
        // Read overlapping 3200 samples (200ms at 16kHz) so crisp wake words cannot fall in timer gaps
        let samples = ringBuffer.readRecent(count: 3200)
        guard samples.count >= 512 else {
            consecutiveWakeHits = 0
            return
        }
        
        if let result = wakeDetector.process(samples: samples) {
            consecutiveWakeHits += 1
            if consecutiveWakeHits >= 2 {
                consecutiveWakeHits = 0
                triggerWakeWordActivation(keyword: result.keyword)
            }
        } else {
            consecutiveWakeHits = 0
        }
    }
    
    // MARK: - Configuration Updates
    
    public func setWakeWordSensitivity(_ sensitivity: WakeWordSensitivity) {
        var cfg = wakeDetector.config
        cfg.setSensitivity(sensitivity)
        wakeDetector.updateConfig(cfg)
        UserDefaults.standard.set(sensitivity.rawValue, forKey: Self.sensitivityKey)
    }
    
    public func setActiveKeywordPhrase(_ phrase: String) {
        var cfg = wakeDetector.config
        cfg.setActiveKeyword(phrase)
        wakeDetector.updateConfig(cfg)
        UserDefaults.standard.set(phrase, forKey: Self.activeKeywordKey)
    }
    
    // MARK: - STT Engine Configuration
    
    public func setSpeechEngineType(_ engineType: SpeechEngineType) {
        var cfg = WhisperKitEngine.shared.currentConfig()
        cfg.selectedEngine = engineType
        WhisperKitEngine.shared.updateConfig(cfg)
    }
    
    public func setWhisperModelTier(_ tier: WhisperModelTier) {
        var cfg = WhisperKitEngine.shared.currentConfig()
        cfg.modelTier = tier
        WhisperKitEngine.shared.updateConfig(cfg)
        WhisperKitModelManager.shared.refreshStatus()
    }
    
    public func setWhisperLanguageOption(_ language: WhisperLanguageOption) {
        var cfg = WhisperKitEngine.shared.currentConfig()
        cfg.languageOption = language
        WhisperKitEngine.shared.updateConfig(cfg)
    }
    
    public func setWhisperFallbackToSystem(_ fallback: Bool) {
        var cfg = WhisperKitEngine.shared.currentConfig()
        cfg.fallbackToSystemSpeech = fallback
        WhisperKitEngine.shared.updateConfig(cfg)
    }
    
    // MARK: - Command Recording Lifecycle
    
    public func beginCommandRecording() {
        guard !isExternalCaptureActive else {
            lastErrorMessage = "Stop active meeting capture before recording voice commands."
            return
        }
        guard !isMuted else {
            transition(to: .muted)
            return
        }
        
        lastCapturedCommand = ""
        lastErrorMessage = nil
        hasDetectedSpeech = false
        lastSpeechDetectedTime = nil
        silenceDuration = 0.0
        commandRecordingStartTime = Date()
        transition(to: .recording)
        
        // Start speech dictation via VoiceService
        voiceService.startRecording()
        
        // Start 150ms cadence timer for end-of-speech silence detection on RunLoop.main
        silenceTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            self?.checkRecordingTimeout()
        }
        timer.tolerance = 0.04
        silenceTimer = timer
    }
    
    internal func evaluateSpeechEnergy(level: Float) {
        if level > 0.05 {
            hasDetectedSpeech = true
            lastSpeechDetectedTime = Date()
            silenceDuration = 0.0
        } else if let lastSpeech = lastSpeechDetectedTime {
            silenceDuration = Date().timeIntervalSince(lastSpeech)
        }
    }
    
    internal var currentSilenceDuration: TimeInterval {
        silenceDuration
    }
    
    private func checkRecordingTimeout() {
        guard state == .recording else {
            silenceTimer?.invalidate()
            silenceTimer = nil
            return
        }
        
        let elapsed = Date().timeIntervalSince(commandRecordingStartTime ?? Date())
        
        // If user spoke and then fell silent for >= 1.2s, or if max 10.0s reached
        if (hasDetectedSpeech && silenceDuration >= silenceCutoffThreshold && elapsed > 1.2) || elapsed >= maxCommandDuration {
            concludeCommandRecording()
        }
    }
    
    public func concludeCommandRecording() {
        silenceTimer?.invalidate()
        silenceTimer = nil
        
        guard state == .recording else { return }
        audioLevel = 0.0
        transition(to: .processing)
        
        let config = WhisperKitEngine.shared.currentConfig()
        let audioSamples = voiceService.extractAccumulatedCommandAudio()
        
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            let finalizedSystemText = await self.voiceService.stopRecordingAndFinalize()
            var finalTranscript = ""
            
            if config.selectedEngine == .whisperKit &&
                (WhisperKitEngine.shared.hasModelWeightsLoaded || MockWhisperTranscriptStore.shared.hasPendingMock) {
                do {
                    finalTranscript = try await WhisperKitEngine.shared.transcribe(
                        audioSamples: audioSamples,
                        sampleRate: 16000.0,
                        language: config.languageOption.codeHint
                    )
                } catch {
                    print("❌ WhisperKit transcription failed: \(error.localizedDescription)")
                }
            }
            
            // Fall back cleanly to finalized Apple System Speech transcript if Whisper produced no tokens
            if finalTranscript.isEmpty {
                let candidate = finalizedSystemText.trimmingCharacters(in: .whitespacesAndNewlines)
                finalTranscript = !candidate.isEmpty ? candidate : self.lastCapturedCommand
            }
            
            self.dispatchCapturedCommand(finalTranscript)
        }
    }
    
    private func dispatchCapturedCommand(_ rawQuery: String) {
        let capturedQuery = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        print("🎙️ Concluded recording with transcript: '\(capturedQuery)'")
        
        if capturedQuery.isEmpty {
            let notice = "No speech detected. Speak clearly or check Microphone/Speech permissions."
            self.lastErrorMessage = notice
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_200_000_000)
                guard let self = self else { return }
                if self.lastErrorMessage == notice {
                    self.lastErrorMessage = nil
                }
                if self.state == .processing {
                    self.transition(to: .listening)
                }
            }
        } else {
            self.lastErrorMessage = nil
            self.lastCapturedCommand = capturedQuery
            self.voiceService.recognizedText = capturedQuery
            self.onCommandCaptured?(capturedQuery)
        }
    }
    
    // MARK: - Mute & State Controls
    
    public func toggleMute() {
        isMuted.toggle()
    }
    
    private func handleMuteStateChanged() {
        if isMuted {
            if state == .recording {
                concludeCommandRecording()
            }
            stopBackgroundWakeWordListening()
            transition(to: .muted)
        } else {
            transition(to: .listening)
            if isWakeWordEnabled {
                startBackgroundWakeWordListening()
            }
        }
    }
    
    // MARK: - Lifecycle Observers
    
    private func setupLifecycleObservers() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemSleep()
            }
        }
        
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemWake()
            }
        }
        
        NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleAudioConfigurationChange()
            }
        }
    }
    
    public func handleSystemSleep() {
        print("💤 [VoiceActivationEngine] System sleep detected — pausing audio engine.")
        stopBackgroundWakeWordListening()
        voiceService.stopRecording()
    }
    
    public func handleSystemWake() {
        print("☀️ [VoiceActivationEngine] System wake detected — settling CoreAudio before re-arming.")
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if !self.isExternalCaptureActive && self.isWakeWordEnabled && !self.isMuted {
                self.startBackgroundWakeWordListening()
            }
        }
    }
    
    public func handleAudioConfigurationChange() {
        print("🎧 [VoiceActivationEngine] Audio route or hardware configuration changed.")
        Task { @MainActor in
            if !self.isExternalCaptureActive && self.state != .recording && self.isWakeWordEnabled && !self.isMuted {
                self.voiceService.stopIdleListening()
                try? await Task.sleep(nanoseconds: 200_000_000)
                self.voiceService.startIdleListening()
            }
        }
    }
    
    public func transition(to newState: ActivationState) {
        guard self.state != newState else { return }
        self.state = newState
        onStateChanged?(newState)
    }
}
