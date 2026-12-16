//
//  WindowTilingModels.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 15/12/26.
//

import Foundation
import CoreGraphics

/// Supported Rectangle/Raycast-style window tiling and multi-display arrangement layouts.
public nonisolated enum WindowTileLayout: String, Codable, Sendable, CaseIterable {
    case leftHalf = "left_half"
    case rightHalf = "right_half"
    case topHalf = "top_half"
    case bottomHalf = "bottom_half"
    case topLeft = "top_left"
    case topRight = "top_right"
    case bottomLeft = "bottom_left"
    case bottomRight = "bottom_right"
    case leftTwoThirds = "left_two_thirds"
    case rightOneThird = "right_one_third"
    case leftOneThird = "left_one_third"
    case rightTwoThirds = "right_two_thirds"
    case maximize = "maximize"
    case center = "center"
    case nextDisplay = "next_display"
    case previousDisplay = "previous_display"
    case restore = "restore"
}

/// Value-type descriptor of an `NSScreen` for pure, deterministic multi-monitor layout math and unit testing.
public nonisolated struct ScreenFrameDescriptor: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let displayIndex: Int
    public let frame: CGRect
    public let visibleFrame: CGRect

    public init(
        id: String,
        displayIndex: Int,
        frame: CGRect,
        visibleFrame: CGRect
    ) {
        self.id = id
        self.displayIndex = displayIndex
        self.frame = frame
        self.visibleFrame = visibleFrame
    }
}

/// Snapshot of a standard macOS application window discovered via the Accessibility API.
public nonisolated struct WindowSnapshot: Codable, Sendable, Equatable {
    public let appName: String
    public let bundleIdentifier: String?
    public let pid: Int32
    public let windowTitle: String
    public let axFrame: CGRect
    public let displayIndex: Int
    public let isMinimized: Bool
    public let isFullscreen: Bool

    public init(
        appName: String,
        bundleIdentifier: String?,
        pid: Int32,
        windowTitle: String,
        axFrame: CGRect,
        displayIndex: Int,
        isMinimized: Bool,
        isFullscreen: Bool
    ) {
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.pid = pid
        self.windowTitle = windowTitle
        self.axFrame = axFrame
        self.displayIndex = displayIndex
        self.isMinimized = isMinimized
        self.isFullscreen = isFullscreen
    }
}

/// Result returned after arranging or restoring a window.
public nonisolated struct WindowArrangeResult: Codable, Sendable, Equatable {
    public let appName: String
    public let windowTitle: String
    public let pid: Int32
    public let layout: WindowTileLayout
    public let displayIndex: Int
    public let previousAXFrame: CGRect
    public let appliedAXFrame: CGRect

    public init(
        appName: String,
        windowTitle: String,
        pid: Int32,
        layout: WindowTileLayout,
        displayIndex: Int,
        previousAXFrame: CGRect,
        appliedAXFrame: CGRect
    ) {
        self.appName = appName
        self.windowTitle = windowTitle
        self.pid = pid
        self.layout = layout
        self.displayIndex = displayIndex
        self.previousAXFrame = previousAXFrame
        self.appliedAXFrame = appliedAXFrame
    }
}

/// Protocol abstracting window discovery and tiling operations for isolated unit testing.
public nonisolated protocol WindowTilingProviding: Sendable {
    func isAccessibilityTrusted() -> Bool
    func listWindows(appName: String?) throws -> [WindowSnapshot]
    func arrangeWindow(appName: String?, layout: WindowTileLayout, gap: CGFloat) throws -> WindowArrangeResult
}

/// Pure, side-effect-free coordinate conversion and tiling geometry calculations.
public nonisolated enum WindowTilingGeometry {

    /// Computes the target AppKit `CGRect` (bottom-left global origin) strictly clamped inside `visibleFrame`.
    public static func targetAppKitRect(
        for layout: WindowTileLayout,
        visibleFrame: CGRect,
        currentWindowAppKitFrame: CGRect?,
        gap: CGFloat
    ) -> CGRect {
        let maxSafeGap = max(0, min(visibleFrame.width, visibleFrame.height) / 6.0)
        let g = min(max(0, gap), min(24.0, maxSafeGap))
        let inset = visibleFrame.insetBy(dx: g, dy: g)

        let leftW = floor((inset.width - g) / 2.0)
        let rightW = inset.width - g - leftW
        let rightX = inset.minX + leftW + g

        let bottomH = floor((inset.height - g) / 2.0)
        let topH = inset.height - g - bottomH
        let topY = inset.minY + bottomH + g

        let oneThirdW = floor((inset.width - g) / 3.0)
        let twoThirdsW = inset.width - g - oneThirdW

        switch layout {
        case .leftHalf:
            return CGRect(x: inset.minX, y: inset.minY, width: leftW, height: inset.height)
        case .rightHalf:
            return CGRect(x: rightX, y: inset.minY, width: rightW, height: inset.height)
        case .topHalf:
            return CGRect(x: inset.minX, y: topY, width: inset.width, height: topH)
        case .bottomHalf:
            return CGRect(x: inset.minX, y: inset.minY, width: inset.width, height: bottomH)
        case .topLeft:
            return CGRect(x: inset.minX, y: topY, width: leftW, height: topH)
        case .topRight:
            return CGRect(x: rightX, y: topY, width: rightW, height: topH)
        case .bottomLeft:
            return CGRect(x: inset.minX, y: inset.minY, width: leftW, height: bottomH)
        case .bottomRight:
            return CGRect(x: rightX, y: inset.minY, width: rightW, height: bottomH)
        case .leftTwoThirds:
            return CGRect(x: inset.minX, y: inset.minY, width: twoThirdsW, height: inset.height)
        case .rightOneThird:
            return CGRect(x: inset.minX + twoThirdsW + g, y: inset.minY, width: oneThirdW, height: inset.height)
        case .leftOneThird:
            return CGRect(x: inset.minX, y: inset.minY, width: oneThirdW, height: inset.height)
        case .rightTwoThirds:
            return CGRect(x: inset.minX + oneThirdW + g, y: inset.minY, width: twoThirdsW, height: inset.height)
        case .maximize:
            return inset
        case .center, .nextDisplay, .previousDisplay:
            let targetW: CGFloat
            let targetH: CGFloat
            if let current = currentWindowAppKitFrame, current.width > 40, current.height > 40 {
                targetW = min(floor(current.width), inset.width)
                targetH = min(floor(current.height), inset.height)
            } else {
                targetW = floor(inset.width * 0.7)
                targetH = floor(inset.height * 0.8)
            }
            let centeredX = inset.minX + floor((inset.width - targetW) / 2.0)
            let centeredY = inset.minY + floor((inset.height - targetH) / 2.0)
            return CGRect(x: centeredX, y: centeredY, width: targetW, height: targetH)
        case .restore:
            return currentWindowAppKitFrame ?? inset
        }
    }

    /// Converts an AppKit bottom-left coordinate rect into an Accessibility (`AXUIElement`) top-left coordinate rect.
    /// Always flips against `primaryScreenHeight` (`NSScreen.screens[0].frame.height`) for multi-monitor correctness.
    public static func convertAppKitToAXRect(_ appKitRect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: appKitRect.origin.x,
            y: primaryScreenHeight - (appKitRect.origin.y + appKitRect.height),
            width: appKitRect.width,
            height: appKitRect.height
        )
    }

    /// Converts an Accessibility (`AXUIElement`) top-left coordinate rect back into an AppKit bottom-left coordinate rect.
    public static func convertAXToAppKitRect(_ axRect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: axRect.origin.x,
            y: primaryScreenHeight - (axRect.origin.y + axRect.height),
            width: axRect.width,
            height: axRect.height
        )
    }

    /// Resolves which display contains `axRect` using maximum intersection area, falling back to midpoint/nearest center.
    public static func screenContaining(axRect: CGRect, screens: [ScreenFrameDescriptor]) -> ScreenFrameDescriptor? {
        guard let primary = screens.first else {
            return nil
        }
        let appKitRect = convertAXToAppKitRect(axRect, primaryScreenHeight: primary.frame.height)

        var bestIntersectionScreen: ScreenFrameDescriptor?
        var maxIntersectionArea: CGFloat = 0
        for screen in screens {
            let intersection = screen.frame.intersection(appKitRect)
            if !intersection.isNull && !intersection.isEmpty {
                let area = intersection.width * intersection.height
                if area > maxIntersectionArea {
                    maxIntersectionArea = area
                    bestIntersectionScreen = screen
                }
            }
        }
        if let bestIntersectionScreen {
            return bestIntersectionScreen
        }

        let center = CGPoint(x: appKitRect.midX, y: appKitRect.midY)
        if let containingCenter = screens.first(where: { $0.frame.contains(center) }) {
            return containingCenter
        }

        return screens.min { lhs, rhs in
            let d1 = hypot(lhs.frame.midX - center.x, lhs.frame.midY - center.y)
            let d2 = hypot(rhs.frame.midX - center.x, rhs.frame.midY - center.y)
            return d1 < d2
        } ?? primary
    }
}
