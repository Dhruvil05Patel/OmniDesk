//
//  SystemControlModels.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 15/12/26.
//

import Foundation

/// Snapshot of a CoreAudio output hardware or virtual device.
public nonisolated struct AudioDeviceSnapshot: Codable, Sendable, Equatable, Identifiable {
    public var id: String { uid }
    public let deviceID: UInt32
    public let uid: String
    public let name: String
    public let isDefaultOutput: Bool

    public init(
        deviceID: UInt32,
        uid: String,
        name: String,
        isDefaultOutput: Bool
    ) {
        self.deviceID = deviceID
        self.uid = uid
        self.name = name
        self.isDefaultOutput = isDefaultOutput
    }
}

/// Snapshot of the current default audio output device's volume and mute state.
public nonisolated struct SystemAudioStatus: Codable, Sendable, Equatable {
    public let deviceName: String
    public let deviceUID: String
    public let volumePercent: Int?
    public let isMuted: Bool?

    public init(
        deviceName: String,
        deviceUID: String,
        volumePercent: Int?,
        isMuted: Bool?
    ) {
        self.deviceName = deviceName
        self.deviceUID = deviceUID
        self.volumePercent = volumePercent
        self.isMuted = isMuted
    }
}

/// Consolidated read-only snapshot of macOS system appearance, audio, connectivity, and frontmost external app.
public nonisolated struct SystemStatusSnapshot: Codable, Sendable, Equatable {
    public let isDarkMode: Bool
    public let audio: SystemAudioStatus?
    public let wifiEnabled: Bool?
    public let wifiInterface: String?
    public let bluetoothPowered: Bool?
    public let frontmostExternalApp: String?

    public init(
        isDarkMode: Bool,
        audio: SystemAudioStatus?,
        wifiEnabled: Bool?,
        wifiInterface: String?,
        bluetoothPowered: Bool?,
        frontmostExternalApp: String?
    ) {
        self.isDarkMode = isDarkMode
        self.audio = audio
        self.wifiEnabled = wifiEnabled
        self.wifiInterface = wifiInterface
        self.bluetoothPowered = bluetoothPowered
        self.frontmostExternalApp = frontmostExternalApp
    }
}

/// Protocol abstracting CoreAudio HAL output enumeration, volume/mute control, and default device switching.
public nonisolated protocol SystemAudioControlling: Sendable {
    func currentStatus() -> SystemAudioStatus?
    func listOutputDevices() -> [AudioDeviceSnapshot]
    func setVolume(percent: Int) throws -> SystemAudioStatus
    func adjustVolume(deltaPercent: Int) throws -> SystemAudioStatus
    func setMuted(_ muted: Bool) throws -> SystemAudioStatus
    func setDefaultOutputDevice(matching query: String) throws -> AudioDeviceSnapshot
}

/// Protocol abstracting local macOS CLI subprocess execution (e.g., `pmset`, `networksetup`, `shortcuts`, `system_profiler`).
public nonisolated protocol SystemCommandRunning: Sendable {
    func run(executablePath: String, arguments: [String]) throws -> (exitCode: Int32, stdout: String, stderr: String)
}

/// Protocol abstracting synthetic HID brightness key dispatch.
public nonisolated protocol HIDKeyPosting: Sendable {
    func postBrightnessStep(up: Bool, steps: Int) -> Bool
}
