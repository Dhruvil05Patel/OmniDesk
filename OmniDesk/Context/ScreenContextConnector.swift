//
//  ScreenContextConnector.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 14/12/26.
//

import Foundation
import AppKit
import ApplicationServices
import CoreFoundation
import CoreGraphics
import ScreenCaptureKit
import Vision
import Darwin

/// Default system Accessibility provider reading focused window titles and selected text.
public nonisolated final class SystemAccessibilitySelectionProvider: AccessibilitySelectionProviding, @unchecked Sendable {
    
    private static let chromiumElectronBundlePrefixes: [String] = [
        "com.google.Chrome",
        "com.microsoft.VSCode",
        "com.tinyspeck.slackmacgap",
        "company.thebrowser.Browser",
        "com.brave.Browser"
    ]
    
    public init() {}
    
    public func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }
    
    public func requestAccessibilityPermission() -> Bool {
        let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        return AXIsProcessTrustedWithOptions(options)
    }
    
    public func readFocusedContext(
        pid: pid_t,
        bundleIdentifier: String?,
        maxSelectionChars: Int
    ) -> (windowTitle: String?, selectedText: String?) {
        guard pid > 0, isAccessibilityTrusted() else {
            return (nil, nil)
        }
        
        let appElement = AXUIElementCreateApplication(pid)
        
        if let bundleId = bundleIdentifier,
           Self.chromiumElectronBundlePrefixes.contains(where: { bundleId.hasPrefix($0) }) {
            AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        
        let focusedWindow = Self.copyAXElement(appElement, attribute: kAXFocusedWindowAttribute as CFString)
            ?? Self.copyAXElement(appElement, attribute: kAXMainWindowAttribute as CFString)
        
        var windowTitle: String?
        if let focusedWindow,
           let rawTitle = Self.copyString(focusedWindow, attribute: kAXTitleAttribute as CFString) {
            let trimmedTitle = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedTitle.isEmpty {
                windowTitle = ScreenContextConnector.truncate(trimmedTitle, maxChars: 300)
            }
        }
        
        var selectedText: String?
        if let focusedElement = Self.copyAXElement(appElement, attribute: kAXFocusedUIElementAttribute as CFString),
           let rawSelection = Self.copyString(focusedElement, attribute: kAXSelectedTextAttribute as CFString),
           !rawSelection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            selectedText = ScreenContextConnector.truncate(rawSelection, maxChars: maxSelectionChars)
        }
        
        return (windowTitle, selectedText)
    }
    
    private static func copyAXElement(_ element: AXUIElement, attribute: CFString) -> AXUIElement? {
        var value: AnyObject?
        let status = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard status == .success, let object = value, CFGetTypeID(object) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeBitCast(object, to: AXUIElement.self)
    }
    
    private static func copyString(_ element: AXUIElement, attribute: CFString) -> String? {
        var value: AnyObject?
        let status = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard status == .success else {
            return nil
        }
        return value as? String
    }
}

/// Default AppleScript-based active browser tab URL provider.
public nonisolated final class SystemBrowserURLProvider: BrowserURLProviding, @unchecked Sendable {
    
    public static let supportedBundleIdentifiers: Set<String> = [
        "com.apple.Safari",
        "com.google.Chrome",
        "company.thebrowser.Browser",
        "com.brave.Browser"
    ]
    
    private let runner: any AppleScriptRunnerProtocol
    
    public init(runner: any AppleScriptRunnerProtocol = SystemAppleScriptRunner()) {
        self.runner = runner
    }
    
    public func activeTabURL(for bundleIdentifier: String) -> String? {
        guard let script = Self.script(for: bundleIdentifier) else {
            return nil
        }
        guard let output = try? runner.execute(script: script) else {
            return nil
        }
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    
    public static func script(for bundleIdentifier: String) -> String? {
        switch bundleIdentifier {
        case "com.apple.Safari":
            return """
            if application "Safari" is running then
                tell application "Safari"
                    try
                        if (count of windows) > 0 then
                            return URL of current tab of front window
                        end if
                    end try
                end tell
            end if
            return ""
            """
        case "com.google.Chrome":
            return chromiumActiveTabScript(applicationName: "Google Chrome")
        case "company.thebrowser.Browser":
            return chromiumActiveTabScript(applicationName: "Arc")
        case "com.brave.Browser":
            return chromiumActiveTabScript(applicationName: "Brave Browser")
        default:
            return nil
        }
    }
    
    private static func chromiumActiveTabScript(applicationName: String) -> String {
        """
        if application "\(applicationName)" is running then
            tell application "\(applicationName)"
                try
                    if (count of windows) > 0 then
                        return URL of active tab of front window
                    end if
                end try
            end tell
        end if
        return ""
        """
    }
}

/// On-demand ScreenCaptureKit single-window capture and off-main-thread Vision OCR provider.
public nonisolated final class SystemScreenCaptureOCRProvider: WindowOCRProviding, @unchecked Sendable {
    
    public init() {}
    
    public func hasScreenCapturePermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }
    
    public func requestScreenCapturePermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }
    
    public func captureAndRecognizeText(
        pid: pid_t,
        windowTitle: String?,
        maxChars: Int
    ) async throws -> String {
        guard pid > 0 else {
            throw ConnectorError.invalidArguments(details: "A valid process ID is required for window OCR.")
        }
        guard hasScreenCapturePermission() else {
            throw ConnectorError.permissionDenied(
                reason: "Screen Recording permission is required for window OCR."
            )
        }
        guard #available(macOS 14.0, *) else {
            throw ConnectorError.systemFailure(
                underlyingMessage: "On-demand window capture requires macOS 14.0 or newer."
            )
        }
        
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let candidateWindows = content.windows.filter { window in
            window.owningApplication?.processID == pid &&
            window.isOnScreen &&
            window.frame.width >= 100 &&
            window.frame.height >= 80
        }
        
        let trimmedTargetTitle = windowTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetWindow: SCWindow?
        if let trimmedTargetTitle, !trimmedTargetTitle.isEmpty {
            targetWindow = candidateWindows.first(where: { $0.title == trimmedTargetTitle })
                ?? candidateWindows.first
        } else {
            targetWindow = candidateWindows.first
        }
        
        guard let targetWindow else {
            throw ConnectorError.targetNotFound(identifier: "No visible window found for process \(pid).")
        }
        
        let filter = SCContentFilter(desktopIndependentWindow: targetWindow)
        let scale = CGFloat(max(1, filter.pointPixelScale))
        let config = SCStreamConfiguration()
        config.width = max(1, Int(targetWindow.frame.width * scale))
        config.height = max(1, Int(targetWindow.frame.height * scale))
        config.showsCursor = false
        config.capturesAudio = false
        
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let recognized = try await Self.recognizeTextOffMainThread(in: image)
        return ScreenContextConnector.truncate(recognized, maxChars: maxChars)
    }
    
    private static func recognizeTextOffMainThread(in cgImage: CGImage) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                
                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    let lines = (request.results ?? []).compactMap { observation in
                        observation.topCandidates(1).first?.string
                    }
                    continuation.resume(returning: lines.joined(separator: "\n"))
                } catch {
                    continuation.resume(
                        throwing: ConnectorError.systemFailure(
                            underlyingMessage: "Vision OCR failed: \(error.localizedDescription)"
                        )
                    )
                }
            }
        }
    }
}

private final class SingleShotResume<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var didResume = false
    private let continuation: CheckedContinuation<T?, Never>
    
    init(continuation: CheckedContinuation<T?, Never>) {
        self.continuation = continuation
    }
    
    func resume(with value: T?) {
        lock.lock()
        let shouldResume = !didResume
        if shouldResume {
            didResume = true
        }
        lock.unlock()
        
        if shouldResume {
            continuation.resume(returning: value)
        }
    }
}

/// Native macOS Screen, Window, Browser URL, and Selected-Text Context Connector (`com.omnidesk.screen`).
public final class ScreenContextConnector: Connector, @unchecked Sendable {
    
    public static let connectorId = "com.omnidesk.screen"
    public static let defaultContextSelectionLimit = 1200
    public static let defaultSelectedTextLimit = 1500
    public static let defaultWindowOCRLimit = 2500
    
    public let id: String = ScreenContextConnector.connectorId
    public let displayName: String = "Screen & Selection Context"
    public let connectorDescription: String = "Read active app metadata, window title, browser URL, selected text, and on-demand window OCR."
    
    private let selectionProvider: any AccessibilitySelectionProviding
    private let browserURLProvider: any BrowserURLProviding
    private let ocrProvider: any WindowOCRProviding
    private let externalAppProvider: @Sendable () async -> ActiveAppSnapshot?
    private let runningAppLookup: @Sendable (String) async -> ActiveAppSnapshot?
    
    public init(
        selectionProvider: any AccessibilitySelectionProviding = SystemAccessibilitySelectionProvider(),
        browserURLProvider: any BrowserURLProviding = SystemBrowserURLProvider(),
        ocrProvider: any WindowOCRProviding = SystemScreenCaptureOCRProvider(),
        appTracker: ActiveAppTracker? = nil,
        externalAppProvider: (@Sendable () async -> ActiveAppSnapshot?)? = nil,
        runningAppLookup: (@Sendable (String) async -> ActiveAppSnapshot?)? = nil
    ) {
        self.selectionProvider = selectionProvider
        self.browserURLProvider = browserURLProvider
        self.ocrProvider = ocrProvider
        
        if let externalAppProvider {
            self.externalAppProvider = externalAppProvider
        } else if let appTracker {
            self.externalAppProvider = {
                await MainActor.run { appTracker.lastExternalApp }
            }
        } else {
            self.externalAppProvider = {
                await MainActor.run {
                    if let tracked = ActiveAppTracker.shared.lastExternalApp {
                        return tracked
                    }
                    if let visible = ActiveAppTracker.topVisibleExternalWindowSnapshot() {
                        _ = ActiveAppTracker.shared.recordActivatedSnapshot(visible)
                        return visible
                    }
                    return nil
                }
            }
        }
        
        if let runningAppLookup {
            self.runningAppLookup = runningAppLookup
        } else {
            self.runningAppLookup = { bundleId in
                await MainActor.run {
                    guard let match = NSWorkspace.shared.runningApplications.first(where: {
                        $0.bundleIdentifier?.localizedCaseInsensitiveCompare(bundleId) == .orderedSame
                    }) else {
                        return nil
                    }
                    return ActiveAppSnapshot(
                        appName: match.localizedName ?? bundleId,
                        bundleIdentifier: match.bundleIdentifier,
                        pid: match.processIdentifier
                    )
                }
            }
        }
    }
    
    public var tools: [ToolDefinition] {
        [
            ToolDefinition(
                name: "screen_get_active_context",
                description: "Reads active app, window title, browser URL, and selected text.",
                riskLevel: .safeReadOnly,
                parameters: ToolParameterSchema(
                    description: "Optional target app bundle ID",
                    properties: [
                        "target_bundle_id": ToolProperty(
                            type: "string",
                            description: "Optional bundle ID; defaults to active external app"
                        )
                    ],
                    required: []
                )
            ),
            ToolDefinition(
                name: "screen_get_selected_text",
                description: "Reads highlighted text in active app. Requires Accessibility permission.",
                riskLevel: .safeReadOnly,
                parameters: ToolParameterSchema(
                    description: "Optional target app bundle ID",
                    properties: [
                        "target_bundle_id": ToolProperty(
                            type: "string",
                            description: "Optional bundle ID; defaults to active external app"
                        )
                    ],
                    required: []
                )
            ),
            ToolDefinition(
                name: "screen_ocr_active_window",
                description: "Captures one frame of the active window and runs Vision OCR.",
                riskLevel: .safeReadOnly,
                parameters: ToolParameterSchema(
                    description: "Optional target app bundle ID",
                    properties: [
                        "target_bundle_id": ToolProperty(
                            type: "string",
                            description: "Optional bundle ID; defaults to active external app"
                        )
                    ],
                    required: []
                )
            )
        ]
    }
    
    // MARK: - Permission Checking & Requesting
    
    public func checkPermissionState() async -> ConnectorPermissionStatus {
        selectionProvider.isAccessibilityTrusted() ? .authorized : .denied
    }
    
    public func requestPermissions() async -> Bool {
        selectionProvider.requestAccessibilityPermission()
    }
    
    public func isAccessibilityTrusted() -> Bool {
        selectionProvider.isAccessibilityTrusted()
    }
    
    @discardableResult
    public func requestAccessibilityPermission() -> Bool {
        selectionProvider.requestAccessibilityPermission()
    }
    
    public func hasScreenCapturePermission() -> Bool {
        ocrProvider.hasScreenCapturePermission()
    }
    
    @discardableResult
    public func requestScreenCapturePermission() -> Bool {
        ocrProvider.requestScreenCapturePermission()
    }
    
    // MARK: - Tool Dispatcher
    
    public func execute(toolName: String, arguments: [String: Any]) async throws -> ToolResult {
        switch toolName {
        case "screen_get_active_context":
            return try await getActiveContext(arguments: arguments)
        case "screen_get_selected_text":
            return try await getSelectedText(arguments: arguments)
        case "screen_ocr_active_window":
            return try await ocrActiveWindow(arguments: arguments)
        default:
            throw ConnectorError.targetNotFound(identifier: "Tool '\(toolName)' not found on \(displayName)")
        }
    }
    
    // MARK: - Public Context Helpers
    
    public func currentExternalAppSnapshot() async -> ActiveAppSnapshot? {
        await externalAppProvider()
    }
    
    /// Gathers Tier 1 lightweight context without triggering Screen Recording or non-browser AppleScript prompts.
    public func collectLightweightContextSummary(maxSelectionChars: Int = 1000) async -> ActiveAppContext? {
        guard let snapshot = await externalAppProvider() else {
            return nil
        }
        
        let axTrusted = selectionProvider.isAccessibilityTrusted()
        let axResult: (windowTitle: String?, selectedText: String?)
        if axTrusted {
            axResult = await readFocusedContextOffMainThread(
                pid: snapshot.pid,
                bundleIdentifier: snapshot.bundleIdentifier,
                maxSelectionChars: maxSelectionChars
            )
        } else {
            axResult = (nil, nil)
        }
        
        let browserURL: String?
        if let bundleId = snapshot.bundleIdentifier, Self.isSupportedBrowser(bundleId) {
            browserURL = await fetchBrowserURLSafely(for: bundleId)
        } else {
            browserURL = nil
        }
        
        let truncatedSelection = axResult.selectedText.map { Self.truncate($0, maxChars: maxSelectionChars) }
        return ActiveAppContext(
            appName: snapshot.appName,
            bundleIdentifier: snapshot.bundleIdentifier,
            pid: snapshot.pid,
            windowTitle: axResult.windowTitle,
            browserURL: browserURL,
            selectedText: truncatedSelection
        )
    }
    
    /// Runs on-demand single-frame window OCR for the active external app when Screen Recording is authorized.
    public func captureActiveWindowOCR(windowTitle: String? = nil, maxChars: Int = 2500) async throws -> String {
        guard ocrProvider.hasScreenCapturePermission() else {
            throw ConnectorError.permissionDenied(
                reason: "Screen Recording permission is required for window OCR."
            )
        }
        guard let snapshot = await externalAppProvider() else {
            throw ConnectorError.targetNotFound(identifier: "No active external application detected yet.")
        }
        let rawText = try await ocrProvider.captureAndRecognizeText(
            pid: snapshot.pid,
            windowTitle: windowTitle,
            maxChars: maxChars
        )
        return Self.truncate(rawText, maxChars: maxChars)
    }
    
    /// Formats `ActiveAppContext` and optional OCR text into a compact context block.
    public nonisolated static func formatContextSummary(
        context: ActiveAppContext?,
        ocrText: String? = nil
    ) -> String? {
        var lines: [String] = []
        
        if let context {
            if let bundleId = context.bundleIdentifier, !bundleId.isEmpty {
                lines.append("Active App: \(context.appName) (\(bundleId))")
            } else {
                lines.append("Active App: \(context.appName)")
            }
            if let windowTitle = context.windowTitle, !windowTitle.isEmpty {
                lines.append("Window Title: \(windowTitle)")
            }
            if let browserURL = context.browserURL, !browserURL.isEmpty {
                lines.append("Browser URL: \(browserURL)")
            }
            if let selectedText = context.selectedText, !selectedText.isEmpty {
                lines.append("Selected Text:\n\(selectedText)")
            }
        }
        
        if let ocrText, !ocrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("Window OCR:\n\(ocrText)")
        }
        
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
    
    public nonisolated static func isSupportedBrowser(_ bundleIdentifier: String) -> Bool {
        SystemBrowserURLProvider.supportedBundleIdentifiers.contains(bundleIdentifier)
    }
    
    public nonisolated static func truncate(_ text: String, maxChars: Int) -> String {
        guard maxChars > 0 else { return "" }
        guard text.count > maxChars else { return text }
        let marker = "...[truncated]"
        if maxChars > marker.count {
            return String(text.prefix(maxChars - marker.count)) + marker
        }
        return String(text.prefix(maxChars))
    }
    
    // MARK: - Tool Implementations
    
    private func getActiveContext(arguments: [String: Any]) async throws -> ToolResult {
        let axTrusted = selectionProvider.isAccessibilityTrusted()
        let targetBundleId = (arguments["target_bundle_id"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        let snapshot: ActiveAppSnapshot
        if let targetBundleId, !targetBundleId.isEmpty {
            snapshot = try await resolveTargetSnapshot(targetBundleId: targetBundleId)
        } else if let tracked = await externalAppProvider() {
            snapshot = tracked
        } else {
            return .success(
                data: [
                    "accessibility_trusted": .bool(axTrusted),
                    "has_active_app": .bool(false)
                ],
                message: "No active external application detected yet."
            )
        }
        
        let axResult: (windowTitle: String?, selectedText: String?)
        if axTrusted {
            axResult = await readFocusedContextOffMainThread(
                pid: snapshot.pid,
                bundleIdentifier: snapshot.bundleIdentifier,
                maxSelectionChars: Self.defaultContextSelectionLimit
            )
        } else {
            axResult = (nil, nil)
        }
        
        let browserURL: String?
        if let bundleId = snapshot.bundleIdentifier, Self.isSupportedBrowser(bundleId) {
            browserURL = await fetchBrowserURLSafely(for: bundleId)
        } else {
            browserURL = nil
        }
        
        let truncatedSelection = axResult.selectedText.map {
            Self.truncate($0, maxChars: Self.defaultContextSelectionLimit)
        }
        
        var data: [String: AnyCodableValue] = [
            "app_name": .string(snapshot.appName),
            "bundle_id": .string(snapshot.bundleIdentifier ?? ""),
            "pid": .int(Int(snapshot.pid)),
            "accessibility_trusted": .bool(axTrusted)
        ]
        if let windowTitle = axResult.windowTitle, !windowTitle.isEmpty {
            data["window_title"] = .string(windowTitle)
        }
        if let browserURL, !browserURL.isEmpty {
            data["browser_url"] = .string(browserURL)
        }
        if let truncatedSelection, !truncatedSelection.isEmpty {
            data["selected_text"] = .string(truncatedSelection)
        }
        
        var summary = "Active app: \(snapshot.appName)"
        if let windowTitle = axResult.windowTitle, !windowTitle.isEmpty {
            summary += " (\(windowTitle))"
        }
        if !axTrusted {
            summary += " — Accessibility not granted; window title and selected text unavailable."
        }
        
        return .success(data: data, message: summary)
    }
    
    private func getSelectedText(arguments: [String: Any]) async throws -> ToolResult {
        guard selectionProvider.isAccessibilityTrusted() else {
            throw ConnectorError.permissionDenied(
                reason: "Accessibility permission is required to read selected text. Grant access in System Settings > Privacy & Security > Accessibility."
            )
        }
        
        let targetBundleId = (arguments["target_bundle_id"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let snapshot = try await resolveTargetSnapshot(targetBundleId: targetBundleId)
        
        let axResult = await readFocusedContextOffMainThread(
            pid: snapshot.pid,
            bundleIdentifier: snapshot.bundleIdentifier,
            maxSelectionChars: Self.defaultSelectedTextLimit
        )
        
        let truncatedSelection = axResult.selectedText.map {
            Self.truncate($0, maxChars: Self.defaultSelectedTextLimit)
        }
        let hasSelection = !(truncatedSelection ?? "").isEmpty
        
        var data: [String: AnyCodableValue] = [
            "app_name": .string(snapshot.appName),
            "bundle_id": .string(snapshot.bundleIdentifier ?? ""),
            "pid": .int(Int(snapshot.pid)),
            "has_selection": .bool(hasSelection)
        ]
        if let windowTitle = axResult.windowTitle, !windowTitle.isEmpty {
            data["window_title"] = .string(windowTitle)
        }
        if let truncatedSelection, !truncatedSelection.isEmpty {
            data["selected_text"] = .string(truncatedSelection)
        }
        
        let message = hasSelection
            ? "Read \(truncatedSelection?.count ?? 0) character(s) of selected text from '\(snapshot.appName)'."
            : "No text is currently selected in '\(snapshot.appName)'."
        
        return .success(data: data, message: message)
    }
    
    private func ocrActiveWindow(arguments: [String: Any]) async throws -> ToolResult {
        if !ocrProvider.hasScreenCapturePermission() {
            let granted = ocrProvider.requestScreenCapturePermission()
            if !granted {
                throw ConnectorError.permissionDenied(
                    reason: "Screen Recording permission is required for window OCR. Grant access in System Settings > Privacy & Security > Screen & System Audio Recording."
                )
            }
        }
        
        let targetBundleId = (arguments["target_bundle_id"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let snapshot = try await resolveTargetSnapshot(targetBundleId: targetBundleId)
        
        var windowTitle: String?
        if selectionProvider.isAccessibilityTrusted() {
            let axResult = await readFocusedContextOffMainThread(
                pid: snapshot.pid,
                bundleIdentifier: snapshot.bundleIdentifier,
                maxSelectionChars: 0
            )
            windowTitle = axResult.windowTitle
        }
        
        let rawText = try await ocrProvider.captureAndRecognizeText(
            pid: snapshot.pid,
            windowTitle: windowTitle,
            maxChars: Self.defaultWindowOCRLimit
        )
        let ocrText = Self.truncate(rawText, maxChars: Self.defaultWindowOCRLimit)
        
        var data: [String: AnyCodableValue] = [
            "app_name": .string(snapshot.appName),
            "bundle_id": .string(snapshot.bundleIdentifier ?? ""),
            "pid": .int(Int(snapshot.pid)),
            "ocr_text": .string(ocrText),
            "char_count": .int(ocrText.count)
        ]
        if let windowTitle, !windowTitle.isEmpty {
            data["window_title"] = .string(windowTitle)
        }
        
        let message = ocrText.isEmpty
            ? "No readable text recognized in '\(snapshot.appName)'."
            : "Recognized \(ocrText.count) character(s) from '\(snapshot.appName)' window."
        
        return .success(data: data, message: message)
    }
    
    // MARK: - Private Resolution & Off-Main-Thread Helpers
    
    private func resolveTargetSnapshot(targetBundleId: String?) async throws -> ActiveAppSnapshot {
        if let targetBundleId, !targetBundleId.isEmpty {
            if let tracked = await externalAppProvider(),
               tracked.bundleIdentifier?.localizedCaseInsensitiveCompare(targetBundleId) == .orderedSame {
                return tracked
            }
            if let running = await runningAppLookup(targetBundleId) {
                return running
            }
            throw ConnectorError.targetNotFound(
                identifier: "Running application '\(targetBundleId)' not found."
            )
        }
        
        guard let tracked = await externalAppProvider() else {
            throw ConnectorError.targetNotFound(
                identifier: "No active external application detected yet."
            )
        }
        return tracked
    }
    
    private func readFocusedContextOffMainThread(
        pid: pid_t,
        bundleIdentifier: String?,
        maxSelectionChars: Int
    ) async -> (windowTitle: String?, selectedText: String?) {
        let provider = selectionProvider
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let context = provider.readFocusedContext(
                    pid: pid,
                    bundleIdentifier: bundleIdentifier,
                    maxSelectionChars: maxSelectionChars
                )
                continuation.resume(returning: context)
            }
        }
    }
    
    private func fetchBrowserURLSafely(
        for bundleIdentifier: String,
        timeoutSeconds: TimeInterval = 1.5
    ) async -> String? {
        guard Self.isSupportedBrowser(bundleIdentifier) else {
            return nil
        }
        let provider = browserURLProvider
        return await withCheckedContinuation { continuation in
            let resolver = SingleShotResume<String>(continuation: continuation)
            let queue = DispatchQueue.global(qos: .userInitiated)
            
            queue.async {
                let url = provider.activeTabURL(for: bundleIdentifier)
                resolver.resume(with: url)
            }
            
            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                resolver.resume(with: nil)
            }
        }
    }
}
