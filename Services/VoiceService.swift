//
//  VoiceService.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 31/03/26.
//

import Foundation
import Combine
import Speech
import AVFoundation
import os

enum VoiceState: Equatable {
    case idle
    case idleListening
    case recording
    case permissionDenied(String)
}

/// Lock-guarded, Sendable bridge shared between `@MainActor` `VoiceService` and the real-time CoreAudio I/O thread.
private final class TapBridge: @unchecked Sendable {
    private var lock = os_unfair_lock()
    private var isListening: Bool = false
    private var isRecording: Bool = false
    private var isWakeWordStreaming: Bool = false
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var wakeRingBuffer: AudioRingBuffer?
    private var resampleScratch: [Float] = []
    let commandAccumulator: CommandAudioAccumulator
    
    init(commandAccumulator: CommandAudioAccumulator) {
        self.commandAccumulator = commandAccumulator
        self.resampleScratch.reserveCapacity(1024)
    }
    
    func setRingBuffer(_ buffer: AudioRingBuffer) {
        os_unfair_lock_lock(&lock)
        wakeRingBuffer = buffer
        os_unfair_lock_unlock(&lock)
    }
    
    func setListening(_ listening: Bool) {
        os_unfair_lock_lock(&lock)
        isListening = listening
        os_unfair_lock_unlock(&lock)
    }
    
    func setWakeWordStreaming(_ streaming: Bool) {
        os_unfair_lock_lock(&lock)
        isWakeWordStreaming = streaming
        os_unfair_lock_unlock(&lock)
    }
    
    func setRecording(_ recording: Bool, request: SFSpeechAudioBufferRecognitionRequest?) {
        os_unfair_lock_lock(&lock)
        isRecording = recording
        recognitionRequest = request
        os_unfair_lock_unlock(&lock)
    }
    
    func clearRecognitionRequest() {
        os_unfair_lock_lock(&lock)
        let req = recognitionRequest
        recognitionRequest = nil
        isRecording = false
        os_unfair_lock_unlock(&lock)
        req?.endAudio()
    }
    
    func processAudioBuffer(_ buffer: AVAudioPCMBuffer, fallbackSampleRate: Double) {
        guard buffer.frameLength > 0,
              buffer.audioBufferList.pointee.mBuffers.mDataByteSize > 0,
              let channelData = buffer.floatChannelData?[0] else {
            return
        }
        
        os_unfair_lock_lock(&lock)
        let listening = isListening
        let recording = isRecording
        let wakeStreaming = isWakeWordStreaming
        let request = recognitionRequest
        os_unfair_lock_unlock(&lock)
        
        guard listening else { return }
        
        if recording {
            request?.append(buffer)
        }
        
        guard recording || wakeStreaming else { return }
        
        let hwRate = buffer.format.sampleRate > 0 ? buffer.format.sampleRate : fallbackSampleRate
        os_unfair_lock_lock(&lock)
        let ringBuffer = wakeRingBuffer
        commandAccumulator.resample(
            rawPtr: channelData,
            count: Int(buffer.frameLength),
            from: hwRate,
            to: 16000.0,
            into: &resampleScratch
        )
        let resampledCount = resampleScratch.count
        if recording && resampledCount > 0 {
            resampleScratch.withUnsafeBufferPointer { ptr in
                if let base = ptr.baseAddress {
                    commandAccumulator.appendResampled(samples: base, count: resampledCount)
                }
            }
        }
        if let ringBuffer, resampledCount > 0 {
            resampleScratch.withUnsafeBufferPointer { ptr in
                if let base = ptr.baseAddress {
                    ringBuffer.append(samples: base, count: resampledCount)
                }
            }
        }
        os_unfair_lock_unlock(&lock)
    }
}

@MainActor
class VoiceService: ObservableObject {
    
    public static let shared = VoiceService()
    
    private init() {
        self.tapBridge = TapBridge(commandAccumulator: self.commandAccumulator)
    }
    
    private let speechRecognizer = SFSpeechRecognizer()
    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var finalizationContinuation: CheckedContinuation<String, Never>?
    private var latestTranscript: String = ""
    private var isTapInstalled: Bool = false
    private var isTransitioning: Bool = false
    private var isMixerConnectedForAEC: Bool = false
    private weak var attachedRingBuffer: AudioRingBuffer?
    private var wantsIdleListening: Bool = false
    
    public func attachWakeRingBuffer(_ buffer: AudioRingBuffer) {
        attachedRingBuffer = buffer
        tapBridge.setRingBuffer(buffer)
    }
    private var isListening: Bool = false {
        didSet {
            tapBridge.setListening(isListening)
        }
    }
    private var levelTimer: Timer?
    private let tapBridge: TapBridge
    
    /// Dedicated in-memory 16kHz PCM audio accumulator for WhisperKit on-device STT.
    public let commandAccumulator = CommandAudioAccumulator()
    
    @Published var recognizedText: String = ""
    @Published var state: VoiceState = .idle
    @Published var audioLevel: Float = 0.0
    
    /// Extracts accumulated command audio samples and resets the buffer.
    public func extractAccumulatedCommandAudio() -> [Float] {
        return commandAccumulator.extractAndReset()
    }
    
    func toggleRecording() {
        if state == .recording {
            stopRecording()
        } else {
            startRecording()
        }
    }
    
    // MARK: - Idle Background Listening (Wake Word Mode)
    
    /// Starts low-power background microphone capture feeding the shared AudioRingBuffer for wake-word detection.
    /// Runs strictly on-device without allocating an SFSpeechAudioBufferRecognitionRequest.
    func startIdleListening() {
        guard !VoiceActivationEngine.shared.isExternalCaptureActive else {
            return
        }
        wantsIdleListening = true
        guard !isTransitioning else { return }
        guard state != .recording else { return }
        if isTapInstalled && audioEngine.isRunning {
            self.state = .idleListening
            self.isListening = true
            tapBridge.setWakeWordStreaming(true)
            return
        }
        
        isTransitioning = true
        
        if #available(macOS 14.0, *) {
            AVAudioApplication.requestRecordPermission { [weak self] granted in
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.isTransitioning = false
                    guard self.wantsIdleListening, self.state != .recording else { return }
                    if granted {
                        self.beginAudioEngineIdleListening()
                    } else {
                        self.state = .permissionDenied("Microphone permission denied.")
                    }
                }
            }
        } else {
            isTransitioning = false
            guard wantsIdleListening else { return }
            beginAudioEngineIdleListening()
        }
    }
    
    // MARK: - VoiceProcessingIO Acoustic Echo Cancellation (AEC)
    
    private func configureVoiceProcessingAEC(inputNode: AVAudioInputNode) {
        let isAECEnabled = TTSVoiceConfig.loadPersisted().isEchoCancellationEnabled
        applyVoiceProcessing(enabled: isAECEnabled, to: inputNode)
    }
    
    private func applyVoiceProcessing(enabled: Bool, to inputNode: AVAudioInputNode) {
        do {
            if inputNode.isVoiceProcessingEnabled != enabled {
                try inputNode.setVoiceProcessingEnabled(enabled)
            }
            let mixer = audioEngine.mainMixerNode
            if enabled && inputNode.isVoiceProcessingEnabled {
                // Connect a silent zero-volume mixer -> outputNode so VoiceProcessingIO downlink receives valid sample timestamps
                mixer.outputVolume = 0.0
                if !isMixerConnectedForAEC {
                    audioEngine.connect(mixer, to: audioEngine.outputNode, format: nil)
                    isMixerConnectedForAEC = true
                }
            } else if isMixerConnectedForAEC || !audioEngine.outputConnectionPoints(for: mixer, outputBus: 0).isEmpty {
                audioEngine.disconnectNodeOutput(mixer)
                isMixerConnectedForAEC = false
            }
        } catch {
            // Some aggregate or virtual CoreAudio drivers do not support VoiceProcessingIO
            print("ℹ️ VoiceProcessingIO AEC not supported on active audio device: \(error.localizedDescription)")
        }
    }
    
    /// Dynamically enables or disables hardware DSP acoustic echo cancellation while stopped (per AVAudioIONode contract).
    public func setEchoCancellationEnabled(_ enabled: Bool) {
        let wasRecording = (state == .recording)
        let wasIdleListening = (state == .idleListening)
        
        if isTapInstalled || audioEngine.isRunning {
            teardownAudioEngineToIdle(keepRecognitionTask: wasRecording)
        }
        
        applyVoiceProcessing(enabled: enabled, to: audioEngine.inputNode)
        
        if wasRecording {
            prepareAndStartEngine(targetState: .recording)
        } else if wasIdleListening {
            prepareAndStartEngine(targetState: .idleListening)
        }
    }
    
    private func beginAudioEngineIdleListening() {
        if isTapInstalled && audioEngine.isRunning {
            self.state = .idleListening
            self.isListening = true
            tapBridge.setWakeWordStreaming(true)
            tapBridge.setRecording(false, request: nil)
            return
        }
        prepareAndStartEngine(targetState: .idleListening)
    }
    
    /// Stops idle background listening completely, releasing the CoreAudio input tap.
    func stopIdleListening() {
        wantsIdleListening = false
        guard state == .idleListening || (isTapInstalled && state != .recording) else { return }
        teardownAudioEngineToIdle()
    }
    
    /// Immediately stops recording and tears down the `AVAudioEngine` input tap so external ScreenCaptureKit capture owns the mic cleanly.
    func releaseMicrophoneForExternalCapture() {
        teardownAudioEngineToIdle(keepRecognitionTask: false)
    }

    // MARK: - Active Command Recording (Dictation Mode)
    
    func startRecording() {
        guard !isTransitioning else { return }
        guard !VoiceActivationEngine.shared.isExternalCaptureActive else { return }
        
        if state == .recording {
            stopRecording()
        }
        
        let config = WhisperKitEngine.shared.currentConfig()
        let isOfflineLocked = AIProviderRouter.shared.currentConfigurationSnapshot().offlineLocalOnlyMode
        let whisperReady = WhisperKitEngine.shared.hasModelWeightsLoaded
        let needsSystemSpeech: Bool = {
            if isOfflineLocked && config.selectedEngine == .whisperKit && whisperReady {
                return false
            }
            return (config.selectedEngine == .appleSystem)
                || !whisperReady
                || (!isOfflineLocked && config.fallbackToSystemSpeech)
        }()

        if isOfflineLocked && needsSystemSpeech && speechRecognizer?.supportsOnDeviceRecognition != true {
            self.state = .permissionDenied("Offline Local-Only Mode requires downloaded WhisperKit weights or macOS on-device Dictation assets for this locale.")
            return
        }
        
        if !needsSystemSpeech || SFSpeechRecognizer.authorizationStatus() == .authorized {
            requestMicrophoneAndRecord()
            return
        }
        
        isTransitioning = true
        
        // Request Speech Recognition Authorization
        SFSpeechRecognizer.requestAuthorization { [weak self] speechStatus in
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.isTransitioning = false
                
                switch speechStatus {
                case .authorized:
                    self.requestMicrophoneAndRecord()
                case .denied:
                    self.state = .permissionDenied("Speech recognition permission denied. Enable OmniDesk in System Settings > Privacy & Security.")
                case .restricted:
                    self.state = .permissionDenied("Speech recognition is restricted on this device.")
                case .notDetermined:
                    self.state = .permissionDenied("Speech recognition permission was not granted.")
                @unknown default:
                    self.state = .permissionDenied("Unknown Speech Recognition authorization status.")
                }
            }
        }
    }
    
    private func requestMicrophoneAndRecord() {
        if #available(macOS 14.0, *) {
            AVAudioApplication.requestRecordPermission { [weak self] granted in
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    if granted {
                        self.beginAudioEngineRecording()
                    } else {
                        self.state = .permissionDenied("Microphone access denied. Enable OmniDesk in System Settings > Privacy & Security > Microphone.")
                    }
                }
            }
        } else {
            beginAudioEngineRecording()
        }
    }
    
    private func beginAudioEngineRecording() {
        // Reset state, text & command accumulator
        recognizedText = ""
        latestTranscript = ""
        audioLevel = 0.0
        commandAccumulator.reset()
        
        cancelPendingFinalization()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        
        let config = WhisperKitEngine.shared.currentConfig()
        let isOfflineLocked = AIProviderRouter.shared.currentConfigurationSnapshot().offlineLocalOnlyMode
        let whisperReady = WhisperKitEngine.shared.hasModelWeightsLoaded
        let shouldAttachSystemSpeech: Bool = {
            if isOfflineLocked && config.selectedEngine == .whisperKit && whisperReady {
                return false
            }
            return (config.selectedEngine == .appleSystem)
                || !whisperReady
                || (!isOfflineLocked && config.fallbackToSystemSpeech)
        }()

        if isOfflineLocked && shouldAttachSystemSpeech && speechRecognizer?.supportsOnDeviceRecognition != true {
            self.state = .permissionDenied("Offline Local-Only Mode blocked network speech streaming because on-device Apple Speech is unavailable for this locale.")
            return
        }
        
        if shouldAttachSystemSpeech && SFSpeechRecognizer.authorizationStatus() == .authorized {
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            if isOfflineLocked {
                request.requiresOnDeviceRecognition = true
            }
            self.recognitionRequest = request
            
            recognitionTask = speechRecognizer?.recognitionTask(with: request) { [weak self] result, error in
                let formatted = result?.bestTranscription.formattedString
                let isFinal = result?.isFinal ?? false
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    if let formatted = formatted, !formatted.isEmpty {
                        self.latestTranscript = formatted
                        self.recognizedText = formatted
                    }
                    if isFinal || error != nil {
                        if let continuation = self.finalizationContinuation {
                            self.finalizationContinuation = nil
                            continuation.resume(returning: self.latestTranscript.isEmpty ? self.recognizedText : self.latestTranscript)
                        }
                    }
                }
            }
        }
        
        // If tap is already active from background idle listening, seamlessly transition
        if isTapInstalled && audioEngine.isRunning {
            self.state = .recording
            self.isListening = true
            tapBridge.setWakeWordStreaming(VoiceActivationEngine.shared.isWakeWordEnabled && !VoiceActivationEngine.shared.isMuted)
            tapBridge.setRecording(true, request: self.recognitionRequest)
            startLevelPolling()
            return
        }
        
        prepareAndStartEngine(targetState: .recording)
    }
    
    private func prepareAndStartEngine(targetState: VoiceState) {
        let inputNode = audioEngine.inputNode
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        if isTapInstalled {
            inputNode.removeTap(onBus: 0)
            isTapInstalled = false
        }
        
        configureVoiceProcessingAEC(inputNode: inputNode)
        audioEngine.prepare()
        
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        guard recordingFormat.sampleRate > 0 && recordingFormat.channelCount > 0 else {
            print("❌ CoreAudio device not ready. SampleRate is 0.")
            self.state = .permissionDenied("Microphone not ready. Please check System Settings > Privacy & Security > Microphone.")
            return
        }
        
        self.isListening = true
        tapBridge.setWakeWordStreaming(targetState == .idleListening || (VoiceActivationEngine.shared.isWakeWordEnabled && !VoiceActivationEngine.shared.isMuted))
        tapBridge.setRecording(targetState == .recording, request: targetState == .recording ? self.recognitionRequest : nil)
        
        let fallbackRate = recordingFormat.sampleRate
        let bridge = self.tapBridge
        
        // Real-Time Audio Tap: lock-guarded Sendable bridge, zero @MainActor reads on CoreAudio thread
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak bridge] (buffer: AVAudioPCMBuffer, _: AVAudioTime) in
            bridge?.processAudioBuffer(buffer, fallbackSampleRate: fallbackRate)
        }
        isTapInstalled = true
        
        audioEngine.prepare()
        do {
            try audioEngine.start()
            self.state = targetState
            if targetState == .recording {
                startLevelPolling()
            }
        } catch {
            print("❌ Audio Engine Start Error (\(targetState)):", error)
            self.state = .permissionDenied("Could not start microphone: \(error.localizedDescription)")
            self.isListening = false
            tapBridge.setRecording(false, request: nil)
            if isTapInstalled {
                inputNode.removeTap(onBus: 0)
                isTapInstalled = false
            }
        }
    }
    
    private func startLevelPolling() {
        levelTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            guard let self = self, self.state == .recording else { return }
            let currentLevel = (attachedRingBuffer ?? VoiceActivationEngine.shared.ringBuffer).currentRMS(windowSamples: 1024)
            self.audioLevel = currentLevel
        }
        timer.tolerance = 0.015
        levelTimer = timer
    }
    
    private func stopLevelPolling() {
        levelTimer?.invalidate()
        levelTimer = nil
        self.audioLevel = 0.0
    }
    
    private func cancelPendingFinalization() {
        if let continuation = finalizationContinuation {
            finalizationContinuation = nil
            continuation.resume(returning: latestTranscript.isEmpty ? recognizedText : latestTranscript)
        }
    }
    
    private func releaseInputEngine() {
        self.wantsIdleListening = false
        self.isListening = false
        tapBridge.setWakeWordStreaming(false)
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        if isTapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            isTapInstalled = false
        }
        self.state = .idle
    }
    
    private func teardownAudioEngineToIdle(keepRecognitionTask: Bool = false) {
        stopLevelPolling()
        tapBridge.clearRecognitionRequest()
        self.recognitionRequest = nil
        if !keepRecognitionTask {
            cancelPendingFinalization()
            recognitionTask?.cancel()
            recognitionTask = nil
        }
        releaseInputEngine()
    }
    
    /// Ends audio capture and awaits up to 600ms for `SFSpeechRecognizer` to deliver the final transcription before finishing.
    public func stopRecordingAndFinalize() async -> String {
        guard state == .recording || isTapInstalled || audioEngine.isRunning else {
            return latestTranscript.isEmpty ? recognizedText : latestTranscript
        }
        
        stopLevelPolling()
        tapBridge.clearRecognitionRequest()
        self.recognitionRequest = nil
        
        // Drop back to idleListening if wake word is enabled, otherwise release hardware immediately
        if VoiceActivationEngine.shared.isWakeWordEnabled
            && !VoiceActivationEngine.shared.isMuted
            && !VoiceActivationEngine.shared.isExternalCaptureActive {
            self.state = .idleListening
            self.isListening = true
            tapBridge.setWakeWordStreaming(true)
        } else {
            releaseInputEngine()
        }
        
        guard let task = self.recognitionTask else {
            return latestTranscript.isEmpty ? recognizedText : latestTranscript
        }
        
        let finalized: String = await withCheckedContinuation { continuation in
            self.finalizationContinuation = continuation
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 600_000_000)
                if let pending = self?.finalizationContinuation {
                    self?.finalizationContinuation = nil
                    let best = (self?.latestTranscript.isEmpty == false ? self?.latestTranscript : self?.recognizedText) ?? ""
                    pending.resume(returning: best)
                }
            }
        }
        
        task.finish()
        if self.recognitionTask === task {
            self.recognitionTask = nil
        }
        return finalized
    }
    
    func stopRecording() {
        guard state == .recording || isTapInstalled || audioEngine.isRunning else {
            return
        }
        
        stopLevelPolling()
        
        // 1. Signal clean end of audio stream to speech recognizer
        tapBridge.clearRecognitionRequest()
        recognitionRequest = nil
        cancelPendingFinalization()
        recognitionTask?.cancel()
        recognitionTask = nil
        
        // 2. If wake word is enabled and not muted, seamlessly drop back to idle listening
        if VoiceActivationEngine.shared.isWakeWordEnabled
            && !VoiceActivationEngine.shared.isMuted
            && !VoiceActivationEngine.shared.isExternalCaptureActive {
            self.state = .idleListening
            self.isListening = true
            tapBridge.setWakeWordStreaming(true)
            return
        }
        
        // 3. Otherwise completely tear down audio tap and engine
        releaseInputEngine()
    }
}
