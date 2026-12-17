//
//  GmailModels.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation
import CryptoKit
import Security

/// Google OAuth client registration type determining secretless custom scheme vs loopback redirect handling.
public nonisolated enum GmailOAuthClientMode: String, Codable, CaseIterable, Sendable, Equatable, Identifiable {
    case iosReversed = "ios_reversed"
    case desktopLoopback = "desktop_loopback"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .iosReversed:
            return "iOS Client (No Secret)"
        case .desktopLoopback:
            return "Desktop Loopback"
        }
    }
}

/// Non-secret OAuth configuration for Gmail PKCE flow (tokens and optional Desktop client secret reside exclusively in macOS Keychain).
public nonisolated struct GmailOAuthConfiguration: Codable, Sendable, Equatable {
    public static let storageKey = "omni_gmail_oauth_config_v1"
    public static let defaultRedirectScheme = "omnidesk-oauth"
    public static let defaultRedirectURI = "omnidesk-oauth:/oauth2redirect"

    public var clientID: String
    public var redirectURI: String
    public var clientMode: GmailOAuthClientMode

    public static let `default` = GmailOAuthConfiguration(clientID: "", redirectURI: defaultRedirectURI, clientMode: .iosReversed)

    public init(
        clientID: String = "",
        redirectURI: String = defaultRedirectURI,
        clientMode: GmailOAuthClientMode = .iosReversed
    ) {
        self.clientID = clientID
        self.redirectURI = redirectURI
        self.clientMode = clientMode
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.clientID = try container.decodeIfPresent(String.self, forKey: .clientID) ?? ""
        self.redirectURI = try container.decodeIfPresent(String.self, forKey: .redirectURI) ?? Self.defaultRedirectURI
        self.clientMode = try container.decodeIfPresent(GmailOAuthClientMode.self, forKey: .clientMode) ?? .iosReversed
    }

    /// Derives Google's RFC 8252 reversed client ID redirect URI (`com.googleusercontent.apps.<id>:/oauth2redirect`) for Google iOS OAuth client IDs.
    public static func deriveIOSRedirectURI(from clientID: String) -> String? {
        let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = ".apps.googleusercontent.com"
        guard trimmed.lowercased().hasSuffix(suffix) else { return nil }
        let prefix = String(trimmed.dropLast(suffix.count))
        guard !prefix.isEmpty else { return nil }
        return "com.googleusercontent.apps.\(prefix):/oauth2redirect"
    }

    /// Resolves the effective custom-scheme redirect URI + callback scheme for `iosReversed` mode cleanly.
    public func effectiveCustomRedirect(for resolvedClientID: String) -> (redirectURI: String, callbackScheme: String) {
        let customTrimmed = redirectURI.trimmingCharacters(in: .whitespacesAndNewlines)
        if clientMode == .iosReversed, let derived = Self.deriveIOSRedirectURI(from: resolvedClientID) {
            let scheme = URL(string: derived)?.scheme ?? Self.defaultRedirectScheme
            return (derived, scheme)
        }
        let fallback = customTrimmed.isEmpty ? Self.defaultRedirectURI : customTrimmed
        let scheme = URL(string: fallback)?.scheme ?? Self.defaultRedirectScheme
        return (fallback, scheme)
    }

    public static func loadPersisted(userDefaults: UserDefaults = .standard) -> GmailOAuthConfiguration {
        guard let data = userDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(GmailOAuthConfiguration.self, from: data) else {
            return .default
        }
        return decoded
    }

    public func persist(userDefaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        userDefaults.set(data, forKey: Self.storageKey)
    }
}

/// Sensitive OAuth 2.0 credentials persisted exclusively in macOS Keychain.
public nonisolated struct GmailTokenBundle: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date
    public var connectedEmail: String?

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        expiresAt: Date,
        connectedEmail: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.connectedEmail = connectedEmail
    }

    public func isExpiredOrExpiringSoon(now: Date = Date(), leewaySeconds: TimeInterval = 60.0) -> Bool {
        expiresAt.timeIntervalSince(now) <= leewaySeconds
    }
}

/// PKCE S256 verifier & challenge pair compliant with RFC 7636.
public nonisolated struct GmailPKCEChallenge: Sendable, Equatable {
    public let codeVerifier: String
    public let codeChallenge: String
    public let state: String

    public init() {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let verifier = Self.base64URLEncode(Data(bytes))

        var stateBytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, stateBytes.count, &stateBytes)

        self.init(verifier: verifier, state: Self.base64URLEncode(Data(stateBytes)))
    }

    /// Deterministic initializer allowing pure cryptographic challenge testing.
    public init(verifier: String, state: String = "test_state") {
        self.codeVerifier = verifier
        let digest = SHA256.hash(data: Data(verifier.utf8))
        self.codeChallenge = Self.base64URLEncode(Data(digest))
        self.state = state
    }

    public static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Decoded Gmail message metadata & plain body.
public nonisolated struct GmailMessageSummary: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let threadId: String?
    public let subject: String
    public let from: String
    public let to: String?
    public let dateString: String
    public let snippet: String
    public let bodyText: String?

    public init(
        id: String,
        threadId: String? = nil,
        subject: String,
        from: String,
        to: String? = nil,
        dateString: String,
        snippet: String,
        bodyText: String? = nil
    ) {
        self.id = id
        self.threadId = threadId
        self.subject = subject
        self.from = from
        self.to = to
        self.dateString = dateString
        self.snippet = snippet
        self.bodyText = bodyText
    }
}

/// Typed errors thrown by `GmailService`.
public nonisolated enum GmailServiceError: LocalizedError, Sendable, Equatable {
    case missingClientID
    case offlineLocalOnlyBlocked
    case notConnected
    case oauthCancelled
    case invalidCallbackURL(String)
    case tokenExchangeFailed(String)
    case httpError(statusCode: Int, message: String)
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case .missingClientID:
            return "Google OAuth Client ID is missing. Add your Client ID in Settings -> Gmail."
        case .offlineLocalOnlyBlocked:
            return "Gmail requests are blocked while 100% Offline Local-Only Mode is active."
        case .notConnected:
            return "Gmail account is not connected. Connect Google OAuth in Settings first."
        case .oauthCancelled:
            return "Google Sign-In was cancelled."
        case .invalidCallbackURL(let detail):
            return "Invalid OAuth callback: \(detail)"
        case .tokenExchangeFailed(let reason):
            return "Google OAuth token exchange failed: \(reason)"
        case .httpError(let statusCode, let message):
            return "Gmail API HTTP \(statusCode): \(message)"
        case .invalidResponse(let reason):
            return "Invalid Gmail response: \(reason)"
        }
    }
}
