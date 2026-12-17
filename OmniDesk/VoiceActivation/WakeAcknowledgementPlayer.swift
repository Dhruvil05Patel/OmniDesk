//
//  WakeAcknowledgementPlayer.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 01/11/26.
//

import AVFoundation
import Combine
import Foundation

/// Item representing an installed system TTS voice available for selection in OmniDesk.
public nonisolated struct AvailableVoiceItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let language: String
    public let quality: String
    
    public init(id: String, name: String, language: String, quality: String) {
        self.id = id
        self.name = name
        self.language = language
        self.quality = quality
    }
}

/// Handles instantaneous spoken wake acknowledgements ("Yes boss") and human-sounding dynamic voice responses with echo suppression.
@MainActor
public final class WakeAcknowledgementPlayer: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    
    public static let shared = WakeAcknowledgementPlayer()
    
    /// Pre-rendered acknowledgment phrase choices.
    public enum AckPhrase: String, CaseIterable, Sendable {
        case yesBoss = "Yes boss"
        case listening = "Listening"
        case rightHere = "Right here"
        case onIt = "On it"
    }
    
    private nonisolated static let noveltyVoiceTokens: Set<String> = [
        "zarvox", "trinoids", "bubbles", "bells", "boing",
        "badnews", "bad news", "goodnews", "good news",
        "albert", "fred", "junior", "kathy", "ralph",
        "whisper", "organ", "cellos", "princess", "deranged",
        "hysterical", "bahh", "jester", "superstar", "wobble"
    ]
    
    @Published public private(set) var isAudioOutputPlaying: Bool = false
    @Published public private(set) var orpheusTermsRequired: Bool = false
    @Published public private(set) var lastTTSProviderUsed: String = "Apple Voice"
    @Published public var selectedPhrase: AckPhrase = .yesBoss
    @Published public var randomizePhrase: Bool = false
    @Published public var ttsConfig: TTSVoiceConfig = .loadPersisted()
    
    public var orpheusService: any OrpheusSpeechProviding {
        didSet {
            hasCustomOrpheusService = true
        }
    }
    public var allowCloudSynthesisInTests: Bool = false
    
    private var hasCustomOrpheusService: Bool = false
    private let speechSynthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var onPlaybackFinished: (@MainActor () -> Void)?
    private var synthesisTask: Task<Void, Never>?
    private var playbackGeneration: UUID = UUID()
    private var activeUtterance: AVSpeechUtterance?
    
    /// Statically cached default voice instance to prevent repeated synchronous XPC IPC calls to speechsynthesisd
    private static let defaultVoice: AVSpeechSynthesisVoice? = AVSpeechSynthesisVoice(language: "en-US")
    
    /// Cached voice map for instantaneous lookup
    private var cachedVoices: [String: AVSpeechSynthesisVoice] = [:]
    
    /// The mandatory refractory cooldown period in seconds following audio output before listening re-arms.
    public let refractoryCooldownSeconds: TimeInterval = 0.5
    
    public convenience override init() {
        self.init(orpheusService: nil)
    }
    
    public init(orpheusService: (any OrpheusSpeechProviding)?) {
        if let orpheusService {
            self.orpheusService = orpheusService
            self.hasCustomOrpheusService = true
        } else {
            self.orpheusService = GroqOrpheusTTSService()
            self.hasCustomOrpheusService = false
        }
        super.init()
        speechSynthesizer.delegate = self
        preloadVoiceCache()
    }
    
    private func preloadVoiceCache() {
        for voice in AVSpeechSynthesisVoice.speechVoices() {
            cachedVoices[voice.identifier] = voice
        }
    }
    
    /// Detects robotic macOS novelty and legacy Eloquence voices that should never be selected by default.
    public nonisolated static func isRoboticNoveltyVoice(identifier: String, name: String) -> Bool {
        let idLower = identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let nameLower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        
        if idLower.contains("com.apple.eloquence") || idLower.contains("novelty") {
            return true
        }
        
        if noveltyVoiceTokens.contains(nameLower) {
            return true
        }
        
        let compactName = nameLower.replacingOccurrences(of: " ", with: "")
        if noveltyVoiceTokens.contains(compactName) {
            return true
        }
        
        if let idSuffix = idLower.split(separator: ".").last.map(String.init),
           noveltyVoiceTokens.contains(idSuffix) {
            return true
        }
        
        return false
    }
    
    /// Ranks available Apple voices: `.premium` -> `.enhanced` (prioritizing `en-US`/`en-IN`/`en-GB` & `com.apple.siri.natural.*`) -> non-novelty `.default` (preferring non-`super-compact`).
    public nonisolated static func selectBestLocalVoice(from voices: [AVSpeechSynthesisVoice]) -> AVSpeechSynthesisVoice? {
        guard !voices.isEmpty else { return nil }
        return voices.min { lhs, rhs in
            let lRank = voiceRankTuple(for: lhs)
            let rRank = voiceRankTuple(for: rhs)
            if lRank != rRank {
                return lRank > rRank
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
    
    /// Returns the best installed natural Apple voice on the current system.
    public func bestLocalNaturalVoice() -> AVSpeechSynthesisVoice? {
        let pool = cachedVoices.isEmpty ? AVSpeechSynthesisVoice.speechVoices() : Array(cachedVoices.values)
        return Self.selectBestLocalVoice(from: pool)
    }
    
    private nonisolated static func voiceRankTuple(for voice: AVSpeechSynthesisVoice) -> (Int, Int, Int, Int, Int, Int) {
        let idLower = voice.identifier.lowercased()
        let nameLower = voice.name.lowercased()
        
        let englishPriority = voice.language.hasPrefix("en") ? 1 : 0
        let nonNovelty = isRoboticNoveltyVoice(identifier: voice.identifier, name: voice.name) ? 0 : 1
        
        let qualityRank: Int
        switch voice.quality {
        case .premium:
            qualityRank = 3
        case .enhanced:
            qualityRank = 2
        default:
            qualityRank = 1
        }
        
        let nonSuperCompactRank = idLower.contains("super-compact") ? 0 : 1
        let siriNaturalRank = (idLower.contains("com.apple.siri.natural") || nameLower.contains("siri")) ? 1 : 0
        
        let localeRank: Int
        switch voice.language {
        case "en-US": localeRank = 4
        case "en-IN", "en-GB": localeRank = 3
        case "en-AU": localeRank = 2
        default: localeRank = voice.language.hasPrefix("en") ? 1 : 0
        }
        
        return (englishPriority, nonNovelty, qualityRank, nonSuperCompactRank, siriNaturalRank, localeRank)
    }
    
    /// Returns installed candidate voices sorted by naturalness (`.premium` -> `.enhanced` -> non-novelty `.default`).
    public func fetchAvailableVoices() -> [AvailableVoiceItem] {
        let allVoices = AVSpeechSynthesisVoice.speechVoices()
        let relevantLanguages = Set(["en-US", "en-GB", "en-AU", "en-IN", "hi-IN", "gu-IN"])
        
        let filtered = allVoices.filter { relevantLanguages.contains($0.language) || $0.language.hasPrefix("en-") }
        let nonNovelty = filtered.filter { !Self.isRoboticNoveltyVoice(identifier: $0.identifier, name: $0.name) }
        let candidates = nonNovelty.isEmpty ? filtered : nonNovelty
        
        let sorted = candidates.sorted { lhs, rhs in
            let lRank = Self.voiceRankTuple(for: lhs)
            let rRank = Self.voiceRankTuple(for: rhs)
            if lRank != rRank {
                return lRank > rRank
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        
        return sorted.map { voice in
            let qualityStr: String
            switch voice.quality {
            case .enhanced: qualityStr = "Enhanced"
            case .premium: qualityStr = "Premium"
            default: qualityStr = "Standard"
            }
            return AvailableVoiceItem(
                id: voice.identifier,
                name: voice.name,
                language: voice.language,
                quality: qualityStr
            )
        }
    }
    
    /// Updates the active TTS voice and echo cancellation configuration.
    public func updateTTSConfig(_ newConfig: TTSVoiceConfig) {
        self.ttsConfig = newConfig
        newConfig.persist()
        VoiceService.shared.setEchoCancellationEnabled(newConfig.isEchoCancellationEnabled)
    }
    
    /// Plays an instantaneous wake acknowledgement ("Yes boss") and triggers a callback when the audio and cooldown finish.
    public func playWakeAcknowledgement(completion: (@MainActor () -> Void)? = nil) {
        resetInFlightAudioOnly()
        let generation = UUID()
        self.playbackGeneration = generation
        self.onPlaybackFinished = completion
        self.isAudioOutputPlaying = true
        
        let phraseToSpeak: String
        if randomizePhrase {
            phraseToSpeak = AckPhrase.allCases.randomElement()?.rawValue ?? selectedPhrase.rawValue
        } else {
            phraseToSpeak = selectedPhrase.rawValue
        }
        
        // 1. Check for bundled pre-rendered audio asset first (for instant <10ms latency)
        let assetName = phraseToSpeak.lowercased().replacingOccurrences(of: " ", with: "_")
        let candidateURLs: [URL?] = [
            Bundle.main.url(forResource: assetName, withExtension: "caf"),
            Bundle.main.resourceURL?.appendingPathComponent("\(assetName).caf"),
            Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/\(assetName).caf"),
            Bundle(for: WakeAcknowledgementPlayer.self).url(forResource: assetName, withExtension: "caf"),
            URL(fileURLWithPath: "OmniDesk/\(assetName).caf")
        ]
        
        for candidate in candidateURLs.compactMap({ $0 }) {
            if FileManager.default.fileExists(atPath: candidate.path) {
                do {
                    let player = try AVAudioPlayer(contentsOf: candidate)
                    player.delegate = self
                    player.prepareToPlay()
                    player.play()
                    self.audioPlayer = player
                    self.lastTTSProviderUsed = "Bundled Studio Clip"
                    return
                } catch {
                    print("⚠️ Pre-rendered audio playback failed: \(error)")
                }
            }
        }
        
        // 2. High-quality natural local speech synthesizer fallback
        speakWithAppleSynthesizer(phraseToSpeak, generation: generation)
    }
    
    /// Vocalizes arbitrary feedback text using Groq Orpheus HD (when enabled) with <5ms fallback to natural Apple Speech.
    public func speakText(_ text: String, completion: (@MainActor () -> Void)? = nil) {
        speakInternal(text, bypassEnabledGuard: false, completion: completion)
    }
    
    /// Auditions the currently selected voice & provider configuration from Settings.
    public func previewCurrentVoice(sampleText: String = "Hi, I'm OmniDesk. Ready to help on your Mac.") {
        speakInternal(sampleText, bypassEnabledGuard: true, completion: nil)
    }
    
    private func speakInternal(_ text: String, bypassEnabledGuard: Bool, completion: (@MainActor () -> Void)?) {
        guard !text.isEmpty else {
            completion?()
            return
        }
        
        // Respect user setting: if voice feedback is disabled, skip speech unless explicitly previewing
        guard bypassEnabledGuard || ttsConfig.isVoiceFeedbackEnabled else {
            completion?()
            return
        }
        
        resetInFlightAudioOnly()
        let generation = UUID()
        self.playbackGeneration = generation
        self.onPlaybackFinished = completion
        self.isAudioOutputPlaying = true
        
        let isOfflineLocked = AIProviderRouter.shared.currentConfigurationSnapshot().offlineLocalOnlyMode
        let shouldTryOrpheus = !isOfflineLocked
            && ttsConfig.providerMode != .appleSystem
            && (!Self.isRunningUnderXCTest || hasCustomOrpheusService || allowCloudSynthesisInTests)
        
        guard shouldTryOrpheus else {
            speakWithAppleSynthesizer(text, generation: generation)
            return
        }
        
        let chosenVoice = ttsConfig.orpheusVoiceName
        synthesisTask = Task { @MainActor [weak self] in
            guard let self, self.playbackGeneration == generation else { return }
            do {
                let wavData = try await self.orpheusService.synthesizeSpeech(text: text, voice: chosenVoice)
                guard !Task.isCancelled, self.playbackGeneration == generation else { return }
                
                let player = try AVAudioPlayer(data: wavData)
                player.delegate = self
                guard player.prepareToPlay(), player.play() else {
                    self.speakWithAppleSynthesizer(text, generation: generation)
                    return
                }
                self.audioPlayer = player
                self.orpheusTermsRequired = false
                self.lastTTSProviderUsed = "Groq Orpheus (\(chosenVoice.capitalized))"
            } catch let error as OrpheusTTSError {
                guard !Task.isCancelled, self.playbackGeneration == generation else { return }
                if case .termsAcceptanceRequired = error {
                    self.orpheusTermsRequired = true
                }
                self.speakWithAppleSynthesizer(text, generation: generation)
            } catch {
                guard !Task.isCancelled, self.playbackGeneration == generation else { return }
                self.speakWithAppleSynthesizer(text, generation: generation)
            }
        }
    }
    
    private func speakWithAppleSynthesizer(_ text: String, generation: UUID) {
        guard playbackGeneration == generation else { return }
        
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = ttsConfig.speechRate
        utterance.pitchMultiplier = ttsConfig.pitchMultiplier
        utterance.volume = 1.0
        utterance.preUtteranceDelay = 0.08 // Allows CoreAudio AudioQueue to buffer initial packets before DAC starts rendering
        
        let resolvedVoice: AVSpeechSynthesisVoice?
        if let voiceId = ttsConfig.selectedVoiceIdentifier, let customVoice = cachedVoices[voiceId] {
            resolvedVoice = customVoice
        } else {
            resolvedVoice = bestLocalNaturalVoice() ?? Self.defaultVoice
        }
        utterance.voice = resolvedVoice
        
        if let voiceName = resolvedVoice?.name, !voiceName.isEmpty {
            lastTTSProviderUsed = "Apple Voice (\(voiceName))"
        } else {
            lastTTSProviderUsed = "Apple Voice"
        }
        
        activeUtterance = utterance
        speechSynthesizer.speak(utterance)
    }
    
    /// Stops any ongoing playback immediately and clears the audio lock.
    public func stopAllPlayback() {
        resetInFlightAudioOnly()
        isAudioOutputPlaying = false
        onPlaybackFinished = nil
    }
    
    private func resetInFlightAudioOnly() {
        playbackGeneration = UUID()
        synthesisTask?.cancel()
        synthesisTask = nil
        activeUtterance = nil
        audioPlayer?.delegate = nil
        audioPlayer?.stop()
        audioPlayer = nil
        if speechSynthesizer.isSpeaking {
            speechSynthesizer.stopSpeaking(at: .immediate)
        }
    }
    
    private static var isRunningUnderXCTest: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }
    
    // MARK: - AVSpeechSynthesizerDelegate
    
    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let utteranceId = ObjectIdentifier(utterance)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.activeUtterance.map(ObjectIdentifier.init) == utteranceId else { return }
            self.activeUtterance = nil
            self.handlePlaybackCompleted(generation: self.playbackGeneration)
        }
    }
    
    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let utteranceId = ObjectIdentifier(utterance)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.activeUtterance.map(ObjectIdentifier.init) == utteranceId else { return }
            self.activeUtterance = nil
            self.handlePlaybackCompleted(generation: self.playbackGeneration)
        }
    }
    
    // MARK: - AVAudioPlayerDelegate
    
    public nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let playerId = ObjectIdentifier(player)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.audioPlayer.map(ObjectIdentifier.init) == playerId else { return }
            self.audioPlayer = nil
            self.handlePlaybackCompleted(generation: self.playbackGeneration)
        }
    }
    
    // MARK: - Cooldown & AudioQueue Drain Barrier
    
    private func handlePlaybackCompleted(generation: UUID) {
        Task { @MainActor in
            // 1. Wait until synthesizer finishes actively generating frames
            while self.speechSynthesizer.isSpeaking {
                guard self.playbackGeneration == generation else { return }
                try? await Task.sleep(nanoseconds: 50_000_000) // 50ms polling
            }
            
            // 2. Enforce the hardware audio drain barrier + refractory cooldown
            // Ensures physical CoreAudio DAC buffers drain completely before input capture starts
            try? await Task.sleep(nanoseconds: UInt64(self.refractoryCooldownSeconds * 1_000_000_000))
            
            guard self.playbackGeneration == generation else { return }
            self.isAudioOutputPlaying = false
            let callback = self.onPlaybackFinished
            self.onPlaybackFinished = nil
            callback?()
        }
    }
}
