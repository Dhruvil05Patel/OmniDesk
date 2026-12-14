//
//  ScreenContextModels.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 14/12/26.
//

import Foundation
import Darwin

/// Lightweight identity snapshot of an external (non-OmniDesk) running application.
public nonisolated struct ActiveAppSnapshot: Codable, Sendable, Equatable {
    public let appName: String
    public let bundleIdentifier: String?
    public let pid: Int32
    
    public init(
        appName: String,
        bundleIdentifier: String? = nil,
        pid: Int32
    ) {
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.pid = pid
    }
}

/// Enriched contextual snapshot of the active external window, optional browser URL, and selected text.
public nonisolated struct ActiveAppContext: Codable, Sendable, Equatable {
    public let appName: String
    public let bundleIdentifier: String?
    public let pid: Int32
    public let windowTitle: String?
    public let browserURL: String?
    public let selectedText: String?
    
    public init(
        appName: String,
        bundleIdentifier: String? = nil,
        pid: Int32,
        windowTitle: String? = nil,
        browserURL: String? = nil,
        selectedText: String? = nil
    ) {
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.pid = pid
        self.windowTitle = windowTitle
        self.browserURL = browserURL
        self.selectedText = selectedText
    }
}

/// Abstraction over macOS Accessibility trust checks and focused window/selection extraction.
public nonisolated protocol AccessibilitySelectionProviding: Sendable {
    func isAccessibilityTrusted() -> Bool
    func requestAccessibilityPermission() -> Bool
    func readFocusedContext(
        pid: pid_t,
        bundleIdentifier: String?,
        maxSelectionChars: Int
    ) -> (windowTitle: String?, selectedText: String?)
}

/// Abstraction over reading the active tab URL from supported macOS browsers.
public nonisolated protocol BrowserURLProviding: Sendable {
    func activeTabURL(for bundleIdentifier: String) -> String?
}

/// Abstraction over on-demand ScreenCaptureKit single-window capture and Vision OCR.
public nonisolated protocol WindowOCRProviding: Sendable {
    func hasScreenCapturePermission() -> Bool
    func requestScreenCapturePermission() -> Bool
    func captureAndRecognizeText(
        pid: pid_t,
        windowTitle: String?,
        maxChars: Int
    ) async throws -> String
}
