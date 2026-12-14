//
//  ActiveAppTracker.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 14/12/26.
//

import Foundation
import AppKit
import Combine

/// Observes `NSWorkspace.didActivateApplicationNotification` to remember the most recent
/// external (non-OmniDesk) application without performing background AX, AppleScript, or screen polling.
@MainActor
public final class ActiveAppTracker: ObservableObject {
    
    public static let shared = ActiveAppTracker(seedFromFrontmost: true)
    
    @Published public private(set) var lastExternalApp: ActiveAppSnapshot?
    
    private let ownBundleIdentifier: String?
    private let notificationCenter: NotificationCenter
    private nonisolated(unsafe) var activationObserver: NSObjectProtocol?
    
    public init(
        ownBundleIdentifier: String? = Bundle.main.bundleIdentifier,
        initialApp: ActiveAppSnapshot? = nil,
        observeWorkspace: Bool = true,
        seedFromFrontmost: Bool = false,
        notificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter
    ) {
        self.ownBundleIdentifier = ownBundleIdentifier
        self.lastExternalApp = initialApp
        self.notificationCenter = notificationCenter
        
        if seedFromFrontmost && initialApp == nil {
            if let frontmost = NSWorkspace.shared.frontmostApplication {
                recordRunningApplication(frontmost)
            }
        }
        
        if observeWorkspace {
            self.activationObserver = notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: nil
            ) { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                    return
                }
                guard app.activationPolicy != .prohibited else { return }
                let snapshot = ActiveAppSnapshot(
                    appName: app.localizedName ?? "Unknown",
                    bundleIdentifier: app.bundleIdentifier,
                    pid: app.processIdentifier
                )
                if Thread.isMainThread {
                    MainActor.assumeIsolated {
                        _ = self?.recordActivatedSnapshot(snapshot)
                    }
                } else {
                    Task { @MainActor [weak self] in
                        _ = self?.recordActivatedSnapshot(snapshot)
                    }
                }
            }
        }
    }
    
    deinit {
        if let token = activationObserver {
            notificationCenter.removeObserver(token)
        }
    }
    
    /// Records an activation snapshot unless its bundle identifier matches `ownBundleIdentifier`.
    @discardableResult
    public func recordActivatedSnapshot(_ snapshot: ActiveAppSnapshot) -> Bool {
        if let own = ownBundleIdentifier,
           let incoming = snapshot.bundleIdentifier,
           incoming == own {
            return false
        }
        let trimmedName = snapshot.appName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            return false
        }
        lastExternalApp = ActiveAppSnapshot(
            appName: trimmedName,
            bundleIdentifier: snapshot.bundleIdentifier,
            pid: snapshot.pid
        )
        return true
    }
    
    /// Extracts a snapshot from an `NSRunningApplication` and records it if external.
    @discardableResult
    public func recordRunningApplication(_ app: NSRunningApplication) -> Bool {
        guard app.activationPolicy != .prohibited else {
            return false
        }
        let snapshot = ActiveAppSnapshot(
            appName: app.localizedName ?? "Unknown",
            bundleIdentifier: app.bundleIdentifier,
            pid: app.processIdentifier
        )
        return recordActivatedSnapshot(snapshot)
    }
    
    /// Processes an `NSWorkspace.didActivateApplicationNotification` directly (useful for unit testing).
    @discardableResult
    public func handleActivationNotification(_ notification: Notification) -> Bool {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
            return false
        }
        return recordRunningApplication(app)
    }
}
