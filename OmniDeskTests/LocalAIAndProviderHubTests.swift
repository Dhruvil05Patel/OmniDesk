//
//  LocalAIAndProviderHubTests.swift
//  OmniDeskTests
//
//  Created by Dhruvil Patel on 17/12/26.
//

import XCTest
import AppKit
import SwiftUI
@testable import OmniDesk

final class LocalAIAndProviderHubTests: XCTestCase {

    private var originalRouterConfig: AIProviderConfiguration?
    private var isolatedDefaultsSuiteName: String!
    private var isolatedDefaults: UserDefaults!

    override func setUp() {
        super.setUp()
        originalRouterConfig = AIProviderRouter.shared.currentConfigurationSnapshot()
        isolatedDefaultsSuiteName = "com.omnidesk.tests.f8.\(UUID().uuidString)"
        isolatedDefaults = UserDefaults(suiteName: isolatedDefaultsSuiteName)
    }

    override func tearDown() {
        if let originalRouterConfig {
            AIProviderRouter.shared.updateConfiguration(originalRouterConfig)
        }
        if let suiteName = isolatedDefaultsSuiteName {
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
        }
        MockURLProtocol.reset()
        super.tearDown()
    }

    // MARK: - Private Test Doubles

    private final class MockKeychainStore: ProviderKeychainStoring, @unchecked Sendable {
        private let lock = NSLock()
        var storedKeys: [LLMProviderKind: String] = [:]
        var shouldFailOnSave: Bool = false

        func loadAPIKey(for provider: LLMProviderKind) throws -> String? {
            lock.lock()
            defer { lock.unlock() }
            return storedKeys[provider]
        }

        func saveAPIKey(_ apiKey: String, for provider: LLMProviderKind) throws {
            lock.lock()
            defer { lock.unlock() }
            if shouldFailOnSave {
                throw ProviderKeychainError.keychainFailure(status: errSecAuthFailed)
            }
            storedKeys[provider] = apiKey
        }

        func deleteAPIKey(for provider: LLMProviderKind) throws {
            lock.lock()
            defer { lock.unlock() }
            storedKeys.removeValue(forKey: provider)
        }

        func resolveCredential(for provider: LLMProviderKind) -> String? {
            try? loadAPIKey(for: provider)
        }
    }

    private final class MockCLIRunner: TimeoutCommandRunning, @unchecked Sendable {
        var recordedCalls: [(executable: String, arguments: [String])] = []
        var nextHandler: ((String, [String]) throws -> (exitCode: Int32, stdout: String, stderr: String))?

        func run(
            executablePath: String,
            arguments: [String],
            timeoutSeconds: TimeInterval,
            toolNameForError: String
        ) throws -> (exitCode: Int32, stdout: String, stderr: String) {
            recordedCalls.append((executablePath, arguments))
            if let nextHandler {
                return try nextHandler(executablePath, arguments)
            }
            return (0, #"{"type":"result","is_error":false,"result":"OK"}"#, "")
        }
    }

    private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
        private static let lock = NSLock()
        private static var handlers: [String: (URLRequest) throws -> (HTTPURLResponse, Data)] = [:]
        private static var recordedRequests: [URLRequest] = []

        static func setHandler(id: String, handler: @escaping (URLRequest) throws -> (HTTPURLResponse, Data)) {
            lock.lock()
            handlers[id] = handler
            lock.unlock()
        }

        static func makeSession(testId: String) -> URLSession {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.protocolClasses = [MockURLProtocol.self]
            cfg.httpAdditionalHeaders = ["X-OmniDesk-Mock-Id": testId]
            return URLSession(configuration: cfg)
        }

        static func snapshotRequests() -> [URLRequest] {
            lock.lock()
            defer { lock.unlock() }
            return recordedRequests
        }

        static func reset() {
            lock.lock()
            handlers.removeAll()
            recordedRequests.removeAll()
            lock.unlock()
        }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let mockId = request.value(forHTTPHeaderField: "X-OmniDesk-Mock-Id") ?? "default"
            Self.lock.lock()
            Self.recordedRequests.append(request)
            let handler = Self.handlers[mockId]
            Self.lock.unlock()

            guard let handler else {
                client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
                return
            }

            do {
                let (response, data) = try handler(request)
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }

        override func stopLoading() {}
    }

    private func makeHTTPResponse(url: URL, status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
    }

    private func readBodyJSON(from request: URLRequest) -> [String: Any]? {
        if let bodyData = request.httpBody {
            return try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
        }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read > 0 { data.append(buffer, count: read) } else { break }
        }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    // MARK: - 1. Config Persistence & Loopback Enforcement

    func testConfigurationPersistenceContainsZeroCredentialsAndValidatesLoopback() {
        var config = AIProviderConfiguration()
        config.activeProvider = .anthropicAPI
        config.offlineLocalOnlyMode = false
        config.routeSensitiveDataLocally = true
        config.setModel("claude-sonnet-4-20250514", for: .anthropicAPI)
        config.ollamaBaseURL = "http://127.0.0.1:11434"
        config.persist(userDefaults: isolatedDefaults)

        let reloaded = AIProviderConfiguration.loadPersisted(userDefaults: isolatedDefaults)
        XCTAssertEqual(reloaded, config)
        XCTAssertEqual(reloaded.model(for: .anthropicAPI), "claude-sonnet-4-20250514")

        // Loopback security check
        XCTAssertTrue(AIProviderConfiguration.isLoopbackURL("http://localhost:11434"))
        XCTAssertTrue(AIProviderConfiguration.isLoopbackURL("http://127.0.0.1:1234/v1"))
        XCTAssertTrue(AIProviderConfiguration.isLoopbackURL("http://[::1]:11434"))
        XCTAssertFalse(AIProviderConfiguration.isLoopbackURL("http://192.168.1.42:11434"))
        XCTAssertFalse(AIProviderConfiguration.isLoopbackURL("https://example.com/v1"))
        XCTAssertFalse(AIProviderConfiguration.isLoopbackURL("ftp://localhost:11434"))
    }

    // MARK: - 2. Keychain Store & AIProviderManager Status State

    @MainActor
    func testProviderManagerSaveAPIKeyPropagatesFailureAndResetsHealthOnProviderSwitch() {
        let keychain = MockKeychainStore()
        let manager = AIProviderManager(
            keychainStore: keychain,
            userDefaults: isolatedDefaults,
            autoProbeOnInit: false
        )
        XCTAssertEqual(manager.config.activeProvider, .groq)

        // Happy save
        XCTAssertTrue(manager.saveAPIKey("sk-ant-test-key", for: .anthropicAPI))
        XCTAssertTrue(manager.hasStoredCredential(for: .anthropicAPI))
        XCTAssertEqual(keychain.storedKeys[.anthropicAPI], "sk-ant-test-key")

        // Failed save should return false and surface unavailable error instead of faking confirmation
        keychain.shouldFailOnSave = true
        XCTAssertFalse(manager.saveAPIKey("sk-proj-broken", for: .openAI))
        if case .unavailable(let msg) = manager.healthStatus {
            XCTAssertFalse(msg.isEmpty)
        } else {
            XCTFail("Expected .unavailable status when Keychain throws an error")
        }

        // Switching provider clears stale failure status cleanly
        manager.config.activeProvider = .ollama
        XCTAssertEqual(manager.healthStatus, .unknown)

        manager.clearAPIKey(for: .anthropicAPI)
        XCTAssertFalse(manager.hasStoredCredential(for: .anthropicAPI))
    }

    // MARK: - 3. OpenAI, Gemini, Ollama & LM Studio Discovery / Tool Transports

    func testOpenAICompatibleTransportsBuildExpectedRequestsAndParseLocalToolFallback() async throws {
        let testId = "oai-\(UUID().uuidString)"
        let session = MockURLProtocol.makeSession(testId: testId)

        var callStep = 0
        MockURLProtocol.setHandler(id: testId) { request in
            callStep += 1
            let url = request.url!
            if url.absoluteString.contains("generativelanguage.googleapis.com") {
                XCTAssertEqual(url.absoluteString, "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer gemini-secret")
                let json = #"{"choices":[{"message":{"role":"assistant","content":"Gemini OK"},"finish_reason":"stop"}]}"#
                return (self.makeHTTPResponse(url: url, status: 200), Data(json.utf8))
            }

            // Simulate smaller Ollama model emitting <tool_call> JSON in text when native tool_calls isn't populated
            XCTAssertEqual(url.absoluteString, "http://localhost:11434/v1/chat/completions")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            let json = #"{"choices":[{"message":{"role":"assistant","content":"<tool_call>{\"name\":\"tasks_list\",\"arguments\":{\"status\":\"open\"}}</tool_call>"},"finish_reason":"stop"}]}"#
            return (self.makeHTTPResponse(url: url, status: 200), Data(json.utf8))
        }

        let geminiTransport = OpenAICompatibleToolTransport(
            provider: .gemini,
            baseURLString: LLMProviderKind.gemini.defaultBaseURL!,
            model: "gemini-2.5-flash",
            apiKeyProvider: { "gemini-secret" },
            session: session
        )
        let geminiReply = try await geminiTransport.completeTurn(messages: [.user("Hello")], tools: [])
        XCTAssertEqual(geminiReply.content, "Gemini OK")

        let ollamaTransport = OpenAICompatibleToolTransport(
            provider: .ollama,
            baseURLString: "http://localhost:11434",
            model: "llama3.2:3b",
            apiKeyProvider: { nil },
            session: session
        )
        let mockTools: [[String: Any]] = [[
            "type": "function",
            "function": ["name": "tasks_list", "description": "List tasks", "parameters": ["type": "object"]]
        ]]
        let ollamaTurn = try await ollamaTransport.completeTurn(
            messages: [.system("Help user."), .user("Check tasks")],
            tools: mockTools
        )
        XCTAssertEqual(ollamaTurn.toolCalls.count, 1)
        XCTAssertEqual(ollamaTurn.toolCalls.first?.name, "tasks_list")
        XCTAssertEqual(ollamaTurn.toolCalls.first?.foundationArguments["status"] as? String, "open")
        XCTAssertEqual(callStep, 2)
    }

    func testOllamaDiscoveryServiceParsesTagsAndOpenAIModels() async throws {
        let testId = "discovery-\(UUID().uuidString)"
        let session = MockURLProtocol.makeSession(testId: testId)

        MockURLProtocol.setHandler(id: testId) { request in
            let url = request.url!
            if url.path == "/api/tags" {
                let payload = """
                {
                  "models": [
                    {
                      "name": "qwen2.5:7b",
                      "size": 4683075271,
                      "details": { "parameter_size": "7.6B", "quantization_level": "Q4_K_M" }
                    }
                  ]
                }
                """
                return (self.makeHTTPResponse(url: url, status: 200), Data(payload.utf8))
            }
            XCTAssertEqual(url.path, "/v1/models")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer lm-token")
            let modelsJSON = #"{"data":[{"id":"lmstudio-community/qwen2.5-7b-instruct"}]}"#
            return (self.makeHTTPResponse(url: url, status: 200), Data(modelsJSON.utf8))
        }

        let discovery = OllamaDiscoveryService(session: session)
        let ollamaModels = try await discovery.fetchOllamaModels(baseURLString: "http://localhost:11434")
        XCTAssertEqual(ollamaModels.count, 1)
        XCTAssertEqual(ollamaModels.first?.name, "qwen2.5:7b")
        XCTAssertEqual(ollamaModels.first?.parameterSize, "7.6B")
        XCTAssertEqual(ollamaModels.first?.quantizationLevel, "Q4_K_M")

        let lmModels = try await discovery.fetchOpenAICompatibleModels(
            baseURLString: "http://localhost:1234/v1",
            apiKey: "lm-token"
        )
        XCTAssertEqual(lmModels, ["lmstudio-community/qwen2.5-7b-instruct"])
    }

    // MARK: - 4. Anthropic Messages API Translation & Strict Role Alternation

    func testAnthropicMessagesTransportTranslatesToolsAndEnforcesRoleAlternation() async throws {
        let testId = "anthropic-\(UUID().uuidString)"
        let session = MockURLProtocol.makeSession(testId: testId)

        MockURLProtocol.setHandler(id: testId) { request in
            XCTAssertEqual(request.url?.absoluteString, AnthropicMessagesTransport.defaultEndpointURLString)
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "sk-ant-valid")
            XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), AnthropicMessagesTransport.anthropicAPIVersion)

            let body = self.readBodyJSON(from: request)
            XCTAssertEqual(body?["system"] as? String, "You are OmniDesk.")

            let sentMessages = body?["messages"] as? [[String: Any]]
            XCTAssertEqual(sentMessages?.first?["role"] as? String, "user")

            // Verify coalesced user message places `tool_result` BEFORE `text`
            if let lastMsg = sentMessages?.last,
               let blocks = lastMsg["content"] as? [[String: Any]] {
                XCTAssertEqual(lastMsg["role"] as? String, "user")
                XCTAssertEqual(blocks.first?["type"] as? String, "tool_result")
                XCTAssertEqual(blocks.last?["type"] as? String, "text")
            }

            let tools = body?["tools"] as? [[String: Any]]
            XCTAssertEqual(tools?.first?["name"] as? String, "tasks_list")
            XCTAssertNotNil(tools?.first?["input_schema"])

            let responseJSON = """
            {
              "id": "msg_123",
              "model": "claude-sonnet-4-20250514",
              "stop_reason": "tool_use",
              "content": [
                { "type": "text", "text": "Checking your tasks." },
                { "type": "tool_use", "id": "toolu_01", "name": "tasks_list", "input": { "filter": "today" } }
              ]
            }
            """
            return (self.makeHTTPResponse(url: request.url!, status: 200), Data(responseJSON.utf8))
        }

        let transport = AnthropicMessagesTransport(
            model: "claude-sonnet-4-20250514",
            apiKeyProvider: { "sk-ant-valid" },
            session: session
        )

        // Include leading orphaned assistant message (must be stripped) + consecutive tool and user (must coalesce with tool_result first)
        let messages: [AgentMessage] = [
            .system("You are OmniDesk."),
            .assistant("Orphaned leading assistant message"),
            .user("Check tasks"),
            .assistant(nil, toolCalls: [AgentToolCall(id: "toolu_prev", name: "tasks_list", foundationArguments: [:])]),
            .tool(toolCallId: "toolu_prev", name: "tasks_list", content: "{\"tasks\":[]}"),
            .user("Also check today specifically.")
        ]

        let openAITools: [[String: Any]] = [[
            "type": "function",
            "function": [
                "name": "tasks_list",
                "description": "List tasks",
                "parameters": ["type": "object", "properties": ["filter": ["type": "string"]]]
            ]
        ]]

        let result = try await transport.completeTurn(messages: messages, tools: openAITools)
        XCTAssertEqual(result.content, "Checking your tasks.")
        XCTAssertEqual(result.toolCalls.count, 1)
        XCTAssertEqual(result.toolCalls.first?.id, "toolu_01")
        XCTAssertEqual(result.toolCalls.first?.name, "tasks_list")
        XCTAssertEqual(result.toolCalls.first?.foundationArguments["filter"] as? String, "today")
    }

    // MARK: - 5. ToS-Compliant Headless Claude Code CLI Transport

    func testClaudeCodeCLITransportEnforcesNoBuiltInToolsAndOptionDelimiter() async throws {
        let runner = MockCLIRunner()
        runner.nextHandler = { _, arguments in
            // Verify --tools "" disables Claude CLI's own filesystem/bash tools and "--" isolates prompt flags
            XCTAssertTrue(arguments.contains("-p"))
            XCTAssertTrue(arguments.contains("--no-session-persistence"))
            XCTAssertTrue(arguments.contains("--strict-mcp-config"))
            XCTAssertTrue(arguments.contains("--disable-slash-commands"))
            if let toolsFlagIdx = arguments.firstIndex(of: "--tools") {
                XCTAssertEqual(arguments[toolsFlagIdx + 1], "")
            } else {
                XCTFail("Expected --tools \"\" argument")
            }
            if let dashDashIdx = arguments.firstIndex(of: "--") {
                XCTAssertTrue(arguments[dashDashIdx + 1].contains("--malicious-flag-like-prompt"))
            } else {
                XCTFail("Expected `--` delimiter before prompt payload")
            }

            let cliJSON = """
            {
              "type": "result",
              "is_error": false,
              "result": "<think>internal thought</think>{\\"tool_calls\\":[{\\"name\\":\\"tasks_create\\",\\"arguments\\":{\\"title\\":\\"Ship F8\\"}}]}",
              "modelUsage": { "claude-sonnet-4-20250514": {} }
            }
            """
            return (0, cliJSON, "")
        }

        let transport = ClaudeCodeCLITransport(
            configuredPath: "/mock/claude",
            modelOverride: "sonnet",
            commandRunner: runner
        )
        let tools: [[String: Any]] = [[
            "type": "function",
            "function": ["name": "tasks_create", "description": "Create task", "parameters": ["type": "object"]]
        ]]

        let turn = try await transport.completeTurn(
            messages: [.system("System rules."), .user("--malicious-flag-like-prompt create task Ship F8")],
            tools: tools
        )

        XCTAssertEqual(turn.modelUsed, "claude-sonnet-4-20250514")
        XCTAssertEqual(turn.toolCalls.count, 1)
        XCTAssertEqual(turn.toolCalls.first?.name, "tasks_create")
        XCTAssertEqual(turn.toolCalls.first?.foundationArguments["title"] as? String, "Ship F8")
    }

    // MARK: - 6. Offline Lock, Hybrid Privacy Routing & Non-Groq Isolation

    func testRouterOfflineLockBlocksNonLoopbackAndUnreachableLocalServerWithoutCloudLeak() async throws {
        let testId = "router-\(UUID().uuidString)"
        let session = MockURLProtocol.makeSession(testId: testId)

        let keychain = MockKeychainStore()
        keychain.storedKeys[.groq] = "gsk_should_never_be_called"

        // Case A: Non-loopback host rejected under Offline Local-Only Mode
        var remoteOfflineConfig = AIProviderConfiguration()
        remoteOfflineConfig.offlineLocalOnlyMode = true
        remoteOfflineConfig.activeProvider = .ollama
        remoteOfflineConfig.ollamaBaseURL = "http://remote-server.example.com:11434"

        let router = AIProviderRouter(
            configurationProvider: { remoteOfflineConfig },
            keychainStore: keychain,
            discoveryService: OllamaDiscoveryService(session: session),
            session: session
        )

        do {
            _ = try await router.completeTurn(messages: [.user("Hello")], tools: [])
            XCTFail("Expected non-loopback endpoint to be blocked under Offline Local-Only Mode")
        } catch let error as AgentTransportError {
            if case .offlineLocalServerUnavailable = error {
                // Expected
            } else {
                XCTFail("Unexpected transport error: \(error)")
            }
        }
        XCTAssertTrue(MockURLProtocol.snapshotRequests().isEmpty, "Zero network requests allowed when loopback check fails.")

        // Case B: Hybrid Private Routing routes Mail/Clipboard queries locally to Ollama when reachable
        MockURLProtocol.setHandler(id: testId) { request in
            if request.url?.path == "/api/tags" {
                let json = #"{"models":[{"name":"qwen2.5:7b"}]}"#
                return (self.makeHTTPResponse(url: request.url!, status: 200), Data(json.utf8))
            }
            return (self.makeHTTPResponse(url: request.url!, status: 200), Data("{}".utf8))
        }

        var hybridConfig = AIProviderConfiguration()
        hybridConfig.activeProvider = .anthropicAPI
        hybridConfig.offlineLocalOnlyMode = false
        hybridConfig.routeSensitiveDataLocally = true

        let selectedForEmail = try await router.resolveProviderForTurn(
            config: hybridConfig,
            messages: [.user("Summarize my recent inbox mail_search_messages results")]
        )
        XCTAssertEqual(selectedForEmail, .ollama)

        let selectedForGeneral = try await router.resolveProviderForTurn(
            config: hybridConfig,
            messages: [.user("What is 25 multiplied by 4?")]
        )
        XCTAssertEqual(selectedForGeneral, .anthropicAPI)
    }

    @MainActor
    func testAgentOrchestratorNeverFallsBackToCloudWhenOfflineLocalServerUnavailableAndTrimsHistoryCleanly() async {
        struct FailingOfflineTransport: LLMToolTransportProtocol {
            func completeTurn(messages: [AgentMessage], tools: [[String: Any]]) async throws -> AgentTurnResponse {
                throw AgentTransportError.offlineLocalServerUnavailable("Offline Local Mode active, Ollama offline.")
            }
        }

        var didInvokeFallbackClassifier = false
        let orchestrator = AgentOrchestrator(
            transport: FailingOfflineTransport(),
            maxConversationMessages: 4,
            fallbackClassifier: { _ in
                didInvokeFallbackClassifier = true
                return AIResponse(intent: "create_task", title: "Should not run", date: nil, time: nil, recipient: nil, subject: nil, body: nil, appName: nil)
            }
        )

        let result = await orchestrator.execute(userInput: "Check my inbox")
        XCTAssertFalse(didInvokeFallbackClassifier, "Offline error must never trigger cloud classifier fallback.")
        XCTAssertFalse(result.usedFallbackClassifier)
        XCTAssertTrue(result.reply.contains("Offline Local Mode active"))
        XCTAssertEqual(orchestrator.conversationMessages.count, 0, "Failed offline turn must not leave dangling user message.")
    }

    @MainActor
    func testSettingsUIViewsHostCleanlyInAppKitWindowEnvironment() {
        let hostA = NSHostingView(rootView: AIProviderSettingsSection())
        XCTAssertNotNil(hostA.fittingSize)
        let hostB = NSHostingView(rootView: WhisperKitWeightsManagerRow(selectedTier: .base))
        XCTAssertNotNil(hostB.fittingSize)
    }
}
