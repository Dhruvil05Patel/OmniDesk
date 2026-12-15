//
//  FullscreenSpaceMonitor.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 15/12/26.
//

import Foundation
import Combine
import AppKit
import ApplicationServices
import CoreGraphics

/// Multi-signal public macOS fullscreen detector combining system presentation options,
/// Accessibility `AXFullScreen`, and notch-aware `CGWindowListCopyWindowInfo` geometry.
public nonisolated final class SystemFullscreenDetector: FullscreenDetecting, @unchecked Sendable {

    public init() {}

    public func isCurrentSpaceFullscreen() async -> Bool {
        let context = await MainActor.run { () -> (
            hasFullscreenPresentation: Bool,
            frontmostPID: pid_t?,
            frontmostIsOwnProcess: Bool,
            targetScreenFrame: CGRect?,
            notchHeight: CGFloat,
            primaryScreenMaxY: CGFloat,
            axTrusted: Bool
        ) in
            let options = NSApplication.shared.currentSystemPresentationOptions
            let hasPresentationFullscreen = options.contains(.fullScreen) || options.contains(.hideMenuBar)

            let ownPID = ProcessInfo.processInfo.processIdentifier
            let frontmost = NSWorkspace.shared.frontmostApplication
            let frontPID = frontmost?.processIdentifier
            let isOwn = (frontPID == ownPID)

            let targetScreen = NSScreen.main ?? NSScreen.screens.first
            let primaryMaxY = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.maxY
                ?? targetScreen?.frame.maxY
                ?? 0
            let notchH = targetScreen?.notchRect?.height ?? 0

            return (
                hasPresentationFullscreen,
                frontPID,
                isOwn,
                targetScreen?.frame,
                notchH,
                primaryMaxY,
                AXIsProcessTrusted()
            )
        }

        // Signal 1: System presentation options
        if context.hasFullscreenPresentation {
            return true
        }

        // Signal 2: Accessibility AXFullScreen on active external frontmost app
        if context.axTrusted,
           !context.frontmostIsOwnProcess,
           let frontPID = context.frontmostPID,
           frontPID > 0,
           Self.isFocusedWindowAXFullscreen(pid: frontPID) {
            return true
        }

        // Signal 3: Notch-aware CGWindowListCopyWindowInfo bounds normalization.
        // When Accessibility is trusted and the active window already reported AXFullScreen == false,
        // require full display coverage (no below-notch slack) so Desktop Fill/Zoom windows with
        // an auto-hidden Dock do not falsely trigger fullscreen auto-hide.
        guard let screenFrame = context.targetScreenFrame else {
            return false
        }
        let fallbackNotchSlack: CGFloat = (context.axTrusted && !context.frontmostIsOwnProcess)
            ? 0
            : context.notchHeight
        return Self.hasFullscreenCGWindow(
            screenFrame: screenFrame,
            notchHeight: fallbackNotchSlack,
            primaryScreenMaxY: context.primaryScreenMaxY,
            ownPID: ProcessInfo.processInfo.processIdentifier
        )
    }

    /// Pure geometry helper converting CoreGraphics top-left window rects into AppKit coordinates
    /// and testing notch-aware fullscreen coverage against `screenFrame`.
    public static func isWindowRectFullscreen(
        windowRectInCGCoords: CGRect,
        screenFrame: CGRect,
        notchHeight: CGFloat,
        primaryScreenMaxY: CGFloat,
        isStandardLayerZero: Bool,
        isOwnProcess: Bool
    ) -> Bool {
        guard isStandardLayerZero, !isOwnProcess else { return false }
        guard screenFrame.width > 100, screenFrame.height > 100 else { return false }
        guard windowRectInCGCoords.width > 100, windowRectInCGCoords.height > 100 else { return false }

        // Convert CG top-left origin (relative to primary screen top-left) to AppKit bottom-left coordinates.
        let appKitMinY = primaryScreenMaxY - windowRectInCGCoords.maxY
        let appKitRect = CGRect(
            x: windowRectInCGCoords.origin.x,
            y: appKitMinY,
            width: windowRectInCGCoords.width,
            height: windowRectInCGCoords.height
        )

        let horizontalOverlap = min(appKitRect.maxX, screenFrame.maxX) - max(appKitRect.minX, screenFrame.minX)
        guard horizontalOverlap >= screenFrame.width - 6 else {
            return false
        }

        let requiredHeight = max(100, screenFrame.height - max(0, notchHeight) - 6)
        let verticalOverlap = min(appKitRect.maxY, screenFrame.maxY) - max(appKitRect.minY, screenFrame.minY)
        return verticalOverlap >= requiredHeight
    }

    // MARK: - Private Helpers

    private static func isFocusedWindowAXFullscreen(pid: pid_t) -> Bool {
        let appElement = AXUIElementCreateApplication(pid)
        guard let window = copyAXElement(appElement, attribute: kAXFocusedWindowAttribute as CFString)
            ?? copyAXElement(appElement, attribute: kAXMainWindowAttribute as CFString) else {
            return false
        }

        var value: AnyObject?
        let status = AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &value)
        guard status == .success, let value else { return false }
        if let flag = value as? Bool {
            return flag
        }
        if let number = value as? NSNumber {
            return number.boolValue
        }
        return false
    }

    private static func copyAXElement(_ element: AXUIElement, attribute: CFString) -> AXUIElement? {
        var value: AnyObject?
        let status = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard status == .success, let obj = value, CFGetTypeID(obj) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeBitCast(obj, to: AXUIElement.self)
    }

    private static func hasFullscreenCGWindow(
        screenFrame: CGRect,
        notchHeight: CGFloat,
        primaryScreenMaxY: CGFloat,
        ownPID: pid_t
    ) -> Bool {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windowInfoList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return false
        }

        for info in windowInfoList {
            if let alpha = info[kCGWindowAlpha as String] as? Double, alpha <= 0.01 {
                continue
            }
            let layer = (info[kCGWindowLayer as String] as? Int) ?? -1
            let isStandardLayerZero = (layer == 0)

            let ownerPID = (info[kCGWindowOwnerPID as String] as? Int32) ?? 0
            let isOwnProcess = (ownerPID == ownPID)

            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let windowRect = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }

            if isWindowRectFullscreen(
                windowRectInCGCoords: windowRect,
                screenFrame: screenFrame,
                notchHeight: notchHeight,
                primaryScreenMaxY: primaryScreenMaxY,
                isStandardLayerZero: isStandardLayerZero,
                isOwnProcess: isOwnProcess
            ) {
                return true
            }
        }

        return false
    }
}

/// Nonisolated cleanup container for FullscreenSpaceMonitor NotificationCenter tokens and debounce tasks.
private nonisolated final class FullscreenMonitorResourceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var workspaceTokens: [NSObjectProtocol] = []
    private var defaultTokens: [NSObjectProtocol] = []

    func addWorkspaceToken(_ token: NSObjectProtocol) {
        lock.lock()
        workspaceTokens.append(token)
        lock.unlock()
    }

    func addDefaultToken(_ token: NSObjectProtocol) {
        lock.lock()
        defaultTokens.append(token)
        lock.unlock()
    }

    deinit {
        lock.lock()
        let work = workspaceTokens
        let def = defaultTokens
        workspaceTokens.removeAll()
        defaultTokens.removeAll()
        lock.unlock()

        for token in work {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        for token in def {
            NotificationCenter.default.removeObserver(token)
        }
    }
}

/// Debounced Space/application/screen observer tracking whether the active Space is fullscreen.
@MainActor
public final class FullscreenSpaceMonitor: ObservableObject {

    public static let shared = FullscreenSpaceMonitor()

    @Published public private(set) var isFullscreenActive: Bool = false

    private let detector: any FullscreenDetecting
    private let debounceSeconds: TimeInterval
    private let resources = FullscreenMonitorResourceBox()
    private var debounceTask: Task<Void, Never>?

    public init(
        detector: (any FullscreenDetecting)? = nil,
        debounceSeconds: TimeInterval = 0.35,
        observeSystem: Bool = true
    ) {
        self.detector = detector ?? SystemFullscreenDetector()
        self.debounceSeconds = max(0, debounceSeconds)

        if observeSystem {
            registerObservers()
            scheduleDebouncedRefresh()
        }
    }

    /// Triggers a debounced Space/fullscreen re-evaluation (`0.35s` default so Space animations settle).
    public func scheduleDebouncedRefresh() {
        debounceTask?.cancel()
        let delayNanoseconds = UInt64(debounceSeconds * 1_000_000_000)

        debounceTask = Task { @MainActor [weak self] in
            if delayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: delayNanoseconds)
            }
            guard let self, !Task.isCancelled else { return }
            await self.refreshNow()
        }
    }

    /// Evaluates fullscreen state immediately without debounce delay.
    @discardableResult
    public func refreshNow() async -> Bool {
        let detected = await detector.isCurrentSpaceFullscreen()
        if isFullscreenActive != detected {
            isFullscreenActive = detected
        }
        return detected
    }

    private func registerObservers() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let workspaceNames: [NSNotification.Name] = [
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didActivateApplicationNotification
        ]

        for name in workspaceNames {
            let token = workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.scheduleDebouncedRefresh()
                }
            }
            resources.addWorkspaceToken(token)
        }

        let screenToken = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleDebouncedRefresh()
            }
        }
        resources.addDefaultToken(screenToken)
    }
}
