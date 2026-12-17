//
//  WhisperKitEngine.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 02/11/26.
//

import Foundation
import Combine
import os

/// Lifecycle state for on-demand local WhisperKit Core ML weight management.
public nonisolated enum WhisperModelDownloadState: Sendable, Equatable {
    case notDownloaded
    case downloading(progress: Double)
    case compilingCoreML
    case ready(sizeBytes: Int64)
    case failed(String)

    public var isDownloadingOrCompiling: Bool {
        switch self {
        case .downloading, .compilingCoreML:
            return true
        case .notDownloaded, .ready, .failed:
            return false
        }
    }

    public var statusDescription: String {
        switch self {
        case .notDownloaded:
            return "Not downloaded (using Apple System Speech fallback)"
        case .downloading(let progress):
            let pct = Int((min(max(progress, 0.0), 1.0)) * 100)
            return "Downloading Core ML weights (\(pct)%)..."
        case .compilingCoreML:
            return "Specializing Core ML models for Apple Neural Engine..."
        case .ready(let sizeBytes):
            if sizeBytes > 0 {
                let formatted = ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
                return "Ready on disk (\(formatted)) • ANE"
            }
            return "Ready on disk • ANE"
        case .failed(let reason):
            return "Download error: \(reason)"
        }
    }
}

/// High-performance on-device Speech-to-Text engine powered by Argmax `WhisperKit`
/// on Apple Silicon (Core ML + Apple Neural Engine zero-copy buffer execution).
public nonisolated final class WhisperKitEngine: SpeechRecognitionEngineProtocol, @unchecked Sendable {

    public static let shared = WhisperKitEngine()

    public let engineType: SpeechEngineType = .whisperKit

    private var config: WhisperKitConfig
    private var loadedPipeline: ArgmaxWhisperPipelineSession?
    private var loadedModelTier: WhisperModelTier?
    private var isPrepared: Bool = false
    private var activePrepareTask: Task<Void, Error>?
    private let baseDirectoryURL: URL
    private let lock = NSLock()

    /// Optional testing hook overriding live `WhisperKit.download` + `WhisperKit` initialization.
    private let customDownloader: (@Sendable (WhisperModelTier, URL, @escaping @Sendable (Double) -> Void) async throws -> URL)?
    private let customTranscriber: (@Sendable ([Float], WhisperModelTier, String?) async throws -> String)?

    public var isAvailable: Bool {
        true
    }

    /// True when the active tier is loaded in RAM OR its Core ML `.mlmodelc` weights exist on disk.
    /// When `false`, `VoiceService` automatically delegates to Apple System Speech so commands never fail silently.
    public var hasModelWeightsLoaded: Bool {
        lock.lock()
        let activeTier = config.modelTier
        let hasPipeline = (loadedPipeline != nil && loadedModelTier == activeTier)
        let hasCustomTranscriber = (customTranscriber != nil)
        lock.unlock()

        if hasPipeline || hasCustomTranscriber {
            return true
        }
        return WhisperKitConfig.resolveCachedModelFolder(for: activeTier, in: baseDirectoryURL) != nil
    }

    public init(
        config: WhisperKitConfig = .loadPersisted(),
        baseDirectoryURL: URL = WhisperKitConfig.modelsBaseDirectoryURL,
        customDownloader: (@Sendable (WhisperModelTier, URL, @escaping @Sendable (Double) -> Void) async throws -> URL)? = nil,
        customTranscriber: (@Sendable ([Float], WhisperModelTier, String?) async throws -> String)? = nil
    ) {
        self.config = config
        self.baseDirectoryURL = baseDirectoryURL
        self.customDownloader = customDownloader
        self.customTranscriber = customTranscriber
    }

    public func updateConfig(_ newConfig: WhisperKitConfig) {
        lock.lock()
        let previousTier = config.modelTier
        self.config = newConfig
        if previousTier != newConfig.modelTier {
            self.loadedPipeline = nil
            self.loadedModelTier = nil
            self.isPrepared = false
        }
        lock.unlock()
        newConfig.persist()
    }

    public func currentConfig() -> WhisperKitConfig {
        lock.lock()
        defer { lock.unlock() }
        return config
    }

    /// Checks whether Core ML weights for `tier` are cached on disk and returns their resolved path if complete.
    public func cachedModelFolderURL(for tier: WhisperModelTier? = nil) -> URL? {
        let targetTier = tier ?? currentConfig().modelTier
        return WhisperKitConfig.resolveCachedModelFolder(for: targetTier, in: baseDirectoryURL)
    }

    public func cachedModelSizeBytes(for tier: WhisperModelTier? = nil) -> Int64? {
        let targetTier = tier ?? currentConfig().modelTier
        return WhisperKitConfig.cachedModelSizeBytes(for: targetTier, in: baseDirectoryURL)
    }

    /// Downloads weights for `tier` into Application Support using `WhisperKit.download(...)` and prewarms the Core ML pipeline.
    @discardableResult
    public func downloadAndLoadModel(
        tier: WhisperModelTier,
        progressHandler: @escaping @Sendable (Double) -> Void = { _ in },
        onCompilingPhase: @escaping @Sendable () -> Void = {}
    ) async throws -> Int64 {
        try FileManager.default.createDirectory(at: baseDirectoryURL, withIntermediateDirectories: true)

        let downloadedFolder: URL
        if let customDownloader {
            downloadedFolder = try await customDownloader(tier, baseDirectoryURL, progressHandler)
        } else {
            downloadedFolder = try await ArgmaxWhisperPipelineSession.downloadModel(
                variant: tier.whisperKitVariant,
                downloadBase: baseDirectoryURL,
                progressHandler: progressHandler
            )
        }

        try Task.checkCancellation()
        onCompilingPhase()

        if customTranscriber == nil && customDownloader == nil {
            let pipeline = try await ArgmaxWhisperPipelineSession.loadPipeline(
                variant: tier.whisperKitVariant,
                downloadBase: baseDirectoryURL,
                modelFolder: downloadedFolder
            )
            try Task.checkCancellation()
            lock.lock()
            if self.config.modelTier == tier {
                self.loadedPipeline = pipeline
                self.loadedModelTier = tier
                self.isPrepared = true
            }
            lock.unlock()
        }

        let sizeBytes = WhisperKitConfig.cachedModelSizeBytes(for: tier, in: baseDirectoryURL) ?? 0
        return sizeBytes
    }

    /// Deletes cached weights for `tier` and releases any loaded pipeline matching that tier.
    public func deleteCachedModel(for tier: WhisperModelTier) throws {
        lock.lock()
        if loadedModelTier == tier {
            loadedPipeline = nil
            loadedModelTier = nil
            isPrepared = false
        }
        lock.unlock()
        try WhisperKitConfig.deleteCachedModel(for: tier, in: baseDirectoryURL)
    }

    public func prepare() async throws {
        let activeTier = currentConfig().modelTier
        if customTranscriber != nil {
            lock.lock()
            isPrepared = true
            lock.unlock()
            return
        }

        // Single-flight guard prevents concurrent callers from loading duplicate Core ML graphs into ANE memory.
        let existingTask: Task<Void, Error>?
        lock.lock()
        let alreadyLoaded = (loadedPipeline != nil && loadedModelTier == activeTier)
        if alreadyLoaded {
            lock.unlock()
            return
        }
        if let ongoing = activePrepareTask {
            existingTask = ongoing
            lock.unlock()
        } else {
            let folder = cachedModelFolderURL(for: activeTier)
            let newTask = Task<Void, Error> {
                guard let folder else {
                    self.lock.lock()
                    self.isPrepared = true
                    self.lock.unlock()
                    return
                }
                let pipeline = try await ArgmaxWhisperPipelineSession.loadPipeline(
                    variant: activeTier.whisperKitVariant,
                    downloadBase: self.baseDirectoryURL,
                    modelFolder: folder
                )
                try Task.checkCancellation()
                self.lock.lock()
                if self.config.modelTier == activeTier {
                    self.loadedPipeline = pipeline
                    self.loadedModelTier = activeTier
                    self.isPrepared = true
                }
                self.lock.unlock()
            }
            activePrepareTask = newTask
            existingTask = newTask
            lock.unlock()
        }

        do {
            try await existingTask?.value
        } catch {
            lock.lock()
            activePrepareTask = nil
            lock.unlock()
            throw error
        }

        lock.lock()
        activePrepareTask = nil
        lock.unlock()
    }

    public func transcribe(
        audioSamples: [Float],
        sampleRate: Double = 16000.0,
        language: String? = nil
    ) async throws -> String {
        guard !audioSamples.isEmpty else { return "" }

        let activeCfg = currentConfig()

        // 1. Minimum duration check (at least 0.3s of audio)
        let duration = Double(audioSamples.count) / sampleRate
        guard duration >= 0.3 else {
            return ""
        }

        // 2. Reject silence buffers
        var sum: Float = 0.0
        for sample in audioSamples {
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(audioSamples.count))
        guard rms > 0.005 else {
            return ""
        }

        // 3. Resolve target decoding language
        let targetLanguage = language ?? activeCfg.languageOption.codeHint

        // 4. Dispatch to mock store, injected test transcriber, or live WhisperKit Core ML pipeline
        let transcription = try await executeWhisperInference(
            samples: audioSamples,
            language: targetLanguage,
            modelTier: activeCfg.modelTier
        )

        return transcription.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func reset() {
        lock.lock()
        loadedPipeline?.clearState()
        lock.unlock()
    }

    // MARK: - Internal Inference Dispatch

    private func executeWhisperInference(
        samples: [Float],
        language: String?,
        modelTier: WhisperModelTier
    ) async throws -> String {
        if let mock = MockWhisperTranscriptStore.shared.consumeMockTranscript() {
            return mock
        }

        if let customTranscriber {
            return try await customTranscriber(samples, modelTier, language)
        }

        // Load pipeline lazily from cached Application Support weights if downloaded previously
        if cachedModelFolderURL(for: modelTier) != nil {
            try await prepare()
        }

        lock.lock()
        let pipeline = (loadedModelTier == modelTier) ? loadedPipeline : nil
        lock.unlock()

        guard let pipeline else {
            return ""
        }

        return try await pipeline.transcribe(
            audioSamples: samples,
            language: language,
            temperature: currentConfig().temperature
        )
    }
}

/// `@MainActor` UI coordinator exposing real-time download progress, cancellation, and disk status to Settings.
@MainActor
public final class WhisperKitModelManager: ObservableObject {

    public static let shared = WhisperKitModelManager()

    @Published public private(set) var downloadState: WhisperModelDownloadState = .notDownloaded
    @Published public private(set) var activeDownloadTier: WhisperModelTier? = nil
    @Published public private(set) var downloadedTiers: Set<WhisperModelTier> = []
    @Published public private(set) var cachedSizesByTier: [WhisperModelTier: Int64] = [:]

    private let engine: WhisperKitEngine
    private var activeDownloadTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?

    public init(engine: WhisperKitEngine = .shared) {
        self.engine = engine
        refreshStatus()
    }

    public func refreshStatus() {
        let engineRef = self.engine
        refreshTask?.cancel()
        refreshTask = Task { @MainActor [weak self] in
            let snapshot = await Task.detached(priority: .utility) {
                let activeTier = engineRef.currentConfig().modelTier
                var cached: Set<WhisperModelTier> = []
                var sizes: [WhisperModelTier: Int64] = [:]
                for tier in WhisperModelTier.allCases {
                    if let size = engineRef.cachedModelSizeBytes(for: tier) {
                        cached.insert(tier)
                        sizes[tier] = size
                    }
                }
                return (activeTier, cached, sizes)
            }.value

            guard let self, !Task.isCancelled else { return }
            self.downloadedTiers = snapshot.1
            self.cachedSizesByTier = snapshot.2

            if !self.downloadState.isDownloadingOrCompiling {
                if let activeSize = snapshot.2[snapshot.0] {
                    self.downloadState = .ready(sizeBytes: activeSize)
                } else if case .failed = self.downloadState {
                    // Keep visible error until user clears or retries.
                } else {
                    self.downloadState = .notDownloaded
                }
            }
        }
    }

    public func startDownload(for tier: WhisperModelTier? = nil) {
        let targetTier = tier ?? engine.currentConfig().modelTier
        activeDownloadTask?.cancel()
        activeDownloadTier = targetTier
        downloadState = .downloading(progress: 0.0)

        activeDownloadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let bytes = try await self.engine.downloadAndLoadModel(
                    tier: targetTier,
                    progressHandler: { fraction in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            if case .downloading = self.downloadState {
                                self.downloadState = .downloading(progress: fraction)
                            }
                        }
                    },
                    onCompilingPhase: {
                        Task { @MainActor [weak self] in
                            self?.downloadState = .compilingCoreML
                        }
                    }
                )
                guard !Task.isCancelled else { return }
                self.activeDownloadTier = nil
                self.downloadState = .ready(sizeBytes: bytes)
                self.refreshStatus()
            } catch is CancellationError {
                self.activeDownloadTier = nil
                self.downloadState = .notDownloaded
                self.refreshStatus()
            } catch {
                self.activeDownloadTier = nil
                self.downloadState = .failed(error.localizedDescription)
            }
        }
    }

    public func cancelDownload() {
        activeDownloadTask?.cancel()
        activeDownloadTask = nil
        activeDownloadTier = nil
        downloadState = .notDownloaded
        refreshStatus()
    }

    public func deleteModel(for tier: WhisperModelTier) {
        activeDownloadTask?.cancel()
        activeDownloadTask = nil
        activeDownloadTier = nil
        do {
            try engine.deleteCachedModel(for: tier)
            downloadState = .notDownloaded
            refreshStatus()
        } catch {
            downloadState = .failed(error.localizedDescription)
        }
    }
}

/// Helper store for deterministic testing of WhisperKit transcript resolution.
public nonisolated final class MockWhisperTranscriptStore: @unchecked Sendable {
    public static let shared = MockWhisperTranscriptStore()

    private var queuedMockTranscript: String?
    private let lock = NSLock()

    public func setMockTranscript(_ text: String?) {
        lock.lock()
        defer { lock.unlock() }
        queuedMockTranscript = text
    }

    public func consumeMockTranscript() -> String? {
        lock.lock()
        defer { lock.unlock() }
        let text = queuedMockTranscript
        queuedMockTranscript = nil
        return text
    }

    public var hasPendingMock: Bool {
        lock.lock()
        defer { lock.unlock() }
        return queuedMockTranscript != nil
    }
}
