//
//  Permissions.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 31/03/26.
//

import Foundation
import Combine
import AppKit
import ApplicationServices
import AVFoundation
import Speech
import EventKit
import CoreServices
import CoreGraphics

/// All macOS TCC & user-grant capability domains managed by OmniDesk's Unified Permissions Hub.
public nonisolated enum PermissionDomain: String, CaseIterable, Identifiable, Codable, Sendable {
    case microphone = "microphone"
    case speechRecognition = "speech_recognition"
    case accessibility = "accessibility"
    case screenAndSystemAudio = "screen_and_system_audio"
    case calendars = "calendars"
    case reminders = "reminders"
    case automationMail = "automation_mail"
    case obsidianVault = "obsidian_vault"
    case finderFolders = "finder_folders"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .microphone:
            return "Microphone Audio"
        case .speechRecognition:
            return "Speech Recognition"
        case .accessibility:
            return "Accessibility & Cursor Input"
        case .screenAndSystemAudio:
            return "Screen & System Audio Recording"
        case .calendars:
            return "Calendars (EventKit)"
        case .reminders:
            return "Reminders (EventKit)"
        case .automationMail:
            return "Apple Mail Automation"
        case .obsidianVault:
            return "Obsidian Vault Bookmark"
        case .finderFolders:
            return "Finder Roots & Custom Folders"
        }
    }

    public var subtitle: String {
        switch self {
        case .microphone:
            return "Wake word \"Nexus\", voice commands, cursor dictation, and meeting voice track"
        case .speechRecognition:
            return "Apple System Speech dictation & offline STT fallback"
        case .accessibility:
            return "Active window context, selection reads, cursor injection, and window tiling"
        case .screenAndSystemAudio:
            return "On-demand window OCR and bot-free ScreenCaptureKit call audio"
        case .calendars:
            return "Agenda queries, meeting countdowns, and event scheduling"
        case .reminders:
            return "Mac Reminders read/write sync"
        case .automationMail:
            return "Apple Mail search, draft creation, and confirmed sends"
        case .obsidianVault:
            return "Security-Scoped read/write access for local notes & meeting exports"
        case .finderFolders:
            return "Scoped file search & cleanup inside Downloads, Desktop, Documents, or added folders"
        }
    }

    public var symbolName: String {
        switch self {
        case .microphone:
            return "mic.fill"
        case .speechRecognition:
            return "captions.bubble.fill"
        case .accessibility:
            return "accessibility"
        case .screenAndSystemAudio:
            return "rectangle.dashed.badge.record"
        case .calendars:
            return "calendar"
        case .reminders:
            return "checklist"
        case .automationMail:
            return "envelope.fill"
        case .obsidianVault:
            return "folder.badge.gearshape"
        case .finderFolders:
            return "doc.on.doc.fill"
        }
    }

    public var systemSettingsAnchor: String {
        switch self {
        case .microphone:
            return "Privacy_Microphone"
        case .speechRecognition:
            return "Privacy_SpeechRecognition"
        case .accessibility:
            return "Privacy_Accessibility"
        case .screenAndSystemAudio:
            return "Privacy_ScreenCapture"
        case .calendars:
            return "Privacy_Calendars"
        case .reminders:
            return "Privacy_Reminders"
        case .automationMail:
            return "Privacy_Automation"
        case .obsidianVault, .finderFolders:
            return "Privacy_FilesAndFolders"
        }
    }

    /// True when OmniDesk can trigger an in-app authorization prompt (vs requiring Settings / folder picker).
    public var supportsDirectSystemPrompt: Bool {
        switch self {
        case .microphone, .speechRecognition, .accessibility, .screenAndSystemAudio, .calendars, .reminders, .automationMail:
            return true
        case .obsidianVault, .finderFolders:
            return false
        }
    }

    /// Core voice & operating-layer domains highlighted as essential.
    public var isCoreCapability: Bool {
        switch self {
        case .microphone, .speechRecognition, .accessibility, .screenAndSystemAudio:
            return true
        case .calendars, .reminders, .automationMail, .obsidianVault, .finderFolders:
            return false
        }
    }
}

/// Normalized TCC authorization state across all macOS domains.
public nonisolated enum PermissionAuthorizationState: String, Codable, Sendable, Equatable {
    case granted = "granted"
    case denied = "denied"
    case notDetermined = "not_determined"
    case restricted = "restricted"
    case needsSystemSettings = "needs_system_settings"
    case notConfigured = "not_configured"

    public var displayBadge: String {
        switch self {
        case .granted:
            return "Granted"
        case .denied:
            return "Denied"
        case .notDetermined:
            return "Not Requested"
        case .restricted:
            return "Restricted"
        case .needsSystemSettings:
            return "Settings Required"
        case .notConfigured:
            return "Optional / Unlinked"
        }
    }

    public var isReady: Bool {
        self == .granted
    }

    public var symbolName: String {
        switch self {
        case .granted:
            return "checkmark.circle.fill"
        case .denied:
            return "xmark.octagon.fill"
        case .notDetermined, .needsSystemSettings, .notConfigured:
            return "exclamationmark.triangle.fill"
        case .restricted:
            return "lock.fill"
        }
    }
}

/// Point-in-time status record for a single permission domain.
public nonisolated struct PermissionItemSnapshot: Identifiable, Sendable, Equatable {
    public var id: String { domain.rawValue }
    public let domain: PermissionDomain
    public let state: PermissionAuthorizationState
    public let detailNote: String?

    public init(domain: PermissionDomain, state: PermissionAuthorizationState, detailNote: String? = nil) {
        self.domain = domain
        self.state = state
        self.detailNote = detailNote
    }
}

/// Abstraction over macOS TCC status inspection and authorization requests so tests remain non-interactive.
public nonisolated protocol TCCProbing: Sendable {
    func status(for domain: PermissionDomain) -> PermissionItemSnapshot
    func requestAuthorization(for domain: PermissionDomain) async -> PermissionAuthorizationState
    func systemSettingsURL(for domain: PermissionDomain) -> URL?
    func openSystemSettings(for domain: PermissionDomain) -> Bool
}

/// Default macOS implementation executing strictly passive status probes (never sending unprompted Apple Events or folder scans on launch).
public nonisolated final class SystemTCCProber: TCCProbing, @unchecked Sendable {

    public static let shared = SystemTCCProber()
    private let lock = NSLock()
    private var hasRequestedScreenCapture: Bool = false

    public init() {}

    public func status(for domain: PermissionDomain) -> PermissionItemSnapshot {
        switch domain {
        case .microphone:
            return checkMicrophoneStatus()
        case .speechRecognition:
            return checkSpeechStatus()
        case .accessibility:
            return checkAccessibilityStatus()
        case .screenAndSystemAudio:
            let granted = CGPreflightScreenCaptureAccess()
            if granted {
                return PermissionItemSnapshot(
                    domain: .screenAndSystemAudio,
                    state: .granted,
                    detailNote: "ScreenCaptureKit OCR & system call audio enabled"
                )
            }
            let requested = lock.withLock { hasRequestedScreenCapture }
            return PermissionItemSnapshot(
                domain: .screenAndSystemAudio,
                state: requested ? .needsSystemSettings : .notDetermined,
                detailNote: requested
                    ? "Enable OmniDesk under Privacy & Security -> Screen & System Audio Recording, then relaunch"
                    : "Grant Screen & System Audio Recording for OCR & Meeting Notes"
            )
        case .calendars:
            return checkEventKitStatus(entityType: .event, domain: .calendars)
        case .reminders:
            return checkEventKitStatus(entityType: .reminder, domain: .reminders)
        case .automationMail:
            return checkAutomationStatus(bundleIdentifier: "com.apple.mail", askUserIfNeeded: false)
        case .obsidianVault:
            let hasBookmark = UserDefaults.standard.data(forKey: "ObsidianVaultBookmark") != nil
                || !(ProcessInfo.processInfo.environment["OBSIDIAN_VAULT_PATH"] ?? "").isEmpty
            return PermissionItemSnapshot(
                domain: .obsidianVault,
                state: hasBookmark ? .granted : .notConfigured,
                detailNote: hasBookmark ? "Security-Scoped Vault Bookmark linked" : "Select an Obsidian Vault folder to save notes directly"
            )
        case .finderFolders:
            let customCount = FinderFileService.listCustomFolderPaths().count
            let note = customCount > 0
                ? "Downloads, Desktop, Documents + \(customCount) custom folder(s)"
                : "Downloads, Desktop, Documents (OS prompts on first access)"
            return PermissionItemSnapshot(domain: .finderFolders, state: .granted, detailNote: note)
        }
    }

    public func requestAuthorization(for domain: PermissionDomain) async -> PermissionAuthorizationState {
        switch domain {
        case .microphone:
            if #available(macOS 14.0, *) {
                let granted = await AVAudioApplication.requestRecordPermission()
                return granted ? .granted : .denied
            } else {
                return await withCheckedContinuation { cont in
                    AVCaptureDevice.requestAccess(for: .audio) { ok in
                        cont.resume(returning: ok ? .granted : .denied)
                    }
                }
            }

        case .speechRecognition:
            let status = await withCheckedContinuation { cont in
                SFSpeechRecognizer.requestAuthorization { auth in
                    cont.resume(returning: auth)
                }
            }
            switch status {
            case .authorized: return .granted
            case .denied: return .denied
            case .restricted: return .restricted
            case .notDetermined: return .notDetermined
            @unknown default: return .notDetermined
            }

        case .accessibility:
            let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
            _ = AXIsProcessTrustedWithOptions(options)
            _ = CGRequestPostEventAccess()
            return status(for: .accessibility).state

        case .screenAndSystemAudio:
            let ok = CGRequestScreenCaptureAccess()
            if !ok {
                lock.withLock { hasRequestedScreenCapture = true }
            }
            return ok ? .granted : .needsSystemSettings

        case .calendars:
            let store = EKEventStore()
            let granted = (try? await store.requestFullAccessToEvents()) ?? false
            return granted ? .granted : .denied

        case .reminders:
            let store = EKEventStore()
            let granted = (try? await store.requestFullAccessToReminders()) ?? false
            return granted ? .granted : .denied

        case .automationMail:
            return checkAutomationStatus(bundleIdentifier: "com.apple.mail", askUserIfNeeded: true).state

        case .obsidianVault, .finderFolders:
            _ = openSystemSettings(for: domain)
            return status(for: domain).state
        }
    }

    public func systemSettingsURL(for domain: PermissionDomain) -> URL? {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?\(domain.systemSettingsAnchor)")
    }

    @discardableResult
    public func openSystemSettings(for domain: PermissionDomain) -> Bool {
        if let url = systemSettingsURL(for: domain), NSWorkspace.shared.open(url) {
            return true
        }
        if let fallback = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
            return NSWorkspace.shared.open(fallback)
        }
        return false
    }

    // MARK: - Passive Probe Helpers

    private func checkMicrophoneStatus() -> PermissionItemSnapshot {
        if #available(macOS 14.0, *) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted:
                return PermissionItemSnapshot(domain: .microphone, state: .granted)
            case .denied:
                return PermissionItemSnapshot(domain: .microphone, state: .denied, detailNote: "Blocked in Privacy & Security -> Microphone")
            case .undetermined:
                return PermissionItemSnapshot(domain: .microphone, state: .notDetermined)
            @unknown default:
                return PermissionItemSnapshot(domain: .microphone, state: .notDetermined)
            }
        } else {
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return PermissionItemSnapshot(domain: .microphone, state: .granted)
            case .denied: return PermissionItemSnapshot(domain: .microphone, state: .denied)
            case .restricted: return PermissionItemSnapshot(domain: .microphone, state: .restricted)
            case .notDetermined: return PermissionItemSnapshot(domain: .microphone, state: .notDetermined)
            @unknown default: return PermissionItemSnapshot(domain: .microphone, state: .notDetermined)
            }
        }
    }

    private func checkSpeechStatus() -> PermissionItemSnapshot {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return PermissionItemSnapshot(domain: .speechRecognition, state: .granted)
        case .denied:
            return PermissionItemSnapshot(domain: .speechRecognition, state: .denied)
        case .restricted:
            return PermissionItemSnapshot(domain: .speechRecognition, state: .restricted)
        case .notDetermined:
            return PermissionItemSnapshot(domain: .speechRecognition, state: .notDetermined)
        @unknown default:
            return PermissionItemSnapshot(domain: .speechRecognition, state: .notDetermined)
        }
    }

    private func checkAccessibilityStatus() -> PermissionItemSnapshot {
        let ax = AXIsProcessTrusted()
        let postEvent = CGPreflightPostEventAccess()
        if ax && postEvent {
            return PermissionItemSnapshot(domain: .accessibility, state: .granted, detailNote: "AXUIElement + CGEventPost trusted")
        }
        if ax && !postEvent {
            return PermissionItemSnapshot(domain: .accessibility, state: .needsSystemSettings, detailNote: "AX trusted; toggle Accessibility again for synthetic keystrokes")
        }
        return PermissionItemSnapshot(domain: .accessibility, state: .notDetermined, detailNote: "Required for window tiling, selection reads, and dictation")
    }

    private func checkEventKitStatus(entityType: EKEntityType, domain: PermissionDomain) -> PermissionItemSnapshot {
        switch EKEventStore.authorizationStatus(for: entityType) {
        case .fullAccess, .authorized:
            return PermissionItemSnapshot(domain: domain, state: .granted)
        case .writeOnly:
            return PermissionItemSnapshot(domain: domain, state: .needsSystemSettings, detailNote: "Full access required for reading events/tasks")
        case .denied:
            return PermissionItemSnapshot(domain: domain, state: .denied)
        case .restricted:
            return PermissionItemSnapshot(domain: domain, state: .restricted)
        case .notDetermined:
            return PermissionItemSnapshot(domain: domain, state: .notDetermined)
        @unknown default:
            return PermissionItemSnapshot(domain: domain, state: .notDetermined)
        }
    }

    private func checkAutomationStatus(bundleIdentifier: String, askUserIfNeeded: Bool) -> PermissionItemSnapshot {
        // Avoid noisy AppleEvents procNotFound stderr logs during passive probes when the target app isn't running.
        if !askUserIfNeeded && NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty {
            return Self.mapAutomationStatus(-600)
        }
        let descriptor = NSAppleEventDescriptor(bundleIdentifier: bundleIdentifier)
        guard let aeDesc = descriptor.aeDesc else {
            return PermissionItemSnapshot(domain: .automationMail, state: .notDetermined)
        }
        var addressDesc = aeDesc.pointee
        let status = AEDeterminePermissionToAutomateTarget(
            &addressDesc,
            AEEventClass(typeWildCard),
            AEEventID(typeWildCard),
            askUserIfNeeded
        )
        return Self.mapAutomationStatus(status)
    }

    /// Maps `AEDeterminePermissionToAutomateTarget` OSStatus codes cleanly without side effects.
    public static func mapAutomationStatus(_ status: OSStatus) -> PermissionItemSnapshot {
        switch status {
        case noErr:
            return PermissionItemSnapshot(domain: .automationMail, state: .granted, detailNote: "Apple Mail Automation authorized")
        case OSStatus(errAEEventNotPermitted): // -1743
            return PermissionItemSnapshot(domain: .automationMail, state: .denied, detailNote: "Denied (-1743); re-enable under System Settings -> Automation")
        case OSStatus(errAEEventWouldRequireUserConsent): // -1744
            return PermissionItemSnapshot(domain: .automationMail, state: .notDetermined, detailNote: "Authorized on first Apple Mail command or click Authorize")
        case -600: // procNotFound (Mail app not currently open)
            return PermissionItemSnapshot(domain: .automationMail, state: .notDetermined, detailNote: "Open Apple Mail to authorize Automation")
        default:
            return PermissionItemSnapshot(domain: .automationMail, state: .notDetermined, detailNote: "Status code \(status)")
        }
    }
}

/// Central `@MainActor` coordinator publishing unified TCC readiness across Settings, Dashboard, and Connectors.
@MainActor
public final class PermissionsManager: ObservableObject {

    public static let shared = PermissionsManager()

    @Published public private(set) var items: [PermissionItemSnapshot] = []
    @Published public private(set) var lastRefreshedAt: Date? = nil
    @Published public private(set) var isRequestingDomain: PermissionDomain? = nil

    private let prober: any TCCProbing
    private let obsidianBookmarkHandler: (() -> Bool)?
    private let resources = PermissionsObserverResourceBox()

    public init(
        prober: any TCCProbing = SystemTCCProber.shared,
        obsidianBookmarkHandler: (() -> Bool)? = nil,
        observeAppActivation: Bool = true,
        autoRefreshOnInit: Bool = true
    ) {
        self.prober = prober
        self.obsidianBookmarkHandler = obsidianBookmarkHandler

        if observeAppActivation {
            let observer = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshAll()
                }
            }
            resources.setObserver(observer)
        }

        if autoRefreshOnInit {
            refreshAll()
        }
    }

    public func refreshAll() {
        items = PermissionDomain.allCases.map { prober.status(for: $0) }
        lastRefreshedAt = Date()
    }

    public func snapshot(for domain: PermissionDomain) -> PermissionItemSnapshot {
        items.first(where: { $0.domain == domain }) ?? prober.status(for: domain)
    }

    public var grantedCount: Int {
        items.filter { $0.state.isReady }.count
    }

    public var totalCount: Int {
        max(items.count, PermissionDomain.allCases.count)
    }

    public var coreMissingDomains: [PermissionDomain] {
        items
            .filter { $0.domain.isCoreCapability && !$0.state.isReady }
            .map(\.domain)
    }

    public func requestPermission(for domain: PermissionDomain) async {
        isRequestingDomain = domain
        defer {
            isRequestingDomain = nil
            refreshAll()
        }

        if domain == .obsidianVault {
            if let obsidianBookmarkHandler {
                _ = obsidianBookmarkHandler()
            } else {
                _ = ObsidianConnector.promptAndSaveVaultBookmark()
            }
            return
        }

        _ = await prober.requestAuthorization(for: domain)
        MainViewModel.shared.refreshContextPermissions()
    }

    @discardableResult
    public func openSystemSettings(for domain: PermissionDomain) -> Bool {
        prober.openSystemSettings(for: domain)
    }

    public func systemSettingsURL(for domain: PermissionDomain) -> URL? {
        prober.systemSettingsURL(for: domain)
    }
}

/// Nonisolated container ensuring NotificationCenter observers unregister safely on `deinit`.
private nonisolated final class PermissionsObserverResourceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var observer: NSObjectProtocol?

    func setObserver(_ newObserver: NSObjectProtocol?) {
        lock.lock()
        let previous = observer
        observer = newObserver
        lock.unlock()
        if let previous {
            NotificationCenter.default.removeObserver(previous)
        }
    }

    deinit {
        lock.lock()
        let current = observer
        observer = nil
        lock.unlock()
        if let current {
            NotificationCenter.default.removeObserver(current)
        }
    }
}
