//
//  SystemControlConnector.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 15/12/26.
//

import Foundation
import AppKit
import ApplicationServices
import CoreFoundation
import CoreGraphics

/// Native macOS System Controls Connector (`com.omnidesk.system`).
/// Manages system status inspection, appearance switching, CoreAudio HAL volume/outputs,
/// HID brightness steps, and zero-trust gated lock/sleep/connectivity actions.
public final class SystemControlConnector: Connector, @unchecked Sendable {

    public static let connectorId = "com.omnidesk.system"

    public let id: String = SystemControlConnector.connectorId
    public let displayName: String = "macOS System Controls"
    public let connectorDescription: String = "Inspect system status, toggle Dark/Light mode, control audio output and volume, adjust brightness, and trigger gated power/connectivity actions."

    private let audioController: any SystemAudioControlling
    private let scriptRunner: any AppleScriptRunnerProtocol
    private let commandRunner: any SystemCommandRunning
    private let hidPoster: any HIDKeyPosting
    private let accessibilityChecker: @Sendable () -> Bool
    private let postEventChecker: @Sendable () -> Bool
    private let settingsURLOpener: @Sendable (URL) -> Bool
    private let isDarkModeProvider: @Sendable () -> Bool
    private let wifiStatusProvider: @Sendable () -> (enabled: Bool?, interfaceName: String?)
    private let bluetoothPowerProvider: @Sendable () -> Bool?
    private let frontmostAppProvider: @Sendable () async -> String?
    private let permissionRequester: (@Sendable () -> Bool)?

    public init(
        audioController: any SystemAudioControlling = SystemAudioHALManager(),
        scriptRunner: any AppleScriptRunnerProtocol = SystemAppleScriptRunner(),
        commandRunner: any SystemCommandRunning = SystemProcessCommandRunner(),
        hidPoster: any HIDKeyPosting = SystemHIDKeyPoster(),
        accessibilityChecker: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() },
        postEventChecker: @escaping @Sendable () -> Bool = { CGPreflightPostEventAccess() },
        settingsURLOpener: @escaping @Sendable (URL) -> Bool = { url in
            if Thread.isMainThread {
                return MainActor.assumeIsolated { NSWorkspace.shared.open(url) }
            }
            return DispatchQueue.main.sync {
                MainActor.assumeIsolated { NSWorkspace.shared.open(url) }
            }
        },
        isDarkModeProvider: @escaping @Sendable () -> Bool = { SystemControlConnector.readSystemDarkMode() },
        wifiStatusProvider: (@Sendable () -> (enabled: Bool?, interfaceName: String?))? = nil,
        bluetoothPowerProvider: (@Sendable () -> Bool?)? = nil,
        frontmostAppProvider: (@Sendable () async -> String?)? = nil,
        permissionRequester: (@Sendable () -> Bool)? = nil
    ) {
        self.audioController = audioController
        self.scriptRunner = scriptRunner
        self.commandRunner = commandRunner
        self.hidPoster = hidPoster
        self.accessibilityChecker = accessibilityChecker
        self.postEventChecker = postEventChecker
        self.settingsURLOpener = settingsURLOpener
        self.isDarkModeProvider = isDarkModeProvider
        self.wifiStatusProvider = wifiStatusProvider ?? {
            SystemControlConnector.readWiFiStatus(using: commandRunner)
        }
        self.bluetoothPowerProvider = bluetoothPowerProvider ?? {
            SystemControlConnector.readBluetoothPower(using: commandRunner)
        }
        self.frontmostAppProvider = frontmostAppProvider ?? {
            await MainActor.run {
                ActiveAppTracker.shared.lastExternalApp?.appName
                    ?? ActiveAppTracker.topVisibleExternalWindowSnapshot()?.appName
            }
        }
        self.permissionRequester = permissionRequester
    }

    public var tools: [ToolDefinition] {
        [
            ToolDefinition(
                name: "system_get_status",
                description: "Returns current macOS Dark/Light appearance, audio output, volume/mute, Wi-Fi, Bluetooth, and active external app.",
                riskLevel: .safeReadOnly,
                parameters: ToolParameterSchema(
                    description: "No parameters required",
                    properties: [:],
                    required: []
                )
            ),
            ToolDefinition(
                name: "system_set_appearance",
                description: "Switches macOS appearance between Dark Mode and Light Mode.",
                riskLevel: .reversibleWrite,
                parameters: ToolParameterSchema(
                    description: "Appearance mode configuration",
                    properties: [
                        "mode": ToolProperty(
                            type: "string",
                            description: "Target appearance mode: 'dark', 'light', or 'toggle'."
                        )
                    ],
                    required: ["mode"]
                )
            ),
            ToolDefinition(
                name: "system_audio_control",
                description: "Controls system audio output volume, mute state, or default output device via CoreAudio HAL.",
                riskLevel: .reversibleWrite,
                parameters: ToolParameterSchema(
                    description: "Audio control command",
                    properties: [
                        "action": ToolProperty(
                            type: "string",
                            description: "'status', 'set_volume', 'adjust_volume', 'mute', 'unmute', 'toggle_mute', 'list_outputs', or 'switch_output'."
                        ),
                        "volume_percent": ToolProperty(
                            type: "integer",
                            description: "Target volume percentage from 0 to 100 for 'set_volume'."
                        ),
                        "delta_percent": ToolProperty(
                            type: "integer",
                            description: "Relative volume change from -100 to 100 for 'adjust_volume'."
                        ),
                        "device_name": ToolProperty(
                            type: "string",
                            description: "Output device name or UID to match for 'switch_output'."
                        )
                    ],
                    required: ["action"]
                )
            ),
            ToolDefinition(
                name: "system_display_brightness",
                description: "Adjusts built-in display brightness up or down via macOS HID brightness key steps.",
                riskLevel: .reversibleWrite,
                parameters: ToolParameterSchema(
                    description: "Brightness adjustment parameters",
                    properties: [
                        "action": ToolProperty(
                            type: "string",
                            description: "Brightness direction: 'up' or 'down'."
                        ),
                        "steps": ToolProperty(
                            type: "integer",
                            description: "Step count from 1 to 16 (default 2)."
                        )
                    ],
                    required: ["action"]
                )
            ),
            ToolDefinition(
                name: "system_power_and_connectivity",
                description: "Executes gated power, screen lock, Wi-Fi radio, Focus shortcut, or System Settings connectivity actions.",
                riskLevel: .destructiveOrOutbound,
                parameters: ToolParameterSchema(
                    description: "Power and connectivity action",
                    properties: [
                        "action": ToolProperty(
                            type: "string",
                            description: "'lock_screen'|'sleep_display'|'sleep_mac'|'wifi_on'|'wifi_off'|'toggle_focus'|'open_bluetooth_settings'|'open_focus_settings'"
                        ),
                        "shortcut_name": ToolProperty(
                            type: "string",
                            description: "Optional Apple Shortcuts name for 'toggle_focus'."
                        )
                    ],
                    required: ["action"]
                )
            )
        ]
    }

    // MARK: - Permissions

    public func checkPermissionState() async -> ConnectorPermissionStatus {
        (accessibilityChecker() && postEventChecker()) ? .authorized : .denied
    }

    public func requestPermissions() async -> Bool {
        if let permissionRequester {
            return permissionRequester()
        }
        let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        let axGranted = AXIsProcessTrustedWithOptions(options)
        let postGranted = CGRequestPostEventAccess()
        return axGranted && postGranted
    }

    // MARK: - Tool Dispatcher

    public func execute(toolName: String, arguments: [String: Any]) async throws -> ToolResult {
        switch toolName {
        case "system_get_status":
            return await executeGetStatus()
        case "system_set_appearance":
            return try await executeSetAppearance(arguments: arguments)
        case "system_audio_control":
            return try await executeAudioControl(arguments: arguments)
        case "system_display_brightness":
            return try await executeDisplayBrightness(arguments: arguments)
        case "system_power_and_connectivity":
            return try await executePowerAndConnectivity(arguments: arguments)
        default:
            throw ConnectorError.targetNotFound(identifier: "Tool '\(toolName)' not found on \(displayName)")
        }
    }

    // MARK: - Tool Implementations

    private func executeGetStatus() async -> ToolResult {
        let isDarkMode = isDarkModeProvider()
        let audioCtrl = self.audioController
        let wifiProvider = self.wifiStatusProvider
        let btProvider = self.bluetoothPowerProvider

        let fetched: (audio: SystemAudioStatus?, outputDevices: [AudioDeviceSnapshot], wifiEnabled: Bool?, wifiInterface: String?, bt: Bool?) = await Task.detached(priority: .userInitiated) {
            let audio = audioCtrl.currentStatus()
            let outputDevices = audioCtrl.listOutputDevices()
            let wifi = wifiProvider()
            let bt = btProvider()
            return (audio, outputDevices, wifi.enabled, wifi.interfaceName, bt)
        }.value
        let audio = fetched.audio
        let outputDevices = fetched.outputDevices

        let frontmostApp = await frontmostAppProvider()
        let snapshot = SystemStatusSnapshot(
            isDarkMode: isDarkMode,
            audio: audio,
            wifiEnabled: fetched.wifiEnabled,
            wifiInterface: fetched.wifiInterface,
            bluetoothPowered: fetched.bt,
            frontmostExternalApp: frontmostApp
        )

        var data: [String: AnyCodableValue] = [
            "is_dark_mode": .bool(snapshot.isDarkMode),
            "appearance": .string(snapshot.isDarkMode ? "dark" : "light"),
            "output_devices": .array(outputDevices.map(Self.audioDeviceDictionary))
        ]

        if let audio = snapshot.audio {
            data["audio"] = Self.audioStatusDictionary(audio)
        } else {
            data["audio"] = .null
        }
        if let wifiEnabled = snapshot.wifiEnabled {
            data["wifi_enabled"] = .bool(wifiEnabled)
        } else {
            data["wifi_enabled"] = .null
        }
        if let wifiInterface = snapshot.wifiInterface {
            data["wifi_interface"] = .string(wifiInterface)
        }
        if let bt = snapshot.bluetoothPowered {
            data["bluetooth_powered"] = .bool(bt)
        } else {
            data["bluetooth_powered"] = .null
        }
        if let frontmost = snapshot.frontmostExternalApp {
            data["frontmost_external_app"] = .string(frontmost)
        }

        var summaryParts: [String] = ["Appearance: \(snapshot.isDarkMode ? "Dark" : "Light")"]
        if let audio = snapshot.audio {
            let volText = audio.volumePercent.map { "\($0)%" } ?? "unknown volume"
            let muteText = audio.isMuted == true ? ", muted" : ""
            summaryParts.append("Audio: \(audio.deviceName) (\(volText)\(muteText))")
        }
        if let wifiEnabled = snapshot.wifiEnabled {
            let ifaceSuffix = snapshot.wifiInterface.map { " (\($0))" } ?? ""
            summaryParts.append("Wi-Fi: \(wifiEnabled ? "On" : "Off")\(ifaceSuffix)")
        }
        if let bt = snapshot.bluetoothPowered {
            summaryParts.append("Bluetooth: \(bt ? "On" : "Off")")
        }

        return .success(data: data, message: summaryParts.joined(separator: ". ") + ".")
    }

    private func executeSetAppearance(arguments: [String: Any]) async throws -> ToolResult {
        guard let rawMode = arguments["mode"] as? String else {
            throw ConnectorError.invalidArguments(details: "mode is required for system_set_appearance ('dark', 'light', or 'toggle').")
        }
        let mode = rawMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let targetDark: Bool
        switch mode {
        case "dark":
            targetDark = true
        case "light":
            targetDark = false
        case "toggle":
            targetDark = !isDarkModeProvider()
        default:
            throw ConnectorError.invalidArguments(details: "Invalid appearance mode '\(rawMode)'. Expected 'dark', 'light', or 'toggle'.")
        }

        let script = """
        tell application "System Events"
            tell appearance preferences
                set dark mode to \(targetDark ? "true" : "false")
            end tell
        end tell
        """
        try await runAppleScript(
            script,
            permissionDeniedReason: "Automation permission for System Events is required to switch macOS appearance."
        )

        await MainActor.run {
            if ThemeManager.shared.currentTheme == .system {
                ThemeManager.shared.applyTheme()
            }
        }

        return .success(
            data: [
                "mode": .string(targetDark ? "dark" : "light"),
                "is_dark_mode": .bool(targetDark)
            ],
            message: "Switched macOS appearance to \(targetDark ? "Dark" : "Light") Mode."
        )
    }

    private func executeAudioControl(arguments: [String: Any]) async throws -> ToolResult {
        guard let rawAction = arguments["action"] as? String else {
            throw ConnectorError.invalidArguments(details: "action is required for system_audio_control.")
        }
        let action = rawAction.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let audioCtrl = self.audioController

        switch action {
        case "status":
            let status = await Task.detached(priority: .userInitiated) {
                audioCtrl.currentStatus()
            }.value
            guard let status else {
                throw ConnectorError.systemFailure(underlyingMessage: "No default audio output device available.")
            }
            let volText = status.volumePercent.map { "\($0)%" } ?? "unknown"
            let muteText = status.isMuted == true ? " (muted)" : ""
            return .success(
                data: ["audio": Self.audioStatusDictionary(status)],
                message: "Audio output '\(status.deviceName)' is at \(volText)\(muteText)."
            )

        case "set_volume":
            guard let requested = Self.parseIntArgument(arguments["volume_percent"]) else {
                throw ConnectorError.invalidArguments(details: "volume_percent is required for 'set_volume'.")
            }
            let clamped = max(0, min(100, requested))
            let updated = try await Task.detached(priority: .userInitiated) {
                try audioCtrl.setVolume(percent: clamped)
            }.value
            return .success(
                data: ["audio": Self.audioStatusDictionary(updated)],
                message: "Set volume on '\(updated.deviceName)' to \(updated.volumePercent ?? clamped)%."
            )

        case "adjust_volume":
            guard let delta = Self.parseIntArgument(arguments["delta_percent"]) else {
                throw ConnectorError.invalidArguments(details: "delta_percent is required for 'adjust_volume'.")
            }
            let clampedDelta = max(-100, min(100, delta))
            let updated = try await Task.detached(priority: .userInitiated) {
                try audioCtrl.adjustVolume(deltaPercent: clampedDelta)
            }.value
            return .success(
                data: ["audio": Self.audioStatusDictionary(updated)],
                message: "Adjusted volume on '\(updated.deviceName)' to \(updated.volumePercent ?? 0)%."
            )

        case "mute":
            let updated = try await Task.detached(priority: .userInitiated) {
                try audioCtrl.setMuted(true)
            }.value
            return .success(
                data: ["audio": Self.audioStatusDictionary(updated)],
                message: "Muted '\(updated.deviceName)'."
            )

        case "unmute":
            let updated = try await Task.detached(priority: .userInitiated) {
                try audioCtrl.setMuted(false)
            }.value
            return .success(
                data: ["audio": Self.audioStatusDictionary(updated)],
                message: "Unmuted '\(updated.deviceName)'."
            )

        case "toggle_mute":
            let result: (status: SystemAudioStatus, newMuted: Bool) = try await Task.detached(priority: .userInitiated) {
                let currentlyMuted = audioCtrl.currentStatus()?.isMuted ?? false
                let updated = try audioCtrl.setMuted(!currentlyMuted)
                return (updated, !currentlyMuted)
            }.value
            let stateText = (result.status.isMuted ?? result.newMuted) ? "Muted" : "Unmuted"
            return .success(
                data: ["audio": Self.audioStatusDictionary(result.status)],
                message: "\(stateText) '\(result.status.deviceName)'."
            )

        case "list_outputs":
            let devices = await Task.detached(priority: .userInitiated) {
                audioCtrl.listOutputDevices()
            }.value
            let deviceValues = devices.map(Self.audioDeviceDictionary)
            let summary = devices.isEmpty
                ? "No audio output devices found."
                : "Found \(devices.count) audio output device(s): \(devices.map(\.name).joined(separator: ", "))."
            return .success(
                data: [
                    "count": .int(devices.count),
                    "devices": .array(deviceValues)
                ],
                message: summary
            )

        case "switch_output":
            guard let query = arguments["device_name"] as? String,
                  !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ConnectorError.invalidArguments(details: "device_name is required for 'switch_output'.")
            }
            let switched = try await Task.detached(priority: .userInitiated) {
                try audioCtrl.setDefaultOutputDevice(matching: query)
            }.value
            return .success(
                data: ["device": Self.audioDeviceDictionary(switched)],
                message: "Switched default audio output to '\(switched.name)'."
            )

        default:
            throw ConnectorError.invalidArguments(
                details: "Invalid audio action '\(rawAction)'. Expected 'status', 'set_volume', 'adjust_volume', 'mute', 'unmute', 'toggle_mute', 'list_outputs', or 'switch_output'."
            )
        }
    }

    private func executeDisplayBrightness(arguments: [String: Any]) async throws -> ToolResult {
        guard let rawAction = arguments["action"] as? String else {
            throw ConnectorError.invalidArguments(details: "action is required for system_display_brightness ('up' or 'down').")
        }
        let action = rawAction.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard action == "up" || action == "down" else {
            throw ConnectorError.invalidArguments(details: "Invalid brightness action '\(rawAction)'. Expected 'up' or 'down'.")
        }

        let requestedSteps = Self.parseIntArgument(arguments["steps"]) ?? 2
        let clampedSteps = max(1, min(16, requestedSteps))

        guard postEventChecker() else {
            throw ConnectorError.permissionDenied(
                reason: "Accessibility / Input Monitoring (PostEvent) access is required to adjust display brightness. Enable OmniDesk in System Settings > Privacy & Security."
            )
        }

        let poster = self.hidPoster
        let isUp = (action == "up")
        let didPost = await Task.detached(priority: .userInitiated) {
            poster.postBrightnessStep(up: isUp, steps: clampedSteps)
        }.value

        guard didPost else {
            throw ConnectorError.systemFailure(underlyingMessage: "Failed to dispatch HID brightness key event.")
        }

        return .success(
            data: [
                "action": .string(action),
                "steps": .int(clampedSteps)
            ],
            message: "Adjusted display brightness \(action) by \(clampedSteps) step(s)."
        )
    }

    private func executePowerAndConnectivity(arguments: [String: Any]) async throws -> ToolResult {
        guard let rawAction = arguments["action"] as? String else {
            throw ConnectorError.invalidArguments(details: "action is required for system_power_and_connectivity.")
        }
        let action = rawAction.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        switch action {
        case "lock_screen":
            guard accessibilityChecker() else {
                throw ConnectorError.permissionDenied(
                    reason: "Accessibility permission is required to lock the screen via ⌃⌘Q. Enable OmniDesk in System Settings > Privacy & Security > Accessibility."
                )
            }
            let script = """
            tell application "System Events" to key code 12 using {control down, command down}
            """
            try await runAppleScript(
                script,
                permissionDeniedReason: "Automation permission for System Events is required to lock the screen."
            )
            return .success(
                data: ["action": .string("lock_screen")],
                message: "Locked the Mac screen."
            )

        case "sleep_display":
            let result = try await runCommand(executablePath: "/usr/bin/pmset", arguments: ["displaysleepnow"])
            guard result.exitCode == 0 else {
                throw ConnectorError.systemFailure(
                    underlyingMessage: "pmset displaysleepnow failed (exit \(result.exitCode)): \(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
                )
            }
            return .success(
                data: ["action": .string("sleep_display")],
                message: "Put display to sleep."
            )

        case "sleep_mac":
            let script = """
            tell application "System Events" to sleep
            """
            try await runAppleScript(
                script,
                permissionDeniedReason: "Automation permission for System Events is required to put Mac to sleep."
            )
            return .success(
                data: ["action": .string("sleep_mac")],
                message: "Put Mac to sleep."
            )

        case "wifi_on", "wifi_off":
            let enable = (action == "wifi_on")
            let portsResult = try await runCommand(
                executablePath: "/usr/sbin/networksetup",
                arguments: ["-listallhardwareports"]
            )
            guard portsResult.exitCode == 0,
                  let wifiInterface = Self.parseWiFiInterface(from: portsResult.stdout) else {
                throw ConnectorError.targetNotFound(identifier: "No Wi-Fi hardware port found via networksetup.")
            }

            let toggleResult = try await runCommand(
                executablePath: "/usr/sbin/networksetup",
                arguments: ["-setairportpower", wifiInterface, enable ? "on" : "off"]
            )
            guard toggleResult.exitCode == 0 else {
                throw ConnectorError.systemFailure(
                    underlyingMessage: "Failed to set Wi-Fi \(enable ? "on" : "off") on \(wifiInterface): \(toggleResult.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
                )
            }
            return .success(
                data: [
                    "action": .string(action),
                    "interface": .string(wifiInterface),
                    "wifi_enabled": .bool(enable)
                ],
                message: "Turned Wi-Fi \(enable ? "ON" : "OFF") on \(wifiInterface)."
            )

        case "toggle_focus":
            let preferredName = (arguments["shortcut_name"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let listResult = try? await runCommand(executablePath: "/usr/bin/shortcuts", arguments: ["list"])
            if let listResult, listResult.exitCode == 0,
               let matchedShortcut = Self.matchingFocusShortcut(
                   in: listResult.stdout,
                   preferredName: preferredName
               ) {
                let runResult = try await runCommand(
                    executablePath: "/usr/bin/shortcuts",
                    arguments: ["run", matchedShortcut]
                )
                guard runResult.exitCode == 0 else {
                    throw ConnectorError.systemFailure(
                        underlyingMessage: "Focus shortcut '\(matchedShortcut)' failed (exit \(runResult.exitCode)): \(runResult.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
                    )
                }
                return .success(
                    data: [
                        "action": .string("toggle_focus"),
                        "method": .string("shortcuts"),
                        "shortcut_name": .string(matchedShortcut)
                    ],
                    message: "Executed Focus shortcut '\(matchedShortcut)'."
                )
            }

            guard let focusURL = URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension"),
                  settingsURLOpener(focusURL) else {
                throw ConnectorError.systemFailure(underlyingMessage: "Failed to open macOS Focus Settings.")
            }
            return .success(
                data: [
                    "action": .string("toggle_focus"),
                    "method": .string("system_settings"),
                    "opened_settings": .bool(true)
                ],
                message: "No Focus shortcut matched; opened macOS Focus Settings."
            )

        case "open_bluetooth_settings":
            guard let bluetoothURL = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings"),
                  settingsURLOpener(bluetoothURL) else {
                throw ConnectorError.systemFailure(underlyingMessage: "Failed to open macOS Bluetooth Settings.")
            }
            return .success(
                data: [
                    "action": .string("open_bluetooth_settings"),
                    "opened_settings": .bool(true)
                ],
                message: "Opened macOS Bluetooth Settings."
            )

        case "open_focus_settings":
            guard let focusURL = URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension"),
                  settingsURLOpener(focusURL) else {
                throw ConnectorError.systemFailure(underlyingMessage: "Failed to open macOS Focus Settings.")
            }
            return .success(
                data: [
                    "action": .string("open_focus_settings"),
                    "opened_settings": .bool(true)
                ],
                message: "Opened macOS Focus Settings."
            )

        default:
            throw ConnectorError.invalidArguments(
                details: "Invalid power/connectivity action '\(rawAction)'."
            )
        }
    }

    // MARK: - Subprocess & Parsing Helpers (Unit Testable)

    private func runAppleScript(_ script: String, permissionDeniedReason: String) async throws {
        let runner = self.scriptRunner
        do {
            _ = try await Task.detached(priority: .userInitiated) {
                try runner.execute(script: script)
            }.value
        } catch ConnectorError.permissionDenied {
            throw ConnectorError.permissionDenied(reason: permissionDeniedReason)
        }
    }

    private func runCommand(
        executablePath: String,
        arguments: [String]
    ) async throws -> (exitCode: Int32, stdout: String, stderr: String) {
        let runner = self.commandRunner
        return try await Task.detached(priority: .userInitiated) {
            try runner.run(executablePath: executablePath, arguments: arguments)
        }.value
    }

    /// Reads the macOS system-wide dark mode setting directly from global CFPreferences.
    public nonisolated static func readSystemDarkMode() -> Bool {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        let raw = CFPreferencesCopyValue(
            "AppleInterfaceStyle" as CFString,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        ) as? String
        return raw?.caseInsensitiveCompare("dark") == .orderedSame
    }

    /// Queries Wi-Fi hardware interface and power status via `/usr/sbin/networksetup` without Location TCC prompts.
    public nonisolated static func readWiFiStatus(using commandRunner: any SystemCommandRunning) -> (enabled: Bool?, interfaceName: String?) {
        guard let portsResult = try? commandRunner.run(
            executablePath: "/usr/sbin/networksetup",
            arguments: ["-listallhardwareports"]
        ),
        portsResult.exitCode == 0,
        let iface = parseWiFiInterface(from: portsResult.stdout) else {
            return (nil, nil)
        }

        guard let powerResult = try? commandRunner.run(
            executablePath: "/usr/sbin/networksetup",
            arguments: ["-getairportpower", iface]
        ),
        powerResult.exitCode == 0 else {
            return (nil, iface)
        }

        let lower = powerResult.stdout.lowercased()
        if lower.contains(": on") {
            return (true, iface)
        } else if lower.contains(": off") {
            return (false, iface)
        }
        return (nil, iface)
    }

    /// Queries Bluetooth controller power state via `/usr/sbin/system_profiler SPBluetoothDataType -json` without triggering Bluetooth TCC crash.
    public nonisolated static func readBluetoothPower(using commandRunner: any SystemCommandRunning) -> Bool? {
        guard let result = try? commandRunner.run(
            executablePath: "/usr/sbin/system_profiler",
            arguments: ["SPBluetoothDataType", "-json"]
        ),
        result.exitCode == 0,
        let data = result.stdout.data(using: .utf8),
        let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let entries = root["SPBluetoothDataType"] as? [[String: Any]],
        let controllerProps = entries.first?["controller_properties"] as? [String: Any],
        let state = controllerProps["controller_state"] as? String else {
            return nil
        }

        switch state.lowercased() {
        case "attrib_on":
            return true
        case "attrib_off":
            return false
        default:
            return nil
        }
    }

    /// Parses the BSD device name (e.g., `en0`) for the `Wi-Fi` port from `networksetup -listallhardwareports` output.
    public nonisolated static func parseWiFiInterface(from hardwarePortsOutput: String) -> String? {
        let lines = hardwarePortsOutput.components(separatedBy: .newlines)
        var awaitingDeviceLine = false
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("Hardware Port:") {
                let portName = line.dropFirst("Hardware Port:".count)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                awaitingDeviceLine = (portName == "wi-fi" || portName == "airport")
            } else if awaitingDeviceLine && line.hasPrefix("Device:") {
                let device = line.dropFirst("Device:".count)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return device.isEmpty ? nil : device
            } else if line.isEmpty {
                awaitingDeviceLine = false
            }
        }
        return nil
    }

    /// Finds a matching Focus / Do Not Disturb shortcut from `/usr/bin/shortcuts list` output.
    public nonisolated static func matchingFocusShortcut(
        in shortcutsListOutput: String,
        preferredName: String?
    ) -> String? {
        let lines = shortcutsListOutput
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if let preferred = preferredName?.trimmingCharacters(in: .whitespacesAndNewlines), !preferred.isEmpty {
            if let exact = lines.first(where: { $0.localizedCaseInsensitiveCompare(preferred) == .orderedSame }) {
                return exact
            }
            if let prefix = lines.first(where: { $0.lowercased().hasPrefix(preferred.lowercased()) }) {
                return prefix
            }
            if let contains = lines.first(where: { $0.localizedCaseInsensitiveContains(preferred) }) {
                return contains
            }
            return nil
        }

        let defaultCandidates = ["toggle focus", "focus", "do not disturb", "dnd"]
        for candidate in defaultCandidates {
            if let exact = lines.first(where: { $0.localizedCaseInsensitiveCompare(candidate) == .orderedSame }) {
                return exact
            }
        }
        return lines.first { line in
            let lower = line.lowercased()
            return lower.contains("focus") || lower.contains("do not disturb") || lower.contains("dnd")
        }
    }

    // MARK: - Formatting Helpers

    private nonisolated static func audioDeviceDictionary(_ device: AudioDeviceSnapshot) -> AnyCodableValue {
        .dictionary([
            "device_id": .int(Int(device.deviceID)),
            "uid": .string(device.uid),
            "name": .string(device.name),
            "is_default_output": .bool(device.isDefaultOutput)
        ])
    }

    private nonisolated static func audioStatusDictionary(_ status: SystemAudioStatus) -> AnyCodableValue {
        var dict: [String: AnyCodableValue] = [
            "device_name": .string(status.deviceName),
            "device_uid": .string(status.deviceUID)
        ]
        dict["volume_percent"] = status.volumePercent.map(AnyCodableValue.int) ?? .null
        dict["is_muted"] = status.isMuted.map(AnyCodableValue.bool) ?? .null
        return .dictionary(dict)
    }

    private nonisolated static func parseIntArgument(_ value: Any?) -> Int? {
        if let intVal = value as? Int {
            return intVal
        }
        if let doubleVal = value as? Double {
            return Int(doubleVal.rounded())
        }
        if let number = value as? NSNumber {
            return number.intValue
        }
        return nil
    }
}
