//
//  GmailTokenKeychainStore.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation
import Security

/// Abstraction over macOS Keychain persistence for OAuth token bundles and optional Desktop OAuth client secrets.
public nonisolated protocol GmailTokenStoring: Sendable {
    func loadBundle() throws -> GmailTokenBundle?
    func saveBundle(_ bundle: GmailTokenBundle) throws
    func deleteBundle() throws
    func loadClientSecret() throws -> String?
    func saveClientSecret(_ secret: String) throws
    func deleteClientSecret() throws
}

public extension GmailTokenStoring {
    func loadClientSecret() throws -> String? { nil }
    func saveClientSecret(_ secret: String) throws {}
    func deleteClientSecret() throws {}
}

/// Stores Gmail OAuth access/refresh tokens exclusively in macOS Keychain (`DataProtectionKeychain` + `-34018` fallback).
public nonisolated final class SystemGmailTokenKeychainStore: GmailTokenStoring, @unchecked Sendable {

    public static let shared = SystemGmailTokenKeychainStore()
    public static let keychainService = "dhruvil-patel.OmniDesk.gmail-oauth"
    public static let keychainAccount = "gmail_oauth_bundle"
    public static let keychainClientSecretAccount = "gmail_oauth_client_secret"

    private let lock = NSLock()

    public init() {}

    public func loadBundle() throws -> GmailTokenBundle? {
        lock.lock()
        defer { lock.unlock() }

        do {
            return try loadItem(useDataProtection: true)
        } catch ProviderKeychainError.keychainFailure(status: errSecMissingEntitlement) {
            return try loadItem(useDataProtection: false)
        }
    }

    public func saveBundle(_ bundle: GmailTokenBundle) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(bundle)

        lock.lock()
        defer { lock.unlock() }

        do {
            try saveItem(data, useDataProtection: true)
        } catch ProviderKeychainError.keychainFailure(status: errSecMissingEntitlement) {
            try saveItem(data, useDataProtection: false)
        }
    }

    public func deleteBundle() throws {
        lock.lock()
        defer { lock.unlock() }

        do {
            try deleteItem(account: Self.keychainAccount, useDataProtection: true)
        } catch ProviderKeychainError.keychainFailure(status: errSecMissingEntitlement) {
            try deleteItem(account: Self.keychainAccount, useDataProtection: false)
        }
    }

    public func loadClientSecret() throws -> String? {
        lock.lock()
        defer { lock.unlock() }

        let data: Data?
        do {
            data = try loadRawData(account: Self.keychainClientSecretAccount, useDataProtection: true)
        } catch ProviderKeychainError.keychainFailure(status: errSecMissingEntitlement) {
            data = try loadRawData(account: Self.keychainClientSecretAccount, useDataProtection: false)
        }
        guard let data, !data.isEmpty else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func saveClientSecret(_ secret: String) throws {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            try deleteClientSecret()
            return
        }
        let data = Data(trimmed.utf8)

        lock.lock()
        defer { lock.unlock() }

        do {
            try saveItem(data, account: Self.keychainClientSecretAccount, useDataProtection: true)
        } catch ProviderKeychainError.keychainFailure(status: errSecMissingEntitlement) {
            try saveItem(data, account: Self.keychainClientSecretAccount, useDataProtection: false)
        }
    }

    public func deleteClientSecret() throws {
        lock.lock()
        defer { lock.unlock() }

        do {
            try deleteItem(account: Self.keychainClientSecretAccount, useDataProtection: true)
        } catch ProviderKeychainError.keychainFailure(status: errSecMissingEntitlement) {
            try deleteItem(account: Self.keychainClientSecretAccount, useDataProtection: false)
        }
    }

    // MARK: - Private SecItem Helpers

    private func baseQuery(account: String = SystemGmailTokenKeychainStore.keychainAccount, useDataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: account
        ]
        if useDataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        return query
    }

    private func loadRawData(account: String, useDataProtection: Bool) throws -> Data? {
        var query = baseQuery(account: account, useDataProtection: useDataProtection)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw ProviderKeychainError.keychainFailure(status: status)
        }
        guard let data = result as? Data else {
            throw ProviderKeychainError.invalidCredentialData
        }
        return data
    }

    private func loadItem(useDataProtection: Bool) throws -> GmailTokenBundle? {
        guard let data = try loadRawData(account: Self.keychainAccount, useDataProtection: useDataProtection) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(GmailTokenBundle.self, from: data)
    }

    private func saveItem(_ data: Data, account: String = SystemGmailTokenKeychainStore.keychainAccount, useDataProtection: Bool) throws {
        var attributes = baseQuery(account: account, useDataProtection: useDataProtection)
        if useDataProtection {
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        }
        attributes[kSecValueData as String] = data

        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let query = baseQuery(account: account, useDataProtection: useDataProtection)
            let updateStatus = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            guard updateStatus == errSecSuccess else {
                throw ProviderKeychainError.keychainFailure(status: updateStatus)
            }
            return
        }
        guard status == errSecSuccess else {
            throw ProviderKeychainError.keychainFailure(status: status)
        }
    }

    private func deleteItem(account: String = SystemGmailTokenKeychainStore.keychainAccount, useDataProtection: Bool) throws {
        let status = SecItemDelete(baseQuery(account: account, useDataProtection: useDataProtection) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ProviderKeychainError.keychainFailure(status: status)
        }
    }
}
