//
//  SystemControlAndWindowTilingTests.swift
//  OmniDeskTests
//
//  Created by Dhruvil Patel on 16/12/26.
//

import Testing
import Foundation
import AppKit
import SwiftUI
import CoreGraphics
@testable import OmniDesk

// MARK: - Deterministic Mocks & Isolated Test Harnesses

private nonisolated extension NSLock {
    func withF5Lock<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}

private nonisolated final class MockF5AudioController: SystemAudioControlling, @unchecked Sendable {
    private let lock = NSLock()
    private var devices: [AudioDeviceSnapshot]
    private var volumePercentByUID: [String: Int]
    private var mutedByUID: [String: Bool]
    private var defaultUID: String
    private var _recordedCalls: [String] = []

    init(
        devices: [AudioDeviceSnapshot] = [
            AudioDeviceSnapshot(deviceID: 101, uid: "built-in-speakers", name: "MacBook Air Speakers", isDefaultOutput: true),
            AudioDeviceSnapshot(deviceID: 102, uid: "airpods-pro-uid", name: "Dhruvil's AirPods Pro", isDefaultOutput: false),
            AudioDeviceSnapshot(deviceID: 103, uid: "hdmi-display-uid", name: "Studio Display Audio", isDefaultOutput: false)
        ],
        initialVolume: Int = 50,
        initialMuted: Bool = false
    ) {
        self.devices = devices
        let primaryUID = devices.first(where: \.isDefaultOutput)?.uid ?? devices.first?.uid ?? "default"
        self.defaultUID = primaryUID
        var vols: [String: Int] = [:]
        var mutes: [String: Bool] = [:]
        for dev in devices {
            vols[dev.uid] = initialVolume
            mutes[dev.uid] = initialMuted
        }
        self.volumePercentByUID = vols
        self.mutedByUID = mutes
    }

    var recordedCalls: [String] {
        lock.withF5Lock { _recordedCalls }
    }

    func currentStatus() -> SystemAudioStatus? {
        lock.withF5Lock {
            guard let dev = devices.first(where: { $0.uid == defaultUID }) else { return nil }
            return SystemAudioStatus(
                deviceName: dev.name,
                deviceUID: dev.uid,
                volumePercent: volumePercentByUID[dev.uid],
                isMuted: mutedByUID[dev.uid]
            )
        }
    }

    func listOutputDevices() -> [AudioDeviceSnapshot] {
        lock.withF5Lock {
            _recordedCalls.append("list_outputs")
            return devices.map {
                AudioDeviceSnapshot(deviceID: $0.deviceID, uid: $0.uid, name: $0.name, isDefaultOutput: $0.uid == defaultUID)
            }
        }
    }

    func setVolume(percent: Int) throws -> SystemAudioStatus {
        try lock.withF5Lock {
            guard let dev = devices.first(where: { $0.uid == defaultUID }) else {
                throw ConnectorError.systemFailure(underlyingMessage: "No default output device.")
            }
            let clamped = min(max(percent, 0), 100)
            volumePercentByUID[dev.uid] = clamped
            _recordedCalls.append("set_volume:\(clamped)")
            return SystemAudioStatus(
                deviceName: dev.name,
                deviceUID: dev.uid,
                volumePercent: clamped,
                isMuted: mutedByUID[dev.uid]
            )
        }
    }

    func adjustVolume(deltaPercent: Int) throws -> SystemAudioStatus {
        try lock.withF5Lock {
            guard let dev = devices.first(where: { $0.uid == defaultUID }) else {
                throw ConnectorError.systemFailure(underlyingMessage: "No default output device.")
            }
            let current = volumePercentByUID[dev.uid] ?? 50
            let next = min(max(current + deltaPercent, 0), 100)
            volumePercentByUID[dev.uid] = next
            _recordedCalls.append("adjust_volume:\(deltaPercent)->\(next)")
            return SystemAudioStatus(
                deviceName: dev.name,
                deviceUID: dev.uid,
                volumePercent: next,
                isMuted: mutedByUID[dev.uid]
            )
        }
    }

    func setMuted(_ muted: Bool) throws -> SystemAudioStatus {
        try lock.withF5Lock {
            guard let dev = devices.first(where: { $0.uid == defaultUID }) else {
                throw ConnectorError.systemFailure(underlyingMessage: "No default output device.")
            }
            mutedByUID[dev.uid] = muted
            _recordedCalls.append("set_muted:\(muted)")
            return SystemAudioStatus(
                deviceName: dev.name,
                deviceUID: dev.uid,
                volumePercent: volumePercentByUID[dev.uid],
                isMuted: muted
            )
        }
    }

    func setDefaultOutputDevice(matching query: String) throws -> AudioDeviceSnapshot {
        try lock.withF5Lock {
            _recordedCalls.append("switch_output:\(query)")
            guard let matched = try SystemAudioHALManager.matchOutputDevice(matching: query, in: devices) else {
                throw ConnectorError.targetNotFound(identifier: "No audio output device matching '\(query)' found.")
            }
            defaultUID = matched.uid
            return AudioDeviceSnapshot(deviceID: matched.deviceID, uid: matched.uid, name: matched.name, isDefaultOutput: true)
        }
    }
}

private nonisolated final class MockF5CommandRunner: SystemCommandRunning, @unchecked Sendable {
    struct RecordedInvocation: Sendable, Equatable {
        let executablePath: String
        let arguments: [String]
    }

    private let lock = NSLock()
    private var _invocations: [RecordedInvocation] = []
    private let responder: @Sendable (String, [String]) throws -> (exitCode: Int32, stdout: String, stderr: String)

    init(
        responder: @escaping @Sendable (String, [String]) throws -> (exitCode: Int32, stdout: String, stderr: String) = { path, args in
            if path == "/usr/sbin/networksetup" && args == ["-listallhardwareports"] {
                return (
                    0,
                    """
                    Hardware Port: Wi-Fi
                    Device: en0
                    Ethernet Address: a4:83:e7:00:11:22
                    """,
                    ""
                )
            }
            if path == "/usr/sbin/networksetup" && args == ["-getairportpower", "en0"] {
                return (0, "Wi-Fi Power (en0): On\n", "")
            }
            if path == "/usr/sbin/networksetup" && args.first == "-setairportpower" {
                return (0, "", "")
            }
            if path == "/usr/sbin/system_profiler" {
                let json = #"{"SPBluetoothDataType":[{"controller_properties":{"controller_state":"attrib_on"}}]}"#
                return (0, json, "")
            }
            if path == "/usr/bin/pmset" && args == ["displaysleepnow"] {
                return (0, "", "")
            }
            if path == "/usr/bin/shortcuts" && args == ["list"] {
                return (0, "Morning Routine\nToggle Focus\nQuick Export\n", "")
            }
            if path == "/usr/bin/shortcuts" && args.first == "run" {
                return (0, "", "")
            }
            return (0, "", "")
        }
    ) {
        self.responder = responder
    }

    var invocations: [RecordedInvocation] {
        lock.withF5Lock { _invocations }
    }

    func run(executablePath: String, arguments: [String]) throws -> (exitCode: Int32, stdout: String, stderr: String) {
        lock.withF5Lock {
            _invocations.append(RecordedInvocation(executablePath: executablePath, arguments: arguments))
        }
        return try responder(executablePath, arguments)
    }
}

private nonisolated final class MockF5AppleScriptRunner: AppleScriptRunnerProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var _scripts: [String] = []
    var errorToThrow: Error?

    init(errorToThrow: Error? = nil) {
        self.errorToThrow = errorToThrow
    }

    var scripts: [String] {
        lock.withF5Lock { _scripts }
    }

    func execute(script: String) throws -> String {
        let error: Error? = lock.withF5Lock {
            _scripts.append(script)
            return errorToThrow
        }
        if let error {
            throw error
        }
        return ""
    }
}

private nonisolated final class MockF5HIDKeyPoster: HIDKeyPosting, @unchecked Sendable {
    struct BrightnessPost: Sendable, Equatable {
        let up: Bool
        let steps: Int
    }

    private let lock = NSLock()
    private var _posts: [BrightnessPost] = []
    private var _returnValue: Bool

    init(returnValue: Bool = true) {
        self._returnValue = returnValue
    }

    var posts: [BrightnessPost] {
        lock.withF5Lock { _posts }
    }

    func setReturnValue(_ value: Bool) {
        lock.withF5Lock { _returnValue = value }
    }

    func postBrightnessStep(up: Bool, steps: Int) -> Bool {
        lock.withF5Lock {
            _posts.append(BrightnessPost(up: up, steps: steps))
            return _returnValue
        }
    }
}

private nonisolated final class MockF5URLRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _openedURLs: [URL] = []
    private var _shouldSucceed: Bool

    init(shouldSucceed: Bool = true) {
        self._shouldSucceed = shouldSucceed
    }

    var openedURLs: [URL] {
        lock.withF5Lock { _openedURLs }
    }

    func open(_ url: URL) -> Bool {
        lock.withF5Lock {
            _openedURLs.append(url)
            return _shouldSucceed
        }
    }
}

private nonisolated final class MockF5WindowTiler: WindowTilingProviding, @unchecked Sendable {
    struct ArrangeCall: Sendable, Equatable {
        let appName: String?
        let layout: WindowTileLayout
        let gap: CGFloat
    }

    private let lock = NSLock()
    private var _trusted: Bool
    private var _snapshots: [WindowSnapshot]
    private var _listQueries: [String?] = []
    private var _arrangeCalls: [ArrangeCall] = []

    init(
        trusted: Bool = true,
        snapshots: [WindowSnapshot] = [
            WindowSnapshot(
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                pid: 4120,
                windowTitle: "OmniDesk — Workspace",
                axFrame: CGRect(x: 40, y: 40, width: 1200, height: 800),
                displayIndex: 0,
                isMinimized: false,
                isFullscreen: false
            )
        ]
    ) {
        self._trusted = trusted
        self._snapshots = snapshots
    }

    var listQueries: [String?] {
        lock.withF5Lock { _listQueries }
    }

    var arrangeCalls: [ArrangeCall] {
        lock.withF5Lock { _arrangeCalls }
    }

    func isAccessibilityTrusted() -> Bool {
        lock.withF5Lock { _trusted }
    }

    func listWindows(appName: String?) throws -> [WindowSnapshot] {
        try lock.withF5Lock {
            guard _trusted else {
                throw ConnectorError.permissionDenied(reason: "Accessibility permission denied in mock tiler.")
            }
            _listQueries.append(appName)
            if let appName, !appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return _snapshots.filter { $0.appName.localizedCaseInsensitiveContains(appName) }
            }
            return _snapshots
        }
    }

    func arrangeWindow(appName: String?, layout: WindowTileLayout, gap: CGFloat) throws -> WindowArrangeResult {
        try lock.withF5Lock {
            guard _trusted else {
                throw ConnectorError.permissionDenied(reason: "Accessibility permission denied in mock tiler.")
            }
            _arrangeCalls.append(ArrangeCall(appName: appName, layout: layout, gap: gap))
            let target = _snapshots.first ?? WindowSnapshot(
                appName: appName ?? "ActiveApp",
                bundleIdentifier: nil,
                pid: 999,
                windowTitle: "Main",
                axFrame: CGRect(x: 0, y: 25, width: 1440, height: 875),
                displayIndex: 0,
                isMinimized: false,
                isFullscreen: false
            )
            let applied = WindowTilingGeometry.convertAppKitToAXRect(
                WindowTilingGeometry.targetAppKitRect(
                    for: layout,
                    visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875),
                    currentWindowAppKitFrame: CGRect(x: 40, y: 60, width: 1200, height: 800),
                    gap: gap
                ),
                primaryScreenHeight: 900
            )
            return WindowArrangeResult(
                appName: target.appName,
                windowTitle: target.windowTitle,
                pid: target.pid,
                layout: layout,
                displayIndex: 0,
                previousAXFrame: target.axFrame,
                appliedAXFrame: applied
            )
        }
    }
}

@MainActor
private struct F5IsolatedHarness {
    let gate: SafetyPolicyGate
    let logger: AuditLogger
    let handler: ActionHandler
    let logFileURL: URL
    private let previousAuditData: Data?

    init(
        gate: SafetyPolicyGate,
        logger: AuditLogger,
        handler: ActionHandler,
        logFileURL: URL,
        previousAuditData: Data?
    ) {
        self.gate = gate
        self.logger = logger
        self.handler = handler
        self.logFileURL = logFileURL
        self.previousAuditData = previousAuditData
    }

    func cleanup() {
        gate.abortAllPendingRequests()
        try? FileManager.default.removeItem(at: logFileURL)
        if let previousAuditData {
            UserDefaults.standard.set(previousAuditData, forKey: "OmniDeskAuditLogs")
        } else {
            UserDefaults.standard.removeObject(forKey: "OmniDeskAuditLogs")
        }
    }
}

@MainActor
private func makeF5IsolatedHarness(autoApproveSystemAndWindowControls: Bool = true) -> F5IsolatedHarness {
    let previousAuditData = UserDefaults.standard.data(forKey: "OmniDeskAuditLogs")
    let logURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("omnidesk_f5_audit_\(UUID().uuidString).jsonl")
    let gate = SafetyPolicyGate(
        autoApproveCursorDictation: true,
        autoApproveLiveActivityTools: true,
        autoApproveSystemAndWindowControls: autoApproveSystemAndWindowControls
    )
    let logger = AuditLogger(customLogURL: logURL)
    let handler = ActionHandler(policyGate: gate, auditLogger: logger)
    return F5IsolatedHarness(
        gate: gate,
        logger: logger,
        handler: handler,
        logFileURL: logURL,
        previousAuditData: previousAuditData
    )
}

@MainActor
private func waitForF5Condition(
    timeoutNanoseconds: UInt64 = 2_000_000_000,
    condition: @MainActor () -> Bool
) async -> Bool {
    let step: UInt64 = 10_000_000
    let maxAttempts = max(1, Int(timeoutNanoseconds / step))
    for _ in 0..<maxAttempts {
        if condition() {
            return true
        }
        try? await Task.sleep(nanoseconds: step)
    }
    return condition()
}

// MARK: - F5 System Controls & Window Tiling Test Suite

@Suite(.serialized)
struct SystemControlAndWindowTilingTests {

    // MARK: 1. WindowTilingGeometry All 17 Layouts & Gap Invariants

    @Test func testWindowTilingGeometryAll17LayoutsWithZeroAnd8ptGaps() {
        #expect(WindowTileLayout.allCases.count == 17)

        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let currentFrame = CGRect(x: 120, y: 80, width: 900, height: 640)

        for gap in [CGFloat(0), CGFloat(8)] {
            let inset = visible.insetBy(dx: gap, dy: gap)

            // Every layout remains strictly inside `inset` and positive-sized
            for layout in WindowTileLayout.allCases {
                let rect = WindowTilingGeometry.targetAppKitRect(
                    for: layout,
                    visibleFrame: visible,
                    currentWindowAppKitFrame: currentFrame,
                    gap: gap
                )
                #expect(rect.width > 0)
                #expect(rect.height > 0)
                if layout != .restore {
                    #expect(rect.minX >= inset.minX - 0.01)
                    #expect(rect.maxX <= inset.maxX + 0.01)
                    #expect(rect.minY >= inset.minY - 0.01)
                    #expect(rect.maxY <= inset.maxY + 0.01)
                } else {
                    #expect(rect == currentFrame)
                }
            }

            // Left + Right half exact split & gap separation
            let leftHalf = WindowTilingGeometry.targetAppKitRect(for: .leftHalf, visibleFrame: visible, currentWindowAppKitFrame: nil, gap: gap)
            let rightHalf = WindowTilingGeometry.targetAppKitRect(for: .rightHalf, visibleFrame: visible, currentWindowAppKitFrame: nil, gap: gap)
            #expect(leftHalf.minX == inset.minX)
            #expect(rightHalf.maxX == inset.maxX)
            #expect(abs((rightHalf.minX - leftHalf.maxX) - gap) < 0.01)
            #expect(leftHalf.width + rightHalf.width + gap == inset.width)
            #expect(leftHalf.height == inset.height)

            // Top + Bottom half (AppKit bottom-left Y: topHalf is above bottomHalf)
            let topHalf = WindowTilingGeometry.targetAppKitRect(for: .topHalf, visibleFrame: visible, currentWindowAppKitFrame: nil, gap: gap)
            let bottomHalf = WindowTilingGeometry.targetAppKitRect(for: .bottomHalf, visibleFrame: visible, currentWindowAppKitFrame: nil, gap: gap)
            #expect(bottomHalf.minY == inset.minY)
            #expect(topHalf.maxY == inset.maxY)
            #expect(abs((topHalf.minY - bottomHalf.maxY) - gap) < 0.01)
            #expect(topHalf.height + bottomHalf.height + gap == inset.height)

            // Quadrants 2x2 non-overlapping coverage
            let tl = WindowTilingGeometry.targetAppKitRect(for: .topLeft, visibleFrame: visible, currentWindowAppKitFrame: nil, gap: gap)
            let tr = WindowTilingGeometry.targetAppKitRect(for: .topRight, visibleFrame: visible, currentWindowAppKitFrame: nil, gap: gap)
            let bl = WindowTilingGeometry.targetAppKitRect(for: .bottomLeft, visibleFrame: visible, currentWindowAppKitFrame: nil, gap: gap)
            let br = WindowTilingGeometry.targetAppKitRect(for: .bottomRight, visibleFrame: visible, currentWindowAppKitFrame: nil, gap: gap)
            #expect(tl.intersection(tr).isEmpty)
            #expect(tl.intersection(bl).isEmpty)
            #expect(tr.intersection(br).isEmpty)
            #expect(bl.intersection(br).isEmpty)

            // Thirds combinations
            let oneThirdLeft = WindowTilingGeometry.targetAppKitRect(for: .leftOneThird, visibleFrame: visible, currentWindowAppKitFrame: nil, gap: gap)
            let twoThirdsRight = WindowTilingGeometry.targetAppKitRect(for: .rightTwoThirds, visibleFrame: visible, currentWindowAppKitFrame: nil, gap: gap)
            #expect(oneThirdLeft.width + twoThirdsRight.width + gap == inset.width)
            #expect(abs((twoThirdsRight.minX - oneThirdLeft.maxX) - gap) < 0.01)

            let twoThirdsLeft = WindowTilingGeometry.targetAppKitRect(for: .leftTwoThirds, visibleFrame: visible, currentWindowAppKitFrame: nil, gap: gap)
            let oneThirdRight = WindowTilingGeometry.targetAppKitRect(for: .rightOneThird, visibleFrame: visible, currentWindowAppKitFrame: nil, gap: gap)
            #expect(twoThirdsLeft.width + oneThirdRight.width + gap == inset.width)
            #expect(abs((oneThirdRight.minX - twoThirdsLeft.maxX) - gap) < 0.01)

            // Maximize
            let maximized = WindowTilingGeometry.targetAppKitRect(for: .maximize, visibleFrame: visible, currentWindowAppKitFrame: nil, gap: gap)
            #expect(maximized == inset)

            // Center / Display moves preserve fitting current frame & default cleanly when nil
            let centeredWithCurrent = WindowTilingGeometry.targetAppKitRect(for: .center, visibleFrame: visible, currentWindowAppKitFrame: currentFrame, gap: gap)
            #expect(centeredWithCurrent.width == 900)
            #expect(centeredWithCurrent.height == 640)
            #expect(abs(centeredWithCurrent.midX - inset.midX) <= 1.0)
            #expect(abs(centeredWithCurrent.midY - inset.midY) <= 1.0)

            let nextDispDefault = WindowTilingGeometry.targetAppKitRect(for: .nextDisplay, visibleFrame: visible, currentWindowAppKitFrame: nil, gap: gap)
            let prevDispDefault = WindowTilingGeometry.targetAppKitRect(for: .previousDisplay, visibleFrame: visible, currentWindowAppKitFrame: CGRect(x: 0, y: 0, width: 20, height: 20), gap: gap)
            #expect(nextDispDefault.width == floor(inset.width * 0.7))
            #expect(nextDispDefault.height == floor(inset.height * 0.8))
            #expect(prevDispDefault == nextDispDefault)
        }

        // Gap clamping edge cases: negative clamps to 0, extreme clamps safely
        let negGapMax = WindowTilingGeometry.targetAppKitRect(for: .maximize, visibleFrame: visible, currentWindowAppKitFrame: nil, gap: -15)
        #expect(negGapMax == visible)
        let hugeGapSmallScreen = WindowTilingGeometry.targetAppKitRect(
            for: .leftHalf,
            visibleFrame: CGRect(x: 0, y: 0, width: 120, height: 120),
            currentWindowAppKitFrame: nil,
            gap: 80
        )
        #expect(hugeGapSmallScreen.width > 0)
        #expect(hugeGapSmallScreen.height > 0)
    }

    // MARK: 2. Asymmetric Multi-Monitor Coordinate Conversions & Screen Matching

    @Test func testMultiMonitorCoordinateConversionsAndScreenContaining() {
        let primary = ScreenFrameDescriptor(
            id: "display-0",
            displayIndex: 0,
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875)
        )
        let external = ScreenFrameDescriptor(
            id: "display-1",
            displayIndex: 1,
            frame: CGRect(x: 1440, y: -270, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 1440, y: -270, width: 2560, height: 1415)
        )
        let screens = [primary, external]
        let primaryHeight = primary.frame.height

        // Top-left region on primary display
        let primaryAppKit = CGRect(x: 0, y: 475, width: 720, height: 400)
        let primaryAX = WindowTilingGeometry.convertAppKitToAXRect(primaryAppKit, primaryScreenHeight: primaryHeight)
        #expect(primaryAX == CGRect(x: 0, y: 25, width: 720, height: 400))
        #expect(WindowTilingGeometry.convertAXToAppKitRect(primaryAX, primaryScreenHeight: primaryHeight) == primaryAppKit)
        #expect(WindowTilingGeometry.screenContaining(axRect: primaryAX, screens: screens)?.id == "display-0")

        // Region on asymmetric taller external monitor reaching into negative AppKit Y
        let externalAppKit = CGRect(x: 1500, y: -200, width: 1000, height: 900)
        let externalAX = WindowTilingGeometry.convertAppKitToAXRect(externalAppKit, primaryScreenHeight: primaryHeight)
        // primaryHeight (900) - (-200 + 900) = 200
        #expect(externalAX == CGRect(x: 1500, y: 200, width: 1000, height: 900))
        #expect(WindowTilingGeometry.convertAXToAppKitRect(externalAX, primaryScreenHeight: primaryHeight) == externalAppKit)
        #expect(WindowTilingGeometry.screenContaining(axRect: externalAX, screens: screens)?.id == "display-1")

        // Straddling boundary: 75% on external (display 1) wins over 25% on primary (display 0)
        let straddleAppKit = CGRect(x: 1240, y: 100, width: 800, height: 500)
        let straddleAX = WindowTilingGeometry.convertAppKitToAXRect(straddleAppKit, primaryScreenHeight: primaryHeight)
        #expect(WindowTilingGeometry.screenContaining(axRect: straddleAX, screens: screens)?.displayIndex == 1)

        // Offscreen fallback picks nearest screen rather than nil
        let farOffscreenAX = CGRect(x: 5000, y: 300, width: 300, height: 200)
        #expect(WindowTilingGeometry.screenContaining(axRect: farOffscreenAX, screens: screens)?.displayIndex == 1)
        #expect(WindowTilingGeometry.screenContaining(axRect: farOffscreenAX, screens: []) == nil)
    }

    // MARK: 3. SystemWindowTiler Undo Key Helpers & Permission / Empty-App Guards

    @Test func testSystemWindowTilerUndoKeyHelpersAndPermissionGuards() async throws {
        #expect(SystemWindowTiler.undoKey(pid: 421, title: "Inbox — Mail") == "421|Inbox — Mail")
        #expect(SystemWindowTiler.undoPIDFallbackKey(pid: 421) == "pid:421")

        let untrustedTiler = SystemWindowTiler(
            accessibilityChecker: { false },
            screensProvider: { [] },
            externalAppProvider: { nil },
            voiceOverEnabledProvider: { false }
        )

        #expect(throws: ConnectorError.self) {
            _ = try untrustedTiler.listWindows(appName: nil)
        }
        #expect(throws: ConnectorError.self) {
            _ = try untrustedTiler.arrangeWindow(appName: nil, layout: .leftHalf, gap: 8)
        }

        // Trusted tiler with no external active app throws targetNotFound cleanly for "active"
        let emptyAppTiler = SystemWindowTiler(
            accessibilityChecker: { true },
            screensProvider: { [] },
            externalAppProvider: { nil },
            voiceOverEnabledProvider: { false }
        )
        #expect(throws: ConnectorError.self) {
            _ = try emptyAppTiler.arrangeWindow(appName: "active", layout: .leftHalf, gap: 8)
        }
    }

    // MARK: 4. WindowManagementConnector Execution, Gap Clamping & Error Paths

    @MainActor
    @Test func testWindowManagementConnectorExecutionAndValidation() async throws {
        let mockTiler = MockF5WindowTiler()
        let connector = WindowManagementConnector(tiler: mockTiler, gapProvider: { 12 })

        #expect(connector.id == "com.omnidesk.windows")
        #expect(connector.tools.map(\.name) == ["window_list_windows", "window_arrange"])

        // 4a. window_list_windows
        let listResult = try await connector.execute(toolName: "window_list_windows", arguments: ["app_name": "Xcode"])
        #expect(listResult.success == true)
        #expect(listResult.data?["count"] == .int(1))
        #expect(mockTiler.listQueries == ["Xcode"])

        // 4b. window_arrange normalizes "active" -> nil with default gapProvider (12pt), and preserves explicit appName
        let arrangeDefault = try await connector.execute(
            toolName: "window_arrange",
            arguments: ["layout": "left_half", "app_name": "active"]
        )
        #expect(arrangeDefault.success == true)
        #expect(arrangeDefault.data?["layout"] == .string("left_half"))
        #expect(mockTiler.arrangeCalls.last == MockF5WindowTiler.ArrangeCall(appName: nil, layout: .leftHalf, gap: 12))

        _ = try await connector.execute(
            toolName: "window_arrange",
            arguments: ["layout": "center", "app_name": "Xcode"]
        )
        #expect(mockTiler.arrangeCalls.last == MockF5WindowTiler.ArrangeCall(appName: "Xcode", layout: .center, gap: 12))

        // 4c. Explicit gap clamping (0...24)
        _ = try await connector.execute(toolName: "window_arrange", arguments: ["layout": "right_half", "gap": -5])
        #expect(mockTiler.arrangeCalls.last?.gap == 0)

        _ = try await connector.execute(toolName: "window_arrange", arguments: ["layout": "maximize", "gap": 99])
        #expect(mockTiler.arrangeCalls.last?.gap == 24)

        // 4d. Validation & missing tool / permission denial
        do {
            _ = try await connector.execute(toolName: "window_arrange", arguments: ["layout": "diagonal_split"])
            Issue.record("Expected invalidArguments for unknown layout")
        } catch let error as ConnectorError {
            if case .invalidArguments = error { } else { Issue.record("Unexpected error: \(error)") }
        }

        do {
            _ = try await connector.execute(toolName: "window_arrange", arguments: [:])
            Issue.record("Expected invalidArguments when layout is missing")
        } catch let error as ConnectorError {
            if case .invalidArguments = error { } else { Issue.record("Unexpected error: \(error)") }
        }

        let deniedConnector = WindowManagementConnector(tiler: MockF5WindowTiler(trusted: false))
        do {
            _ = try await deniedConnector.execute(toolName: "window_arrange", arguments: ["layout": "center"])
            Issue.record("Expected permissionDenied when Accessibility is untrusted")
        } catch let error as ConnectorError {
            if case .permissionDenied = error { } else { Issue.record("Unexpected error: \(error)") }
        }
    }

    // MARK: 5. CoreAudio HAL Device Matching & Audio Control Connector

    @MainActor
    @Test func testSystemAudioHALDeviceMatchingAndAudioControlConnector() async throws {
        let devices = [
            AudioDeviceSnapshot(deviceID: 1, uid: "mac-spk", name: "MacBook Air Speakers", isDefaultOutput: true),
            AudioDeviceSnapshot(deviceID: 2, uid: "airpods-uid", name: "Dhruvil's AirPods Pro", isDefaultOutput: false),
            AudioDeviceSnapshot(deviceID: 3, uid: "caldigit-dock", name: "CalDigit TS4 Audio", isDefaultOutput: false)
        ]

        #expect(try SystemAudioHALManager.matchOutputDevice(matching: "macbook air speakers", in: devices)?.deviceID == 1)
        #expect(try SystemAudioHALManager.matchOutputDevice(matching: "airpods-uid", in: devices)?.deviceID == 2)
        #expect(try SystemAudioHALManager.matchOutputDevice(matching: "caldigit", in: devices)?.deviceID == 3)
        #expect(try SystemAudioHALManager.matchOutputDevice(matching: "AirPods", in: devices)?.deviceID == 2)
        #expect(try SystemAudioHALManager.matchOutputDevice(matching: "Nonexistent", in: devices) == nil)
        #expect(throws: ConnectorError.self) {
            _ = try SystemAudioHALManager.matchOutputDevice(matching: "   ", in: devices)
        }

        let mockAudio = MockF5AudioController(devices: devices, initialVolume: 40, initialMuted: false)
        let mockCmd = MockF5CommandRunner()
        let connector = SystemControlConnector(
            audioController: mockAudio,
            commandRunner: mockCmd,
            isDarkModeProvider: { true },
            wifiStatusProvider: { SystemControlConnector.readWiFiStatus(using: mockCmd) },
            bluetoothPowerProvider: { SystemControlConnector.readBluetoothPower(using: mockCmd) },
            frontmostAppProvider: { "Xcode" }
        )

        // system_get_status
        let statusResult = try await connector.execute(toolName: "system_get_status", arguments: [:])
        #expect(statusResult.success == true)
        #expect(statusResult.data?["is_dark_mode"] == .bool(true))
        #expect(statusResult.data?["wifi_enabled"] == .bool(true))
        #expect(statusResult.data?["wifi_interface"] == .string("en0"))
        #expect(statusResult.data?["bluetooth_powered"] == .bool(true))
        #expect(statusResult.data?["frontmost_external_app"] == .string("Xcode"))

        // system_audio_control: status, set_volume (with clamp), adjust_volume, mute/unmute/toggle_mute, list_outputs, switch_output
        let audioStatus = try await connector.execute(toolName: "system_audio_control", arguments: ["action": "status"])
        #expect(audioStatus.success == true)
        if case .dictionary(let audioDict)? = audioStatus.data?["audio"] {
            #expect(audioDict["volume_percent"] == .int(40))
            #expect(audioDict["is_muted"] == .bool(false))
        } else {
            Issue.record("Expected audio status dictionary")
        }

        let clampedHigh = try await connector.execute(toolName: "system_audio_control", arguments: ["action": "set_volume", "volume_percent": 150])
        if case .dictionary(let audioDict)? = clampedHigh.data?["audio"] {
            #expect(audioDict["volume_percent"] == .int(100))
        }

        let adjusted = try await connector.execute(toolName: "system_audio_control", arguments: ["action": "adjust_volume", "delta_percent": -35])
        if case .dictionary(let audioDict)? = adjusted.data?["audio"] {
            #expect(audioDict["volume_percent"] == .int(65))
        }

        let toggled1 = try await connector.execute(toolName: "system_audio_control", arguments: ["action": "toggle_mute"])
        if case .dictionary(let audioDict)? = toggled1.data?["audio"] {
            #expect(audioDict["is_muted"] == .bool(true))
        }

        let unmuted = try await connector.execute(toolName: "system_audio_control", arguments: ["action": "unmute"])
        if case .dictionary(let audioDict)? = unmuted.data?["audio"] {
            #expect(audioDict["is_muted"] == .bool(false))
        }

        let muted = try await connector.execute(toolName: "system_audio_control", arguments: ["action": "mute"])
        if case .dictionary(let audioDict)? = muted.data?["audio"] {
            #expect(audioDict["is_muted"] == .bool(true))
        }

        let outputs = try await connector.execute(toolName: "system_audio_control", arguments: ["action": "list_outputs"])
        #expect(outputs.data?["count"] == .int(3))

        let switched = try await connector.execute(toolName: "system_audio_control", arguments: ["action": "switch_output", "device_name": "AirPods"])
        if case .dictionary(let devDict)? = switched.data?["device"] {
            #expect(devDict["uid"] == .string("airpods-uid"))
            #expect(devDict["is_default_output"] == .bool(true))
        } else {
            Issue.record("Expected switched device payload")
        }

        do {
            _ = try await connector.execute(toolName: "system_audio_control", arguments: ["action": "switch_output", "device_name": "Missing Speaker"])
            Issue.record("Expected targetNotFound for missing output device")
        } catch let error as ConnectorError {
            if case .targetNotFound = error { } else { Issue.record("Unexpected error: \(error)") }
        }
    }

    // MARK: 6. Appearance, Brightness HID Steps, Power & Connectivity Connector

    @MainActor
    @Test func testSystemControlAppearanceBrightnessPowerAndConnectivity() async throws {
        let mockAudio = MockF5AudioController()
        let mockScripts = MockF5AppleScriptRunner()
        let mockCmd = MockF5CommandRunner()
        let mockHID = MockF5HIDKeyPoster()
        let urlRecorder = MockF5URLRecorder()

        let connector = SystemControlConnector(
            audioController: mockAudio,
            scriptRunner: mockScripts,
            commandRunner: mockCmd,
            hidPoster: mockHID,
            accessibilityChecker: { true },
            postEventChecker: { true },
            settingsURLOpener: { url in urlRecorder.open(url) },
            isDarkModeProvider: { false }
        )

        // Appearance: dark, light, toggle
        let darkRes = try await connector.execute(toolName: "system_set_appearance", arguments: ["mode": "dark"])
        #expect(darkRes.data?["is_dark_mode"] == .bool(true))
        #expect(mockScripts.scripts.last?.contains("set dark mode to true") == true)

        let lightRes = try await connector.execute(toolName: "system_set_appearance", arguments: ["mode": "light"])
        #expect(lightRes.data?["is_dark_mode"] == .bool(false))
        #expect(mockScripts.scripts.last?.contains("set dark mode to false") == true)

        let toggleRes = try await connector.execute(toolName: "system_set_appearance", arguments: ["mode": "toggle"])
        #expect(toggleRes.data?["is_dark_mode"] == .bool(true)) // flipped from false

        // Brightness: up/down & clamping (1...16)
        let brightUp = try await connector.execute(toolName: "system_display_brightness", arguments: ["action": "up", "steps": 4])
        #expect(brightUp.data?["action"] == .string("up"))
        #expect(brightUp.data?["steps"] == .int(4))
        #expect(mockHID.posts.last == MockF5HIDKeyPoster.BrightnessPost(up: true, steps: 4))

        let brightClamped = try await connector.execute(toolName: "system_display_brightness", arguments: ["action": "down", "steps": 99])
        #expect(brightClamped.data?["steps"] == .int(16))
        #expect(mockHID.posts.last == MockF5HIDKeyPoster.BrightnessPost(up: false, steps: 16))

        // PostEvent permission denied guard
        let deniedBrightnessConnector = SystemControlConnector(
            audioController: mockAudio,
            scriptRunner: mockScripts,
            commandRunner: mockCmd,
            hidPoster: mockHID,
            postEventChecker: { false }
        )
        do {
            _ = try await deniedBrightnessConnector.execute(toolName: "system_display_brightness", arguments: ["action": "up", "steps": 2])
            Issue.record("Expected permissionDenied when PostEvent access is denied")
        } catch let error as ConnectorError {
            if case .permissionDenied = error { } else { Issue.record("Unexpected error: \(error)") }
        }

        // Power & Connectivity: lock_screen, sleep_display, sleep_mac, wifi_off, wifi_on, toggle_focus shortcut vs settings fallback
        let lockRes = try await connector.execute(toolName: "system_power_and_connectivity", arguments: ["action": "lock_screen"])
        #expect(lockRes.data?["action"] == .string("lock_screen"))
        #expect(mockScripts.scripts.last?.contains("key code 12 using {control down, command down}") == true)

        let sleepDispRes = try await connector.execute(toolName: "system_power_and_connectivity", arguments: ["action": "sleep_display"])
        #expect(sleepDispRes.data?["action"] == .string("sleep_display"))
        #expect(mockCmd.invocations.contains(MockF5CommandRunner.RecordedInvocation(executablePath: "/usr/bin/pmset", arguments: ["displaysleepnow"])))

        let sleepMacRes = try await connector.execute(toolName: "system_power_and_connectivity", arguments: ["action": "sleep_mac"])
        #expect(sleepMacRes.data?["action"] == .string("sleep_mac"))
        #expect(mockScripts.scripts.last?.contains("to sleep") == true)

        let wifiOffRes = try await connector.execute(toolName: "system_power_and_connectivity", arguments: ["action": "wifi_off"])
        #expect(wifiOffRes.data?["interface"] == .string("en0"))
        #expect(wifiOffRes.data?["wifi_enabled"] == .bool(false))
        #expect(mockCmd.invocations.contains(MockF5CommandRunner.RecordedInvocation(executablePath: "/usr/sbin/networksetup", arguments: ["-setairportpower", "en0", "off"])))

        let wifiOnRes = try await connector.execute(toolName: "system_power_and_connectivity", arguments: ["action": "wifi_on"])
        #expect(wifiOnRes.data?["wifi_enabled"] == .bool(true))
        #expect(mockCmd.invocations.contains(MockF5CommandRunner.RecordedInvocation(executablePath: "/usr/sbin/networksetup", arguments: ["-setairportpower", "en0", "on"])))

        // Shortcut hit for Focus
        let focusHitRes = try await connector.execute(toolName: "system_power_and_connectivity", arguments: ["action": "toggle_focus"])
        #expect(focusHitRes.data?["method"] == .string("shortcuts"))
        #expect(focusHitRes.data?["shortcut_name"] == .string("Toggle Focus"))
        #expect(mockCmd.invocations.contains(MockF5CommandRunner.RecordedInvocation(executablePath: "/usr/bin/shortcuts", arguments: ["run", "Toggle Focus"])))

        // Shortcut miss falls back to x-apple.systempreferences Focus Settings URL
        let noShortcutCmd = MockF5CommandRunner { path, args in
            if path == "/usr/bin/shortcuts" && args == ["list"] {
                return (0, "Unrelated Shortcut\n", "")
            }
            return (0, "", "")
        }
        let fallbackRecorder = MockF5URLRecorder()
        let focusFallbackConnector = SystemControlConnector(
            audioController: mockAudio,
            scriptRunner: mockScripts,
            commandRunner: noShortcutCmd,
            hidPoster: mockHID,
            settingsURLOpener: { url in fallbackRecorder.open(url) }
        )
        let focusFallbackRes = try await focusFallbackConnector.execute(toolName: "system_power_and_connectivity", arguments: ["action": "toggle_focus"])
        #expect(focusFallbackRes.data?["method"] == .string("system_settings"))
        #expect(focusFallbackRes.data?["opened_settings"] == .bool(true))
        #expect(fallbackRecorder.openedURLs.last?.absoluteString == "x-apple.systempreferences:com.apple.Focus-Settings.extension")

        // Direct settings actions
        let btRes = try await connector.execute(toolName: "system_power_and_connectivity", arguments: ["action": "open_bluetooth_settings"])
        #expect(btRes.data?["opened_settings"] == .bool(true))
        #expect(urlRecorder.openedURLs.contains(where: { $0.absoluteString == "x-apple.systempreferences:com.apple.BluetoothSettings" }))

        let focusSettingsRes = try await connector.execute(toolName: "system_power_and_connectivity", arguments: ["action": "open_focus_settings"])
        #expect(focusSettingsRes.data?["opened_settings"] == .bool(true))
        #expect(urlRecorder.openedURLs.contains(where: { $0.absoluteString == "x-apple.systempreferences:com.apple.Focus-Settings.extension" }))
    }

    // MARK: 7. Zero-Trust SafetyPolicyGate Separation, Audit Logging & Formatting

    @MainActor
    @Test func testSafetyPolicyGateZeroTrustAndFormatDescriptions() async throws {
        let mockCmd = MockF5CommandRunner()
        let mockScripts = MockF5AppleScriptRunner()
        let mockSystem = SystemControlConnector(
            audioController: MockF5AudioController(),
            scriptRunner: mockScripts,
            commandRunner: mockCmd,
            hidPoster: MockF5HIDKeyPoster(),
            accessibilityChecker: { true },
            postEventChecker: { true },
            isDarkModeProvider: { false }
        )
        let mockWindows = WindowManagementConnector(tiler: MockF5WindowTiler())

        let listWindowsTool = try #require(mockWindows.tools.first(where: { $0.name == "window_list_windows" }))
        let arrangeTool = try #require(mockWindows.tools.first(where: { $0.name == "window_arrange" }))
        let getStatusTool = try #require(mockSystem.tools.first(where: { $0.name == "system_get_status" }))
        let appearanceTool = try #require(mockSystem.tools.first(where: { $0.name == "system_set_appearance" }))
        let audioTool = try #require(mockSystem.tools.first(where: { $0.name == "system_audio_control" }))
        let brightnessTool = try #require(mockSystem.tools.first(where: { $0.name == "system_display_brightness" }))
        let powerTool = try #require(mockSystem.tools.first(where: { $0.name == "system_power_and_connectivity" }))

        // Risk classification invariants
        #expect(listWindowsTool.riskLevel == .safeReadOnly)
        #expect(getStatusTool.riskLevel == .safeReadOnly)
        #expect(arrangeTool.riskLevel == .reversibleWrite)
        #expect(appearanceTool.riskLevel == .reversibleWrite)
        #expect(audioTool.riskLevel == .reversibleWrite)
        #expect(brightnessTool.riskLevel == .reversibleWrite)
        #expect(powerTool.riskLevel == .destructiveOrOutbound)

        // Auto-approve ON: readOnly and reversibleWrite auto-approve; power ALWAYS suspends
        let autoHarness = makeF5IsolatedHarness(autoApproveSystemAndWindowControls: true)
        defer { autoHarness.cleanup() }
        autoHarness.handler.register(connector: mockSystem)
        autoHarness.handler.register(connector: mockWindows)

        #expect(await autoHarness.gate.evaluatePolicy(connector: mockWindows, tool: listWindowsTool, arguments: [:]) == .autoApproved)
        #expect(await autoHarness.gate.evaluatePolicy(connector: mockWindows, tool: arrangeTool, arguments: ["layout": "left_half"]) == .autoApproved)
        #expect(await autoHarness.gate.evaluatePolicy(connector: mockSystem, tool: getStatusTool, arguments: [:]) == .autoApproved)
        #expect(await autoHarness.gate.evaluatePolicy(connector: mockSystem, tool: appearanceTool, arguments: ["mode": "dark"]) == .autoApproved)
        #expect(await autoHarness.gate.evaluatePolicy(connector: mockSystem, tool: audioTool, arguments: ["action": "mute"]) == .autoApproved)
        #expect(await autoHarness.gate.evaluatePolicy(connector: mockSystem, tool: brightnessTool, arguments: ["action": "up", "steps": 2]) == .autoApproved)

        // Power action must NEVER auto-approve, even with toggle ON, and must disallow session whitelist
        let rejectedPowerTask = Task {
            try await autoHarness.handler.executeToolWithOutcome(
                connectorId: mockSystem.id,
                toolName: "system_power_and_connectivity",
                arguments: ["action": "sleep_display"]
            )
        }
        #expect(await waitForF5Condition { autoHarness.gate.activeRequest != nil } == true)
        #expect(autoHarness.gate.activeRequest?.toolName == "system_power_and_connectivity")
        #expect(autoHarness.gate.activeRequest?.allowsSessionWhitelist == false)
        autoHarness.gate.rejectActiveRequest()

        do {
            _ = try await rejectedPowerTask.value
            Issue.record("Expected destructiveActionRejectedByUser for rejected power action")
        } catch let error as ConnectorError {
            if case .destructiveActionRejectedByUser = error { } else { Issue.record("Unexpected error: \(error)") }
        }
        #expect(mockCmd.invocations.isEmpty)

        let recentLogs = autoHarness.logger.fetchRecentLogs(limit: 10)
        let matchingPowerLog = try #require(recentLogs.first(where: { $0.toolName == "system_power_and_connectivity" }))
        #expect(matchingPowerLog.riskLevel == .destructiveOrOutbound)
        #expect(matchingPowerLog.approvalStatus == .userRejected)
        #expect(!matchingPowerLog.payloadSha256.isEmpty)

        // Auto-approve OFF: reversibleWrite tools suspend cleanly for user approval/whitelist
        let strictHarness = makeF5IsolatedHarness(autoApproveSystemAndWindowControls: false)
        defer { strictHarness.cleanup() }

        let arrangeApprovalTask = Task {
            await strictHarness.gate.evaluatePolicyWithDecision(
                connector: mockWindows,
                tool: arrangeTool,
                arguments: ["layout": "maximize"]
            )
        }
        #expect(await waitForF5Condition { strictHarness.gate.activeRequest != nil } == true)
        #expect(strictHarness.gate.activeRequest?.allowsSessionWhitelist == true)
        strictHarness.gate.approveActiveRequest()
        #expect(await arrangeApprovalTask.value.status == .userApproved)

        let audioWhitelistTask = Task {
            await strictHarness.gate.evaluatePolicyWithDecision(
                connector: mockSystem,
                tool: audioTool,
                arguments: ["action": "mute"]
            )
        }
        #expect(await waitForF5Condition { strictHarness.gate.activeRequest != nil } == true)
        strictHarness.gate.allowForSession()
        #expect(await audioWhitelistTask.value.status == .sessionWhitelisted)
        #expect(await strictHarness.gate.evaluatePolicy(connector: mockSystem, tool: audioTool, arguments: ["action": "unmute"]) == .sessionWhitelisted)

        // Descriptive safety gate summaries (including clamped adjust_volume)
        #expect(SafetyPolicyGate.formatActionDescription(tool: audioTool, arguments: ["action": "adjust_volume", "delta_percent": -250]) == "Adjust system audio volume by -100%.")
        #expect(SafetyPolicyGate.formatActionDescription(tool: audioTool, arguments: ["action": "adjust_volume", "delta_percent": 250]) == "Adjust system audio volume by 100%.")
        #expect(SafetyPolicyGate.formatActionDescription(tool: arrangeTool, arguments: ["app_name": "Safari", "layout": "left_half"]) == "Arrange 'Safari' window using layout 'left_half'.")
        #expect(SafetyPolicyGate.formatActionDescription(tool: brightnessTool, arguments: ["action": "up", "steps": 30]) == "Adjust display brightness up by 16 step(s).")
        #expect(SafetyPolicyGate.formatActionDescription(tool: powerTool, arguments: ["action": "lock_screen"]) == "Lock the Mac screen immediately.")
        #expect(SafetyPolicyGate.formatActionDescription(tool: powerTool, arguments: ["action": "sleep_display"]) == "Put the display to sleep.")
        #expect(SafetyPolicyGate.formatActionDescription(tool: powerTool, arguments: ["action": "wifi_off"]) == "Turn Wi-Fi OFF.")
    }

    // MARK: 8. ActionHandler Routing, Compact Schema Preservation, MCP Discovery & Trace Chips

    @MainActor
    @Test func testActionHandlerRoutingCompactSchemaMCPDiscoveryAndTraceLabels() async throws {
        let harness = makeF5IsolatedHarness(autoApproveSystemAndWindowControls: true)
        defer { harness.cleanup() }

        let allConnectors = harness.handler.allConnectors

        // System keywords & natural phrases route cleanly to com.omnidesk.system
        for prompt in [
            "turn on dark mode",
            "mute my speaker volume",
            "dim the screen a bit",
            "lock my screen",
            "toggle focus mode",
            "switch output to AirPods"
        ] {
            let selected = ActionHandler.selectRelevantConnectorIds(
                prompt: prompt,
                registeredConnectors: allConnectors
            )
            #expect(selected.contains(SystemControlConnector.connectorId), "Expected system connector for '\(prompt)'")
        }

        // Window keywords & natural phrases route cleanly to com.omnidesk.windows
        for prompt in [
            "snap Xcode to the left half",
            "move Safari to other display",
            "undo window tile"
        ] {
            let selected = ActionHandler.selectRelevantConnectorIds(
                prompt: prompt,
                registeredConnectors: allConnectors
            )
            #expect(selected.contains(WindowManagementConnector.connectorId), "Expected window connector for '\(prompt)'")
        }

        // "focus on Notes" targets apps without falsely triggering com.omnidesk.system power/focus keywords
        let appFocusSelected = ActionHandler.selectRelevantConnectorIds(
            prompt: "focus on Notes",
            registeredConnectors: allConnectors
        )
        #expect(appFocusSelected.contains("com.omnidesk.apps"))
        #expect(!appFocusSelected.contains(SystemControlConnector.connectorId))

        // Compact Groq schema preserves all 17 window_arrange layout enum strings
        let scopedPayload = harness.handler.groqToolsPayload(forPrompt: "tile Xcode to left half")
        let windowArrangeTool = try #require(scopedPayload.first(where: {
            ($0["function"] as? [String: Any])?["name"] as? String == "window_arrange"
        }))
        let fnDict = try #require(windowArrangeTool["function"] as? [String: Any])
        let paramsDict = try #require(fnDict["parameters"] as? [String: Any])
        let propsDict = try #require(paramsDict["properties"] as? [String: Any])
        let layoutProp = try #require(propsDict["layout"] as? [String: Any])
        let layoutDesc = try #require(layoutProp["description"] as? String)
        for layoutCase in WindowTileLayout.allCases {
            #expect(layoutDesc.contains("'\(layoutCase.rawValue)'"), "Compact schema dropped layout '\(layoutCase.rawValue)'")
        }

        // MCPServerBridge tools/list exposes all 7 F5 tools cleanly
        let bridge = MCPServerBridge(
            actionHandler: harness.handler,
            policyGate: harness.gate,
            auditLogger: harness.logger
        )
        let listJSON = #"{"jsonrpc":"2.0","id":"f5-list","method":"tools/list"}"#
        let listData = try #require((await bridge.processMessage(listJSON)).data(using: .utf8))
        let listResponse = try JSONDecoder().decode(JSONRPCResponse.self, from: listData)
        #expect(listResponse.error == nil)

        guard case .dictionary(let resultDict)? = listResponse.result,
              case .array(let mcpTools)? = resultDict["tools"] else {
            Issue.record("Expected MCP tools/list tools array")
            return
        }

        var discoveredNames: [String: String] = [:]
        for item in mcpTools {
            if case .dictionary(let dict) = item,
               case .string(let name)? = dict["name"],
               case .string(let desc)? = dict["description"] {
                discoveredNames[name] = desc
            }
        }
        for name in ["system_get_status", "system_set_appearance", "system_audio_control", "system_display_brightness", "system_power_and_connectivity"] {
            let desc = try #require(discoveredNames[name], "Missing '\(name)' in MCP tools/list")
            #expect(desc.contains("[macOS System Controls]"))
        }
        for name in ["window_list_windows", "window_arrange"] {
            let desc = try #require(discoveredNames[name], "Missing '\(name)' in MCP tools/list")
            #expect(desc.contains("[Window Management & Tiling]"))
        }

        // DynamicIslandContainerView readable trace chip labels
        let systemStep = AgentToolTraceStep(
            toolName: "system_audio_control",
            connectorId: SystemControlConnector.connectorId,
            riskLevel: .reversibleWrite,
            success: true,
            summary: "Muted speakers",
            durationMs: 4
        )
        let windowStep = AgentToolTraceStep(
            toolName: "window_arrange",
            connectorId: WindowManagementConnector.connectorId,
            riskLevel: .reversibleWrite,
            success: true,
            summary: "Tiled Xcode left_half",
            durationMs: 12
        )
        #expect(systemStep.readableConnectorLabel == "System")
        #expect(windowStep.readableConnectorLabel == "Window")
    }

    // MARK: 9. Wi-Fi / Bluetooth / Shortcut Parsers & Settings UI Hosting Smoke Test

    @MainActor
    @Test func testConnectivityParsersAndSettingsUIHosting() {
        // Wi-Fi interface & power parsing
        let portsStdout = """
        Hardware Port: Thunderbolt Bridge
        Device: bridge0

        Hardware Port: Wi-Fi
        Device: en1
        """
        #expect(SystemControlConnector.parseWiFiInterface(from: portsStdout) == "en1")
        #expect(SystemControlConnector.parseWiFiInterface(from: "Hardware Port: Ethernet\nDevice: en2") == nil)

        let wifiOffRunner = MockF5CommandRunner { path, args in
            if path == "/usr/sbin/networksetup" && args == ["-listallhardwareports"] {
                return (0, portsStdout, "")
            }
            if path == "/usr/sbin/networksetup" && args == ["-getairportpower", "en1"] {
                return (0, "Wi-Fi Power (en1): Off\n", "")
            }
            return (0, "", "")
        }
        let wifiStatus = SystemControlConnector.readWiFiStatus(using: wifiOffRunner)
        #expect(wifiStatus.interfaceName == "en1")
        #expect(wifiStatus.enabled == false)

        // Bluetooth state parsing (attrib_on / attrib_off / malformed JSON)
        let btOffRunner = MockF5CommandRunner { _, _ in
            (0, #"{"SPBluetoothDataType":[{"controller_properties":{"controller_state":"attrib_off"}}]}"#, "")
        }
        let btMalformedRunner = MockF5CommandRunner { _, _ in (0, "{not json", "") }
        #expect(SystemControlConnector.readBluetoothPower(using: btOffRunner) == false)
        #expect(SystemControlConnector.readBluetoothPower(using: btMalformedRunner) == nil)

        // Focus shortcut resolution: exact preferred, prefix/substring preferred, default candidate, miss
        let shortcutsList = "Work Focus\nToggle Focus\nDo Not Disturb\nMorning Briefing\n"
        #expect(SystemControlConnector.matchingFocusShortcut(in: shortcutsList, preferredName: "work") == "Work Focus")
        #expect(SystemControlConnector.matchingFocusShortcut(in: shortcutsList, preferredName: "Brief") == "Morning Briefing")
        #expect(SystemControlConnector.matchingFocusShortcut(in: shortcutsList, preferredName: nil) == "Toggle Focus")
        #expect(SystemControlConnector.matchingFocusShortcut(in: "Timer\nMusic\n", preferredName: nil) == nil)

        // SettingsView & DashboardView host cleanly with F5 System Controls & Window Tiling card
        let controllers: [NSViewController] = [
            NSHostingController(rootView: SettingsView()),
            NSHostingController(rootView: DashboardView())
        ]
        for vc in controllers {
            vc.view.frame = NSRect(x: 0, y: 0, width: 520, height: 640)
            vc.view.layoutSubtreeIfNeeded()
            #expect(vc.view.frame.width == 520)
            #expect(vc.view.frame.height == 640)
        }
    }
}
