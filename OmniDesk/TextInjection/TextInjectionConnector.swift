//
//  TextInjectionConnector.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 14/12/26.
//

import Foundation
import AppKit
import ApplicationServices
import Carbon
import CoreFoundation
import CoreGraphics
import Darwin

/// Dual-path macOS text & image injector using Accessibility `kAXSelectedTextAttribute` when settable,
/// with multi-UTI `NSPasteboard` snapshotting and `Cmd+V` synthesis fallback.
public nonisolated final class SystemTextInjector: RichPasteboardInjecting, @unchecked Sendable {
    
    private static let chromiumElectronBundlePrefixes: [String] = [
        "com.google.Chrome",
        "com.microsoft.VSCode",
        "com.tinyspeck.slackmacgap",
        "company.thebrowser.Browser",
        "com.brave.Browser",
        "com.electron.",
        "notion.id",
        "md.obsidian"
    ]
    
    public init() {}
    
    /// Verifies both Accessibility trust and synthetic HID post-event permission without prompting.
    public func hasInjectionPermission() -> Bool {
        AXIsProcessTrusted() && CGPreflightPostEventAccess()
    }
    
    /// Requests Accessibility trust and synthetic post-event capability from macOS.
    @discardableResult
    public func requestInjectionPermission() -> Bool {
        let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        let axTrusted = AXIsProcessTrustedWithOptions(options)
        let postAllowed = CGRequestPostEventAccess()
        return axTrusted && postAllowed
    }
    
    /// Snapshots all pasteboard items and all of their UTI binary representations cleanly.
    public static func extractPasteboardItems(from pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        guard let items = pasteboard.pasteboardItems, !items.isEmpty else {
            return []
        }
        var snapshot: [[NSPasteboard.PasteboardType: Data]] = []
        snapshot.reserveCapacity(items.count)
        
        for item in items {
            var itemRepresentations: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    itemRepresentations[type] = data
                }
            }
            if !itemRepresentations.isEmpty {
                snapshot.append(itemRepresentations)
            }
        }
        return snapshot
    }
    
    /// Writes temporary text with `org.nspasteboard.TransientType` so clipboard managers ignore F3 cursor injection payloads.
    @discardableResult
    public static func writeTransientText(_ text: String, to pasteboard: NSPasteboard) -> Bool {
        ClipboardHistoryManager.runWithInternalPasteboardSuppression(graceInterval: 0) {
            pasteboard.clearContents()
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            item.setData(Data(), forType: ClipboardPrivacyConstants.transientPasteboardType)
            let wrote = pasteboard.writeObjects([item])
            ClipboardHistoryManager.acknowledgeInternalPasteboardWrite(on: pasteboard)
            return wrote
        }
    }
    
    /// Writes temporary PNG image bytes with `org.nspasteboard.TransientType` so clipboard managers ignore transient image pastes.
    @discardableResult
    public static func writeTransientPNGData(_ pngData: Data, to pasteboard: NSPasteboard) -> Bool {
        ClipboardHistoryManager.runWithInternalPasteboardSuppression(graceInterval: 0) {
            pasteboard.clearContents()
            let item = NSPasteboardItem()
            item.setData(pngData, forType: .png)
            item.setData(Data(), forType: ClipboardPrivacyConstants.transientPasteboardType)
            let wrote = pasteboard.writeObjects([item])
            ClipboardHistoryManager.acknowledgeInternalPasteboardWrite(on: pasteboard)
            return wrote
        }
    }
    
    /// Restores a previously captured multi-UTI pasteboard snapshot only if `changeCount` matches `expectedChangeCount`.
    @discardableResult
    public static func restorePasteboardItems(
        _ items: [[NSPasteboard.PasteboardType: Data]],
        to pasteboard: NSPasteboard,
        expectedChangeCount: Int
    ) -> Bool {
        guard pasteboard.changeCount == expectedChangeCount else {
            return false
        }
        
        return ClipboardHistoryManager.runWithInternalPasteboardSuppression(graceInterval: 0) {
            pasteboard.clearContents()
            guard !items.isEmpty else {
                ClipboardHistoryManager.acknowledgeInternalPasteboardWrite(on: pasteboard)
                return true
            }
            
            var pbItems: [NSPasteboardItem] = []
            pbItems.reserveCapacity(items.count)
            for itemDict in items {
                let pbItem = NSPasteboardItem()
                for (type, data) in itemDict {
                    pbItem.setData(data, forType: type)
                }
                pbItems.append(pbItem)
            }
            let wrote = pasteboard.writeObjects(pbItems)
            ClipboardHistoryManager.acknowledgeInternalPasteboardWrite(on: pasteboard)
            return wrote
        }
    }
    
    /// Inserts or replaces text at the active cursor in the specified target process.
    public func insertText(
        _ text: String,
        intoTargetPID pid: pid_t?,
        appName: String?
    ) async throws -> TextInjectionResult {
        guard !text.isEmpty else {
            throw ConnectorError.invalidArguments(details: "Text to insert cannot be empty.")
        }
        guard hasInjectionPermission() else {
            throw ConnectorError.permissionDenied(
                reason: "Accessibility and PostEvent permissions are required to insert text at the cursor. Grant access in System Settings > Privacy & Security > Accessibility."
            )
        }
        
        var resolvedAppName = appName
        var resolvedBundleId: String?
        
        // 1. Reactivate target application if a valid external PID was supplied
        if let pid, pid > 0 {
            let appInfo: (name: String?, bundleId: String?) = await MainActor.run {
                guard let runningApp = NSRunningApplication(processIdentifier: pid) else {
                    return (nil, nil)
                }
                runningApp.activate()
                return (runningApp.localizedName, runningApp.bundleIdentifier)
            }
            if resolvedAppName == nil || resolvedAppName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
                resolvedAppName = appInfo.name
            }
            resolvedBundleId = appInfo.bundleId
            try? await Task.sleep(nanoseconds: 40_000_000)
            
            // 2. Path A: Direct Accessibility kAXSelectedTextAttribute replacement (zero pasteboard touch)
            let directSuccess = await attemptAccessibilityDirectInsert(
                text: text,
                pid: pid,
                bundleIdentifier: resolvedBundleId
            )
            if directSuccess {
                return TextInjectionResult(
                    insertedCharCount: text.count,
                    methodUsed: .accessibilityDirect,
                    targetAppName: resolvedAppName,
                    didRestorePasteboard: false
                )
            }
        }
        
        // 3. Path B: Multi-UTI NSPasteboard snapshot -> Cmd+V synthesis -> race-free async restore
        return try await performTransientCmdVPaste(
            resolvedAppName: resolvedAppName,
            reportedCharCount: text.count
        ) { pasteboard in
            Self.writeTransientText(text, to: pasteboard)
        }
    }
    
    /// Pastes PNG image bytes into the target external application using transient `NSPasteboard` + `Cmd+V` + non-clobbering restore.
    public func insertImagePNGData(
        _ pngData: Data,
        intoTargetPID pid: pid_t?,
        appName: String?
    ) async throws -> TextInjectionResult {
        guard !pngData.isEmpty else {
            throw ConnectorError.invalidArguments(details: "Image payload cannot be empty.")
        }
        guard hasInjectionPermission() else {
            throw ConnectorError.permissionDenied(
                reason: "Accessibility and PostEvent permissions are required to paste images into apps. Grant access in System Settings > Privacy & Security > Accessibility."
            )
        }
        
        let appInfo = await reactivateTargetApplication(pid: pid, fallbackAppName: appName)
        return try await performTransientCmdVPaste(
            resolvedAppName: appInfo.appName,
            reportedCharCount: 0
        ) { pasteboard in
            Self.writeTransientPNGData(pngData, to: pasteboard)
        }
    }
    
    private func reactivateTargetApplication(
        pid: pid_t?,
        fallbackAppName: String?
    ) async -> (appName: String?, bundleId: String?) {
        var resolvedAppName = fallbackAppName
        var resolvedBundleId: String?
        if let pid, pid > 0 {
            let appInfo: (name: String?, bundleId: String?) = await MainActor.run {
                guard let runningApp = NSRunningApplication(processIdentifier: pid) else {
                    return (nil, nil)
                }
                runningApp.activate()
                return (runningApp.localizedName, runningApp.bundleIdentifier)
            }
            if resolvedAppName == nil || resolvedAppName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
                resolvedAppName = appInfo.name
            }
            resolvedBundleId = appInfo.bundleId
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        return (resolvedAppName, resolvedBundleId)
    }
    
    private func performTransientCmdVPaste(
        resolvedAppName: String?,
        reportedCharCount: Int,
        writeTransientPayload: @escaping @Sendable (NSPasteboard) -> Bool
    ) async throws -> TextInjectionResult {
        let (snapshot, injectedCount) = await MainActor.run {
            let pasteboard = NSPasteboard.general
            let saved = Self.extractPasteboardItems(from: pasteboard)
            _ = writeTransientPayload(pasteboard)
            return (saved, pasteboard.changeCount)
        }
        
        let posted = await synthesizeCommandVOffMainThread()
        guard posted else {
            _ = await MainActor.run {
                Self.restorePasteboardItems(snapshot, to: NSPasteboard.general, expectedChangeCount: injectedCount)
            }
            throw ConnectorError.systemFailure(underlyingMessage: "Failed to synthesize Cmd+V paste event.")
        }
        
        // Allow Electron/Chromium/Cocoa render loops sufficient time to consume clipboard contents
        try? await Task.sleep(nanoseconds: 250_000_000)
        
        let restored = await MainActor.run {
            Self.restorePasteboardItems(snapshot, to: NSPasteboard.general, expectedChangeCount: injectedCount)
        }
        
        return TextInjectionResult(
            insertedCharCount: reportedCharCount,
            methodUsed: .pasteboardCmdV,
            targetAppName: resolvedAppName,
            didRestorePasteboard: restored
        )
    }
    
    // MARK: - Private Off-Main-Thread Helpers
    
    private func attemptAccessibilityDirectInsert(
        text: String,
        pid: pid_t,
        bundleIdentifier: String?
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let appElement = AXUIElementCreateApplication(pid)
                
                if let bundleId = bundleIdentifier,
                   Self.chromiumElectronBundlePrefixes.contains(where: { bundleId.hasPrefix($0) }) {
                    AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
                }
                
                var focusedValue: AnyObject?
                let focusedStatus = AXUIElementCopyAttributeValue(
                    appElement,
                    kAXFocusedUIElementAttribute as CFString,
                    &focusedValue
                )
                guard focusedStatus == .success,
                      let focusedObject = focusedValue,
                      CFGetTypeID(focusedObject) == AXUIElementGetTypeID() else {
                    continuation.resume(returning: false)
                    return
                }
                
                let focusedElement = unsafeBitCast(focusedObject, to: AXUIElement.self)
                var settable: DarwinBoolean = false
                let settableStatus = AXUIElementIsAttributeSettable(
                    focusedElement,
                    kAXSelectedTextAttribute as CFString,
                    &settable
                )
                guard settableStatus == .success, settable.boolValue else {
                    continuation.resume(returning: false)
                    return
                }
                
                let writeStatus = AXUIElementSetAttributeValue(
                    focusedElement,
                    kAXSelectedTextAttribute as CFString,
                    text as CFTypeRef
                )
                continuation.resume(returning: writeStatus == .success)
            }
        }
    }
    
    private func synthesizeCommandVOffMainThread() async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInteractive).async {
                guard let source = CGEventSource(stateID: .combinedSessionState),
                      let keyDown = CGEvent(
                        keyboardEventSource: source,
                        virtualKey: CGKeyCode(kVK_ANSI_V),
                        keyDown: true
                      ),
                      let keyUp = CGEvent(
                        keyboardEventSource: source,
                        virtualKey: CGKeyCode(kVK_ANSI_V),
                        keyDown: false
                      ) else {
                    continuation.resume(returning: false)
                    return
                }
                
                keyDown.flags = .maskCommand
                keyUp.flags = .maskCommand
                keyDown.post(tap: .cghidEventTap)
                keyUp.post(tap: .cghidEventTap)
                continuation.resume(returning: true)
            }
        }
    }
}

/// Native macOS Cursor Dictation & Inline Selection Rewrite Connector (`com.omnidesk.text`).
public final class TextInjectionConnector: Connector, @unchecked Sendable {
    
    public static let connectorId = "com.omnidesk.text"
    
    public let id: String = TextInjectionConnector.connectorId
    public let displayName: String = "Cursor Dictation & Rewrite"
    public let connectorDescription: String = "Insert dictated text or replace selected text at the cursor in the active macOS application."
    
    private let injector: any TextInjectionProviding
    private let externalAppProvider: @Sendable () async -> ActiveAppSnapshot?
    private let runningAppLookup: @Sendable (String) async -> ActiveAppSnapshot?
    
    public init(
        injector: any TextInjectionProviding = SystemTextInjector(),
        appTracker: ActiveAppTracker? = nil,
        externalAppProvider: (@Sendable () async -> ActiveAppSnapshot?)? = nil,
        runningAppLookup: (@Sendable (String) async -> ActiveAppSnapshot?)? = nil
    ) {
        self.injector = injector
        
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
            self.runningAppLookup = { appName in
                await MainActor.run {
                    let trimmed = appName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return nil }
                    let ownBundle = Bundle.main.bundleIdentifier
                    let candidates = NSWorkspace.shared.runningApplications.filter {
                        $0.activationPolicy != .prohibited && $0.bundleIdentifier != ownBundle
                    }
                    
                    let match = candidates.first(where: {
                        $0.localizedName?.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
                    }) ?? candidates.first(where: {
                        $0.bundleIdentifier?.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
                    }) ?? candidates.first(where: {
                        $0.localizedName?.localizedCaseInsensitiveContains(trimmed) == true
                    })
                    
                    guard let match else { return nil }
                    return ActiveAppSnapshot(
                        appName: match.localizedName ?? trimmed,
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
                name: "text_insert_at_cursor",
                description: "Inserts text at the current cursor position in the active macOS app.",
                riskLevel: .reversibleWrite,
                parameters: ToolParameterSchema(
                    description: "Text insertion payload",
                    properties: [
                        "text": ToolProperty(
                            type: "string",
                            description: "Text to insert at the cursor"
                        ),
                        "app_name": ToolProperty(
                            type: "string",
                            description: "Optional target app name; defaults to active external app"
                        )
                    ],
                    required: ["text"]
                )
            ),
            ToolDefinition(
                name: "text_replace_selection",
                description: "Replaces highlighted text in the active macOS app with new text.",
                riskLevel: .reversibleWrite,
                parameters: ToolParameterSchema(
                    description: "Selection replacement payload",
                    properties: [
                        "new_text": ToolProperty(
                            type: "string",
                            description: "Replacement text to paste over the current selection"
                        ),
                        "original_preview": ToolProperty(
                            type: "string",
                            description: "Optional preview of the original highlighted text"
                        ),
                        "app_name": ToolProperty(
                            type: "string",
                            description: "Optional target app name; defaults to active external app"
                        )
                    ],
                    required: ["new_text"]
                )
            )
        ]
    }
    
    // MARK: - Permission Checking & Requesting
    
    public func checkPermissionState() async -> ConnectorPermissionStatus {
        injector.hasInjectionPermission() ? .authorized : .denied
    }
    
    public func requestPermissions() async -> Bool {
        injector.requestInjectionPermission()
    }
    
    public func hasInjectionPermission() -> Bool {
        injector.hasInjectionPermission()
    }
    
    @discardableResult
    public func requestInjectionPermission() -> Bool {
        injector.requestInjectionPermission()
    }
    
    // MARK: - Tool Execution
    
    public func execute(toolName: String, arguments: [String: Any]) async throws -> ToolResult {
        switch toolName {
        case "text_insert_at_cursor":
            return try await handleInsertAtCursor(arguments: arguments)
        case "text_replace_selection":
            return try await handleReplaceSelection(arguments: arguments)
        default:
            throw ConnectorError.targetNotFound(identifier: "Tool '\(toolName)' not found on \(displayName)")
        }
    }
    
    private func handleInsertAtCursor(arguments: [String: Any]) async throws -> ToolResult {
        guard let text = arguments["text"] as? String, !text.isEmpty else {
            throw ConnectorError.invalidArguments(details: "'text' is required for text_insert_at_cursor.")
        }
        
        let target = try await resolveTarget(arguments: arguments)
        let result = try await injector.insertText(text, intoTargetPID: target.pid, appName: target.appName)
        let resolvedApp = result.targetAppName ?? target.appName ?? "Active App"
        
        return .success(
            data: [
                "inserted_char_count": .int(result.insertedCharCount),
                "method_used": .string(result.methodUsed.rawValue),
                "target_app_name": .string(resolvedApp),
                "did_restore_pasteboard": .bool(result.didRestorePasteboard)
            ],
            message: "Inserted \(result.insertedCharCount) character(s) into '\(resolvedApp)' via \(result.methodUsed.rawValue)."
        )
    }
    
    private func handleReplaceSelection(arguments: [String: Any]) async throws -> ToolResult {
        guard let newText = arguments["new_text"] as? String, !newText.isEmpty else {
            throw ConnectorError.invalidArguments(details: "'new_text' is required for text_replace_selection.")
        }
        
        let target = try await resolveTarget(arguments: arguments)
        let result = try await injector.insertText(newText, intoTargetPID: target.pid, appName: target.appName)
        let resolvedApp = result.targetAppName ?? target.appName ?? "Active App"
        
        var data: [String: AnyCodableValue] = [
            "inserted_char_count": .int(result.insertedCharCount),
            "method_used": .string(result.methodUsed.rawValue),
            "target_app_name": .string(resolvedApp),
            "did_restore_pasteboard": .bool(result.didRestorePasteboard)
        ]
        if let originalPreview = arguments["original_preview"] as? String, !originalPreview.isEmpty {
            data["original_preview"] = .string(String(originalPreview.prefix(120)))
        }
        
        return .success(
            data: data,
            message: "Replaced selection in '\(resolvedApp)' (\(result.insertedCharCount) character(s)) via \(result.methodUsed.rawValue)."
        )
    }
    
    private func resolveTarget(arguments: [String: Any]) async throws -> (pid: pid_t?, appName: String?) {
        let explicitPID: pid_t?
        if let intPID = arguments["target_pid"] as? Int, intPID > 0 {
            explicitPID = pid_t(intPID)
        } else if let int32PID = arguments["target_pid"] as? Int32, int32PID > 0 {
            explicitPID = int32PID
        } else {
            explicitPID = nil
        }
        
        let requestedAppName = (arguments["app_name"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        if let explicitPID {
            if let requestedAppName, !requestedAppName.isEmpty {
                return (explicitPID, requestedAppName)
            }
            if let tracked = await externalAppProvider(), tracked.pid == explicitPID {
                return (explicitPID, tracked.appName)
            }
            return (explicitPID, requestedAppName)
        }
        
        if let requestedAppName, !requestedAppName.isEmpty {
            if let tracked = await externalAppProvider(),
               tracked.appName.localizedCaseInsensitiveCompare(requestedAppName) == .orderedSame {
                return (tracked.pid, tracked.appName)
            }
            if let running = await runningAppLookup(requestedAppName) {
                return (running.pid, running.appName)
            }
            throw ConnectorError.targetNotFound(
                identifier: "Running application '\(requestedAppName)' not found."
            )
        }
        
        if let tracked = await externalAppProvider() {
            return (tracked.pid, tracked.appName)
        }
        
        return (nil, nil)
    }
}
