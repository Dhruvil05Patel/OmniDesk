//
//  WindowManagementConnector.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 15/12/26.
//

import Foundation
import ApplicationServices
import CoreGraphics

/// Native macOS Window Management & Accessibility Tiling Connector (`com.omnidesk.windows`).
public final class WindowManagementConnector: Connector, @unchecked Sendable {

    public static let connectorId = "com.omnidesk.windows"

    public let id: String = WindowManagementConnector.connectorId
    public let displayName: String = "Window Management & Tiling"
    public let connectorDescription: String = "List open application windows and arrange or tile windows across displays via macOS Accessibility."

    private let tiler: any WindowTilingProviding
    private let gapProvider: @Sendable () -> CGFloat
    private let permissionRequester: (@Sendable () -> Bool)?

    public init(
        tiler: any WindowTilingProviding = SystemWindowTiler(),
        gapProvider: @escaping @Sendable () -> CGFloat = { 8 },
        permissionRequester: (@Sendable () -> Bool)? = nil
    ) {
        self.tiler = tiler
        self.gapProvider = gapProvider
        self.permissionRequester = permissionRequester
    }

    public var tools: [ToolDefinition] {
        [
            ToolDefinition(
                name: "window_list_windows",
                description: "Lists visible standard application windows with titles, owning apps, display indices, and frames.",
                riskLevel: .safeReadOnly,
                parameters: ToolParameterSchema(
                    description: "Optional window filter",
                    properties: [
                        "app_name": ToolProperty(
                            type: "string",
                            description: "Optional application name filter; omit to list all visible windows."
                        )
                    ],
                    required: []
                )
            ),
            ToolDefinition(
                name: "window_arrange",
                description: "Tile/move window: halves, quarters, thirds, 'maximize', 'center', 'next_display', 'previous_display', or 'restore'.",
                riskLevel: .reversibleWrite,
                parameters: ToolParameterSchema(
                    description: "Window tiling arrangement parameters",
                    properties: [
                        "layout": ToolProperty(
                            type: "string",
                            description: "Layout: 'left_half', 'right_half', 'top_half', 'bottom_half', 'top_left', 'top_right', 'bottom_left', 'bottom_right', 'left_two_thirds', 'right_one_third', 'left_one_third', 'right_two_thirds', 'maximize', 'center', 'next_display', 'previous_display', or 'restore'."
                        ),
                        "app_name": ToolProperty(
                            type: "string",
                            description: "Optional target app name (e.g. 'Xcode', 'Safari'); omit for active window."
                        ),
                        "gap": ToolProperty(
                            type: "number",
                            description: "Optional outer and split gap in points (0 to 24); defaults to user setting."
                        )
                    ],
                    required: ["layout"]
                )
            )
        ]
    }

    // MARK: - Permissions

    public func checkPermissionState() async -> ConnectorPermissionStatus {
        tiler.isAccessibilityTrusted() ? .authorized : .denied
    }

    public func requestPermissions() async -> Bool {
        if let permissionRequester {
            return permissionRequester()
        }
        let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        return AXIsProcessTrustedWithOptions(options)
    }

    // MARK: - Tool Dispatcher

    public func execute(toolName: String, arguments: [String: Any]) async throws -> ToolResult {
        switch toolName {
        case "window_list_windows":
            return try await executeListWindows(arguments: arguments)
        case "window_arrange":
            return try await executeArrangeWindow(arguments: arguments)
        default:
            throw ConnectorError.targetNotFound(identifier: "Tool '\(toolName)' not found on \(displayName)")
        }
    }

    // MARK: - Tool Implementations

    private func executeListWindows(arguments: [String: Any]) async throws -> ToolResult {
        let rawApp = (arguments["app_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let filterApp = (rawApp?.isEmpty == false) ? rawApp : nil

        let tiler = self.tiler
        let windows = try await Task.detached(priority: .userInitiated) {
            try tiler.listWindows(appName: filterApp)
        }.value
        let windowDicts: [AnyCodableValue] = windows.map { win in
            var dict: [String: AnyCodableValue] = [
                "app_name": .string(win.appName),
                "pid": .int(Int(win.pid)),
                "window_title": .string(win.windowTitle),
                "display_index": .int(win.displayIndex),
                "is_minimized": .bool(win.isMinimized),
                "is_fullscreen": .bool(win.isFullscreen),
                "frame": Self.rectDictionary(win.axFrame)
            ]
            if let bundleId = win.bundleIdentifier {
                dict["bundle_identifier"] = .string(bundleId)
            }
            return .dictionary(dict)
        }

        let scopeText = filterApp.map { " for '\($0)'" } ?? ""
        return .success(
            data: [
                "count": .int(windows.count),
                "windows": .array(windowDicts)
            ],
            message: "Found \(windows.count) visible window(s)\(scopeText)."
        )
    }

    private func executeArrangeWindow(arguments: [String: Any]) async throws -> ToolResult {
        guard let rawLayout = arguments["layout"] as? String else {
            throw ConnectorError.invalidArguments(details: "layout is required for window_arrange.")
        }
        let normalizedLayout = rawLayout.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let layout = WindowTileLayout(rawValue: normalizedLayout) else {
            let validOptions = WindowTileLayout.allCases.map(\.rawValue).joined(separator: ", ")
            throw ConnectorError.invalidArguments(
                details: "Invalid layout '\(rawLayout)'. Valid layouts: \(validOptions)."
            )
        }

        let rawApp = (arguments["app_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedApp: String?
        if let rawApp, !rawApp.isEmpty {
            let lower = rawApp.lowercased()
            resolvedApp = (lower == "active" || lower == "frontmost" || lower == "current") ? nil : rawApp
        } else {
            resolvedApp = nil
        }

        let requestedGap = Self.parseDoubleArgument(arguments["gap"]).map { CGFloat($0) } ?? gapProvider()
        let clampedGap = min(max(requestedGap, 0), 24)

        let tiler = self.tiler
        let result = try await Task.detached(priority: .userInitiated) {
            try tiler.arrangeWindow(appName: resolvedApp, layout: layout, gap: clampedGap)
        }.value
        let data: [String: AnyCodableValue] = [
            "app_name": .string(result.appName),
            "window_title": .string(result.windowTitle),
            "pid": .int(Int(result.pid)),
            "layout": .string(result.layout.rawValue),
            "display_index": .int(result.displayIndex),
            "gap": .double(Double(clampedGap)),
            "previous_frame": Self.rectDictionary(result.previousAXFrame),
            "applied_frame": Self.rectDictionary(result.appliedAXFrame)
        ]

        return .success(
            data: data,
            message: "Arranged '\(result.appName)' (\(result.windowTitle)) to \(result.layout.rawValue) on display \(result.displayIndex + 1)."
        )
    }

    // MARK: - Formatting Helpers

    private nonisolated static func rectDictionary(_ rect: CGRect) -> AnyCodableValue {
        .dictionary([
            "x": .double(Double(rect.origin.x)),
            "y": .double(Double(rect.origin.y)),
            "width": .double(Double(rect.size.width)),
            "height": .double(Double(rect.size.height))
        ])
    }

    private nonisolated static func parseDoubleArgument(_ value: Any?) -> Double? {
        if let d = value as? Double {
            return d
        }
        if let i = value as? Int {
            return Double(i)
        }
        if let number = value as? NSNumber {
            return number.doubleValue
        }
        return nil
    }
}
