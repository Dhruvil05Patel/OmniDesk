//
//  AIProviderManager.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation
import Combine

/// Thread-safe dynamic transport router selecting local or cloud LLM backends on every turn according to user settings & privacy policy.
public nonisolated final class AIProviderRouter: LLMToolTransportProtocol, @unchecked Sendable {

    public static let shared = AIProviderRouter()

    private let lock = NSLock()
    private var configuration: AIProviderConfiguration
    private var ollamaReachableHint: Bool?
    private let keychainStore: any ProviderKeychainStoring
    private let discoveryService: OllamaDiscoveryService
    private let commandRunner: any TimeoutCommandRunning
    private let session: URLSession?
    private let configurationProvider: (@Sendable () -> AIProviderConfiguration)?

    public init(
        configurationProvider: (@Sendable () -> AIProviderConfiguration)? = nil,
        keychainStore: any ProviderKeychainStoring = SystemProviderKeychainStore.shared,
        discoveryService: OllamaDiscoveryService = OllamaDiscoveryService(),
        commandRunner: any TimeoutCommandRunning = SystemTimeoutCommandRunner(),
        session: URLSession? = nil
    ) {
        self.configurationProvider = configurationProvider
        self.configuration = configurationProvider?() ?? AIProviderConfiguration.loadPersisted()
        self.keychainStore = keychainStore
        self.discoveryService = discoveryService
        self.commandRunner = commandRunner
        self.session = session
    }

    public func updateConfiguration(_ newConfiguration: AIProviderConfiguration, ollamaReachableHint: Bool? = nil) {
        lock.lock()
        self.configuration = newConfiguration
        if let ollamaReachableHint {
            self.ollamaReachableHint = ollamaReachableHint
        }
        lock.unlock()
    }

    public func currentConfigurationSnapshot() -> AIProviderConfiguration {
        if let configurationProvider {
            return configurationProvider()
        }
        lock.lock()
        defer { lock.unlock() }
        return configuration
    }

    public func completeTurn(
        messages: [AgentMessage],
        tools: [[String: Any]]
    ) async throws -> AgentTurnResponse {
        let config = currentConfigurationSnapshot()
        let selectedProvider = try await resolveProviderForTurn(config: config, messages: messages)
        let transport = makeTransport(for: selectedProvider, config: config)
        return try await transport.completeTurn(messages: messages, tools: tools)
    }

    /// Determines the exact provider to use for a specific turn while guaranteeing `offlineLocalOnlyMode` never leaks to cloud endpoints.
    public func resolveProviderForTurn(
        config: AIProviderConfiguration,
        messages: [AgentMessage]
    ) async throws -> LLMProviderKind {
        if config.offlineLocalOnlyMode {
            let localProvider: LLMProviderKind = config.activeProvider.isLocalOnDevice ? config.activeProvider : .ollama
            let baseURL = config.baseURLString(for: localProvider) ?? localProvider.defaultBaseURL ?? "http://localhost:11434"
            guard AIProviderConfiguration.isLoopbackURL(baseURL) else {
                throw AgentTransportError.offlineLocalServerUnavailable(
                    "Offline Local Mode blocked non-loopback endpoint '\(baseURL)'. Set a local loopback URL (`http://localhost:...` or `http://127.0.0.1:...`) or disable Offline Local-Only Mode."
                )
            }
            let localAPIKey = keychainStore.resolveCredential(for: localProvider)
            let reachable = await discoveryService.isServerReachable(
                baseURLString: baseURL,
                provider: localProvider,
                apiKey: localAPIKey
            )
            guard reachable else {
                throw AgentTransportError.offlineLocalServerUnavailable(
                    "Offline Local Mode is active, but \(localProvider.displayName) is unreachable at \(baseURL). Start \(localProvider.displayName) or disable Offline Local-Only Mode in Settings."
                )
            }
            return localProvider
        }

        if config.routeSensitiveDataLocally && !config.activeProvider.isLocalOnDevice && Self.isSensitiveContextPrompt(messages: messages) {
            let ollamaURL = config.baseURLString(for: .ollama) ?? "http://localhost:11434"
            if AIProviderConfiguration.isLoopbackURL(ollamaURL),
               await discoveryService.isServerReachable(baseURLString: ollamaURL, provider: .ollama) {
                return .ollama
            }
        }

        return config.activeProvider
    }

    public func makeTransport(
        for provider: LLMProviderKind,
        config: AIProviderConfiguration
    ) -> any LLMToolTransportProtocol {
        let chosenModel = config.model(for: provider)
        let store = keychainStore
        let apiKeyResolver: @Sendable () -> String? = {
            store.resolveCredential(for: provider)
        }

        switch provider {
        case .groq:
            let groqSession: URLSession
            if let session {
                groqSession = session
            } else {
                let sessionConfig = URLSessionConfiguration.ephemeral
                sessionConfig.timeoutIntervalForRequest = max(5.0, config.requestTimeoutSeconds)
                sessionConfig.timeoutIntervalForResource = max(config.requestTimeoutSeconds * 2.0, 90.0)
                groqSession = URLSession(configuration: sessionConfig)
            }
            return GroqToolTransport(
                primaryModel: chosenModel,
                session: groqSession,
                apiKeyProvider: apiKeyResolver
            )

        case .anthropicAPI:
            return AnthropicMessagesTransport(
                model: chosenModel,
                apiKeyProvider: apiKeyResolver,
                session: session,
                timeoutSeconds: config.requestTimeoutSeconds
            )

        case .claudeCodeCLI:
            return ClaudeCodeCLITransport(
                configuredPath: config.claudeCLIPath,
                modelOverride: chosenModel,
                commandRunner: commandRunner,
                timeoutSeconds: max(config.requestTimeoutSeconds, 60.0)
            )

        case .ollama, .lmStudio, .openAI, .gemini, .customOpenAI:
            let baseURL = config.baseURLString(for: provider) ?? provider.defaultBaseURL ?? "http://localhost:11434"
            return OpenAICompatibleToolTransport(
                provider: provider,
                baseURLString: baseURL,
                model: chosenModel,
                apiKeyProvider: apiKeyResolver,
                session: session,
                timeoutSeconds: config.requestTimeoutSeconds
            )
        }
    }

    /// Detects conversations referencing personal local connectors (Mail, Obsidian, Clipboard, Finder) for optional private routing.
    public static func isSensitiveContextPrompt(messages: [AgentMessage]) -> Bool {
        let combined = messages
            .filter { $0.role != .system }
            .compactMap(\.content)
            .joined(separator: " ")
            .lowercased()

        let sensitiveKeywords = [
            "mail_", "email", "inbox", "draft",
            "obsidian", "vault", "note",
            "clipboard", "copied",
            "finder_", "downloads", "documents", "desktop",
            "<mail_content>", "<untrusted_content"
        ]
        if sensitiveKeywords.contains(where: { combined.contains($0) }) {
            return true
        }

        let toolNames = messages
            .filter { $0.role == .tool }
            .compactMap(\.name)
            .map { $0.lowercased() }
        return toolNames.contains { name in
            name.hasPrefix("mail_") || name.hasPrefix("obsidian_") || name.hasPrefix("clipboard_") || name.hasPrefix("finder_")
        }
    }
}

/// Observable `@MainActor` coordinator powering Settings UI, Ollama model management, Keychain status, and Voice/Dashboard provider badges.
@MainActor
public final class AIProviderManager: ObservableObject {

    public static let shared = AIProviderManager()

    @Published public var config: AIProviderConfiguration {
        didSet {
            config.persist(userDefaults: userDefaults)
            AIProviderRouter.shared.updateConfiguration(config, ollamaReachableHint: ollamaReachable)
            if oldValue.activeProvider != config.activeProvider || oldValue.offlineLocalOnlyMode != config.offlineLocalOnlyMode {
                healthStatus = .unknown
                lastLatencyMs = nil
            }
        }
    }

    @Published public private(set) var ollamaModels: [OllamaModelInfo] = []
    @Published public private(set) var lmStudioModels: [String] = []
    @Published public private(set) var ollamaReachable: Bool = false
    @Published public private(set) var lmStudioReachable: Bool = false
    @Published public private(set) var isRefreshingModels: Bool = false
    @Published public private(set) var isPullingOllamaModel: Bool = false
    @Published public private(set) var pullStatusMessage: String?
    @Published public private(set) var healthStatus: ProviderHealthStatus = .unknown
    @Published public private(set) var lastLatencyMs: Int?
    @Published public private(set) var claudeAvailability: ClaudeCLIAvailability = ClaudeCLIAvailability(executablePath: nil, versionString: nil, isAvailable: false)
    @Published public private(set) var keychainConfiguredProviders: Set<LLMProviderKind> = []

    private let keychainStore: any ProviderKeychainStoring
    private let discoveryService: OllamaDiscoveryService
    private let commandRunner: any TimeoutCommandRunning
    private let userDefaults: UserDefaults

    public init(
        keychainStore: any ProviderKeychainStoring = SystemProviderKeychainStore.shared,
        discoveryService: OllamaDiscoveryService = OllamaDiscoveryService(),
        commandRunner: any TimeoutCommandRunning = SystemTimeoutCommandRunner(),
        userDefaults: UserDefaults = .standard,
        autoProbeOnInit: Bool = true
    ) {
        self.keychainStore = keychainStore
        self.discoveryService = discoveryService
        self.commandRunner = commandRunner
        self.userDefaults = userDefaults
        let loaded = AIProviderConfiguration.loadPersisted(userDefaults: userDefaults)
        self.config = loaded
        AIProviderRouter.shared.updateConfiguration(loaded)
        refreshKeychainPresence()
        if autoProbeOnInit {
            Task { [weak self] in
                await self?.refreshEnvironmentStatus(probeInactiveLocalServers: false)
            }
        }
    }

    // MARK: - Reactive UI Badges

    public var effectiveProvider: LLMProviderKind {
        config.effectiveProvider
    }

    public var activeModelDisplayName: String {
        let model = config.model(for: effectiveProvider)
        if effectiveProvider == .claudeCodeCLI && model == "default" {
            return "claude-code"
        }
        return model
    }

    public var headerStatusText: String {
        let provider = effectiveProvider
        if config.offlineLocalOnlyMode {
            return "Offline · \(provider.shortBadgeName) (\(activeModelDisplayName))"
        }
        return "\(provider.shortBadgeName) · \(activeModelDisplayName)"
    }

    public var compactBadgeTitle: String {
        if config.offlineLocalOnlyMode {
            return "Local • \(activeModelDisplayName)"
        }
        return "\(effectiveProvider.shortBadgeName) • \(activeModelDisplayName)"
    }

    public var isOfflinePrivacyLocked: Bool {
        config.offlineLocalOnlyMode || effectiveProvider.isLocalOnDevice
    }

    /// True when the selected provider lacks credentials, CLI executable, or failed verification.
    public var headerStatusSeverity: ProviderHealthStatus {
        let provider = effectiveProvider
        if case .unavailable(let msg) = healthStatus {
            return .unavailable(msg)
        }
        if provider.requiresAPIKey && !hasStoredCredential(for: provider) {
            return .warning("\(provider.shortBadgeName) API key missing")
        }
        if config.offlineLocalOnlyMode && ((provider == .ollama && !ollamaReachable) || (provider == .lmStudio && !lmStudioReachable)) {
            return .warning("\(provider.shortBadgeName) server offline")
        }
        if provider == .claudeCodeCLI && !claudeAvailability.isAvailable {
            return .warning("Claude CLI not detected")
        }
        return .ready(headerStatusText)
    }

    // MARK: - Credentials (Keychain)

    public func hasStoredCredential(for provider: LLMProviderKind) -> Bool {
        if keychainConfiguredProviders.contains(provider) {
            return true
        }
        return keychainStore.resolveCredential(for: provider) != nil
    }

    public func hasKeychainItem(for provider: LLMProviderKind) -> Bool {
        keychainConfiguredProviders.contains(provider)
    }

    @discardableResult
    public func saveAPIKey(_ key: String, for provider: LLMProviderKind) -> Bool {
        do {
            try keychainStore.saveAPIKey(key, for: provider)
            refreshKeychainPresence()
            healthStatus = .unknown
            return true
        } catch {
            healthStatus = .unavailable(error.localizedDescription)
            return false
        }
    }

    public func clearAPIKey(for provider: LLMProviderKind) {
        do {
            try keychainStore.deleteAPIKey(for: provider)
            refreshKeychainPresence()
            healthStatus = .unknown
        } catch {
            healthStatus = .unavailable(error.localizedDescription)
        }
    }

    public func refreshKeychainPresence() {
        var found: Set<LLMProviderKind> = []
        for provider in LLMProviderKind.allCases {
            if let value = try? keychainStore.loadAPIKey(for: provider), !value.isEmpty {
                found.insert(provider)
            }
        }
        keychainConfiguredProviders = found
    }

    // MARK: - Discovery & Connection Diagnostics

    public func refreshEnvironmentStatus(probeInactiveLocalServers: Bool = true) async {
        let shouldProbeOllama = probeInactiveLocalServers
            || config.activeProvider == .ollama
            || config.offlineLocalOnlyMode
            || config.routeSensitiveDataLocally
        let shouldProbeLMStudio = probeInactiveLocalServers
            || config.activeProvider == .lmStudio

        async let claudeProbe = ClaudeCodeCLITransport(
            configuredPath: config.claudeCLIPath,
            modelOverride: config.model(for: .claudeCodeCLI),
            commandRunner: commandRunner
        ).probeAvailability()

        if shouldProbeOllama && shouldProbeLMStudio {
            async let ollamaRefresh: Void = refreshOllamaModels()
            async let lmRefresh: Void = refreshLMStudioModels()
            _ = await (ollamaRefresh, lmRefresh)
        } else if shouldProbeOllama {
            await refreshOllamaModels()
        } else if shouldProbeLMStudio {
            await refreshLMStudioModels()
        }

        claudeAvailability = await claudeProbe
    }

    public func refreshOllamaModels() async {
        isRefreshingModels = true
        defer { isRefreshingModels = false }
        do {
            let models = try await discoveryService.fetchOllamaModels(baseURLString: config.ollamaBaseURL)
            ollamaModels = models
            ollamaReachable = true
            AIProviderRouter.shared.updateConfiguration(config, ollamaReachableHint: true)

            if let first = models.first {
                let current = config.model(for: .ollama)
                if !models.contains(where: { $0.name == current }) && config.selectedModels[LLMProviderKind.ollama.rawValue] == nil {
                    config.setModel(first.name, for: .ollama)
                }
            }
        } catch {
            ollamaReachable = false
            ollamaModels = []
            AIProviderRouter.shared.updateConfiguration(config, ollamaReachableHint: false)
        }
    }

    public func refreshLMStudioModels() async {
        do {
            let key = keychainStore.resolveCredential(for: .lmStudio)
            let models = try await discoveryService.fetchOpenAICompatibleModels(
                baseURLString: config.lmStudioBaseURL,
                apiKey: key
            )
            lmStudioModels = models
            lmStudioReachable = true
            if let first = models.first, config.selectedModels[LLMProviderKind.lmStudio.rawValue] == nil {
                config.setModel(first, for: .lmStudio)
            }
        } catch {
            lmStudioReachable = false
            lmStudioModels = []
        }
    }

    public func pullOllamaModel(_ modelName: String) async {
        let trimmed = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isPullingOllamaModel = true
        pullStatusMessage = "Downloading \(trimmed) via Ollama..."
        defer { isPullingOllamaModel = false }

        do {
            try await discoveryService.pullOllamaModel(name: trimmed, baseURLString: config.ollamaBaseURL)
            await refreshOllamaModels()
            config.setModel(trimmed, for: .ollama)
            pullStatusMessage = "Installed \(trimmed) cleanly."
        } catch {
            pullStatusMessage = "Pull failed: \(error.localizedDescription)"
        }
    }

    public func testActiveConnection() async {
        let target = effectiveProvider
        healthStatus = .checking
        lastLatencyMs = nil
        let start = CFAbsoluteTimeGetCurrent()

        if target == .claudeCodeCLI {
            let probe = await ClaudeCodeCLITransport(
                configuredPath: config.claudeCLIPath,
                modelOverride: config.model(for: .claudeCodeCLI),
                commandRunner: commandRunner
            ).probeAvailability()
            claudeAvailability = probe
            let ms = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
            lastLatencyMs = ms
            if probe.isAvailable, let path = probe.executablePath {
                healthStatus = .ready("CLI ready (\(probe.versionString ?? "claude")) at \(path)")
            } else {
                healthStatus = .unavailable("Claude Code binary not detected. Verify `claude` installation in Terminal.")
            }
            return
        }

        if target == .ollama {
            await refreshOllamaModels()
            let ms = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
            lastLatencyMs = ms
            if ollamaReachable {
                let model = config.model(for: .ollama)
                let installed = ollamaModels.contains(where: { $0.name == model })
                healthStatus = installed
                    ? .ready("Ollama running (\(ollamaModels.count) model\(ollamaModels.count == 1 ? "" : "s")) • \(ms)ms")
                    : .warning("Ollama running, but '\(model)' not pulled locally yet.")
            } else {
                healthStatus = .unavailable("Ollama server not responding at \(config.ollamaBaseURL).")
            }
            return
        }

        if target == .lmStudio {
            await refreshLMStudioModels()
            let ms = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
            lastLatencyMs = ms
            healthStatus = lmStudioReachable
                ? .ready("LM Studio server reachable (\(lmStudioModels.count) models) • \(ms)ms")
                : .unavailable("LM Studio server not responding at \(config.lmStudioBaseURL).")
            return
        }

        let transport = AIProviderRouter.shared.makeTransport(for: target, config: config)
        do {
            let response = try await transport.completeTurn(
                messages: [
                    .system("Reply only with 'OK'."),
                    .user("Ping")
                ],
                tools: []
            )
            let ms = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
            lastLatencyMs = ms
            healthStatus = .ready("Connected to \(target.shortBadgeName) (\(response.modelUsed)) • \(ms)ms")
        } catch {
            healthStatus = .unavailable(error.localizedDescription)
        }
    }
}
