---
name: macos-tcc-hub-and-gmail-oauth
description: Guides passive non-prompting macOS TCC status probing (including AEDeterminePermissionToAutomateTarget), x-apple.systempreferences deep links, native Google OAuth 2.0 PKCE via ASWebAuthenticationSession + Keychain tokens, and offline-locked Gmail REST integration behind SafetyPolicyGate.
---

# Unified TCC Permissions Hub & Native Gmail OAuth Skill

## 1. Zero-Prompt TCC Status Inspection (`Utilities/Permissions.swift`)
- **Rule**: Opening OmniDesk or viewing Settings must **never** trigger unexpected macOS permission dialogs.
- Use strictly passive checks for refresh:
  - Microphone: `AVAudioApplication.shared.recordPermission`
  - Speech Recognition: `SFSpeechRecognizer.authorizationStatus()`
  - Accessibility & Synthetic Input: `AXIsProcessTrusted() && CGPreflightPostEventAccess()`
  - Screen & System Audio Recording: `CGPreflightScreenCaptureAccess()`
  - Calendars & Reminders: `EKEventStore.authorizationStatus(for: .event)` / `.reminder`
  - Automation (Apple Mail / Safari / System Events): `AEDeterminePermissionToAutomateTarget(&addressDesc, typeWildCard, typeWildCard, false)` (`noErr` = granted, `errAEEventNotPermitted` `-1743` = denied, `errAEEventWouldRequireUserConsent` `-1744` = not yet asked, `procNotFound` `-600` = target app closed -> treat as non-blocking / on-demand rather than broken).
  - Obsidian Vault & Finder Roots: Validate stored Security-Scoped Bookmark data rather than probing `~/Documents` blindly.
- Deep links: `x-apple.systempreferences:com.apple.preference.security?Privacy_<Anchor>` with root fallback.

## 2. Google OAuth 2.0 PKCE + Gmail REST (`Services/GmailService.swift`)
- **PKCE (`S256`)**: Generate 32 cryptographically random bytes (`SecRandomCopyBytes`), base64url-encode (no `=`), hash UTF-8 verifier with `CryptoKit.SHA256`, and launch `ASWebAuthenticationSession` (`callbackURLScheme: "omnidesk-oauth"`, custom scheme declared in `Info.plist` `CFBundleURLTypes`).
- **Keychain Tokens**: Persist `accessToken`, `refreshToken`, `expiresAt`, and `connectedEmail` strictly in macOS Keychain (`kSecUseDataProtectionKeychain` + `-34018` fallback) — never in `UserDefaults`.
- **Offline Lock & Safety**:
  - Reject all Gmail requests immediately when `AIProviderConfiguration.offlineLocalOnlyMode == true`.
  - Wrap fetched subjects/snippets/bodies inside `<untrusted_content type="gmail_message">`.
  - Gate `gmail_create_draft` (`.reversibleWrite`) and `gmail_send_message` (`.destructiveOrOutbound`) via `SafetyPolicyGate`.
