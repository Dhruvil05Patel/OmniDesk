//
//  MediaPlaybackMonitor.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 15/12/26.
//

import Foundation
import Combine
import AppKit
import CoreAudio
import AudioToolbox
import CoreGraphics

/// Universal HID media key controller with non-launching AppleScript fallback for running Music/Spotify.
public nonisolated final class SystemMediaController: SystemMediaControlling, @unchecked Sendable {

    private static let appleMusicBundleId = "com.apple.Music"
    private static let spotifyBundleId = "com.spotify.client"

    private static let nxKeyTypePlay: Int32 = 16
    private static let nxKeyTypeNext: Int32 = 17
    private static let nxKeyTypePrevious: Int32 = 18

    private let scriptRunner: any AppleScriptRunnerProtocol

    public init(scriptRunner: any AppleScriptRunnerProtocol = SystemAppleScriptRunner()) {
        self.scriptRunner = scriptRunner
    }

    public func isPlayerRunning(bundleIdentifier: String) -> Bool {
        let running = NSWorkspace.shared.runningApplications
        return running.contains { app in
            !app.isTerminated && app.bundleIdentifier == bundleIdentifier
        }
    }

    public func sendMediaCommand(_ command: MediaCommand) async -> Bool {
        if CGPreflightPostEventAccess() {
            let keyCode = Self.nxKeyCode(for: command)
            let posted = await MainActor.run {
                Self.postSystemDefinedMediaKey(keyCode)
            }
            if posted {
                return true
            }
        }

        return await sendCommandViaRunningPlayerAppleScript(command)
    }

    public func fetchRunningPlayerMetadata(bundleId: String) async -> NowPlayingSnapshot? {
        guard bundleId == Self.appleMusicBundleId || bundleId == Self.spotifyBundleId else {
            return nil
        }

        let isRunning = await MainActor.run {
            self.isPlayerRunning(bundleIdentifier: bundleId)
        }
        guard isRunning else {
            return nil
        }

        let script: String
        let playerName: String
        let isSpotify = (bundleId == Self.spotifyBundleId)

        if isSpotify {
            playerName = "Spotify"
            script = """
            if application "Spotify" is running then
                tell application "Spotify"
                    set pState to (player state as string)
                    if pState is "stopped" then
                        return "stopped||||||"
                    end if
                    try
                        set tName to (name of current track as string)
                        set tArtist to (artist of current track as string)
                        set tAlbum to (album of current track as string)
                        set tDur to (duration of current track as string)
                        set tPos to (player position as string)
                        return pState & "|||" & tName & "|||" & tArtist & "|||" & tAlbum & "|||" & tDur & "|||" & tPos
                    on error
                        return "stopped||||||"
                    end try
                end tell
            end if
            return ""
            """
        } else {
            playerName = "Music"
            script = """
            if application "Music" is running then
                tell application "Music"
                    set pState to (player state as string)
                    if pState is "stopped" then
                        return "stopped||||||"
                    end if
                    try
                        set tName to (name of current track as string)
                        set tArtist to (artist of current track as string)
                        set tAlbum to (album of current track as string)
                        set tDur to (duration of current track as string)
                        set tPos to (player position as string)
                        return pState & "|||" & tName & "|||" & tArtist & "|||" & tAlbum & "|||" & tDur & "|||" & tPos
                    on error
                        return "stopped||||||"
                    end try
                end tell
            end if
            return ""
            """
        }

        let runner = self.scriptRunner
        let rawOutput: String? = await Task.detached(priority: .utility) {
            try? runner.execute(script: script)
        }.value

        guard let rawOutput else { return nil }
        return Self.parseAppleScriptMetadata(
            rawOutput,
            playerName: playerName,
            bundleIdentifier: bundleId,
            durationInMilliseconds: isSpotify
        )
    }

    // MARK: - Private Helpers

    private static func nxKeyCode(for command: MediaCommand) -> Int32 {
        switch command {
        case .playPause, .play, .pause:
            return nxKeyTypePlay
        case .nextTrack:
            return nxKeyTypeNext
        case .previousTrack:
            return nxKeyTypePrevious
        }
    }

    @MainActor
    private static func postSystemDefinedMediaKey(_ keyCode: Int32) -> Bool {
        let downFlags: Int = 0xA00
        let upFlags: Int = 0xB00

        guard let downEvent = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(downFlags)),
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: Int((keyCode << 16)) | downFlags,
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
            data1: Int((keyCode << 16)) | upFlags,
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

    private func sendCommandViaRunningPlayerAppleScript(_ command: MediaCommand) async -> Bool {
        let runningBundles: [String] = await MainActor.run {
            let candidates = [Self.appleMusicBundleId, Self.spotifyBundleId]
            return candidates.filter { self.isPlayerRunning(bundleIdentifier: $0) }
        }

        guard let targetBundle = runningBundles.first else {
            return false
        }

        let appName = (targetBundle == Self.spotifyBundleId) ? "Spotify" : "Music"
        let verb: String
        switch command {
        case .playPause:
            verb = "playpause"
        case .play:
            verb = "play"
        case .pause:
            verb = "pause"
        case .nextTrack:
            verb = "next track"
        case .previousTrack:
            verb = "previous track"
        }

        let script = """
        if application "\(appName)" is running then
            tell application "\(appName)" to \(verb)
            return "ok"
        end if
        return ""
        """

        let runner = self.scriptRunner
        let result: String? = await Task.detached(priority: .utility) {
            try? runner.execute(script: script)
        }.value
        return result?.trimmingCharacters(in: .whitespacesAndNewlines) == "ok"
    }

    internal static func parseAppleScriptMetadata(
        _ rawOutput: String,
        playerName: String,
        bundleIdentifier: String,
        durationInMilliseconds: Bool,
        now: Date = Date()
    ) -> NowPlayingSnapshot? {
        let trimmed = rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let parts = trimmed.components(separatedBy: "|||")
        guard !parts.isEmpty else { return nil }

        let stateToken = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let playbackState: MediaPlaybackState
        switch stateToken {
        case "playing":
            playbackState = .playing
        case "paused":
            playbackState = .paused
        case "stopped":
            return NowPlayingSnapshot(
                title: "",
                artist: nil,
                album: nil,
                playerName: playerName,
                bundleIdentifier: bundleIdentifier,
                playbackState: .stopped,
                durationSeconds: nil,
                elapsedSeconds: nil,
                isGenericSystemAudio: false,
                updatedAt: now
            )
        default:
            return nil
        }

        let title = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let artistRaw = parts.count > 2 ? parts[2].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let albumRaw = parts.count > 3 ? parts[3].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let rawDuration = parts.count > 4 ? Double(parts[4].trimmingCharacters(in: .whitespacesAndNewlines)) : nil
        let rawElapsed = parts.count > 5 ? Double(parts[5].trimmingCharacters(in: .whitespacesAndNewlines)) : nil

        let durationSeconds: Double?
        if let rawDuration {
            if durationInMilliseconds || rawDuration > 36_000 {
                durationSeconds = rawDuration / 1000.0
            } else {
                durationSeconds = rawDuration
            }
        } else {
            durationSeconds = nil
        }

        let elapsedSeconds: Double?
        if let rawElapsed {
            elapsedSeconds = rawElapsed > 36_000 ? (rawElapsed / 1000.0) : rawElapsed
        } else {
            elapsedSeconds = nil
        }

        let resolvedTitle = title.isEmpty ? playerName : title
        return NowPlayingSnapshot(
            title: resolvedTitle,
            artist: artistRaw.isEmpty ? nil : artistRaw,
            album: albumRaw.isEmpty ? nil : albumRaw,
            playerName: playerName,
            bundleIdentifier: bundleIdentifier,
            playbackState: playbackState,
            durationSeconds: durationSeconds,
            elapsedSeconds: elapsedSeconds,
            isGenericSystemAudio: false,
            updatedAt: now
        )
    }
}

/// Nonisolated CoreAudio and NotificationCenter resource holder for safe deterministic teardown.
private nonisolated final class MediaMonitorResourceBox: @unchecked Sendable {
    private let lock = NSLock()
    private let audioQueue = DispatchQueue(label: "com.omnidesk.liveactivities.coreaudio")

    private var distributedTokens: [NSObjectProtocol] = []
    private var workspaceTokens: [NSObjectProtocol] = []
    private var defaultDeviceBlock: AudioObjectPropertyListenerBlock?
    private var runningSomewhereBlock: AudioObjectPropertyListenerBlock?
    private var observedDeviceID: AudioDeviceID = AudioDeviceID(kAudioObjectUnknown)

    func addDistributedToken(_ token: NSObjectProtocol) {
        lock.lock()
        distributedTokens.append(token)
        lock.unlock()
    }

    func addWorkspaceToken(_ token: NSObjectProtocol) {
        lock.lock()
        workspaceTokens.append(token)
        lock.unlock()
    }

    func installCoreAudioListeners(onRunningChanged: @escaping @Sendable (Bool) -> Void) {
        lock.lock()
        defer { lock.unlock() }

        guard defaultDeviceBlock == nil else { return }

        var defaultDeviceAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let systemObjectID = AudioObjectID(kAudioObjectSystemObject)
        let defaultBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.handleDefaultOutputDeviceChanged(onRunningChanged: onRunningChanged)
        }

        let status = AudioObjectAddPropertyListenerBlock(
            systemObjectID,
            &defaultDeviceAddress,
            audioQueue,
            defaultBlock
        )
        if status == noErr {
            defaultDeviceBlock = defaultBlock
        }

        attachToCurrentDefaultDeviceLocked(onRunningChanged: onRunningChanged)
    }

    private func handleDefaultOutputDeviceChanged(onRunningChanged: @escaping @Sendable (Bool) -> Void) {
        lock.lock()
        detachDeviceListenerLocked()
        attachToCurrentDefaultDeviceLocked(onRunningChanged: onRunningChanged)
        let running = Self.queryIsDeviceRunningLocked(deviceID: observedDeviceID)
        lock.unlock()

        onRunningChanged(running)
    }

    private func attachToCurrentDefaultDeviceLocked(onRunningChanged: @escaping @Sendable (Bool) -> Void) {
        var defaultDeviceAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        let getStatus = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &defaultDeviceAddress,
            0,
            nil,
            &dataSize,
            &deviceID
        )

        guard getStatus == noErr, deviceID != AudioDeviceID(kAudioObjectUnknown) else {
            observedDeviceID = AudioDeviceID(kAudioObjectUnknown)
            return
        }

        observedDeviceID = deviceID

        var runningAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let runningBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.lock.lock()
            let currentID = self.observedDeviceID
            let running = Self.queryIsDeviceRunningLocked(deviceID: currentID)
            self.lock.unlock()
            onRunningChanged(running)
        }

        let addStatus = AudioObjectAddPropertyListenerBlock(
            deviceID,
            &runningAddress,
            audioQueue,
            runningBlock
        )
        if addStatus == noErr {
            runningSomewhereBlock = runningBlock
        }
    }

    private func detachDeviceListenerLocked() {
        guard observedDeviceID != AudioDeviceID(kAudioObjectUnknown),
              let block = runningSomewhereBlock else {
            observedDeviceID = AudioDeviceID(kAudioObjectUnknown)
            runningSomewhereBlock = nil
            return
        }

        var runningAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(observedDeviceID, &runningAddress, audioQueue, block)
        observedDeviceID = AudioDeviceID(kAudioObjectUnknown)
        runningSomewhereBlock = nil
    }

    private static func queryIsDeviceRunningLocked(deviceID: AudioDeviceID) -> Bool {
        guard deviceID != AudioDeviceID(kAudioObjectUnknown) else { return false }
        var runningAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var isRunning: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &runningAddress, 0, nil, &size, &isRunning)
        return status == noErr && isRunning != 0
    }

    deinit {
        lock.lock()
        let dist = distributedTokens
        let work = workspaceTokens
        let defBlock = defaultDeviceBlock
        distributedTokens.removeAll()
        workspaceTokens.removeAll()
        defaultDeviceBlock = nil
        detachDeviceListenerLocked()
        lock.unlock()

        for token in dist {
            DistributedNotificationCenter.default().removeObserver(token)
        }
        for token in work {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        if let defBlock {
            var defaultDeviceAddress = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &defaultDeviceAddress,
                audioQueue,
                defBlock
            )
        }
    }
}

/// Passive, zero-TCC-prompt Now Playing and System Audio monitor with universal media controls.
@MainActor
public final class MediaPlaybackMonitor: ObservableObject {

    public static let shared = MediaPlaybackMonitor()

    public static let appleMusicPlayerInfoNotification = "com.apple.Music.playerInfo"
    public static let legacyITunesPlayerInfoNotification = "com.apple.iTunes.playerInfo"
    public static let spotifyPlaybackNotification = "com.spotify.client.PlaybackStateChanged"

    @Published public private(set) var nowPlaying: NowPlayingSnapshot?

    private let mediaController: any SystemMediaControlling
    private let isTTSOutputActive: @MainActor @Sendable () -> Bool
    private let genericAudioDebounceSeconds: TimeInterval
    private let resources = MediaMonitorResourceBox()

    private var isSystemAudioRunning: Bool = false
    private var genericAudioDebounceTask: Task<Void, Never>?

    public init(
        mediaController: (any SystemMediaControlling)? = nil,
        isTTSOutputActive: (@MainActor @Sendable () -> Bool)? = nil,
        observeSystem: Bool = true,
        genericAudioDebounceSeconds: TimeInterval = 1.5
    ) {
        self.mediaController = mediaController ?? SystemMediaController()
        self.isTTSOutputActive = isTTSOutputActive ?? {
            WakeAcknowledgementPlayer.shared.isAudioOutputPlaying
        }
        self.genericAudioDebounceSeconds = max(0, genericAudioDebounceSeconds)

        if observeSystem {
            registerObservers()
        }
    }

    /// Sends a universal media transport command (`playPause`, `play`, `pause`, `nextTrack`, `previousTrack`).
    @discardableResult
    public func sendCommand(_ command: MediaCommand) async -> Bool {
        let succeeded = await mediaController.sendMediaCommand(command)
        if succeeded, var snapshot = nowPlaying {
            switch command {
            case .play:
                snapshot.playbackState = .playing
                snapshot.updatedAt = Date()
                nowPlaying = snapshot
            case .pause:
                snapshot.playbackState = .paused
                snapshot.updatedAt = Date()
                nowPlaying = snapshot
            case .playPause:
                if !snapshot.isGenericSystemAudio {
                    snapshot.playbackState = (snapshot.playbackState == .playing) ? .paused : .playing
                    snapshot.updatedAt = Date()
                    nowPlaying = snapshot
                }
            case .nextTrack, .previousTrack:
                break
            }
        }
        return succeeded
    }

    /// Explicitly queries already-running Music or Spotify instances for metadata without launching closed apps.
    @discardableResult
    public func syncRunningPlayersMetadata() async -> NowPlayingSnapshot? {
        let candidateBundleIds = ["com.apple.Music", "com.spotify.client"]
        for bundleId in candidateBundleIds {
            guard mediaController.isPlayerRunning(bundleIdentifier: bundleId) else { continue }
            if let snapshot = await mediaController.fetchRunningPlayerMetadata(bundleId: bundleId) {
                applySnapshot(snapshot)
                if snapshot.isActive {
                    return snapshot
                }
            }
        }
        return nowPlaying
    }

    /// Clears the current Now Playing state and cancels any pending generic audio promotion.
    public func clearNowPlaying() {
        genericAudioDebounceTask?.cancel()
        genericAudioDebounceTask = nil
        nowPlaying = nil
    }

    /// Pure parser translating Apple Music, iTunes, and Spotify distributed notification payloads into `NowPlayingSnapshot`.
    public nonisolated static func parseDistributedNotification(
        name: String,
        userInfo: [AnyHashable: Any]?,
        now: Date = Date()
    ) -> NowPlayingSnapshot? {
        let playerName: String
        let bundleIdentifier: String

        switch name {
        case appleMusicPlayerInfoNotification, legacyITunesPlayerInfoNotification:
            playerName = "Music"
            bundleIdentifier = "com.apple.Music"
        case spotifyPlaybackNotification:
            playerName = "Spotify"
            bundleIdentifier = "com.spotify.client"
        default:
            return nil
        }

        guard let info = userInfo else { return nil }

        let rawState = (info["Player State"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        let playbackState: MediaPlaybackState
        switch rawState {
        case "playing":
            playbackState = .playing
        case "paused":
            playbackState = .paused
        case "stopped":
            playbackState = .stopped
        default:
            return nil
        }

        let rawTitle = (info["Name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if playbackState == .stopped {
            return NowPlayingSnapshot(
                title: rawTitle,
                artist: nil,
                album: nil,
                playerName: playerName,
                bundleIdentifier: bundleIdentifier,
                playbackState: .stopped,
                durationSeconds: nil,
                elapsedSeconds: nil,
                isGenericSystemAudio: false,
                updatedAt: now
            )
        }

        let artist = (info["Artist"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let album = (info["Album"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let durationSeconds = extractDurationSeconds(from: info)
        let elapsedSeconds = extractNumericValue(from: info, keys: ["Playback Position", "Elapsed Time"])
            .map { $0 > 36_000 ? ($0 / 1000.0) : $0 }

        let resolvedTitle = rawTitle.isEmpty ? playerName : rawTitle
        return NowPlayingSnapshot(
            title: resolvedTitle,
            artist: (artist?.isEmpty == false) ? artist : nil,
            album: (album?.isEmpty == false) ? album : nil,
            playerName: playerName,
            bundleIdentifier: bundleIdentifier,
            playbackState: playbackState,
            durationSeconds: durationSeconds,
            elapsedSeconds: elapsedSeconds,
            isGenericSystemAudio: false,
            updatedAt: now
        )
    }

    /// Processes a CoreAudio output running-state transition with TTS exclusion and 1.5s debounce.
    public func handleSystemAudioRunningChanged(isRunning: Bool) {
        isSystemAudioRunning = isRunning

        if !isRunning {
            genericAudioDebounceTask?.cancel()
            genericAudioDebounceTask = nil
            if nowPlaying?.isGenericSystemAudio == true {
                nowPlaying = nil
            }
            return
        }

        // Exclude OmniDesk's own TTS speech/acknowledgement output
        if isTTSOutputActive() {
            return
        }

        // Preserve active dedicated Music/Spotify track metadata
        if let current = nowPlaying, !current.isGenericSystemAudio, current.playbackState == .playing {
            return
        }

        genericAudioDebounceTask?.cancel()
        let delayNanoseconds = UInt64(genericAudioDebounceSeconds * 1_000_000_000)

        genericAudioDebounceTask = Task { @MainActor [weak self] in
            if delayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: delayNanoseconds)
            }
            guard let self, !Task.isCancelled else { return }
            self.promoteGenericSystemAudioIfEligible()
        }
    }

    /// Applies an incoming distributed notification directly (useful for live events and deterministic unit tests).
    public func handleDistributedNotification(name: String, userInfo: [AnyHashable: Any]?) {
        guard let snapshot = Self.parseDistributedNotification(name: name, userInfo: userInfo) else {
            return
        }
        applySnapshot(snapshot)
    }

    /// Clears stale Now Playing state immediately when the owning player terminates.
    public func handleApplicationTerminated(bundleIdentifier: String?) {
        guard let terminatedId = bundleIdentifier else { return }
        guard let currentBundleId = nowPlaying?.bundleIdentifier else { return }

        let matchesDirect = (currentBundleId == terminatedId)
        let matchesLegacyMusic = (currentBundleId == "com.apple.Music" && terminatedId == "com.apple.iTunes")
        if matchesDirect || matchesLegacyMusic {
            clearNowPlaying()
        }
    }

    // MARK: - Private Helpers

    private func promoteGenericSystemAudioIfEligible() {
        guard isSystemAudioRunning else { return }
        guard !isTTSOutputActive() else { return }
        if let current = nowPlaying, !current.isGenericSystemAudio, current.playbackState == .playing {
            return
        }

        nowPlaying = NowPlayingSnapshot(
            title: "System Audio",
            artist: nil,
            album: nil,
            playerName: "System Audio",
            bundleIdentifier: nil,
            playbackState: .playing,
            durationSeconds: nil,
            elapsedSeconds: nil,
            isGenericSystemAudio: true,
            updatedAt: Date()
        )
    }

    private func applySnapshot(_ snapshot: NowPlayingSnapshot) {
        if snapshot.playbackState == .stopped {
            if nowPlaying?.bundleIdentifier == snapshot.bundleIdentifier || nowPlaying?.isGenericSystemAudio == true {
                nowPlaying = nil
            }
            return
        }

        genericAudioDebounceTask?.cancel()
        genericAudioDebounceTask = nil
        nowPlaying = snapshot
    }

    private func registerObservers() {
        let distributedCenter = DistributedNotificationCenter.default()
        let notificationNames = [
            Self.appleMusicPlayerInfoNotification,
            Self.legacyITunesPlayerInfoNotification,
            Self.spotifyPlaybackNotification
        ]

        for name in notificationNames {
            let token = distributedCenter.addObserver(
                forName: NSNotification.Name(name),
                object: nil,
                queue: .main
            ) { [weak self] notification in
                let notifName = notification.name.rawValue
                if let snapshot = Self.parseDistributedNotification(name: notifName, userInfo: notification.userInfo) {
                    Task { @MainActor [weak self] in
                        self?.applySnapshot(snapshot)
                    }
                }
            }
            resources.addDistributedToken(token)
        }

        let terminateToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleId = app?.bundleIdentifier
            Task { @MainActor [weak self] in
                self?.handleApplicationTerminated(bundleIdentifier: bundleId)
            }
        }
        resources.addWorkspaceToken(terminateToken)

        resources.installCoreAudioListeners { [weak self] isRunning in
            Task { @MainActor [weak self] in
                self?.handleSystemAudioRunningChanged(isRunning: isRunning)
            }
        }
    }

    private nonisolated static func extractDurationSeconds(from info: [AnyHashable: Any]) -> Double? {
        if let totalTimeMs = extractNumericValue(from: info, keys: ["Total Time"]) {
            return totalTimeMs > 0 ? (totalTimeMs / 1000.0) : nil
        }
        if let rawDuration = extractNumericValue(from: info, keys: ["Duration"]) {
            guard rawDuration > 0 else { return nil }
            return rawDuration > 36_000 ? (rawDuration / 1000.0) : rawDuration
        }
        return nil
    }

    private nonisolated static func extractNumericValue(from info: [AnyHashable: Any], keys: [String]) -> Double? {
        for key in keys {
            guard let raw = info[key] else { continue }
            if let dbl = raw as? Double { return dbl }
            if let intVal = raw as? Int { return Double(intVal) }
            if let num = raw as? NSNumber { return num.doubleValue }
            if let str = raw as? String, let parsed = Double(str.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return parsed
            }
        }
        return nil
    }
}
