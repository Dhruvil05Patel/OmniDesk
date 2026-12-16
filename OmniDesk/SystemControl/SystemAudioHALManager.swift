//
//  SystemAudioHALManager.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 15/12/26.
//

import Foundation
import AppKit
import AudioToolbox
import CoreAudio
import CoreFoundation
import CoreGraphics
import Darwin

/// Pure CoreAudio HAL implementation for enumerating output devices, switching default outputs,
/// and reading/writing output volume and mute state without requesting microphone permissions.
public nonisolated final class SystemAudioHALManager: SystemAudioControlling, Sendable {

    public init() {}

    public func currentStatus() -> SystemAudioStatus? {
        guard let deviceID = defaultOutputDeviceID() else {
            return nil
        }
        let name = readCFStringProperty(
            objectID: deviceID,
            selector: kAudioDevicePropertyDeviceNameCFString
        ) ?? "Output Device"
        let uid = readCFStringProperty(
            objectID: deviceID,
            selector: kAudioDevicePropertyDeviceUID
        ) ?? String(deviceID)
        let volumeScalar = readOutputVolumeScalar(deviceID: deviceID)
        let volumePercent = volumeScalar.map { max(0, min(100, Int(($0 * 100.0).rounded()))) }
        let isMuted = readOutputMute(deviceID: deviceID)
        return SystemAudioStatus(
            deviceName: name,
            deviceUID: uid,
            volumePercent: volumePercent,
            isMuted: isMuted
        )
    }

    public func listOutputDevices() -> [AudioDeviceSnapshot] {
        let defaultID = defaultOutputDeviceID()
        let deviceIDs = allAudioDeviceIDs()
        var snapshots: [AudioDeviceSnapshot] = []
        snapshots.reserveCapacity(deviceIDs.count)

        for deviceID in deviceIDs {
            guard deviceHasOutputStreams(deviceID: deviceID) else { continue }
            let name = readCFStringProperty(
                objectID: deviceID,
                selector: kAudioDevicePropertyDeviceNameCFString
            ) ?? "Audio Device \(deviceID)"
            let uid = readCFStringProperty(
                objectID: deviceID,
                selector: kAudioDevicePropertyDeviceUID
            ) ?? String(deviceID)
            snapshots.append(
                AudioDeviceSnapshot(
                    deviceID: deviceID,
                    uid: uid,
                    name: name,
                    isDefaultOutput: deviceID == defaultID
                )
            )
        }

        return snapshots.sorted { lhs, rhs in
            if lhs.isDefaultOutput != rhs.isDefaultOutput {
                return lhs.isDefaultOutput
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public func setVolume(percent: Int) throws -> SystemAudioStatus {
        let clamped = max(0, min(100, percent))
        guard let deviceID = defaultOutputDeviceID() else {
            throw ConnectorError.systemFailure(underlyingMessage: "No default audio output device found.")
        }
        let targetScalar = Float32(clamped) / 100.0
        guard writeOutputVolumeScalar(deviceID: deviceID, scalar: targetScalar) else {
            throw ConnectorError.systemFailure(
                underlyingMessage: "Current default audio output device does not support software volume control."
            )
        }
        if let updated = currentStatus() {
            return SystemAudioStatus(
                deviceName: updated.deviceName,
                deviceUID: updated.deviceUID,
                volumePercent: updated.volumePercent ?? clamped,
                isMuted: updated.isMuted
            )
        }
        throw ConnectorError.systemFailure(underlyingMessage: "Updated volume, but failed to read audio output status.")
    }

    public func adjustVolume(deltaPercent: Int) throws -> SystemAudioStatus {
        guard let status = currentStatus() else {
            throw ConnectorError.systemFailure(underlyingMessage: "No default audio output device found.")
        }
        guard let currentPercent = status.volumePercent else {
            throw ConnectorError.systemFailure(
                underlyingMessage: "Current output device '\(status.deviceName)' does not expose a readable volume level."
            )
        }
        let target = max(0, min(100, currentPercent + deltaPercent))
        return try setVolume(percent: target)
    }

    public func setMuted(_ muted: Bool) throws -> SystemAudioStatus {
        guard let deviceID = defaultOutputDeviceID() else {
            throw ConnectorError.systemFailure(underlyingMessage: "No default audio output device found.")
        }
        guard writeOutputMute(deviceID: deviceID, muted: muted) else {
            throw ConnectorError.systemFailure(
                underlyingMessage: "Current default audio output device does not support mute control."
            )
        }
        if let updated = currentStatus() {
            return SystemAudioStatus(
                deviceName: updated.deviceName,
                deviceUID: updated.deviceUID,
                volumePercent: updated.volumePercent,
                isMuted: updated.isMuted ?? muted
            )
        }
        throw ConnectorError.systemFailure(underlyingMessage: "Updated mute state, but failed to read audio output status.")
    }

    public func setDefaultOutputDevice(matching query: String) throws -> AudioDeviceSnapshot {
        let devices = listOutputDevices()
        guard let matched = try Self.matchOutputDevice(matching: query, in: devices) else {
            throw ConnectorError.targetNotFound(identifier: "No audio output device matching '\(query)' found.")
        }

        var targetID = AudioDeviceID(matched.deviceID)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            dataSize,
            &targetID
        )
        guard status == noErr else {
            throw ConnectorError.systemFailure(
                underlyingMessage: "Failed to switch default audio output to '\(matched.name)' (OSStatus \(status))."
            )
        }

        return AudioDeviceSnapshot(
            deviceID: matched.deviceID,
            uid: matched.uid,
            name: matched.name,
            isDefaultOutput: true
        )
    }

    /// Matches a requested device name or UID cleanly across exact, prefix, and case-insensitive substring passes.
    public static func matchOutputDevice(matching query: String, in devices: [AudioDeviceSnapshot]) throws -> AudioDeviceSnapshot? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ConnectorError.invalidArguments(details: "device_name cannot be empty.")
        }
        let lower = trimmed.lowercased()

        if let exact = devices.first(where: {
            $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame ||
            $0.uid.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            return exact
        }

        if let prefix = devices.first(where: {
            $0.name.lowercased().hasPrefix(lower) || $0.uid.lowercased().hasPrefix(lower)
        }) {
            return prefix
        }

        if let substring = devices.first(where: {
            $0.name.localizedCaseInsensitiveContains(trimmed) ||
            trimmed.localizedCaseInsensitiveContains($0.name) ||
            $0.uid.localizedCaseInsensitiveContains(trimmed)
        }) {
            return substring
        }

        return nil
    }

    // MARK: - CoreAudio HAL Helpers

    private func defaultOutputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &deviceID
        )
        guard status == noErr, deviceID != AudioDeviceID(kAudioObjectUnknown) else {
            return nil
        }
        return deviceID
    }

    private func allAudioDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize
        )
        guard sizeStatus == noErr, dataSize > 0 else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: AudioDeviceID(kAudioObjectUnknown), count: count)
        let dataStatus = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &deviceIDs
        )
        guard dataStatus == noErr else {
            return []
        }
        return deviceIDs
    }

    private func deviceHasOutputStreams(deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize)
        return status == noErr && dataSize > 0
    }

    private func readCFStringProperty(objectID: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(objectID, &address) else {
            return nil
        }
        var dataSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var unmanagedString: Unmanaged<CFString>?
        let status = withUnsafeMutablePointer(to: &unmanagedString) { ptr in
            AudioObjectGetPropertyData(objectID, &address, 0, nil, &dataSize, ptr)
        }
        guard status == noErr, let cfString = unmanagedString?.takeRetainedValue() else {
            return nil
        }
        return cfString as String
    }

    private func readOutputVolumeScalar(deviceID: AudioDeviceID) -> Float32? {
        var virtualMain = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if let value = readFloat32Property(objectID: deviceID, address: &virtualMain) {
            return value
        }

        for element in [AudioObjectPropertyElement(kAudioObjectPropertyElementMain), 1, 2] {
            var scalarAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: element
            )
            if let value = readFloat32Property(objectID: deviceID, address: &scalarAddr) {
                if element == 1 {
                    var ch2Addr = AudioObjectPropertyAddress(
                        mSelector: kAudioDevicePropertyVolumeScalar,
                        mScope: kAudioObjectPropertyScopeOutput,
                        mElement: 2
                    )
                    if let ch2 = readFloat32Property(objectID: deviceID, address: &ch2Addr) {
                        return (value + ch2) / 2.0
                    }
                }
                return value
            }
        }
        return nil
    }

    private func writeOutputVolumeScalar(deviceID: AudioDeviceID, scalar: Float32) -> Bool {
        var virtualMain = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if writeFloat32PropertyIfSettable(objectID: deviceID, address: &virtualMain, value: scalar) {
            return true
        }

        var mainScalar = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if writeFloat32PropertyIfSettable(objectID: deviceID, address: &mainScalar, value: scalar) {
            return true
        }

        var wroteChannel = false
        for channel: UInt32 in [1, 2] {
            var chAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: channel
            )
            if writeFloat32PropertyIfSettable(objectID: deviceID, address: &chAddr, value: scalar) {
                wroteChannel = true
            }
        }
        return wroteChannel
    }

    private func readOutputMute(deviceID: AudioDeviceID) -> Bool? {
        for element in [AudioObjectPropertyElement(kAudioObjectPropertyElementMain), 1] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: element
            )
            guard AudioObjectHasProperty(deviceID, &address) else { continue }
            var muteValue: UInt32 = 0
            var dataSize = UInt32(MemoryLayout<UInt32>.size)
            let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, &muteValue)
            if status == noErr {
                return muteValue != 0
            }
        }
        return nil
    }

    private func writeOutputMute(deviceID: AudioDeviceID, muted: Bool) -> Bool {
        var mainAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if writeUInt32PropertyIfSettable(objectID: deviceID, address: &mainAddr, value: muted ? 1 : 0) {
            return true
        }

        var wroteChannel = false
        for channel: UInt32 in [1, 2] {
            var chAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: channel
            )
            if writeUInt32PropertyIfSettable(objectID: deviceID, address: &chAddr, value: muted ? 1 : 0) {
                wroteChannel = true
            }
        }
        return wroteChannel
    }

    private func readFloat32Property(objectID: AudioObjectID, address: inout AudioObjectPropertyAddress) -> Float32? {
        guard AudioObjectHasProperty(objectID, &address) else { return nil }
        var value: Float32 = 0
        var dataSize = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &dataSize, &value)
        return status == noErr ? value : nil
    }

    private func writeFloat32PropertyIfSettable(
        objectID: AudioObjectID,
        address: inout AudioObjectPropertyAddress,
        value: Float32
    ) -> Bool {
        guard AudioObjectHasProperty(objectID, &address) else { return false }
        var isSettable: DarwinBoolean = false
        let settableStatus = AudioObjectIsPropertySettable(objectID, &address, &isSettable)
        guard settableStatus == noErr, isSettable.boolValue else { return false }

        var mutableValue = value
        let dataSize = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectSetPropertyData(objectID, &address, 0, nil, dataSize, &mutableValue) == noErr
    }

    private func writeUInt32PropertyIfSettable(
        objectID: AudioObjectID,
        address: inout AudioObjectPropertyAddress,
        value: UInt32
    ) -> Bool {
        guard AudioObjectHasProperty(objectID, &address) else { return false }
        var isSettable: DarwinBoolean = false
        let settableStatus = AudioObjectIsPropertySettable(objectID, &address, &isSettable)
        guard settableStatus == noErr, isSettable.boolValue else { return false }

        var mutableValue = value
        let dataSize = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectSetPropertyData(objectID, &address, 0, nil, dataSize, &mutableValue) == noErr
    }
}

/// Default macOS `Process`-backed CLI command runner using concurrent pipe draining to prevent buffer deadlocks.
public nonisolated final class SystemProcessCommandRunner: SystemCommandRunning, Sendable {

    public init() {}

    public func run(executablePath: String, arguments: [String]) throws -> (exitCode: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            throw ConnectorError.systemFailure(
                underlyingMessage: "Failed to launch '\(executablePath)': \(error.localizedDescription)"
            )
        }

        let group = DispatchGroup()
        let lock = NSLock()
        var stdoutData = Data()
        var stderrData = Data()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            lock.lock()
            stdoutData = data
            lock.unlock()
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            lock.lock()
            stderrData = data
            lock.unlock()
            group.leave()
        }

        process.waitUntilExit()
        group.wait()

        let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
        let stderr = String(data: stderrData, encoding: .utf8) ?? ""
        return (process.terminationStatus, stdout, stderr)
    }
}

/// Default synthetic HID brightness key controller posting `NX_KEYTYPE_BRIGHTNESS_UP` (2) and `DOWN` (3).
public nonisolated final class SystemHIDKeyPoster: HIDKeyPosting, Sendable {

    private static let nxKeyTypeBrightnessUp: Int32 = 2
    private static let nxKeyTypeBrightnessDown: Int32 = 3

    public init() {}

    public func postBrightnessStep(up: Bool, steps: Int) -> Bool {
        guard CGPreflightPostEventAccess() else {
            return false
        }
        let clampedSteps = max(1, min(steps, 16))
        let keyCode = up ? Self.nxKeyTypeBrightnessUp : Self.nxKeyTypeBrightnessDown

        let postSingleStep: @MainActor () -> Bool = {
            Self.postSystemDefinedBrightnessKey(keyCode)
        }

        for index in 0..<clampedSteps {
            let posted: Bool
            if Thread.isMainThread {
                posted = MainActor.assumeIsolated { postSingleStep() }
            } else {
                posted = DispatchQueue.main.sync {
                    MainActor.assumeIsolated { postSingleStep() }
                }
            }
            guard posted else { return false }
            if index + 1 < clampedSteps {
                // Executes off-main when dispatched via Task.detached so @MainActor never blocks across brightness steps
                usleep(12_000)
            }
        }
        return true
    }

    @MainActor
    private static func postSystemDefinedBrightnessKey(_ keyCode: Int32) -> Bool {
        let downFlags = 0xA00
        let upFlags = 0xB00

        guard let downEvent = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(downFlags)),
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: Int(keyCode << 16) | downFlags,
            data2: -1
        ),
        let upEvent = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(upFlags)),
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: Int(keyCode << 16) | upFlags,
            data2: -1
        ),
        let cgDown = downEvent.cgEvent,
        let cgUp = upEvent.cgEvent else {
            return false
        }

        cgDown.post(tap: .cghidEventTap)
        cgUp.post(tap: .cghidEventTap)
        return true
    }
}
