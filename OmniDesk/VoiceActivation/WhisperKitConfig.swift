//
//  WhisperKitConfig.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 02/11/26.
//

import Foundation

/// Available Whisper model variants optimized for Apple Silicon Core ML and Apple Neural Engine (ANE).
public nonisolated enum WhisperModelTier: String, CaseIterable, Identifiable, Sendable {
    case tiny = "openai_whisper-tiny"
    case base = "openai_whisper-base"
    case small = "openai_whisper-small"
    
    public var id: String { rawValue }
    
    public var displayName: String {
        switch self {
        case .tiny:
            return "Whisper Tiny (~75 MB)"
        case .base:
            return "Whisper Base (~145 MB, Recommended)"
        case .small:
            return "Whisper Small (~460 MB)"
        }
    }
    
    public var shortName: String {
        switch self {
        case .tiny: return "Tiny"
        case .base: return "Base"
        case .small: return "Small"
        }
    }
    
    public var description: String {
        switch self {
        case .tiny:
            return "Ultra-low latency (<80ms). Ideal for short English-dominant voice commands."
        case .base:
            return "Balanced accuracy and speed (<150ms on ANE). Reliable on Hindi, Gujarati & Hinglish."
        case .small:
            return "Maximum linguistic precision for heavy code-switching and accented dialects (~280ms on ANE)."
        }
    }
    
    public var modelSizeMB: Int {
        switch self {
        case .tiny: return 75
        case .base: return 145
        case .small: return 460
        }
    }

    /// HuggingFace Core ML variant identifier consumed by `Argmax/WhisperKit`.
    public nonisolated var whisperKitVariant: String {
        rawValue
    }
}

/// Target language decoding preferences for WhisperKit tokenization.
public nonisolated enum WhisperLanguageOption: String, CaseIterable, Identifiable, Sendable {
    case auto = "auto"
    case english = "en"
    case hindi = "hi"
    case gujarati = "gu"
    
    public var id: String { rawValue }
    
    public var displayName: String {
        switch self {
        case .auto:
            return "Auto-Detect / Hinglish (Code-Switching)"
        case .english:
            return "English (en)"
        case .hindi:
            return "Hindi (hi - हिन्दी)"
        case .gujarati:
            return "Gujarati (gu - ગુજરાતી)"
        }
    }
    
    public var codeHint: String? {
        return self == .auto ? nil : rawValue
    }
}

/// Configuration settings for on-device WhisperKit transcription.
public nonisolated struct WhisperKitConfig: Sendable, Equatable {
    
    public static let engineTypeKey = "omni_speech_engine_type"
    public static let modelTierKey = "omni_whisper_model_tier"
    public static let languageKey = "omni_whisper_language"
    public static let fallbackToSystemKey = "omni_whisper_fallback_to_system"
    
    public var selectedEngine: SpeechEngineType
    public var modelTier: WhisperModelTier
    public var languageOption: WhisperLanguageOption
    public var fallbackToSystemSpeech: Bool
    public var temperature: Float
    public var sampleRate: Double

    /// Application Support storage directory for on-demand Core ML WhisperKit model weights (kept out of Git).
    public static var modelsBaseDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("OmniDesk", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
            .appendingPathComponent("WhisperKit", isDirectory: true)
    }

    /// Resolves a complete cached Core ML model folder for the given tier inside `baseDirectory` when present on disk.
    public static func resolveCachedModelFolder(
        for tier: WhisperModelTier,
        in baseDirectory: URL = modelsBaseDirectoryURL
    ) -> URL? {
        let fm = FileManager.default
        let hubRepoFolder = baseDirectory
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent("argmaxinc", isDirectory: true)
            .appendingPathComponent("whisperkit-coreml", isDirectory: true)

        var candidateDirectories: [URL] = [
            hubRepoFolder.appendingPathComponent(tier.whisperKitVariant, isDirectory: true),
            baseDirectory.appendingPathComponent(tier.whisperKitVariant, isDirectory: true)
        ]

        for parent in [hubRepoFolder, baseDirectory] {
            if let children = try? fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                for child in children where child.lastPathComponent.localizedCaseInsensitiveContains(tier.whisperKitVariant) {
                    candidateDirectories.append(child)
                }
            }
        }

        for candidate in candidateDirectories {
            guard fm.fileExists(atPath: candidate.path),
                  directoryContainsCompiledCoreML(candidate, fileManager: fm) else {
                continue
            }
            return candidate
        }
        return nil
    }

    /// Computes total disk bytes used by a cached Core ML tier, returning `nil` if not cached.
    public static func cachedModelSizeBytes(
        for tier: WhisperModelTier,
        in baseDirectory: URL = modelsBaseDirectoryURL
    ) -> Int64? {
        guard let folder = resolveCachedModelFolder(for: tier, in: baseDirectory) else {
            return nil
        }
        return directoryAllocatedBytes(folder, fileManager: FileManager.default)
    }

    /// Removes locally cached Core ML weights for the given tier.
    public static func deleteCachedModel(
        for tier: WhisperModelTier,
        in baseDirectory: URL = modelsBaseDirectoryURL
    ) throws {
        let fm = FileManager.default
        let hubRepoFolder = baseDirectory
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent("argmaxinc", isDirectory: true)
            .appendingPathComponent("whisperkit-coreml", isDirectory: true)

        for parent in [hubRepoFolder, baseDirectory] {
            if fm.fileExists(atPath: parent.path) {
                let children = try fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                for child in children where child.lastPathComponent.localizedCaseInsensitiveContains(tier.whisperKitVariant) {
                    try fm.removeItem(at: child)
                }
            }
        }
    }

    private static func directoryContainsCompiledCoreML(_ folder: URL, fileManager: FileManager) -> Bool {
        var isEncoderDir: ObjCBool = false
        var isDecoderDir: ObjCBool = false
        let encoderExists = fileManager.fileExists(atPath: folder.appendingPathComponent("AudioEncoder.mlmodelc").path, isDirectory: &isEncoderDir) && isEncoderDir.boolValue
        let decoderExists = fileManager.fileExists(atPath: folder.appendingPathComponent("TextDecoder.mlmodelc").path, isDirectory: &isDecoderDir) && isDecoderDir.boolValue
        return encoderExists && decoderExists
    }

    private static func directoryAllocatedBytes(_ folder: URL, fileManager: FileManager) -> Int64 {
        guard let enumerator = fileManager.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: []
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               values.isRegularFile == true,
               let fileSize = values.fileSize {
                total += Int64(fileSize)
            }
        }
        return total
    }
    
    public static let `default` = WhisperKitConfig(
        selectedEngine: .appleSystem,
        modelTier: .base,
        languageOption: .auto,
        fallbackToSystemSpeech: true,
        temperature: 0.0,
        sampleRate: 16000.0
    )
    
    public init(
        selectedEngine: SpeechEngineType = .appleSystem,
        modelTier: WhisperModelTier = .base,
        languageOption: WhisperLanguageOption = .auto,
        fallbackToSystemSpeech: Bool = true,
        temperature: Float = 0.0,
        sampleRate: Double = 16000.0
    ) {
        self.selectedEngine = selectedEngine
        self.modelTier = modelTier
        self.languageOption = languageOption
        self.fallbackToSystemSpeech = fallbackToSystemSpeech
        self.temperature = temperature
        self.sampleRate = sampleRate
    }
    
    /// Loads configuration from UserDefaults or returns the default.
    public static func loadPersisted() -> WhisperKitConfig {
        var config = WhisperKitConfig.default
        
        if let engineRaw = UserDefaults.standard.string(forKey: engineTypeKey),
           let engine = SpeechEngineType(rawValue: engineRaw) {
            config.selectedEngine = engine
        }
        
        if let modelRaw = UserDefaults.standard.string(forKey: modelTierKey),
           let tier = WhisperModelTier(rawValue: modelRaw) {
            config.modelTier = tier
        }
        
        if let langRaw = UserDefaults.standard.string(forKey: languageKey),
           let lang = WhisperLanguageOption(rawValue: langRaw) {
            config.languageOption = lang
        }
        
        if UserDefaults.standard.object(forKey: fallbackToSystemKey) != nil {
            config.fallbackToSystemSpeech = UserDefaults.standard.bool(forKey: fallbackToSystemKey)
        }
        
        return config
    }
    
    /// Saves the current configuration to UserDefaults.
    public func persist() {
        UserDefaults.standard.set(selectedEngine.rawValue, forKey: Self.engineTypeKey)
        UserDefaults.standard.set(modelTier.rawValue, forKey: Self.modelTierKey)
        UserDefaults.standard.set(languageOption.rawValue, forKey: Self.languageKey)
        UserDefaults.standard.set(fallbackToSystemSpeech, forKey: Self.fallbackToSystemKey)
    }
}
