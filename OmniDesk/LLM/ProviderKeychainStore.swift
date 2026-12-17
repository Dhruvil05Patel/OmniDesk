//
//  ProviderKeychainStore.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation
import Security

/// Typed Keychain error wrapper for AI provider credentials.
public nonisolated enum ProviderKeychainError: LocalizedError, Sendable, Equatable {
    case keychainFailure(status: OSStatus)
    case invalidCredentialData

    public var errorDescription: String? {
        switch self {
        case .keychainFailure(let status):
            return "macOS Keychain operation failed (OSStatus \(status))."
        case .invalidCredentialData:
            return "Keychain credential payload could not be encoded/decoded as UTF-8."
        }
    }
}

/// Protocol abstracting secure credential storage for external AI API providers.
public protocol ProviderKeychainStoring: Sendable {
    func loadAPIKey(for provider: LLMProviderKind) throws -> String?
    func saveAPIKey(_ apiKey: String, for provider: LLMProviderKind) throws
    func deleteAPIKey(for provider: LLMProviderKind) throws
    func resolveCredential(for provider: LLMProviderKind) -> String?
}

/// Keychain-backed credential manager using Data Protection with `-34018` fallback for unsigned local test hosts.
public nonisolated final class SystemProviderKeychainStore: ProviderKeychainStoring, @unchecked Sendable {
    public static let shared = SystemProviderKeychainStore()

    public static let keychainService = "dhruvil-patel.OmniDesk.ai-providers"

    private let lock = NSLock()

    public init() {}

    public func loadAPIKey(for provider: LLMProviderKind) throws -> String? {
        lock.lock()
        defer { lock.unlock() }

        do {
            return try loadKeychainItem(account: provider.rawValue, useDataProtection: true)
        } catch ProviderKeychainError.keychainFailure(status: errSecMissingEntitlement) {
            return try loadKeychainItem(account: provider.rawValue, useDataProtection: false)
        }
    }

    public func saveAPIKey(_ apiKey: String, for provider: LLMProviderKind) throws {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            try deleteAPIKey(for: provider)
            return
        }

        guard let data = trimmed.data(using: .utf8) else {
            throw ProviderKeychainError.invalidCredentialData
        }

        lock.lock()
        defer { lock.unlock() }

        do {
            try saveKeychainItem(data, account: provider.rawValue, useDataProtection: true)
        } catch ProviderKeychainError.keychainFailure(status: errSecMissingEntitlement) {
            try saveKeychainItem(data, account: provider.rawValue, useDataProtection: false)
        }
    }

    public func deleteAPIKey(for provider: LLMProviderKind) throws {
        lock.lock()
        defer { lock.unlock() }

        do {
            try deleteKeychainItem(account: provider.rawValue, useDataProtection: true)
        } catch ProviderKeychainError.keychainFailure(status: errSecMissingEntitlement) {
            try deleteKeychainItem(account: provider.rawValue, useDataProtection: false)
        }
    }

    /// Resolves credentials checking Keychain first, then documented fallback sources (`Secrets.xcconfig` / env).
    public func resolveCredential(for provider: LLMProviderKind) -> String? {
        if let keychainValue = try? loadAPIKey(for: provider), !keychainValue.isEmpty {
            return keychainValue
        }

        switch provider {
        case .groq:
            return AIService.resolveGroqApiKey()
        case .anthropicAPI:
            return nonEmptyEnvironmentValue(for: "ANTHROPIC_API_KEY")
        case .openAI:
            return nonEmptyEnvironmentValue(for: "OPENAI_API_KEY")
        case .gemini:
            return nonEmptyEnvironmentValue(for: "GEMINI_API_KEY")
        case .ollama, .lmStudio, .claudeCodeCLI, .customOpenAI:
            return nil
        }
    }

    // MARK: - Private SecItem Helpers

    private func nonEmptyEnvironmentValue(for key: String) -> String? {
        let value = ProcessInfo.processInfo.environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value, !value.isEmpty {
            return value
        }
        return nil
    }

    private func baseQuery(account: String, useDataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: "api_key.\(account)"
        ]
        if useDataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        return query
    }

    private func loadKeychainItem(account: String, useDataProtection: Bool) throws -> String? {
        var query = baseQuery(account: account, useDataProtection: useDataProtection)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw ProviderKeychainError.keychainFailure(status: status)
        }
        guard let data = item as? Data,
              let string = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            throw ProviderKeychainError.invalidCredentialData
        }
        return string.isEmpty ? nil : string
    }

    private func saveKeychainItem(_ data: Data, account: String, useDataProtection: Bool) throws {
        var attributes = baseQuery(account: account, useDataProtection: useDataProtection)
        if useDataProtection {
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        }
        attributes[kSecValueData as String] = data

        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let query = baseQuery(account: account, useDataProtection: useDataProtection)
            let updateStatus = SecItemUpdate(
                query as CFDictionary,
                [kSecValueData as String: data] as CFDictionary
            )
            guard updateStatus == errSecSuccess else {
                throw ProviderKeychainError.keychainFailure(status: updateStatus)
            }
            return
        }

        guard status == errSecSuccess else {
            throw ProviderKeychainError.keychainFailure(status: status)
        }
    }

    private func deleteKeychainItem(account: String, useDataProtection: Bool) throws {
        let query = baseQuery(account: account, useDataProtection: useDataProtection)
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ProviderKeychainError.keychainFailure(status: status)
        }
    }
}
