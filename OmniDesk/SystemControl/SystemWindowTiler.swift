//
//  SystemWindowTiler.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 15/12/26.
//

import Foundation
import AppKit
import ApplicationServices
import CoreFoundation
import CoreGraphics
import Darwin

/// Production Accessibility (`AXUIElement`) window tiler supporting multi-display coordinate inversion,
/// native fullscreen protection, minimized restore, `AXEnhancedUserInterface` suppression,
/// 3-step `Size -> Position -> Size` placement, and 1-level per-window undo history.
public nonisolated final class SystemWindowTiler: WindowTilingProviding, @unchecked Sendable {

    private static let axFullScreenAttribute = "AXFullScreen" as CFString
    private static let axEnhancedUserInterfaceAttribute = "AXEnhancedUserInterface" as CFString
    private static let maxUndoEntries = 20

    private let accessibilityChecker: @Sendable () -> Bool
    private let screensProvider: @Sendable () -> [ScreenFrameDescriptor]
    private let externalAppProvider: @Sendable () -> ActiveAppSnapshot?
    private let voiceOverEnabledProvider: @Sendable () -> Bool

    private let undoLock = NSLock()
    private var undoFramesByWindowKey: [String: CGRect] = [:]
    private var undoOrder: [String] = []

    public init(
        accessibilityChecker: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() },
        screensProvider: @escaping @Sendable () -> [ScreenFrameDescriptor] = { SystemWindowTiler.liveScreenDescriptors() },
        externalAppProvider: @escaping @Sendable () -> ActiveAppSnapshot? = { SystemWindowTiler.resolveLastExternalApp() },
        voiceOverEnabledProvider: @escaping @Sendable () -> Bool = { SystemWindowTiler.isVoiceOverEnabled() }
    ) {
        self.accessibilityChecker = accessibilityChecker
        self.screensProvider = screensProvider
        self.externalAppProvider = externalAppProvider
        self.voiceOverEnabledProvider = voiceOverEnabledProvider
    }

    // MARK: - Pure Static Geometry Forwarders

    public static func targetAppKitRect(
        for layout: WindowTileLayout,
        visibleFrame: CGRect,
        currentWindowAppKitFrame: CGRect?,
        gap: CGFloat
    ) -> CGRect {
        WindowTilingGeometry.targetAppKitRect(
            for: layout,
            visibleFrame: visibleFrame,
            currentWindowAppKitFrame: currentWindowAppKitFrame,
            gap: gap
        )
    }

    public static func convertAppKitToAXRect(_ appKitRect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        WindowTilingGeometry.convertAppKitToAXRect(appKitRect, primaryScreenHeight: primaryScreenHeight)
    }

    public static func convertAXToAppKitRect(_ axRect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        WindowTilingGeometry.convertAXToAppKitRect(axRect, primaryScreenHeight: primaryScreenHeight)
    }

    public static func screenContaining(axRect: CGRect, screens: [ScreenFrameDescriptor]) -> ScreenFrameDescriptor? {
        WindowTilingGeometry.screenContaining(axRect: axRect, screens: screens)
    }

    // MARK: - WindowTilingProviding

    public func isAccessibilityTrusted() -> Bool {
        accessibilityChecker()
    }

    public func listWindows(appName: String?) throws -> [WindowSnapshot] {
        guard isAccessibilityTrusted() else {
            throw ConnectorError.permissionDenied(
                reason: "Accessibility permission is required to inspect application windows. Enable OmniDesk in System Settings > Privacy & Security > Accessibility."
            )
        }

        let screens = screensProvider()
        let apps: [ActiveAppSnapshot]
        if let appName, !appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let matched = try resolveRunningApplication(named: appName)
            apps = [matched]
        } else {
            apps = Self.visibleExternalRegularApplications()
        }

        var results: [WindowSnapshot] = []
        for app in apps {
            let appElement = AXUIElementCreateApplication(app.pid)
            let candidateWindows = Self.standardWindows(for: appElement)
            for windowElement in candidateWindows {
                guard let axFrame = Self.copyAXRect(windowElement) else { continue }
                let title = (Self.copyString(windowElement, attribute: kAXTitleAttribute as CFString) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let isMinimized = Self.copyBool(windowElement, attribute: kAXMinimizedAttribute as CFString) ?? false
                let isFullscreen = Self.copyBool(windowElement, attribute: Self.axFullScreenAttribute) ?? false
                let displayIdx = Self.screenContaining(axRect: axFrame, screens: screens)?.displayIndex ?? 0

                results.append(
                    WindowSnapshot(
                        appName: app.appName,
                        bundleIdentifier: app.bundleIdentifier,
                        pid: app.pid,
                        windowTitle: title.isEmpty ? app.appName : title,
                        axFrame: axFrame,
                        displayIndex: displayIdx,
                        isMinimized: isMinimized,
                        isFullscreen: isFullscreen
                    )
                )
            }
        }
        return results
    }

    public func arrangeWindow(appName: String?, layout: WindowTileLayout, gap: CGFloat) throws -> WindowArrangeResult {
        guard isAccessibilityTrusted() else {
            throw ConnectorError.permissionDenied(
                reason: "Accessibility permission is required to tile or move windows. Enable OmniDesk in System Settings > Privacy & Security > Accessibility."
            )
        }

        let screens = screensProvider()
        guard let primaryScreen = screens.first else {
            throw ConnectorError.systemFailure(underlyingMessage: "No displays detected for window tiling.")
        }
        let primaryScreenHeight = primaryScreen.frame.height

        let targetApp = try resolveTargetApplication(appName: appName)
        let appElement = AXUIElementCreateApplication(targetApp.pid)

        guard let windowElement = Self.resolveTargetWindow(for: appElement) else {
            throw ConnectorError.targetNotFound(
                identifier: "No standard window found for '\(targetApp.appName)'."
            )
        }

        let rawTitle = (Self.copyString(windowElement, attribute: kAXTitleAttribute as CFString) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let windowTitle = rawTitle.isEmpty ? targetApp.appName : rawTitle

        if Self.copyBool(windowElement, attribute: Self.axFullScreenAttribute) == true {
            throw ConnectorError.systemFailure(
                underlyingMessage: "Cannot tile native fullscreen Space window '\(windowTitle)' in '\(targetApp.appName)'. Exit full screen first."
            )
        }

        if Self.copyBool(windowElement, attribute: kAXMinimizedAttribute as CFString) == true {
            _ = AXUIElementSetAttributeValue(windowElement, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            usleep(30_000)
        }

        guard Self.isAttributeSettable(windowElement, attribute: kAXPositionAttribute as CFString),
              Self.isAttributeSettable(windowElement, attribute: kAXSizeAttribute as CFString) else {
            throw ConnectorError.systemFailure(
                underlyingMessage: "Window '\(windowTitle)' in '\(targetApp.appName)' does not allow programmatic resizing or positioning."
            )
        }

        guard let currentAXFrame = Self.copyAXRect(windowElement) else {
            throw ConnectorError.systemFailure(
                underlyingMessage: "Could not read current frame for window '\(windowTitle)' in '\(targetApp.appName)'."
            )
        }

        let undoKey = Self.undoKey(pid: targetApp.pid, title: windowTitle)
        let targetAXFrame: CGRect
        let targetDisplayIndex: Int

        if layout == .restore {
            guard let restoredAXFrame = popUndoFrame(forKey: undoKey, pid: targetApp.pid) else {
                throw ConnectorError.targetNotFound(
                    identifier: "No previous window position stored to restore for '\(targetApp.appName)'."
                )
            }
            targetAXFrame = restoredAXFrame
            targetDisplayIndex = Self.screenContaining(axRect: restoredAXFrame, screens: screens)?.displayIndex ?? 0
        } else {
            let currentScreen = Self.screenContaining(axRect: currentAXFrame, screens: screens) ?? primaryScreen
            let targetScreen: ScreenFrameDescriptor

            switch layout {
            case .nextDisplay:
                guard screens.count > 1 else {
                    throw ConnectorError.invalidArguments(details: "Only one display is connected; cannot move window to next display.")
                }
                let currentIdx = screens.firstIndex(where: { $0.id == currentScreen.id }) ?? 0
                targetScreen = screens[(currentIdx + 1) % screens.count]

            case .previousDisplay:
                guard screens.count > 1 else {
                    throw ConnectorError.invalidArguments(details: "Only one display is connected; cannot move window to previous display.")
                }
                let currentIdx = screens.firstIndex(where: { $0.id == currentScreen.id }) ?? 0
                targetScreen = screens[(currentIdx - 1 + screens.count) % screens.count]

            default:
                targetScreen = currentScreen
            }

            let currentAppKitFrame = Self.convertAXToAppKitRect(currentAXFrame, primaryScreenHeight: primaryScreenHeight)
            let targetAppKitFrame = Self.targetAppKitRect(
                for: layout,
                visibleFrame: targetScreen.visibleFrame,
                currentWindowAppKitFrame: currentAppKitFrame,
                gap: gap
            )
            targetAXFrame = Self.convertAppKitToAXRect(targetAppKitFrame, primaryScreenHeight: primaryScreenHeight)
            targetDisplayIndex = targetScreen.displayIndex
            saveUndoFrame(currentAXFrame, forKey: undoKey, pid: targetApp.pid)
        }

        // Temporarily suppress AXEnhancedUserInterface on Chromium/Electron/Firefox only when VoiceOver is off
        let wasEnhanced = Self.copyBool(appElement, attribute: Self.axEnhancedUserInterfaceAttribute) ?? false
        let shouldSuppressEnhanced = wasEnhanced && !voiceOverEnabledProvider()
        if shouldSuppressEnhanced {
            _ = AXUIElementSetAttributeValue(appElement, Self.axEnhancedUserInterfaceAttribute, kCFBooleanFalse)
        }
        defer {
            if shouldSuppressEnhanced {
                _ = AXUIElementSetAttributeValue(appElement, Self.axEnhancedUserInterfaceAttribute, kCFBooleanTrue)
            }
        }

        // 3-step placement (Size -> Position -> Size) prevents macOS from clamping size on the source display before moving
        _ = Self.setAXSize(windowElement, attribute: kAXSizeAttribute as CFString, size: targetAXFrame.size)
        let positionUpdated = Self.setAXPoint(windowElement, attribute: kAXPositionAttribute as CFString, point: targetAXFrame.origin)
        let sizeUpdated = Self.setAXSize(windowElement, attribute: kAXSizeAttribute as CFString, size: targetAXFrame.size)

        guard positionUpdated && sizeUpdated else {
            throw ConnectorError.systemFailure(
                underlyingMessage: "Accessibility failed to apply \(layout.rawValue) bounds to '\(targetApp.appName)'."
            )
        }

        let appliedAXFrame = Self.copyAXRect(windowElement) ?? targetAXFrame
        return WindowArrangeResult(
            appName: targetApp.appName,
            windowTitle: windowTitle,
            pid: targetApp.pid,
            layout: layout,
            displayIndex: targetDisplayIndex,
            previousAXFrame: currentAXFrame,
            appliedAXFrame: appliedAXFrame
        )
    }

    // MARK: - Undo Storage

    public static func undoKey(pid: Int32, title: String) -> String {
        "\(pid)|\(title)"
    }

    public static func undoPIDFallbackKey(pid: Int32) -> String {
        "pid:\(pid)"
    }

    private func saveUndoFrame(_ frame: CGRect, forKey key: String, pid: Int32) {
        undoLock.lock()
        defer { undoLock.unlock() }

        let fallbackKey = Self.undoPIDFallbackKey(pid: pid)
        for storeKey in [key, fallbackKey] {
            if let existingIdx = undoOrder.firstIndex(of: storeKey) {
                undoOrder.remove(at: existingIdx)
            }
            undoOrder.append(storeKey)
            undoFramesByWindowKey[storeKey] = frame
        }

        while undoOrder.count > Self.maxUndoEntries {
            let evicted = undoOrder.removeFirst()
            undoFramesByWindowKey.removeValue(forKey: evicted)
        }
    }

    private func popUndoFrame(forKey key: String, pid: Int32) -> CGRect? {
        undoLock.lock()
        defer { undoLock.unlock() }

        let fallbackKey = Self.undoPIDFallbackKey(pid: pid)
        if let stored = undoFramesByWindowKey.removeValue(forKey: key) {
            if let idx = undoOrder.firstIndex(of: key) {
                undoOrder.remove(at: idx)
            }
            if undoFramesByWindowKey[fallbackKey] == stored {
                undoFramesByWindowKey.removeValue(forKey: fallbackKey)
                if let fallbackIdx = undoOrder.firstIndex(of: fallbackKey) {
                    undoOrder.remove(at: fallbackIdx)
                }
            }
            return stored
        }
        guard let fallbackStored = undoFramesByWindowKey.removeValue(forKey: fallbackKey) else {
            return nil
        }
        if let idx = undoOrder.firstIndex(of: fallbackKey) {
            undoOrder.remove(at: idx)
        }
        return fallbackStored
    }

    // MARK: - App & Window Resolution

    private func resolveTargetApplication(appName: String?) throws -> ActiveAppSnapshot {
        if let rawName = appName?.trimmingCharacters(in: .whitespacesAndNewlines), !rawName.isEmpty {
            let lower = rawName.lowercased()
            if lower != "active" && lower != "frontmost" && lower != "current" {
                return try resolveRunningApplication(named: rawName)
            }
        }

        if let tracked = externalAppProvider() {
            return tracked
        }

        throw ConnectorError.targetNotFound(
            identifier: "No active external application window found to tile."
        )
    }

    private func resolveRunningApplication(named query: String) throws -> ActiveAppSnapshot {
        let sanitized = Self.sanitizeAppName(query)
        let effectiveQuery = sanitized.isEmpty ? query.trimmingCharacters(in: .whitespacesAndNewlines) : sanitized
        let lowerQuery = effectiveQuery.lowercased()

        let candidates = Self.runningApplicationsSnapshot(includingBundleIdMatching: lowerQuery)

        if let exact = candidates.first(where: {
            $0.appName.localizedCaseInsensitiveCompare(effectiveQuery) == .orderedSame ||
            $0.bundleIdentifier?.localizedCaseInsensitiveCompare(effectiveQuery) == .orderedSame
        }) {
            return exact
        }

        if let prefix = candidates.first(where: {
            $0.appName.lowercased().hasPrefix(lowerQuery)
        }) {
            return prefix
        }

        if let substring = candidates.first(where: {
            $0.appName.localizedCaseInsensitiveContains(effectiveQuery) ||
            effectiveQuery.localizedCaseInsensitiveContains($0.appName) ||
            $0.bundleIdentifier?.localizedCaseInsensitiveContains(effectiveQuery) == true
        }) {
            return substring
        }

        throw ConnectorError.targetNotFound(
            identifier: "Running application '\(effectiveQuery)' not found."
        )
    }

    /// Cleans conversational speech prefixes/suffixes without actor-hop dependencies.
    public static func sanitizeAppName(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var lower = name.lowercased()

        if lower.hasPrefix("the ") {
            name = String(name.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            lower = name.lowercased()
        } else if lower.hasPrefix("an ") {
            name = String(name.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            lower = name.lowercased()
        }

        if lower.hasSuffix(" application") {
            name = String(name.dropLast(12)).trimmingCharacters(in: .whitespaces)
            lower = name.lowercased()
        } else if lower.hasSuffix(" app") {
            name = String(name.dropLast(4)).trimmingCharacters(in: .whitespaces)
            lower = name.lowercased()
        } else if lower.hasSuffix(".app") {
            name = String(name.dropLast(4)).trimmingCharacters(in: .whitespaces)
            lower = name.lowercased()
        }

        if lower == "app" || lower == "application" {
            return ""
        }
        if lower == "previous" || lower == "preview" {
            return "Preview"
        }
        return name
    }

    private static func resolveTargetWindow(for appElement: AXUIElement) -> AXUIElement? {
        if let focused = copyAXElement(appElement, attribute: kAXFocusedWindowAttribute as CFString),
           isStandardWindow(focused) {
            return focused
        }
        if let main = copyAXElement(appElement, attribute: kAXMainWindowAttribute as CFString),
           isStandardWindow(main) {
            return main
        }
        let windows = standardWindows(for: appElement)
        if let nonMinimized = windows.first(where: {
            copyBool($0, attribute: kAXMinimizedAttribute as CFString) != true
        }) {
            return nonMinimized
        }
        return windows.first
    }

    private static func standardWindows(for appElement: AXUIElement) -> [AXUIElement] {
        var candidates = copyAXElements(appElement, attribute: kAXWindowsAttribute as CFString)
        if candidates.isEmpty,
           let focused = copyAXElement(appElement, attribute: kAXFocusedWindowAttribute as CFString) {
            candidates.append(focused)
        }
        return candidates.filter(isStandardWindow)
    }

    private static func isStandardWindow(_ element: AXUIElement) -> Bool {
        if let subrole = copyString(element, attribute: kAXSubroleAttribute as CFString) {
            return subrole == (kAXStandardWindowSubrole as String)
        }
        let role = copyString(element, attribute: kAXRoleAttribute as CFString)
        guard role == (kAXWindowRole as String), let rect = copyAXRect(element) else {
            return false
        }
        return rect.width >= 80 && rect.height >= 60
    }

    // MARK: - Main-Thread AppKit Bridges

    private static func onMainThread<T>(_ work: @MainActor () -> T) -> T {
        if Thread.isMainThread {
            return MainActor.assumeIsolated { work() }
        }
        return DispatchQueue.main.sync {
            MainActor.assumeIsolated { work() }
        }
    }

    public static func liveScreenDescriptors() -> [ScreenFrameDescriptor] {
        onMainThread {
            NSScreen.screens.enumerated().map { index, screen in
                let displayNumber = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                let id = displayNumber.map { String($0) } ?? "display-\(index)-\(screen.localizedName)"
                return ScreenFrameDescriptor(
                    id: id,
                    displayIndex: index,
                    frame: screen.frame,
                    visibleFrame: screen.visibleFrame
                )
            }
        }
    }

    public static func resolveLastExternalApp() -> ActiveAppSnapshot? {
        onMainThread {
            ActiveAppTracker.shared.lastExternalApp
                ?? ActiveAppTracker.topVisibleExternalWindowSnapshot()
        }
    }

    public static func isVoiceOverEnabled() -> Bool {
        onMainThread {
            NSWorkspace.shared.isVoiceOverEnabled
        }
    }

    private static func visibleExternalRegularApplications() -> [ActiveAppSnapshot] {
        let ownBundleId = Bundle.main.bundleIdentifier
        return onMainThread {
            NSWorkspace.shared.runningApplications.compactMap { app -> ActiveAppSnapshot? in
                guard app.activationPolicy == .regular,
                      !app.isTerminated,
                      !app.isHidden else {
                    return nil
                }
                if let own = ownBundleId, app.bundleIdentifier == own {
                    return nil
                }
                let name = (app.localizedName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return nil }
                return ActiveAppSnapshot(
                    appName: name,
                    bundleIdentifier: app.bundleIdentifier,
                    pid: app.processIdentifier
                )
            }
        }
    }

    private static func runningApplicationsSnapshot(includingBundleIdMatching lowerQuery: String) -> [ActiveAppSnapshot] {
        let ownBundleId = Bundle.main.bundleIdentifier
        let allowOwnApp = lowerQuery.contains("omnidesk")
        return onMainThread {
            let sortedApps = NSWorkspace.shared.runningApplications.sorted { lhs, rhs in
                let lhsRegular = lhs.activationPolicy == .regular
                let rhsRegular = rhs.activationPolicy == .regular
                if lhsRegular != rhsRegular {
                    return lhsRegular
                }
                return lhs.isActive && !rhs.isActive
            }
            return sortedApps.compactMap { app -> ActiveAppSnapshot? in
                guard !app.isTerminated, app.activationPolicy != .prohibited else { return nil }
                if !allowOwnApp, let own = ownBundleId, app.bundleIdentifier == own {
                    return nil
                }
                let name = (app.localizedName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return nil }
                return ActiveAppSnapshot(
                    appName: name,
                    bundleIdentifier: app.bundleIdentifier,
                    pid: app.processIdentifier
                )
            }
        }
    }

    // MARK: - Safe AXUIElement Wrappers (CFGetTypeID Validated, Zero Force Unwraps)

    private static func copyAXElement(_ element: AXUIElement, attribute: CFString) -> AXUIElement? {
        var value: AnyObject?
        let status = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard status == .success,
              let object = value,
              CFGetTypeID(object) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeBitCast(object, to: AXUIElement.self)
    }

    private static func copyAXElements(_ element: AXUIElement, attribute: CFString) -> [AXUIElement] {
        var value: AnyObject?
        let status = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard status == .success, let object = value else {
            return []
        }
        if let items = object as? [AnyObject] {
            return items.compactMap { item in
                guard CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
                return unsafeBitCast(item, to: AXUIElement.self)
            }
        }
        return []
    }

    private static func copyString(_ element: AXUIElement, attribute: CFString) -> String? {
        var value: AnyObject?
        let status = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard status == .success else { return nil }
        return value as? String
    }

    private static func copyBool(_ element: AXUIElement, attribute: CFString) -> Bool? {
        var value: AnyObject?
        let status = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard status == .success else { return nil }
        if let boolVal = value as? Bool {
            return boolVal
        }
        if let number = value as? NSNumber {
            return number.boolValue
        }
        return nil
    }

    private static func copyAXRect(_ window: AXUIElement) -> CGRect? {
        var posObj: AnyObject?
        var sizeObj: AnyObject?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posObj) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeObj) == .success,
              let posRaw = posObj, CFGetTypeID(posRaw) == AXValueGetTypeID(),
              let sizeRaw = sizeObj, CFGetTypeID(sizeRaw) == AXValueGetTypeID() else {
            return nil
        }

        let posValue = unsafeBitCast(posRaw, to: AXValue.self)
        let sizeValue = unsafeBitCast(sizeRaw, to: AXValue.self)

        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posValue, .cgPoint, &origin),
              AXValueGetValue(sizeValue, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: origin, size: size)
    }

    private static func isAttributeSettable(_ element: AXUIElement, attribute: CFString) -> Bool {
        var settable: DarwinBoolean = false
        let status = AXUIElementIsAttributeSettable(element, attribute, &settable)
        return status == .success && settable.boolValue
    }

    private static func setAXPoint(_ element: AXUIElement, attribute: CFString, point: CGPoint) -> Bool {
        var mutablePoint = point
        guard let value = AXValueCreate(.cgPoint, &mutablePoint) else { return false }
        return AXUIElementSetAttributeValue(element, attribute, value) == .success
    }

    private static func setAXSize(_ element: AXUIElement, attribute: CFString, size: CGSize) -> Bool {
        var mutableSize = size
        guard let value = AXValueCreate(.cgSize, &mutableSize) else { return false }
        return AXUIElementSetAttributeValue(element, attribute, value) == .success
    }
}
