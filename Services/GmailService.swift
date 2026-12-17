//
//  GmailService.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 31/03/26.
//

import Foundation
import Combine
import AppKit
import AuthenticationServices
import Network

/// Abstraction over `ASWebAuthenticationSession` enabling deterministic unit tests of PKCE OAuth flows.
public nonisolated protocol GmailAuthSessionProviding: Sendable {
    @MainActor
    func authenticate(authorizationURL: URL, callbackURLScheme: String) async throws -> URL
}

/// Abstraction over local loopback HTTP redirect capture (`http://127.0.0.1:<port>/oauth2redirect`) for Google Desktop OAuth clients.
public nonisolated protocol GmailLoopbackAuthProviding: Sendable {
    func authenticateViaLoopback(authorizationURLBuilder: @escaping @Sendable (String) -> URL?) async throws -> (redirectURI: String, callbackURL: URL)
}

/// System `ASWebAuthenticationSession` presenter retaining active session strongly until completion.
public nonisolated final class SystemGmailAuthSessionProvider: NSObject, GmailAuthSessionProviding, ASWebAuthenticationPresentationContextProviding, @unchecked Sendable {

    public static let shared = SystemGmailAuthSessionProvider()

    @MainActor
    private var activeSession: ASWebAuthenticationSession?

    @MainActor
    public func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
    }

    @MainActor
    public func authenticate(authorizationURL: URL, callbackURLScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            var hasResumed = false
            let finishOnce: @MainActor (Result<URL, Error>) -> Void = { [weak self] result in
                guard !hasResumed else { return }
                hasResumed = true
                self?.activeSession = nil
                switch result {
                case .success(let url):
                    continuation.resume(returning: url)
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }

            let session = ASWebAuthenticationSession(
                url: authorizationURL,
                callbackURLScheme: callbackURLScheme
            ) { callbackURL, error in
                Task { @MainActor in
                    if let authError = error as? ASWebAuthenticationSessionError,
                       authError.code == .canceledLogin {
                        finishOnce(.failure(GmailServiceError.oauthCancelled))
                        return
                    }
                    if let error {
                        finishOnce(.failure(error))
                        return
                    }
                    guard let callbackURL else {
                        finishOnce(.failure(GmailServiceError.invalidCallbackURL("Missing redirect URL.")))
                        return
                    }
                    finishOnce(.success(callbackURL))
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.activeSession = session
            if !session.start() {
                finishOnce(.failure(GmailServiceError.oauthCancelled))
            }
        }
    }
}

/// RFC 8252 loopback HTTP listener (`127.0.0.1:<ephemeralPort>`) supporting Google Desktop OAuth clients safely.
public nonisolated final class SystemGmailLoopbackAuthProvider: GmailLoopbackAuthProviding, @unchecked Sendable {

    public static let shared = SystemGmailLoopbackAuthProvider()

    public init() {}

    public func authenticateViaLoopback(
        authorizationURLBuilder: @escaping @Sendable (String) -> URL?
    ) async throws -> (redirectURI: String, callbackURL: URL) {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: params)

        return try await withCheckedThrowingContinuation { continuation in
            let queue = DispatchQueue(label: "com.omnidesk.gmail.loopback")
            let stateBox = LoopbackOAuthStateBox(listener: listener, continuation: continuation)

            listener.newConnectionHandler = { connection in
                connection.start(queue: queue)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                    let rawRequest = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    let firstLine = rawRequest.split(separator: "\r\n", maxSplits: 1).first
                        ?? rawRequest.split(separator: "\n", maxSplits: 1).first
                        ?? ""
                    let parts = firstLine.split(separator: " ")
                    let requestTarget = parts.count >= 2 ? String(parts[1]) : "/"
                    let targetComponents = URLComponents(string: requestTarget)

                    // Ignore benign automatic browser requests such as /favicon.ico without aborting OAuth.
                    if targetComponents?.path == "/favicon.ico" {
                        let notFound = "HTTP/1.1 404 Not Found\r\nConnection: close\r\nContent-Length: 0\r\n\r\n"
                        connection.send(content: Data(notFound.utf8), completion: .contentProcessed { _ in
                            connection.cancel()
                        })
                        return
                    }

                    guard let currentRedirect = stateBox.boundRedirectURI,
                          let base = URLComponents(string: currentRedirect),
                          let targetComponents,
                          targetComponents.path == "/oauth2redirect" else {
                        let badReq = "HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n"
                        connection.send(content: Data(badReq.utf8), completion: .contentProcessed { _ in
                            connection.cancel()
                        })
                        stateBox.completeOnce(.failure(GmailServiceError.invalidCallbackURL("Invalid loopback OAuth HTTP request.")))
                        return
                    }

                    let bodyHTML = """
                    <html><body style="font-family:-apple-system,sans-serif;text-align:center;padding:48px;">
                    <h2>OmniDesk Gmail Connected</h2>
                    <p>You can close this browser tab and return to OmniDesk.</p>
                    </body></html>
                    """
                    let httpReply = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\nContent-Length: \(bodyHTML.utf8.count)\r\n\r\n\(bodyHTML)"
                    connection.send(content: Data(httpReply.utf8), completion: .contentProcessed { _ in
                        connection.cancel()
                    })

                    var combined = base
                    combined.percentEncodedQuery = targetComponents.percentEncodedQuery
                    if let callbackURL = combined.url {
                        stateBox.completeOnce(.success((redirectURI: currentRedirect, callbackURL: callbackURL)))
                    } else {
                        stateBox.completeOnce(.failure(GmailServiceError.invalidCallbackURL("Malformed OAuth redirect query.")))
                    }
                }
            }

            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard let port = listener.port?.rawValue else {
                        stateBox.completeOnce(.failure(GmailServiceError.invalidCallbackURL("Failed binding loopback port.")))
                        return
                    }
                    let redirect = "http://127.0.0.1:\(port)/oauth2redirect"
                    stateBox.boundRedirectURI = redirect
                    guard let authURL = authorizationURLBuilder(redirect) else {
                        stateBox.completeOnce(.failure(GmailServiceError.invalidCallbackURL("Could not compose Google authorization URL.")))
                        return
                    }
                    DispatchQueue.main.async {
                        if !NSWorkspace.shared.open(authURL) {
                            stateBox.completeOnce(.failure(GmailServiceError.oauthCancelled))
                        }
                    }
                case .failed(let error):
                    stateBox.completeOnce(.failure(error))
                default:
                    break
                }
            }

            listener.start(queue: queue)

            queue.asyncAfter(deadline: .now() + 180) {
                stateBox.completeOnce(.failure(GmailServiceError.oauthCancelled))
            }
        }
    }
}

private nonisolated final class LoopbackOAuthStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var _boundRedirectURI: String?
    private let listener: NWListener
    private let continuation: CheckedContinuation<(redirectURI: String, callbackURL: URL), Error>

    init(
        listener: NWListener,
        continuation: CheckedContinuation<(redirectURI: String, callbackURL: URL), Error>
    ) {
        self.listener = listener
        self.continuation = continuation
    }

    var boundRedirectURI: String? {
        get { lock.withLock { _boundRedirectURI } }
        set { lock.withLock { _boundRedirectURI = newValue } }
    }

    func completeOnce(_ result: Result<(redirectURI: String, callbackURL: URL), Error>) {
        let shouldResume = lock.withLock { () -> Bool in
            guard !finished else { return false }
            finished = true
            return true
        }
        guard shouldResume else { return }
        listener.cancel()
        continuation.resume(with: result)
    }
}

/// Native Google OAuth 2.0 PKCE + Gmail REST v1 client with Keychain tokens and strict offline lock enforcement.
public nonisolated final class GmailService: @unchecked Sendable {

    public static let shared = GmailService()

    public static let authEndpointString = "https://accounts.google.com/o/oauth2/v2/auth"
    public static let tokenEndpointString = "https://oauth2.googleapis.com/token"
    public static let gmailAPIBaseString = "https://gmail.googleapis.com/gmail/v1/users/me"

    public static let oauthScopes: [String] = [
        "https://www.googleapis.com/auth/gmail.readonly",
        "https://www.googleapis.com/auth/gmail.compose",
        "https://www.googleapis.com/auth/gmail.send"
    ]

    private let tokenStore: any GmailTokenStoring
    private let authSessionProvider: any GmailAuthSessionProviding
    private let loopbackAuthProvider: any GmailLoopbackAuthProviding
    private let session: URLSession
    private let userDefaults: UserDefaults
    private let offlineModeChecker: @Sendable () -> Bool
    private let nowProvider: @Sendable () -> Date
    private let lock = NSLock()

    public init(
        tokenStore: any GmailTokenStoring = SystemGmailTokenKeychainStore.shared,
        authSessionProvider: any GmailAuthSessionProviding = SystemGmailAuthSessionProvider.shared,
        loopbackAuthProvider: any GmailLoopbackAuthProviding = SystemGmailLoopbackAuthProvider.shared,
        session: URLSession? = nil,
        userDefaults: UserDefaults = .standard,
        offlineModeChecker: (@Sendable () -> Bool)? = nil,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.tokenStore = tokenStore
        self.authSessionProvider = authSessionProvider
        self.loopbackAuthProvider = loopbackAuthProvider
        self.userDefaults = userDefaults
        self.offlineModeChecker = offlineModeChecker ?? {
            AIProviderRouter.shared.currentConfigurationSnapshot().offlineLocalOnlyMode
        }
        self.nowProvider = nowProvider

        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 25
            cfg.timeoutIntervalForResource = 60
            self.session = URLSession(configuration: cfg)
        }
    }

    // MARK: - Configuration & Connection Status

    public func currentConfiguration() -> GmailOAuthConfiguration {
        GmailOAuthConfiguration.loadPersisted(userDefaults: userDefaults)
    }

    public func updateClientID(_ clientID: String) {
        var cfg = currentConfiguration()
        cfg.clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.persist(userDefaults: userDefaults)
    }

    public func updateClientMode(_ mode: GmailOAuthClientMode) {
        var cfg = currentConfiguration()
        cfg.clientMode = mode
        cfg.persist(userDefaults: userDefaults)
    }

    public func hasClientSecret() -> Bool {
        guard let secret = try? tokenStore.loadClientSecret() else { return false }
        return !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func updateClientSecret(_ secret: String) throws {
        try tokenStore.saveClientSecret(secret)
    }

    public func hasConnectedAccount() -> Bool {
        (try? tokenStore.loadBundle()) != nil
    }

    public func connectedEmail() -> String? {
        try? tokenStore.loadBundle()?.connectedEmail
    }

    public func disconnect() throws {
        try tokenStore.deleteBundle()
    }

    // MARK: - PKCE OAuth Flow

    public static func buildAuthorizationURL(
        clientID: String,
        redirectURI: String = GmailOAuthConfiguration.defaultRedirectURI,
        pkce: GmailPKCEChallenge
    ) -> URL? {
        guard var components = URLComponents(string: authEndpointString) else { return nil }
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: oauthScopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge", value: pkce.codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: pkce.state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent")
        ]
        return components.url
    }

    /// Launches Google Sign-In PKCE flow, verifies OAuth `state`, exchanges code for tokens, and saves to Keychain.
    @discardableResult
    public func connectAccount(
        clientIDOverride: String? = nil,
        clientModeOverride: GmailOAuthClientMode? = nil
    ) async throws -> GmailTokenBundle {
        try enforceOnlineAllowed()

        var cfg = currentConfiguration()
        let resolvedClientID = (clientIDOverride ?? cfg.clientID).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedClientID.isEmpty else {
            throw GmailServiceError.missingClientID
        }
        if clientIDOverride != nil {
            cfg.clientID = resolvedClientID
        }
        if let clientModeOverride {
            cfg.clientMode = clientModeOverride
        }
        if clientIDOverride != nil || clientModeOverride != nil {
            cfg.persist(userDefaults: userDefaults)
        }

        let pkce = GmailPKCEChallenge()
        let effectiveRedirectURI: String
        let callbackURL: URL

        switch cfg.clientMode {
        case .iosReversed:
            let custom = cfg.effectiveCustomRedirect(for: resolvedClientID)
            effectiveRedirectURI = custom.redirectURI
            guard let authURL = Self.buildAuthorizationURL(
                clientID: resolvedClientID,
                redirectURI: custom.redirectURI,
                pkce: pkce
            ) else {
                throw GmailServiceError.invalidCallbackURL("Could not compose Google authorization URL.")
            }
            callbackURL = try await authSessionProvider.authenticate(
                authorizationURL: authURL,
                callbackURLScheme: custom.callbackScheme
            )

        case .desktopLoopback:
            let loopbackResult = try await loopbackAuthProvider.authenticateViaLoopback { loopbackRedirectURI in
                Self.buildAuthorizationURL(
                    clientID: resolvedClientID,
                    redirectURI: loopbackRedirectURI,
                    pkce: pkce
                )
            }
            effectiveRedirectURI = loopbackResult.redirectURI
            callbackURL = loopbackResult.callbackURL
        }

        // Re-check offline privacy lock after returning from external browser authentication before issuing token HTTP requests.
        try enforceOnlineAllowed()

        let queryItems = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let errorParam = queryItems.first(where: { $0.name == "error" })?.value {
            throw GmailServiceError.tokenExchangeFailed(errorParam)
        }
        let returnedState = queryItems.first(where: { $0.name == "state" })?.value
        guard returnedState == pkce.state else {
            throw GmailServiceError.invalidCallbackURL("OAuth state mismatch (possible CSRF).")
        }
        guard let code = queryItems.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw GmailServiceError.invalidCallbackURL("Authorization code missing from redirect URL.")
        }

        let clientSecret = (cfg.clientMode == .desktopLoopback) ? (try? tokenStore.loadClientSecret()) : nil
        var bundle = try await exchangeAuthorizationCode(
            code: code,
            clientID: resolvedClientID,
            clientSecret: clientSecret,
            redirectURI: effectiveRedirectURI,
            codeVerifier: pkce.codeVerifier
        )

        if let profileEmail = try? await fetchProfileEmail(accessToken: bundle.accessToken) {
            bundle.connectedEmail = profileEmail
        }

        try tokenStore.saveBundle(bundle)
        return bundle
    }

    public func validAccessToken() async throws -> String {
        try enforceOnlineAllowed()

        guard var bundle = try tokenStore.loadBundle() else {
            throw GmailServiceError.notConnected
        }

        if !bundle.isExpiredOrExpiringSoon(now: nowProvider()) {
            return bundle.accessToken
        }

        guard let refreshToken = bundle.refreshToken, !refreshToken.isEmpty else {
            throw GmailServiceError.notConnected
        }

        let cfg = currentConfiguration()
        let clientID = cfg.clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else {
            throw GmailServiceError.missingClientID
        }

        let clientSecret = (cfg.clientMode == .desktopLoopback) ? (try? tokenStore.loadClientSecret()) : nil
        let refreshed = try await refreshAccessToken(
            refreshToken: refreshToken,
            clientID: clientID,
            clientSecret: clientSecret,
            existingEmail: bundle.connectedEmail
        )
        bundle = refreshed
        try tokenStore.saveBundle(bundle)
        return bundle.accessToken
    }

    // MARK: - Gmail REST Operations

    public func searchMessages(query: String, maxResults: Int = 5) async throws -> [GmailMessageSummary] {
        let token = try await validAccessToken()
        let boundedMax = max(1, min(maxResults, 15))
        guard var components = URLComponents(string: "\(Self.gmailAPIBaseString)/messages") else {
            throw GmailServiceError.invalidResponse("Bad Gmail endpoint URL.")
        }
        var items: [URLQueryItem] = [
            URLQueryItem(name: "maxResults", value: String(boundedMax))
        ]
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            items.append(URLQueryItem(name: "q", value: trimmedQuery))
        }
        components.queryItems = items

        guard let url = components.url else {
            throw GmailServiceError.invalidResponse("Bad Gmail search query URL.")
        }

        let data = try await performAuthorizedJSONRequest(url: url, method: "GET", bodyData: nil, bearerToken: token)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GmailServiceError.invalidResponse("Failed to decode Gmail message list.")
        }
        guard let rawMessages = json["messages"] as? [[String: Any]] else {
            return []
        }

        var summaries: [GmailMessageSummary] = []
        for entry in rawMessages.prefix(boundedMax) {
            guard let id = entry["id"] as? String, !id.isEmpty else { continue }
            if let detailed = try? await readMessage(id: id, bearerOverride: token) {
                summaries.append(detailed)
            }
        }
        return summaries
    }

    public func readMessage(id: String, bearerOverride: String? = nil) async throws -> GmailMessageSummary {
        let cleanId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else {
            throw ConnectorError.invalidArguments(details: "Gmail message 'id' is required.")
        }
        let token: String
        if let bearerOverride {
            token = bearerOverride
        } else {
            token = try await validAccessToken()
        }

        let encodedId = cleanId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cleanId
        guard let url = URL(string: "\(Self.gmailAPIBaseString)/messages/\(encodedId)?format=full") else {
            throw GmailServiceError.invalidResponse("Invalid Gmail message URL.")
        }

        let data = try await performAuthorizedJSONRequest(url: url, method: "GET", bodyData: nil, bearerToken: token)
        return try Self.parseMessageJSON(data: data)
    }

    public func createDraft(to: String, subject: String, body: String) async throws -> (draftId: String, threadId: String?) {
        let token = try await validAccessToken()
        let rawRFC2822 = Self.encodeRFC2822Base64URL(to: to, subject: subject, body: body)
        guard let url = URL(string: "\(Self.gmailAPIBaseString)/drafts") else {
            throw GmailServiceError.invalidResponse("Invalid Gmail drafts URL.")
        }

        let payload: [String: Any] = [
            "message": [
                "raw": rawRFC2822
            ]
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: payload)
        let data = try await performAuthorizedJSONRequest(url: url, method: "POST", bodyData: jsonData, bearerToken: token)

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let draftId = json["id"] as? String else {
            throw GmailServiceError.invalidResponse("Missing draft id in Gmail response.")
        }
        let threadId = (json["message"] as? [String: Any])?["threadId"] as? String
        return (draftId, threadId)
    }

    public func sendMessage(to: String, subject: String, body: String) async throws -> (messageId: String, threadId: String?) {
        let token = try await validAccessToken()
        let rawRFC2822 = Self.encodeRFC2822Base64URL(to: to, subject: subject, body: body)
        guard let url = URL(string: "\(Self.gmailAPIBaseString)/messages/send") else {
            throw GmailServiceError.invalidResponse("Invalid Gmail send URL.")
        }

        let payload: [String: Any] = ["raw": rawRFC2822]
        let jsonData = try JSONSerialization.data(withJSONObject: payload)
        let data = try await performAuthorizedJSONRequest(url: url, method: "POST", bodyData: jsonData, bearerToken: token)

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let messageId = json["id"] as? String else {
            throw GmailServiceError.invalidResponse("Missing message id in Gmail send response.")
        }
        let threadId = json["threadId"] as? String
        return (messageId, threadId)
    }

    // MARK: - Formatting & Sanitization Helpers

    /// Encodes a clean UTF-8 RFC 2822 message as base64url (stripped of CRLF header injection).
    public static func encodeRFC2822Base64URL(to: String, subject: String, body: String) -> String {
        let cleanTo = to.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        let cleanSubject = subject.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        let rfc2822 = [
            "To: \(cleanTo)",
            "Subject: \(cleanSubject)",
            "MIME-Version: 1.0",
            "Content-Type: text/plain; charset=\"UTF-8\"",
            "",
            body
        ].joined(separator: "\r\n")
        return GmailPKCEChallenge.base64URLEncode(Data(rfc2822.utf8))
    }

    public static func decodeBase64URLString(_ base64url: String) -> String? {
        var padded = base64url
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = padded.count % 4
        if remainder > 0 {
            padded += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: padded) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func wrapUntrustedEmailContent(_ raw: String, maxChars: Int = 2500) -> String {
        var sanitized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "</untrusted_content", with: "&lt;/untrusted_content", options: .caseInsensitive)
            .replacingOccurrences(of: "<untrusted_content", with: "&lt;untrusted_content", options: .caseInsensitive)
        if sanitized.count > maxChars {
            sanitized = String(sanitized.prefix(maxChars - 14)) + "...[truncated]"
        }
        return "<untrusted_content type=\"gmail_message\">\n\(sanitized)\n</untrusted_content>"
    }

    public static func parseMessageJSON(data: Data) throws -> GmailMessageSummary {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = json["id"] as? String else {
            throw GmailServiceError.invalidResponse("Missing id in Gmail message payload.")
        }
        let threadId = json["threadId"] as? String
        let snippet = (json["snippet"] as? String) ?? ""
        let payload = json["payload"] as? [String: Any]
        let headers = (payload?["headers"] as? [[String: Any]]) ?? []

        func headerValue(_ name: String) -> String? {
            headers.first { ($0["name"] as? String)?.caseInsensitiveCompare(name) == .orderedSame }?["value"] as? String
        }

        let subject = headerValue("Subject") ?? "(No Subject)"
        let from = headerValue("From") ?? "(Unknown Sender)"
        let to = headerValue("To")
        let dateStr = headerValue("Date") ?? ""
        let bodyText = extractPlainBody(from: payload) ?? snippet

        return GmailMessageSummary(
            id: id,
            threadId: threadId,
            subject: subject,
            from: from,
            to: to,
            dateString: dateStr,
            snippet: snippet,
            bodyText: bodyText
        )
    }

    private static func extractPlainBody(from part: [String: Any]?) -> String? {
        guard let part else { return nil }
        let mimeType = (part["mimeType"] as? String)?.lowercased() ?? ""
        if mimeType == "text/plain",
           let bodyDict = part["body"] as? [String: Any],
           let encoded = bodyDict["data"] as? String,
           let decoded = decodeBase64URLString(encoded) {
            return decoded
        }
        if let subparts = part["parts"] as? [[String: Any]] {
            for child in subparts {
                if let text = extractPlainBody(from: child) {
                    return text
                }
            }
        }
        if let bodyDict = part["body"] as? [String: Any],
           let encoded = bodyDict["data"] as? String,
           let decoded = decodeBase64URLString(encoded) {
            return decoded
        }
        return nil
    }

    // MARK: - Private HTTP Helpers

    private func enforceOnlineAllowed() throws {
        if offlineModeChecker() {
            throw GmailServiceError.offlineLocalOnlyBlocked
        }
    }

    private func exchangeAuthorizationCode(
        code: String,
        clientID: String,
        clientSecret: String?,
        redirectURI: String,
        codeVerifier: String
    ) async throws -> GmailTokenBundle {
        var params: [(String, String)] = [
            ("client_id", clientID),
            ("code", code),
            ("code_verifier", codeVerifier),
            ("redirect_uri", redirectURI),
            ("grant_type", "authorization_code")
        ]
        if let clientSecret, !clientSecret.isEmpty {
            params.append(("client_secret", clientSecret))
        }
        return try await postTokenEndpoint(formParams: params, fallbackRefreshToken: nil, existingEmail: nil)
    }

    private func refreshAccessToken(
        refreshToken: String,
        clientID: String,
        clientSecret: String?,
        existingEmail: String?
    ) async throws -> GmailTokenBundle {
        var params: [(String, String)] = [
            ("client_id", clientID),
            ("refresh_token", refreshToken),
            ("grant_type", "refresh_token")
        ]
        if let clientSecret, !clientSecret.isEmpty {
            params.append(("client_secret", clientSecret))
        }
        return try await postTokenEndpoint(formParams: params, fallbackRefreshToken: refreshToken, existingEmail: existingEmail)
    }

    private func postTokenEndpoint(
        formParams: [(String, String)],
        fallbackRefreshToken: String?,
        existingEmail: String?
    ) async throws -> GmailTokenBundle {
        guard let url = URL(string: Self.tokenEndpointString) else {
            throw GmailServiceError.tokenExchangeFailed("Invalid Google token endpoint URL.")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        var components = URLComponents()
        components.queryItems = formParams.map { URLQueryItem(name: $0.0, value: $0.1) }
        request.httpBody = Data((components.percentEncodedQuery ?? "").utf8)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GmailServiceError.tokenExchangeFailed("Non-HTTP response.")
        }
        guard http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw GmailServiceError.tokenExchangeFailed("HTTP \(http.statusCode): \(String(body.prefix(200)))")
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = json["access_token"] as? String,
              !accessToken.isEmpty else {
            throw GmailServiceError.tokenExchangeFailed("Missing access_token in Google response.")
        }

        let expiresIn = (json["expires_in"] as? TimeInterval) ?? 3600.0
        let newRefresh = (json["refresh_token"] as? String) ?? fallbackRefreshToken
        return GmailTokenBundle(
            accessToken: accessToken,
            refreshToken: newRefresh,
            expiresAt: nowProvider().addingTimeInterval(expiresIn),
            connectedEmail: existingEmail
        )
    }

    private func fetchProfileEmail(accessToken: String) async throws -> String? {
        guard let url = URL(string: "\(Self.gmailAPIBaseString)/profile") else { return nil }
        let data = try await performAuthorizedJSONRequest(url: url, method: "GET", bodyData: nil, bearerToken: accessToken)
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return json?["emailAddress"] as? String
    }

    private func performAuthorizedJSONRequest(
        url: URL,
        method: String,
        bodyData: Data?,
        bearerToken: String
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bodyData {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = bodyData
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GmailServiceError.invalidResponse("Non-HTTP Gmail API response.")
        }
        guard (200...299).contains(http.statusCode) else {
            let errBody = String(data: data, encoding: .utf8) ?? ""
            throw GmailServiceError.httpError(statusCode: http.statusCode, message: String(errBody.prefix(240)))
        }
        return data
    }
}

/// `@MainActor` UI coordinator driving Gmail OAuth connection state inside Settings.
@MainActor
public final class GmailAccountCoordinator: ObservableObject {

    public static let shared = GmailAccountCoordinator()

    @Published public var clientID: String {
        didSet {
            gmailService.updateClientID(clientID)
        }
    }
    @Published public var clientMode: GmailOAuthClientMode {
        didSet {
            gmailService.updateClientMode(clientMode)
        }
    }
    @Published public private(set) var hasStoredClientSecret: Bool = false
    @Published public private(set) var isConnected: Bool = false
    @Published public private(set) var connectedEmail: String? = nil
    @Published public private(set) var isAuthenticating: Bool = false
    @Published public private(set) var statusMessage: String? = nil
    @Published public private(set) var statusIsError: Bool = false

    private let gmailService: GmailService

    public init(gmailService: GmailService = .shared) {
        self.gmailService = gmailService
        let cfg = gmailService.currentConfiguration()
        self.clientID = cfg.clientID
        self.clientMode = cfg.clientMode
        refreshConnectionState()
    }

    public func refreshConnectionState() {
        isConnected = gmailService.hasConnectedAccount()
        connectedEmail = gmailService.connectedEmail()
        hasStoredClientSecret = gmailService.hasClientSecret()
    }

    public func saveClientSecret(_ secret: String) {
        do {
            try gmailService.updateClientSecret(secret)
            hasStoredClientSecret = gmailService.hasClientSecret()
            statusIsError = false
            statusMessage = hasStoredClientSecret
                ? "Saved Desktop OAuth Client Secret in Keychain."
                : "Removed stored Desktop OAuth Client Secret."
        } catch {
            statusIsError = true
            statusMessage = error.localizedDescription
        }
    }

    public func connect() async {
        isAuthenticating = true
        statusIsError = false
        statusMessage = nil
        defer { isAuthenticating = false }

        do {
            let bundle = try await gmailService.connectAccount(
                clientIDOverride: clientID,
                clientModeOverride: clientMode
            )
            isConnected = true
            connectedEmail = bundle.connectedEmail
            statusIsError = false
            statusMessage = bundle.connectedEmail.map { "Connected as \($0)" } ?? "Connected to Gmail."
        } catch {
            statusIsError = true
            statusMessage = error.localizedDescription
        }
    }

    public func disconnect() {
        do {
            try gmailService.disconnect()
            isConnected = false
            connectedEmail = nil
            statusIsError = false
            statusMessage = "Disconnected Gmail credentials from Keychain."
        } catch {
            statusIsError = true
            statusMessage = error.localizedDescription
        }
    }
}
