//
//  LiveActivitiesAndFullscreenTests.swift
//  OmniDeskTests
//
//  Created by Dhruvil Patel on 15/12/26.
//

import Testing
import Foundation
import AppKit
import SwiftUI
import CoreGraphics
@testable import OmniDesk

// MARK: - Deterministic Mocks & Isolated Helpers

private nonisolated extension NSLock {
    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}

private nonisolated final class MockF4Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var currentDate: Date

    init(now: Date) {
        self.currentDate = now
    }

    var now: Date {
        get { lock.withLock { currentDate } }
        set { lock.withLock { currentDate = newValue } }
    }

    func advance(by seconds: TimeInterval) {
        lock.withLock {
            currentDate = currentDate.addingTimeInterval(seconds)
        }
    }
}

private nonisolated final class MockTTSOutputState: @unchecked Sendable {
    private let lock = NSLock()
    private var active: Bool

    init(isActive: Bool = false) {
        self.active = isActive
    }

    var isActive: Bool {
        get { lock.withLock { active } }
        set { lock.withLock { active = newValue } }
    }
}

private nonisolated final class MockSystemMediaController: SystemMediaControlling, @unchecked Sendable {
    private let lock = NSLock()
    private var _runningBundleIds: Set<String>
    private var _commandResult: Bool
    private var _metadataByBundleId: [String: NowPlayingSnapshot]
    private var _sentCommands: [MediaCommand] = []
    private var _queriedBundleIds: [String] = []

    init(
        runningBundleIds: Set<String> = [],
        commandResult: Bool = true,
        metadataByBundleId: [String: NowPlayingSnapshot] = [:]
    ) {
        self._runningBundleIds = runningBundleIds
        self._commandResult = commandResult
        self._metadataByBundleId = metadataByBundleId
    }

    var runningBundleIds: Set<String> {
        get { lock.withLock { _runningBundleIds } }
        set { lock.withLock { _runningBundleIds = newValue } }
    }

    var commandResult: Bool {
        get { lock.withLock { _commandResult } }
        set { lock.withLock { _commandResult = newValue } }
    }

    var metadataByBundleId: [String: NowPlayingSnapshot] {
        get { lock.withLock { _metadataByBundleId } }
        set { lock.withLock { _metadataByBundleId = newValue } }
    }

    var sentCommands: [MediaCommand] {
        lock.withLock { _sentCommands }
    }

    var queriedBundleIds: [String] {
        lock.withLock { _queriedBundleIds }
    }

    func isPlayerRunning(bundleIdentifier: String) -> Bool {
        lock.withLock { _runningBundleIds.contains(bundleIdentifier) }
    }

    func sendMediaCommand(_ command: MediaCommand) async -> Bool {
        lock.withLock {
            _sentCommands.append(command)
            return _commandResult
        }
    }

    func fetchRunningPlayerMetadata(bundleId: String) async -> NowPlayingSnapshot? {
        lock.withLock {
            _queriedBundleIds.append(bundleId)
            return _metadataByBundleId[bundleId]
        }
    }
}

private nonisolated final class MockEventStoreLiveReader: EventStoreLiveReading, @unchecked Sendable {
    private let lock = NSLock()
    private var _authorized: Bool
    private var _events: [UpcomingMeetingSnapshot]
    private var _fetchCallCount: Int = 0
    private var _capturedRanges: [(start: Date, end: Date)] = []

    init(authorized: Bool = false, events: [UpcomingMeetingSnapshot] = []) {
        self._authorized = authorized
        self._events = events
    }

    var authorized: Bool {
        get { lock.withLock { _authorized } }
        set { lock.withLock { _authorized = newValue } }
    }

    var events: [UpcomingMeetingSnapshot] {
        get { lock.withLock { _events } }
        set { lock.withLock { _events = newValue } }
    }

    var fetchCallCount: Int {
        lock.withLock { _fetchCallCount }
    }

    var capturedRanges: [(start: Date, end: Date)] {
        lock.withLock { _capturedRanges }
    }

    func isCalendarAuthorized() -> Bool {
        lock.withLock { _authorized }
    }

    func fetchEvents(from start: Date, to end: Date) -> [UpcomingMeetingSnapshot] {
        lock.withLock {
            _fetchCallCount += 1
            _capturedRanges.append((start: start, end: end))
            return _events
        }
    }
}

private nonisolated final class MockFullscreenDetector: FullscreenDetecting, @unchecked Sendable {
    private let lock = NSLock()
    private var _isFullscreen: Bool
    private var _checkCallCount: Int = 0

    init(isFullscreen: Bool = false) {
        self._isFullscreen = isFullscreen
    }

    var isFullscreen: Bool {
        get { lock.withLock { _isFullscreen } }
        set { lock.withLock { _isFullscreen = newValue } }
    }

    var checkCallCount: Int {
        lock.withLock { _checkCallCount }
    }

    func isCurrentSpaceFullscreen() async -> Bool {
        lock.withLock {
            _checkCallCount += 1
            return _isFullscreen
        }
    }
}

@MainActor
private struct F4IsolatedHarness {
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
private func makeF4IsolatedHarness(autoApproveLiveActivityTools: Bool = true) -> F4IsolatedHarness {
    let previousAuditData = UserDefaults.standard.data(forKey: "OmniDeskAuditLogs")
    let logURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("omnidesk_f4_audit_\(UUID().uuidString).jsonl")
    let gate = SafetyPolicyGate(
        autoApproveCursorDictation: true,
        autoApproveLiveActivityTools: autoApproveLiveActivityTools
    )
    let logger = AuditLogger(customLogURL: logURL)
    let handler = ActionHandler(policyGate: gate, auditLogger: logger)
    return F4IsolatedHarness(
        gate: gate,
        logger: logger,
        handler: handler,
        logFileURL: logURL,
        previousAuditData: previousAuditData
    )
}

@MainActor
private func waitUntil(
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

// MARK: - F4 Notch Live Activities, Media & Fullscreen Test Suite

@Suite(.serialized)
struct LiveActivitiesAndFullscreenTests {

    // MARK: 1. FocusTimerManager Wall-Clock Lifecycle, Pause, Resume, Add & Completion

    @MainActor
    @Test func testFocusTimerWallClockLifecyclePauseResumeAddAndCompletion() async throws {
        // Snapshot formatting & progress invariants
        let twentyFiveMin = FocusTimerSnapshot(totalDurationSeconds: 1500, remainingSeconds: 1500, state: .running)
        #expect(twentyFiveMin.formattedRemaining == "25:00")
        #expect(twentyFiveMin.progress == 0.0)

        let overOneHour = FocusTimerSnapshot(totalDurationSeconds: 3661, remainingSeconds: 3661, state: .running)
        #expect(overOneHour.formattedRemaining == "1:01:01")

        let partial = FocusTimerSnapshot(totalDurationSeconds: 100, remainingSeconds: 25, state: .running)
        #expect(abs(partial.progress - 0.75) < 0.0001)

        let zeroCompleted = FocusTimerSnapshot(totalDurationSeconds: 0, remainingSeconds: 0, state: .completed)
        #expect(zeroCompleted.progress == 1.0)
        let zeroRunning = FocusTimerSnapshot(totalDurationSeconds: 0, remainingSeconds: 0, state: .running)
        #expect(zeroRunning.progress == 0.0)

        // Wall-clock manager with injected clock (no sound, no wake observer)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = MockF4Clock(now: t0)
        let manager = FocusTimerManager(
            nowProvider: { clock.now },
            playCompletionSound: false,
            observeSystemWake: false
        )
        defer { manager.stopTimer() }

        var completedSnapshots: [FocusTimerSnapshot] = []
        manager.onTimerCompleted = { snapshot in
            completedSnapshots.append(snapshot)
        }

        #expect(manager.activeTimer == nil)
        #expect(manager.hasActiveTickTimer == false)

        // Blank label & minimum duration clamping
        let fallbackStarted = manager.startTimer(durationSeconds: 0, label: "   \n")
        #expect(fallbackStarted.label == "Focus")
        #expect(fallbackStarted.totalDurationSeconds == 1)
        #expect(fallbackStarted.remainingSeconds == 1)
        #expect(fallbackStarted.state == .running)
        #expect(manager.hasActiveTickTimer == true)

        // Start 10-minute Deep Work timer
        let started = manager.startTimer(durationSeconds: 600, label: "  Deep Work  ")
        #expect(started.label == "Deep Work")
        #expect(started.totalDurationSeconds == 600)
        #expect(started.remainingSeconds == 600)
        #expect(started.state == .running)
        #expect(started.targetEndDate == t0.addingTimeInterval(600))
        #expect(manager.hasActiveTickTimer == true)

        // Advance wall clock 125s and sync -> exact remaining without tick drift
        clock.advance(by: 125)
        manager.syncWallClock()
        #expect(manager.activeTimer?.state == .running)
        #expect(manager.activeTimer?.remainingSeconds == 475)
        #expect(manager.hasActiveTickTimer == true)

        // Pause preserves remaining seconds and stops tick timer
        manager.pauseTimer()
        #expect(manager.activeTimer?.state == .paused)
        #expect(manager.activeTimer?.remainingSeconds == 475)
        #expect(manager.activeTimer?.targetEndDate == nil)
        #expect(manager.hasActiveTickTimer == false)

        // Wall clock moving forward while paused must NOT count down
        clock.advance(by: 10_000)
        manager.syncWallClock()
        #expect(manager.activeTimer?.state == .paused)
        #expect(manager.activeTimer?.remainingSeconds == 475)

        // Add +5m while paused
        manager.addTime(seconds: 300)
        #expect(manager.activeTimer?.state == .paused)
        #expect(manager.activeTimer?.remainingSeconds == 775)
        #expect(manager.activeTimer?.totalDurationSeconds == 900)
        #expect(manager.hasActiveTickTimer == false)

        // Resume computes fresh wall-clock targetEndDate
        let resumeTime = clock.now
        manager.resumeTimer()
        #expect(manager.activeTimer?.state == .running)
        #expect(manager.activeTimer?.remainingSeconds == 775)
        #expect(manager.activeTimer?.targetEndDate == resumeTime.addingTimeInterval(775))
        #expect(manager.hasActiveTickTimer == true)

        // Advance 75s while running -> 700s left, then add +5m while running -> 1000s left
        clock.advance(by: 75)
        manager.syncWallClock()
        #expect(manager.activeTimer?.remainingSeconds == 700)

        manager.addTime(seconds: 300)
        #expect(manager.activeTimer?.state == .running)
        #expect(manager.activeTimer?.remainingSeconds == 1000)
        #expect(manager.activeTimer?.totalDurationSeconds == 1200)
        #expect(manager.activeTimer?.targetEndDate == clock.now.addingTimeInterval(1000))

        // Advance past deadline -> completes once and stops tick timer
        clock.advance(by: 1005)
        manager.syncWallClock()
        #expect(manager.activeTimer?.state == .completed)
        #expect(manager.activeTimer?.remainingSeconds == 0)
        #expect(manager.activeTimer?.targetEndDate == nil)
        #expect(manager.activeTimer?.completedAt == clock.now)
        #expect(manager.hasActiveTickTimer == false)
        #expect(completedSnapshots.count == 1)
        #expect(completedSnapshots.first?.label == "Deep Work")

        // Repeated sync while completed must not re-fire completion callback
        manager.syncWallClock()
        #expect(completedSnapshots.count == 1)

        // Adding positive seconds while completed restarts timer cleanly
        manager.addTime(seconds: 120)
        #expect(manager.activeTimer?.state == .running)
        #expect(manager.activeTimer?.totalDurationSeconds == 120)
        #expect(manager.activeTimer?.remainingSeconds == 120)
        #expect(manager.hasActiveTickTimer == true)

        // Subtracting more than remaining completes immediately
        manager.addTime(seconds: -300)
        #expect(manager.activeTimer?.state == .completed)
        #expect(manager.activeTimer?.remainingSeconds == 0)
        #expect(completedSnapshots.count == 2)

        // Dismiss completed banner clears state
        manager.dismissCompletedBanner()
        #expect(manager.activeTimer == nil)
        #expect(manager.hasActiveTickTimer == false)

        // Pausing after targetEndDate already elapsed completes immediately
        manager.startTimer(durationSeconds: 10, label: "Quick Sprint")
        clock.advance(by: 15)
        manager.pauseTimer()
        #expect(manager.activeTimer?.state == .completed)
        #expect(completedSnapshots.count == 3)

        // Stop clears active or completed timer
        manager.stopTimer()
        #expect(manager.activeTimer == nil)
        #expect(manager.hasActiveTickTimer == false)
    }

    // MARK: 2. MediaPlaybackMonitor Notifications, Termination & TTS Suppression

    @MainActor
    @Test func testMediaPlaybackMonitorNotificationsTerminationAndTTSSuppression() async throws {
        // 2a. Pure distributed notification parsing (Apple Music, Legacy iTunes, Spotify)
        let musicSnapshot = try #require(MediaPlaybackMonitor.parseDistributedNotification(
            name: MediaPlaybackMonitor.appleMusicPlayerInfoNotification,
            userInfo: [
                "Player State": "Playing",
                "Name": "Midnight City",
                "Artist": "M83",
                "Album": "Hurry Up, We're Dreaming",
                "Total Time": 243_000,
                "Playback Position": 42.5
            ]
        ))
        #expect(musicSnapshot.title == "Midnight City")
        #expect(musicSnapshot.artist == "M83")
        #expect(musicSnapshot.album == "Hurry Up, We're Dreaming")
        #expect(musicSnapshot.playerName == "Music")
        #expect(musicSnapshot.bundleIdentifier == "com.apple.Music")
        #expect(musicSnapshot.playbackState == .playing)
        #expect(musicSnapshot.durationSeconds == 243.0)
        #expect(musicSnapshot.elapsedSeconds == 42.5)
        #expect(musicSnapshot.isGenericSystemAudio == false)
        #expect(musicSnapshot.isActive == true)

        let legacyMusic = try #require(MediaPlaybackMonitor.parseDistributedNotification(
            name: MediaPlaybackMonitor.legacyITunesPlayerInfoNotification,
            userInfo: [
                "Player State": "Paused",
                "Name": "Clair de Lune"
            ]
        ))
        #expect(legacyMusic.playerName == "Music")
        #expect(legacyMusic.bundleIdentifier == "com.apple.Music")
        #expect(legacyMusic.playbackState == .paused)

        let spotifyFallbackTitle = try #require(MediaPlaybackMonitor.parseDistributedNotification(
            name: MediaPlaybackMonitor.spotifyPlaybackNotification,
            userInfo: [
                "Player State": " paused ",
                "Name": "   ",
                "Duration": 180_000
            ]
        ))
        #expect(spotifyFallbackTitle.title == "Spotify")
        #expect(spotifyFallbackTitle.playerName == "Spotify")
        #expect(spotifyFallbackTitle.bundleIdentifier == "com.spotify.client")
        #expect(spotifyFallbackTitle.playbackState == .paused)
        #expect(spotifyFallbackTitle.durationSeconds == 180.0)

        #expect(MediaPlaybackMonitor.parseDistributedNotification(
            name: "com.example.UnknownPlayer",
            userInfo: ["Player State": "Playing"]
        ) == nil)
        #expect(MediaPlaybackMonitor.parseDistributedNotification(
            name: MediaPlaybackMonitor.appleMusicPlayerInfoNotification,
            userInfo: ["Player State": "Buffering"]
        ) == nil)
        #expect(MediaPlaybackMonitor.parseDistributedNotification(
            name: MediaPlaybackMonitor.appleMusicPlayerInfoNotification,
            userInfo: nil
        ) == nil)

        // 2b. Pure AppleScript metadata parser
        let parsedSpotify = try #require(SystemMediaController.parseAppleScriptMetadata(
            "playing|||Time|||Hans Zimmer|||Inception|||275000|||15.0",
            playerName: "Spotify",
            bundleIdentifier: "com.spotify.client",
            durationInMilliseconds: true
        ))
        #expect(parsedSpotify.title == "Time")
        #expect(parsedSpotify.artist == "Hans Zimmer")
        #expect(parsedSpotify.album == "Inception")
        #expect(parsedSpotify.durationSeconds == 275.0)
        #expect(parsedSpotify.elapsedSeconds == 15.0)
        #expect(parsedSpotify.playbackState == .playing)

        let parsedStopped = try #require(SystemMediaController.parseAppleScriptMetadata(
            "stopped||||||",
            playerName: "Music",
            bundleIdentifier: "com.apple.Music",
            durationInMilliseconds: false
        ))
        #expect(parsedStopped.playbackState == .stopped)
        #expect(parsedStopped.isActive == false)
        #expect(SystemMediaController.parseAppleScriptMetadata(
            "",
            playerName: "Music",
            bundleIdentifier: "com.apple.Music",
            durationInMilliseconds: false
        ) == nil)

        // 2c. Isolated MediaPlaybackMonitor lifecycle (no OS observers, injected mock controller & TTS flag)
        let mockController = MockSystemMediaController()
        let ttsState = MockTTSOutputState(isActive: false)
        let monitor = MediaPlaybackMonitor(
            mediaController: mockController,
            isTTSOutputActive: { ttsState.isActive },
            observeSystem: false,
            genericAudioDebounceSeconds: 0.05
        )
        defer { monitor.clearNowPlaying() }

        monitor.handleDistributedNotification(
            name: MediaPlaybackMonitor.appleMusicPlayerInfoNotification,
            userInfo: ["Player State": "Playing", "Name": "Track One", "Artist": "Artist A"]
        )
        #expect(monitor.nowPlaying?.title == "Track One")
        #expect(monitor.nowPlaying?.playbackState == .playing)

        monitor.handleDistributedNotification(
            name: MediaPlaybackMonitor.appleMusicPlayerInfoNotification,
            userInfo: ["Player State": "Paused", "Name": "Track One", "Artist": "Artist A"]
        )
        #expect(monitor.nowPlaying?.playbackState == .paused)

        // Switching to Spotify; Music Stopped must NOT clobber active Spotify
        monitor.handleDistributedNotification(
            name: MediaPlaybackMonitor.spotifyPlaybackNotification,
            userInfo: ["Player State": "Playing", "Name": "Spotify Track", "Artist": "Artist B"]
        )
        #expect(monitor.nowPlaying?.bundleIdentifier == "com.spotify.client")

        monitor.handleDistributedNotification(
            name: MediaPlaybackMonitor.appleMusicPlayerInfoNotification,
            userInfo: ["Player State": "Stopped", "Name": "Track One"]
        )
        #expect(monitor.nowPlaying?.bundleIdentifier == "com.spotify.client")
        #expect(monitor.nowPlaying?.title == "Spotify Track")

        // 2d. Application termination cleanup
        monitor.handleApplicationTerminated(bundleIdentifier: "com.apple.Notes")
        #expect(monitor.nowPlaying?.bundleIdentifier == "com.spotify.client")

        monitor.handleApplicationTerminated(bundleIdentifier: "com.spotify.client")
        #expect(monitor.nowPlaying == nil)

        // Legacy iTunes termination also clears active Apple Music
        monitor.handleDistributedNotification(
            name: MediaPlaybackMonitor.appleMusicPlayerInfoNotification,
            userInfo: ["Player State": "Playing", "Name": "Legacy Check"]
        )
        #expect(monitor.nowPlaying != nil)
        monitor.handleApplicationTerminated(bundleIdentifier: "com.apple.iTunes")
        #expect(monitor.nowPlaying == nil)

        // 2e. TTS suppression & debounced CoreAudio generic system audio
        ttsState.isActive = true
        monitor.handleSystemAudioRunningChanged(isRunning: true)
        try? await Task.sleep(nanoseconds: 90_000_000)
        #expect(monitor.nowPlaying == nil)

        // If TTS starts mid-debounce window, promotion must be aborted
        ttsState.isActive = false
        monitor.handleSystemAudioRunningChanged(isRunning: true)
        ttsState.isActive = true
        try? await Task.sleep(nanoseconds: 90_000_000)
        #expect(monitor.nowPlaying == nil)
        monitor.handleSystemAudioRunningChanged(isRunning: false)

        // Non-TTS external audio promotes after debounce
        ttsState.isActive = false
        monitor.handleSystemAudioRunningChanged(isRunning: true)
        let promoted = await waitUntil { monitor.nowPlaying?.isGenericSystemAudio == true }
        #expect(promoted == true)
        #expect(monitor.nowPlaying?.title == "System Audio")
        #expect(monitor.nowPlaying?.playerName == "System Audio")
        #expect(monitor.nowPlaying?.playbackState == .playing)

        // Generic system audio ignores optimistic play/pause flip
        let genericToggleOK = await monitor.sendCommand(.playPause)
        #expect(genericToggleOK == true)
        #expect(monitor.nowPlaying?.playbackState == .playing)

        // Stopping CoreAudio clears generic system audio
        monitor.handleSystemAudioRunningChanged(isRunning: false)
        #expect(monitor.nowPlaying == nil)

        // Dedicated Music track is preserved across CoreAudio running transitions
        monitor.handleDistributedNotification(
            name: MediaPlaybackMonitor.appleMusicPlayerInfoNotification,
            userInfo: ["Player State": "Playing", "Name": "Dedicated Track"]
        )
        monitor.handleSystemAudioRunningChanged(isRunning: true)
        try? await Task.sleep(nanoseconds: 90_000_000)
        #expect(monitor.nowPlaying?.isGenericSystemAudio == false)
        #expect(monitor.nowPlaying?.title == "Dedicated Track")
        monitor.handleSystemAudioRunningChanged(isRunning: false)
        #expect(monitor.nowPlaying?.title == "Dedicated Track")
        monitor.clearNowPlaying()

        // 2f. Explicit syncRunningPlayersMetadata & optimistic transport commands
        let syncedSnapshot = NowPlayingSnapshot(
            title: "Starlight",
            artist: "Muse",
            album: "Black Holes and Revelations",
            playerName: "Spotify",
            bundleIdentifier: "com.spotify.client",
            playbackState: .playing
        )
        mockController.runningBundleIds = ["com.spotify.client"]
        mockController.metadataByBundleId = ["com.spotify.client": syncedSnapshot]

        let synced = await monitor.syncRunningPlayersMetadata()
        #expect(synced?.title == "Starlight")
        #expect(monitor.nowPlaying?.title == "Starlight")
        #expect(mockController.queriedBundleIds == ["com.spotify.client"])

        #expect(await monitor.sendCommand(.pause) == true)
        #expect(monitor.nowPlaying?.playbackState == .paused)

        #expect(await monitor.sendCommand(.play) == true)
        #expect(monitor.nowPlaying?.playbackState == .playing)

        #expect(await monitor.sendCommand(.playPause) == true)
        #expect(monitor.nowPlaying?.playbackState == .paused)

        #expect(await monitor.sendCommand(.nextTrack) == true)
        #expect(mockController.sentCommands == [.playPause, .pause, .play, .playPause, .nextTrack])
    }

    // MARK: 3. CalendarCountdownMonitor Authorization Guard & URL Sanitization

    @MainActor
    @Test func testCalendarCountdownMonitorAuthorizationGuardAndURLSanitization() async throws {
        // 3a. Strict HTTPS meeting URL sanitization
        #expect(UpcomingMeetingSnapshot.extractSafeMeetingURL(from: "https://zoom.us/j/99887766")?.absoluteString == "https://zoom.us/j/99887766")
        #expect(UpcomingMeetingSnapshot.extractSafeMeetingURL(from: "Join at https://meet.google.com/abc-defg-hij (code 42)")?.absoluteString == "https://meet.google.com/abc-defg-hij")
        #expect(UpcomingMeetingSnapshot.extractSafeMeetingURL(from: "http://evil.example/meet https://teams.microsoft.com/l/meetup-join/1")?.absoluteString == "https://teams.microsoft.com/l/meetup-join/1")

        #expect(UpcomingMeetingSnapshot.extractSafeMeetingURL(from: "http://insecure.example.com/room") == nil)
        #expect(UpcomingMeetingSnapshot.extractSafeMeetingURL(from: "javascript:alert(1)") == nil)
        #expect(UpcomingMeetingSnapshot.extractSafeMeetingURL(from: "file:///etc/passwd") == nil)
        #expect(UpcomingMeetingSnapshot.extractSafeMeetingURL(from: "data:text/html,<script>alert(1)</script>") == nil)
        #expect(UpcomingMeetingSnapshot.extractSafeMeetingURL(from: "https://") == nil)
        #expect(UpcomingMeetingSnapshot.extractSafeMeetingURL(from: "   \n") == nil)
        #expect(UpcomingMeetingSnapshot.extractSafeMeetingURL(from: nil) == nil)

        // 3b. Countdown label math
        let fixedNow = Date(timeIntervalSince1970: 1_800_100_000)
        let startedEvent = UpcomingMeetingSnapshot(
            id: "started",
            title: "Standup",
            startDate: fixedNow.addingTimeInterval(-60),
            endDate: fixedNow.addingTimeInterval(900)
        )
        #expect(startedEvent.countdownLabel(relativeTo: fixedNow) == "Now")

        let oneSecondAway = UpcomingMeetingSnapshot(
            id: "soon-1s",
            title: "Quick Sync",
            startDate: fixedNow.addingTimeInterval(1),
            endDate: fixedNow.addingTimeInterval(600)
        )
        #expect(oneSecondAway.countdownLabel(relativeTo: fixedNow) == "in 1m")

        let fifteenMinAway = UpcomingMeetingSnapshot(
            id: "soon-15m",
            title: "Design Review",
            startDate: fixedNow.addingTimeInterval(14 * 60 + 10),
            endDate: fixedNow.addingTimeInterval(3600)
        )
        #expect(fifteenMinAway.countdownLabel(relativeTo: fixedNow) == "in 15m")

        // 3c. Read-only authorization guard prevents EventKit queries when unauthorized
        let sampleMeetings: [UpcomingMeetingSnapshot] = [
            UpcomingMeetingSnapshot(
                id: "all-day",
                title: "Company Holiday",
                startDate: fixedNow.addingTimeInterval(120),
                endDate: fixedNow.addingTimeInterval(86_400),
                isAllDay: true
            ),
            UpcomingMeetingSnapshot(
                id: "already-ended",
                title: "Morning Sync",
                startDate: fixedNow.addingTimeInterval(-1800),
                endDate: fixedNow.addingTimeInterval(-60)
            ),
            UpcomingMeetingSnapshot(
                id: "outside-window",
                title: "Afternoon Sync",
                startDate: fixedNow.addingTimeInterval(25 * 60),
                endDate: fixedNow.addingTimeInterval(55 * 60)
            ),
            UpcomingMeetingSnapshot(
                id: "later-imminent",
                title: "Architecture Chat",
                startDate: fixedNow.addingTimeInterval(10 * 60),
                endDate: fixedNow.addingTimeInterval(40 * 60)
            ),
            UpcomingMeetingSnapshot(
                id: "soonest-imminent",
                title: "Product Sync",
                startDate: fixedNow.addingTimeInterval(4 * 60),
                endDate: fixedNow.addingTimeInterval(34 * 60),
                calendarTitle: "Work",
                meetingURL: URL(string: "https://meet.google.com/xyz-123")
            )
        ]

        let mockReader = MockEventStoreLiveReader(authorized: false, events: sampleMeetings)
        let monitor = CalendarCountdownMonitor(
            eventReader: mockReader,
            nowProvider: { fixedNow },
            observeSystem: false,
            leadMinutes: 15
        )
        #expect(monitor.isCalendarAccessGranted == false)
        #expect(monitor.nextMeeting == nil)
        #expect(monitor.countdownBadgeText == "")
        #expect(monitor.hasActiveRefreshTimer == false)
        #expect(mockReader.fetchCallCount == 0)

        // 3d. Authorized refresh filters out all-day/ended/out-of-window events and surfaces soonest meeting
        mockReader.authorized = true
        monitor.refresh()
        #expect(monitor.isCalendarAccessGranted == true)
        #expect(mockReader.fetchCallCount == 1)
        #expect(monitor.nextMeeting?.id == "soonest-imminent")
        #expect(monitor.countdownBadgeText == "in 4m")
        #expect(monitor.nextMeeting?.meetingURL?.absoluteString == "https://meet.google.com/xyz-123")

        // Setting leadMinutes to 0 or negative clamps to 0 and skips event queries
        monitor.leadMinutes = -5
        #expect(monitor.leadMinutes == 0)
        #expect(monitor.nextMeeting == nil)
        #expect(monitor.countdownBadgeText == "")
        #expect(mockReader.fetchCallCount == 1)

        // Expanding lead window to 30m captures the 25m meeting when imminent ones finish
        mockReader.events = [
            UpcomingMeetingSnapshot(
                id: "outside-window",
                title: "Afternoon Sync",
                startDate: fixedNow.addingTimeInterval(25 * 60),
                endDate: fixedNow.addingTimeInterval(55 * 60)
            )
        ]
        monitor.leadMinutes = 30
        #expect(monitor.nextMeeting?.id == "outside-window")
        #expect(monitor.countdownBadgeText == "in 25m")

        // Ongoing meeting that started 2 minutes ago surfaces as "Now"
        mockReader.events = [
            UpcomingMeetingSnapshot(
                id: "ongoing",
                title: "Live Triage",
                startDate: fixedNow.addingTimeInterval(-120),
                endDate: fixedNow.addingTimeInterval(1500)
            )
        ]
        monitor.refresh()
        #expect(monitor.nextMeeting?.id == "ongoing")
        #expect(monitor.countdownBadgeText == "Now")
    }

    // MARK: 4. FullscreenSpaceDetector Notch Coordinate Math & Monitor Debounce

    @MainActor
    @Test func testFullscreenSpaceDetectorNotchCoordinateMathAndMonitorDebounce() async throws {
        let primaryFrame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let primaryMaxY: CGFloat = 982
        let notchHeight: CGFloat = 32

        // Exact full display CG window
        #expect(SystemFullscreenDetector.isWindowRectFullscreen(
            windowRectInCGCoords: CGRect(x: 0, y: 0, width: 1512, height: 982),
            screenFrame: primaryFrame,
            notchHeight: notchHeight,
            primaryScreenMaxY: primaryMaxY,
            isStandardLayerZero: true,
            isOwnProcess: false
        ) == true)

        // Below-notch fullscreen window (starts at CG y = 32, height = 950) with notch slack
        #expect(SystemFullscreenDetector.isWindowRectFullscreen(
            windowRectInCGCoords: CGRect(x: 0, y: 32, width: 1512, height: 950),
            screenFrame: primaryFrame,
            notchHeight: notchHeight,
            primaryScreenMaxY: primaryMaxY,
            isStandardLayerZero: true,
            isOwnProcess: false
        ) == true)

        // Same below-notch window with notchHeight == 0 (AX trusted & AXFullScreen == false -> Desktop Fill/Zoom) must NOT trigger fullscreen
        #expect(SystemFullscreenDetector.isWindowRectFullscreen(
            windowRectInCGCoords: CGRect(x: 0, y: 32, width: 1512, height: 950),
            screenFrame: primaryFrame,
            notchHeight: 0,
            primaryScreenMaxY: primaryMaxY,
            isStandardLayerZero: true,
            isOwnProcess: false
        ) == false)

        // Half-width window, non-standard layer, own PID, and degenerate rects must return false
        #expect(SystemFullscreenDetector.isWindowRectFullscreen(
            windowRectInCGCoords: CGRect(x: 0, y: 32, width: 756, height: 950),
            screenFrame: primaryFrame,
            notchHeight: notchHeight,
            primaryScreenMaxY: primaryMaxY,
            isStandardLayerZero: true,
            isOwnProcess: false
        ) == false)
        #expect(SystemFullscreenDetector.isWindowRectFullscreen(
            windowRectInCGCoords: CGRect(x: 0, y: 0, width: 1512, height: 982),
            screenFrame: primaryFrame,
            notchHeight: notchHeight,
            primaryScreenMaxY: primaryMaxY,
            isStandardLayerZero: false,
            isOwnProcess: false
        ) == false)
        #expect(SystemFullscreenDetector.isWindowRectFullscreen(
            windowRectInCGCoords: CGRect(x: 0, y: 0, width: 1512, height: 982),
            screenFrame: primaryFrame,
            notchHeight: notchHeight,
            primaryScreenMaxY: primaryMaxY,
            isStandardLayerZero: true,
            isOwnProcess: true
        ) == false)
        #expect(SystemFullscreenDetector.isWindowRectFullscreen(
            windowRectInCGCoords: CGRect(x: 0, y: 0, width: 80, height: 80),
            screenFrame: primaryFrame,
            notchHeight: notchHeight,
            primaryScreenMaxY: primaryMaxY,
            isStandardLayerZero: true,
            isOwnProcess: false
        ) == false)

        // Secondary external display to the right and taller than primary display:
        // AppKit (1512, 0, 1920, 1080) maps to CG (1512, primaryMaxY - 1080 = -98, 1920, 1080)
        let secondaryFrame = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        #expect(SystemFullscreenDetector.isWindowRectFullscreen(
            windowRectInCGCoords: CGRect(x: 1512, y: -98, width: 1920, height: 1080),
            screenFrame: secondaryFrame,
            notchHeight: 0,
            primaryScreenMaxY: primaryMaxY,
            isStandardLayerZero: true,
            isOwnProcess: false
        ) == true)
        #expect(SystemFullscreenDetector.isWindowRectFullscreen(
            windowRectInCGCoords: CGRect(x: 0, y: 0, width: 1512, height: 982),
            screenFrame: secondaryFrame,
            notchHeight: 0,
            primaryScreenMaxY: primaryMaxY,
            isStandardLayerZero: true,
            isOwnProcess: false
        ) == false)

        // Desktop-Fill window below visible 33pt macOS menu bar on 1470x956 notched display
        // (e.g. Ghostty at CG y=33, height=923 with visibleFrame.maxY=923) must yield 0 notch slack
        // so it never falsely triggers fullscreen auto-hide and blocks notch hover.
        let macBookFrame = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let desktopFillWindow = CGRect(x: 0, y: 33, width: 1470, height: 923)
        let desktopFillSlack = SystemFullscreenDetector.effectiveNotchSlack(
            windowRectInCGCoords: desktopFillWindow,
            screenFrame: macBookFrame,
            visibleScreenMaxY: 923,
            baseNotchHeight: 32,
            primaryScreenMaxY: 956,
            ownerPID: 500,
            frontmostExternalPID: 500
        )
        #expect(desktopFillSlack == 0)
        #expect(SystemFullscreenDetector.isWindowRectFullscreen(
            windowRectInCGCoords: desktopFillWindow,
            screenFrame: macBookFrame,
            notchHeight: desktopFillSlack,
            primaryScreenMaxY: 956,
            isStandardLayerZero: true,
            isOwnProcess: false
        ) == false)

        // Background non-frontmost window or OmniDesk frontmost (frontmostExternalPID == nil) yields 0 slack
        #expect(SystemFullscreenDetector.effectiveNotchSlack(
            windowRectInCGCoords: CGRect(x: 0, y: 32, width: 1470, height: 924),
            screenFrame: macBookFrame,
            visibleScreenMaxY: 923,
            baseNotchHeight: 32,
            primaryScreenMaxY: 956,
            ownerPID: 500,
            frontmostExternalPID: 999
        ) == 0)
        #expect(SystemFullscreenDetector.effectiveNotchSlack(
            windowRectInCGCoords: CGRect(x: 0, y: 32, width: 1470, height: 924),
            screenFrame: macBookFrame,
            visibleScreenMaxY: 923,
            baseNotchHeight: 32,
            primaryScreenMaxY: 956,
            ownerPID: 500,
            frontmostExternalPID: nil
        ) == 0)

        // Actual below-notch fullscreen app (CG y=32, appKitTopY=924 > visibleMaxY=923) owned by frontmost PID keeps notch slack
        let belowNotchFullscreenWindow = CGRect(x: 0, y: 32, width: 1470, height: 924)
        let activeFullscreenSlack = SystemFullscreenDetector.effectiveNotchSlack(
            windowRectInCGCoords: belowNotchFullscreenWindow,
            screenFrame: macBookFrame,
            visibleScreenMaxY: 923,
            baseNotchHeight: 32,
            primaryScreenMaxY: 956,
            ownerPID: 500,
            frontmostExternalPID: 500
        )
        #expect(activeFullscreenSlack == 32)
        #expect(SystemFullscreenDetector.isWindowRectFullscreen(
            windowRectInCGCoords: belowNotchFullscreenWindow,
            screenFrame: macBookFrame,
            notchHeight: activeFullscreenSlack,
            primaryScreenMaxY: 956,
            isStandardLayerZero: true,
            isOwnProcess: false
        ) == true)

        // FullscreenSpaceMonitor debounce & immediate refresh
        let mockDetector = MockFullscreenDetector(isFullscreen: true)
        let monitor = FullscreenSpaceMonitor(
            detector: mockDetector,
            debounceSeconds: 0.08,
            observeSystem: false
        )
        #expect(monitor.isFullscreenActive == false)
        #expect(mockDetector.checkCallCount == 0)

        // Rapid burst of triggers coalesces into a single detector probe
        monitor.scheduleDebouncedRefresh()
        monitor.scheduleDebouncedRefresh()
        monitor.scheduleDebouncedRefresh()
        monitor.scheduleDebouncedRefresh()
        #expect(mockDetector.checkCallCount == 0)

        let debouncedCompleted = await waitUntil {
            mockDetector.checkCallCount == 1 && monitor.isFullscreenActive == true
        }
        #expect(debouncedCompleted == true)
        #expect(mockDetector.checkCallCount == 1)
        #expect(monitor.isFullscreenActive == true)

        // Immediate refresh updates state synchronously upon await
        mockDetector.isFullscreen = false
        let immediateResult = await monitor.refreshNow()
        #expect(immediateResult == false)
        #expect(monitor.isFullscreenActive == false)
        #expect(mockDetector.checkCallCount == 2)
    }

    // MARK: 5. DynamicIslandPanel Fullscreen Auto-Hide, Summon Override & Wing Bounds

    @MainActor
    @Test func testDynamicIslandPanelFullscreenAutoHideSummonOverrideAndWingBounds() async throws {
        _ = MainViewModel.shared

        let controller = DynamicIslandPanelController.shared
        let behaviorDefaultsKey = DynamicIslandPanelController.fullscreenBehaviorDefaultsKey
        let previousBehaviorDefaults = UserDefaults.standard.object(forKey: behaviorDefaultsKey)
        let previousBehavior = controller.fullscreenBehavior
        let previousFullscreen = controller.isFullscreenSpaceActive
        let previousWingWidth = controller.collapsedWingWidth
        let previousCommandInputActive = controller.isCommandInputActive
        let previousVoiceState = VoiceActivationEngine.shared.state

        let shouldKeepVoiceReset: Bool
        switch previousVoiceState {
        case .awake, .recording, .processing, .awaitingApproval:
            shouldKeepVoiceReset = true
            VoiceActivationEngine.shared.transition(to: .listening)
        default:
            shouldKeepVoiceReset = false
        }

        defer {
            controller.setCommandInputActive(previousCommandInputActive)
            controller.setExpanded(false, reason: .collapsed)
            controller.updateFullscreenState(previousFullscreen)
            controller.fullscreenBehavior = previousBehavior
            controller.updateLiveActivityWings(requestedWidth: previousWingWidth)
            controller.repositionPanel(animated: false)
            if shouldKeepVoiceReset {
                VoiceActivationEngine.shared.transition(to: previousVoiceState)
            }
            if let previousBehaviorDefaults {
                UserDefaults.standard.set(previousBehaviorDefaults, forKey: behaviorDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: behaviorDefaultsKey)
            }
        }

        #expect(SafetyPolicyGate.shared.activeRequest == nil)
        controller.start()
        let panel = try #require(controller.activePanel)
        let screen = try #require(NSScreen.main ?? NSScreen.screens.first)

        // Normalize baseline before running transitions
        controller.setCommandInputActive(false)
        controller.setExpanded(false, reason: .collapsed)
        controller.updateFullscreenState(false)
        controller.fullscreenBehavior = .autoHide
        controller.updateLiveActivityWings(requestedWidth: 0)
        controller.repositionPanel(animated: false)

        #expect(controller.isHiddenForFullscreen == false)
        #expect(panel.isVisible == true)
        #expect(controller.effectiveCollapsedSize(on: screen) == controller.targetCollapsedSize(on: screen))

        // 5a. Auto-hide hides panel in fullscreen and blocks hover summon
        controller.updateFullscreenState(true)
        #expect(controller.isFullscreenSpaceActive == true)
        #expect(controller.isHiddenForFullscreen == true)
        #expect(panel.isVisible == false)

        controller.setExpanded(true, reason: .hover)
        #expect(controller.isExpanded == false)
        #expect(controller.isHiddenForFullscreen == true)

        controller.evaluatePointerLocation(NSPoint(x: panel.frame.midX, y: panel.frame.midY))
        #expect(controller.isCursorInsideNotch == false)

        // 5b. Urgent prompt summon overrides auto-hide until user collapses
        controller.revealForUrgentPrompt()
        #expect(controller.isHiddenForFullscreen == false)
        #expect(controller.isExpanded == true)
        #expect(controller.expansionReason == .pinned)
        #expect(panel.isVisible == true)

        controller.setExpanded(false, reason: .collapsed)
        #expect(controller.isExpanded == false)
        #expect(controller.isHiddenForFullscreen == true)
        #expect(panel.isVisible == false)

        // 5c. suppressHoverOnly keeps panel visible, blocks hover, allows pinned click
        controller.fullscreenBehavior = .suppressHoverOnly
        #expect(controller.isHiddenForFullscreen == false)
        #expect(panel.isVisible == true)

        controller.setExpanded(true, reason: .hover)
        #expect(controller.isExpanded == false)

        controller.setExpanded(true, reason: .pinned)
        #expect(controller.isExpanded == true)
        #expect(controller.expansionReason == .pinned)

        controller.setExpanded(false, reason: .collapsed)
        #expect(controller.isHiddenForFullscreen == false)
        #expect(panel.isVisible == true)

        // 5d. alwaysShow permits hover; downgrading mode collapses hover (and hides for autoHide)
        controller.fullscreenBehavior = .alwaysShow
        controller.setExpanded(true, reason: .hover)
        #expect(controller.isExpanded == true)
        #expect(controller.expansionReason == .hover)
        #expect(panel.isVisible == true)

        controller.fullscreenBehavior = .suppressHoverOnly
        #expect(controller.isExpanded == false)
        #expect(controller.expansionReason == .collapsed)
        #expect(controller.isHiddenForFullscreen == false)

        controller.fullscreenBehavior = .alwaysShow
        controller.setExpanded(true, reason: .hover)
        #expect(controller.isExpanded == true)

        controller.fullscreenBehavior = .autoHide
        #expect(controller.isExpanded == false)
        #expect(controller.isHiddenForFullscreen == true)
        #expect(panel.isVisible == false)

        // 5e. Exiting fullscreen restores visibility cleanly
        controller.updateFullscreenState(false)
        #expect(controller.isFullscreenSpaceActive == false)
        #expect(controller.isHiddenForFullscreen == false)
        #expect(panel.isVisible == true)

        // 5f. Collapsed wing bounds clamping & effectiveCollapsedSize math
        #expect(controller.clampedWingWidth(requested: 0, on: screen) == 0)
        #expect(controller.clampedWingWidth(requested: -20, on: screen) == 0)

        let wing76 = controller.clampedWingWidth(requested: 76, on: screen)
        #expect(wing76 > 0 && wing76 <= 82)
        let wingOversized = controller.clampedWingWidth(requested: 500, on: screen)
        #expect(wingOversized <= 82)

        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let safeSide = max(28, floor(min(left.width, right.width) * 0.35))
            #expect(wingOversized <= safeSide)
        }

        let baseSize = controller.targetCollapsedSize(on: screen)
        controller.updateLiveActivityWings(requestedWidth: 76)
        #expect(controller.collapsedWingWidth == wing76)
        let expandedWingSize = controller.effectiveCollapsedSize(on: screen)
        if screen.hasHardwareNotch {
            #expect(expandedWingSize.width == baseSize.width + (wing76 * 2))
        } else {
            #expect(expandedWingSize.width == baseSize.width + wing76)
        }
        #expect(expandedWingSize.height == baseSize.height)

        controller.updateLiveActivityWings(requestedWidth: 0)
        controller.repositionPanel(animated: false)
        #expect(controller.collapsedWingWidth == 0)
        #expect(controller.effectiveCollapsedSize(on: screen) == baseSize)

        // 5g. MainViewModel wing calculation & isolated reactive forwarding
        #expect(MainViewModel.computeRequestedWingWidth(
            enableNotchLiveActivities: false,
            showCollapsedNotchWings: true,
            hasActiveTimer: true,
            hasActiveMedia: true,
            hasUpcomingMeeting: true
        ) == 0)
        #expect(MainViewModel.computeRequestedWingWidth(
            enableNotchLiveActivities: true,
            showCollapsedNotchWings: false,
            hasActiveTimer: true,
            hasActiveMedia: false,
            hasUpcomingMeeting: false
        ) == 0)
        #expect(MainViewModel.computeRequestedWingWidth(
            enableNotchLiveActivities: true,
            showCollapsedNotchWings: true,
            hasActiveTimer: false,
            hasActiveMedia: false,
            hasUpcomingMeeting: false
        ) == 0)
        #expect(MainViewModel.computeRequestedWingWidth(
            enableNotchLiveActivities: true,
            showCollapsedNotchWings: true,
            hasActiveTimer: true,
            hasActiveMedia: false,
            hasUpcomingMeeting: false
        ) == 76)

        let harness = makeF4IsolatedHarness(autoApproveLiveActivityTools: true)
        defer { harness.cleanup() }

        let isolatedPanelController = DynamicIslandPanelController()
        let isolatedFullscreenDetector = MockFullscreenDetector(isFullscreen: false)
        let isolatedFullscreenMonitor = FullscreenSpaceMonitor(
            detector: isolatedFullscreenDetector,
            debounceSeconds: 0.02,
            observeSystem: false
        )
        let isolatedTimer = FocusTimerManager(playCompletionSound: false, observeSystemWake: false)
        defer { isolatedTimer.stopTimer() }
        let isolatedMedia = MediaPlaybackMonitor(
            mediaController: MockSystemMediaController(),
            isTTSOutputActive: { false },
            observeSystem: false
        )
        defer { isolatedMedia.clearNowPlaying() }
        let isolatedCalendar = CalendarCountdownMonitor(
            eventReader: MockEventStoreLiveReader(authorized: false),
            observeSystem: false,
            leadMinutes: 15
        )
        let viewModel = MainViewModel(
            focusTimerManager: isolatedTimer,
            mediaPlaybackMonitor: isolatedMedia,
            calendarCountdownMonitor: isolatedCalendar,
            fullscreenSpaceMonitor: isolatedFullscreenMonitor,
            panelController: isolatedPanelController,
            actionHandler: harness.handler
        )
        viewModel.enableNotchLiveActivities = true
        viewModel.showCollapsedNotchWings = true
        viewModel.calendarLeadMinutes = 15

        isolatedTimer.startTimer(durationSeconds: 300, label: "Deep Focus")
        let wingUpdated = await waitUntil {
            viewModel.liveActivityWingWidth == 76 && isolatedPanelController.collapsedWingWidth > 0
        }
        #expect(wingUpdated == true)

        isolatedFullscreenDetector.isFullscreen = true
        _ = await isolatedFullscreenMonitor.refreshNow()
        let fullscreenForwarded = await waitUntil {
            isolatedPanelController.isFullscreenSpaceActive == true
                && isolatedPanelController.isHiddenForFullscreen == true
        }
        #expect(fullscreenForwarded == true)
    }

    // MARK: 6. LiveActivitiesConnector, ActionHandler, SafetyPolicyGate & MCPServerBridge

    @MainActor
    @Test func testLiveActivitiesConnectorActionHandlerSafetyGateAndMCPBridge() async throws {
        // 6a. ActionHandler.shared registration & Groq JSON Schema validation
        let sharedHandler = ActionHandler.shared
        let sharedConnector = try #require(sharedHandler.connector(for: LiveActivitiesConnector.connectorId))
        #expect(sharedConnector.id == LiveActivitiesConnector.connectorId)
        #expect(sharedConnector.displayName == "Notch Live Activities & Media")
        #expect(Set(sharedConnector.tools.map(\.name)) == Set([
            "live_activity_status",
            "live_activity_timer_start",
            "live_activity_timer_control",
            "live_activity_media_control"
        ]))

        let statusTool = try #require(sharedConnector.tools.first { $0.name == "live_activity_status" })
        let timerStartTool = try #require(sharedConnector.tools.first { $0.name == "live_activity_timer_start" })
        let timerControlTool = try #require(sharedConnector.tools.first { $0.name == "live_activity_timer_control" })
        let mediaControlTool = try #require(sharedConnector.tools.first { $0.name == "live_activity_media_control" })

        #expect(statusTool.riskLevel == .safeReadOnly)
        #expect(timerStartTool.riskLevel == .reversibleWrite)
        #expect(timerControlTool.riskLevel == .reversibleWrite)
        #expect(mediaControlTool.riskLevel == .reversibleWrite)

        let groqPayload = sharedHandler.groqToolsPayload()
        #expect(JSONSerialization.isValidJSONObject(groqPayload))
        let requiredByTool: [String: [String]] = [
            "live_activity_status": [],
            "live_activity_timer_start": [],
            "live_activity_timer_control": ["action"],
            "live_activity_media_control": ["action"]
        ]
        for (toolName, expectedRequired) in requiredByTool {
            let entry = try #require(groqPayload.first {
                ($0["function"] as? [String: Any])?["name"] as? String == toolName
            })
            let fn = try #require(entry["function"] as? [String: Any])
            let params = try #require(fn["parameters"] as? [String: Any])
            #expect(params["required"] as? [String] == expectedRequired)
        }

        // 6b. Isolated connector execution with mocked monitors (zero TCC / zero live OS playback)
        let fixedNow = Date(timeIntervalSince1970: 1_800_200_000)
        let clock = MockF4Clock(now: fixedNow)
        let timerManager = FocusTimerManager(
            nowProvider: { clock.now },
            playCompletionSound: false,
            observeSystemWake: false
        )
        defer { timerManager.stopTimer() }

        let mockMedia = MockSystemMediaController(
            runningBundleIds: ["com.spotify.client"],
            commandResult: true,
            metadataByBundleId: [
                "com.spotify.client": NowPlayingSnapshot(
                    title: "Interstellar",
                    artist: "Hans Zimmer",
                    playerName: "Spotify",
                    bundleIdentifier: "com.spotify.client",
                    playbackState: .playing
                )
            ]
        )
        let mediaMonitor = MediaPlaybackMonitor(
            mediaController: mockMedia,
            isTTSOutputActive: { false },
            observeSystem: false
        )
        defer { mediaMonitor.clearNowPlaying() }

        let meetingURL = try #require(URL(string: "https://zoom.us/j/123456789"))
        let mockCalendarReader = MockEventStoreLiveReader(
            authorized: true,
            events: [
                UpcomingMeetingSnapshot(
                    id: "mtg-1",
                    title: "Team Sync",
                    startDate: fixedNow.addingTimeInterval(360),
                    endDate: fixedNow.addingTimeInterval(2160),
                    calendarTitle: "Work",
                    meetingURL: meetingURL
                )
            ]
        )
        let calendarMonitor = CalendarCountdownMonitor(
            eventReader: mockCalendarReader,
            nowProvider: { clock.now },
            observeSystem: false,
            leadMinutes: 15
        )

        let connector = LiveActivitiesConnector(
            timerManager: timerManager,
            mediaMonitor: mediaMonitor,
            calendarMonitor: calendarMonitor
        )
        #expect(await connector.checkPermissionState() == .authorized)
        #expect(await connector.requestPermissions() == true)

        // Status before timer/media start (meeting only)
        let initialStatus = try await connector.execute(toolName: "live_activity_status", arguments: [:])
        #expect(initialStatus.success == true)
        if case .dictionary(let timerDict)? = initialStatus.data?["timer"] {
            #expect(timerDict["active"] == .bool(false))
        } else {
            Issue.record("Expected timer dictionary in live_activity_status")
        }
        if case .dictionary(let meetingDict)? = initialStatus.data?["upcoming_meeting"] {
            #expect(meetingDict["active"] == .bool(true))
            #expect(meetingDict["title"] == .string("Team Sync"))
            #expect(meetingDict["meeting_url"] == .string("https://zoom.us/j/123456789"))
        } else {
            Issue.record("Expected upcoming_meeting dictionary in live_activity_status")
        }

        // Start timer + validation checks
        let startResult = try await connector.execute(
            toolName: "live_activity_timer_start",
            arguments: ["duration_minutes": 25, "label": "Sprint"]
        )
        #expect(startResult.success == true)
        #expect(startResult.data?["state"] == .string("running"))
        #expect(startResult.data?["formatted_remaining"] == .string("25:00"))
        #expect(startResult.data?["total_duration_seconds"] == .int(1500))

        await #expect(throws: ConnectorError.self) {
            _ = try await connector.execute(toolName: "live_activity_timer_start", arguments: [:])
        }
        await #expect(throws: ConnectorError.self) {
            _ = try await connector.execute(toolName: "live_activity_timer_start", arguments: ["duration_seconds": 0])
        }
        await #expect(throws: ConnectorError.self) {
            _ = try await connector.execute(toolName: "live_activity_timer_start", arguments: ["duration_seconds": 90_000])
        }

        // Control timer: pause -> add_minutes -> resume -> stop
        let pauseRes = try await connector.execute(toolName: "live_activity_timer_control", arguments: ["action": "pause"])
        #expect(pauseRes.data?["state"] == .string("paused"))
        await #expect(throws: ConnectorError.self) {
            _ = try await connector.execute(toolName: "live_activity_timer_control", arguments: ["action": "pause"])
        }

        let addRes = try await connector.execute(
            toolName: "live_activity_timer_control",
            arguments: ["action": "add_minutes", "minutes": 5]
        )
        #expect(addRes.data?["remaining_seconds"] == .int(1800))
        #expect(addRes.data?["formatted_remaining"] == .string("30:00"))
        await #expect(throws: ConnectorError.self) {
            _ = try await connector.execute(
                toolName: "live_activity_timer_control",
                arguments: ["action": "add_minutes", "minutes": -1]
            )
        }

        let resumeRes = try await connector.execute(toolName: "live_activity_timer_control", arguments: ["action": "resume"])
        #expect(resumeRes.data?["state"] == .string("running"))
        await #expect(throws: ConnectorError.self) {
            _ = try await connector.execute(toolName: "live_activity_timer_control", arguments: ["action": "resume"])
        }

        // Media sync & playback controls
        let syncRes = try await connector.execute(
            toolName: "live_activity_media_control",
            arguments: ["action": "sync_metadata"]
        )
        #expect(syncRes.success == true)
        #expect(syncRes.data?["title"] == .string("Interstellar"))
        #expect(syncRes.data?["artist"] == .string("Hans Zimmer"))

        let nextRes = try await connector.execute(
            toolName: "live_activity_media_control",
            arguments: ["action": "next"]
        )
        #expect(nextRes.success == true)
        #expect(nextRes.data?["dispatched"] == .bool(true))

        // Full populated live_activity_status
        let fullStatus = try await connector.execute(toolName: "live_activity_status", arguments: [:])
        #expect(fullStatus.success == true)
        if case .dictionary(let mediaDict)? = fullStatus.data?["media"] {
            #expect(mediaDict["active"] == .bool(true))
            #expect(mediaDict["title"] == .string("Interstellar"))
        } else {
            Issue.record("Expected active media dictionary in live_activity_status")
        }

        // Failure path when mock media dispatch returns false
        mockMedia.commandResult = false
        let failedMedia = try await connector.execute(
            toolName: "live_activity_media_control",
            arguments: ["action": "play_pause"]
        )
        #expect(failedMedia.success == false)
        mockMedia.commandResult = true

        await #expect(throws: ConnectorError.self) {
            _ = try await connector.execute(toolName: "live_activity_media_control", arguments: ["action": "rewind"])
        }

        // Stop timer and verify targetNotFound on subsequent control
        let stopRes = try await connector.execute(toolName: "live_activity_timer_control", arguments: ["action": "stop"])
        #expect(stopRes.data?["active"] == .bool(false))
        await #expect(throws: ConnectorError.self) {
            _ = try await connector.execute(toolName: "live_activity_timer_control", arguments: ["action": "pause"])
        }
        await #expect(throws: ConnectorError.self) {
            _ = try await connector.execute(toolName: "live_activity_unknown", arguments: [:])
        }

        // 6c. SafetyPolicyGate evaluation & human-readable descriptions
        let gate = SafetyPolicyGate(autoApproveLiveActivityTools: true)
        gate.autoApproveReversibleActions = false
        defer { gate.abortAllPendingRequests() }

        #expect(await gate.evaluatePolicy(connector: connector, tool: statusTool, arguments: [:]) == .autoApproved)
        #expect(await gate.evaluatePolicy(connector: connector, tool: timerStartTool, arguments: ["duration_minutes": 25]) == .autoApproved)
        #expect(await gate.evaluatePolicy(connector: connector, tool: timerControlTool, arguments: ["action": "pause"]) == .autoApproved)
        #expect(await gate.evaluatePolicy(connector: connector, tool: mediaControlTool, arguments: ["action": "play_pause"]) == .autoApproved)
        #expect(gate.activeRequest == nil)

        // When autoApproveLiveActivityTools is disabled, write tools suspend and respect approval/rejection/session whitelist
        gate.autoApproveLiveActivityTools = false
        #expect(await gate.evaluatePolicy(connector: connector, tool: statusTool, arguments: [:]) == .autoApproved)

        let gatedStartTask = Task {
            await gate.evaluatePolicyWithDecision(
                connector: connector,
                tool: timerStartTool,
                arguments: ["duration_minutes": 15, "label": "Reading"]
            )
        }
        #expect(await waitUntil { gate.activeRequest != nil } == true)
        #expect(gate.activeRequest?.toolName == "live_activity_timer_start")
        #expect(gate.activeRequest?.allowsSessionWhitelist == true)
        gate.approveActiveRequest()
        #expect(await gatedStartTask.value.status == .userApproved)

        let gatedMediaTask = Task {
            await gate.evaluatePolicyWithDecision(
                connector: connector,
                tool: mediaControlTool,
                arguments: ["action": "next"]
            )
        }
        #expect(await waitUntil { gate.activeRequest != nil } == true)
        gate.rejectActiveRequest()
        #expect(await gatedMediaTask.value.status == .userRejected)

        let sessionControlTask = Task {
            await gate.evaluatePolicyWithDecision(
                connector: connector,
                tool: timerControlTool,
                arguments: ["action": "add_minutes", "minutes": 5]
            )
        }
        #expect(await waitUntil { gate.activeRequest != nil } == true)
        gate.allowForSession()
        #expect(await sessionControlTask.value.status == .sessionWhitelisted)
        #expect(await gate.evaluatePolicy(connector: connector, tool: timerControlTool, arguments: ["action": "stop"]) == .sessionWhitelisted)

        // Verify SafetyPolicyGate.formatActionDescription outputs
        #expect(SafetyPolicyGate.formatActionDescription(tool: statusTool, arguments: [:]) == "Inspect active notch live activities (timer, media playback, and upcoming meeting).")
        #expect(SafetyPolicyGate.formatActionDescription(tool: timerStartTool, arguments: ["duration_minutes": 25, "label": "Focus"]) == "Start 'Focus' focus timer for 25m.")
        #expect(SafetyPolicyGate.formatActionDescription(tool: timerStartTool, arguments: ["duration_seconds": 90, "label": "Sprint"]) == "Start 'Sprint' focus timer for 90s.")
        #expect(SafetyPolicyGate.formatActionDescription(tool: timerControlTool, arguments: ["action": "add_minutes", "minutes": 5]) == "Add 5 minute(s) to the active focus timer.")
        #expect(SafetyPolicyGate.formatActionDescription(tool: mediaControlTool, arguments: ["action": "next"]) == "Control media playback: Next Track.")
        #expect(SafetyPolicyGate.formatActionDescription(tool: mediaControlTool, arguments: ["action": "sync_metadata"]) == "Control media playback: Sync Now Playing Metadata.")

        // 6d. MCPServerBridge tools/list discovery & tools/call execution
        let harness = makeF4IsolatedHarness(autoApproveLiveActivityTools: true)
        defer { harness.cleanup() }

        let discoveryBridge = MCPServerBridge(
            actionHandler: sharedHandler,
            policyGate: harness.gate,
            auditLogger: harness.logger
        )
        let listJSON = #"{"jsonrpc":"2.0","id":"f4-list","method":"tools/list"}"#
        let listData = try #require((await discoveryBridge.processMessage(listJSON)).data(using: .utf8))
        let listResponse = try JSONDecoder().decode(JSONRPCResponse.self, from: listData)
        #expect(listResponse.error == nil)

        guard case .dictionary(let listResult)? = listResponse.result,
              case .array(let mcpTools)? = listResult["tools"] else {
            Issue.record("Expected tools array in MCP tools/list response")
            return
        }

        var discoveredByName: [String: [String: AnyCodableValue]] = [:]
        for item in mcpTools {
            if case .dictionary(let dict) = item,
               case .string(let name)? = dict["name"] {
                discoveredByName[name] = dict
            }
        }
        for name in ["live_activity_status", "live_activity_timer_start", "live_activity_timer_control", "live_activity_media_control"] {
            let toolDict = try #require(discoveredByName[name], "Missing '\(name)' in MCP tools/list")
            if case .string(let desc)? = toolDict["description"] {
                #expect(desc.contains("[Notch Live Activities & Media]"))
            } else {
                Issue.record("Missing description for MCP tool \(name)")
            }
        }

        harness.handler.register(connector: connector)
        let callBridge = MCPServerBridge(
            actionHandler: harness.handler,
            policyGate: harness.gate,
            auditLogger: harness.logger
        )

        let mcpStartJSON = """
        {"jsonrpc":"2.0","id":401,"method":"tools/call","params":{"name":"live_activity_timer_start","arguments":{"duration_minutes":10,"label":"MCP Focus"}}}
        """
        let mcpStartData = try #require((await callBridge.processMessage(mcpStartJSON)).data(using: .utf8))
        let mcpStartResp = try JSONDecoder().decode(JSONRPCResponse.self, from: mcpStartData)
        #expect(mcpStartResp.error == nil)
        if case .dictionary(let resDict)? = mcpStartResp.result,
           case .dictionary(let dataDict)? = resDict["data"] {
            #expect(resDict["isError"] == .bool(false))
            #expect(dataDict["label"] == .string("MCP Focus"))
            #expect(dataDict["formatted_remaining"] == .string("10:00"))
        } else {
            Issue.record("Expected data dictionary from MCP live_activity_timer_start")
        }

        let mcpMediaJSON = """
        {"jsonrpc":"2.0","id":402,"method":"tools/call","params":{"name":"live_activity_media_control","arguments":{"action":"play_pause"}}}
        """
        let mcpMediaData = try #require((await callBridge.processMessage(mcpMediaJSON)).data(using: .utf8))
        let mcpMediaResp = try JSONDecoder().decode(JSONRPCResponse.self, from: mcpMediaData)
        #expect(mcpMediaResp.error == nil)
        if case .dictionary(let resDict)? = mcpMediaResp.result,
           case .dictionary(let dataDict)? = resDict["data"] {
            #expect(resDict["isError"] == .bool(false))
            #expect(dataDict["dispatched"] == .bool(true))
        } else {
            Issue.record("Expected data dictionary from MCP live_activity_media_control")
        }

        // Rejected gated MCP call returns JSON-RPC -32001 error
        harness.gate.autoApproveLiveActivityTools = false
        let rejectedCallTask = Task {
            await callBridge.processMessage("""
            {"jsonrpc":"2.0","id":403,"method":"tools/call","params":{"name":"live_activity_timer_control","arguments":{"action":"stop"}}}
            """)
        }
        #expect(await waitUntil { harness.gate.activeRequest != nil } == true)
        harness.gate.rejectActiveRequest()
        let rejectedData = try #require((await rejectedCallTask.value).data(using: .utf8))
        let rejectedResp = try JSONDecoder().decode(JSONRPCResponse.self, from: rejectedData)
        #expect(rejectedResp.error?.code == -32001)

        // 6e. Trace labels & AgentOrchestrator system prompt guidance
        let mediaStep = AgentToolTraceStep(
            toolName: "live_activity_media_control",
            connectorId: LiveActivitiesConnector.connectorId,
            riskLevel: .reversibleWrite,
            success: true,
            summary: "ok",
            durationMs: 2.0
        )
        let timerStep = AgentToolTraceStep(
            toolName: "live_activity_timer_start",
            connectorId: LiveActivitiesConnector.connectorId,
            riskLevel: .reversibleWrite,
            success: true,
            summary: "ok",
            durationMs: 2.0
        )
        let statusStep = AgentToolTraceStep(
            toolName: "live_activity_status",
            connectorId: LiveActivitiesConnector.connectorId,
            riskLevel: .safeReadOnly,
            success: true,
            summary: "ok",
            durationMs: 2.0
        )
        #expect(mediaStep.readableConnectorLabel == "Media")
        #expect(timerStep.readableConnectorLabel == "Timer")
        #expect(statusStep.readableConnectorLabel == "Activity")

        let systemPrompt = AgentOrchestrator.buildSystemPrompt()
        #expect(systemPrompt.contains("live_activity_timer_start"))
        #expect(systemPrompt.contains("live_activity_timer_control"))
        #expect(systemPrompt.contains("live_activity_media_control"))
        #expect(systemPrompt.contains("live_activity_status"))
    }

    // MARK: - 7. Panel Clipping Regression & Bidirectional Resize Tests

    @Test @MainActor func testDynamicIslandPanelBidirectionalHeightResizeAndHostingSizingOptions() {
        let controller = DynamicIslandPanelController.shared
        controller.start()

        let originalBehavior = controller.fullscreenBehavior
        let originalFullscreen = controller.isFullscreenSpaceActive
        let originalHeight = controller.expandedContentHeight
        let originalExpanded = controller.isExpanded
        let originalReason = controller.expansionReason

        defer {
            controller.fullscreenBehavior = originalBehavior
            controller.updateFullscreenState(originalFullscreen)
            controller.updateExpandedHeight(originalHeight)
            controller.setExpanded(originalExpanded, reason: originalReason)
        }

        controller.fullscreenBehavior = .alwaysShow
        controller.updateFullscreenState(false)

        if #available(macOS 13.0, *) {
            let hosting = controller.activePanel?.contentView as? NSHostingView<DynamicIslandContainerView>
            #expect(hosting != nil)
            #expect(hosting?.sizingOptions == [])
        }

        guard let screen = NSScreen.main ?? NSScreen.screens.first,
              let panel = controller.activePanel else {
            Issue.record("Expected active screen and DynamicIslandPanel for resize test")
            return
        }

        controller.setExpanded(true, reason: .pinned)
        controller.updateExpandedHeight(310)
        #expect(controller.expandedContentHeight == 310)
        #expect(abs(panel.frame.height - 310) < 1.0)
        #expect(abs(panel.frame.maxY - screen.frame.maxY) < 1.0)

        // Verify shrinking back works cleanly (bidirectional PreferenceKey + canceled animator guard)
        controller.updateExpandedHeight(195)
        #expect(controller.expandedContentHeight == 195)
        #expect(abs(panel.frame.height - 195) < 1.0)
        #expect(abs(panel.frame.maxY - screen.frame.maxY) < 1.0)
    }

    // MARK: - 8. Adaptive WCAG 2.2 AA Tokens & Modern View Instantiation Tests

    private nonisolated static func resolvedSRGB(_ color: Color, appearanceName: NSAppearance.Name) -> (Double, Double, Double) {
        let nsColor = NSColor(color)
        var out = (0.0, 0.0, 0.0)
        if let appearance = NSAppearance(named: appearanceName) {
            appearance.performAsCurrentDrawingAppearance {
                if let converted = nsColor.usingColorSpace(.sRGB) {
                    out = (Double(converted.redComponent), Double(converted.greenComponent), Double(converted.blueComponent))
                }
            }
        }
        return out
    }

    private nonisolated static func relativeLuminance(_ rgb: (Double, Double, Double)) -> Double {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.0) + 0.7152 * linear(rgb.1) + 0.0722 * linear(rgb.2)
    }

    private nonisolated static func wcagContrast(_ c1: (Double, Double, Double), _ c2: (Double, Double, Double)) -> Double {
        let l1 = relativeLuminance(c1)
        let l2 = relativeLuminance(c2)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    @Test @MainActor func testAdaptiveWCAGDesignTokensAndSwiftUIViewsInstantiation() {
        let white = (1.0, 1.0, 1.0)
        let darkCard = (0.12, 0.13, 0.16)

        // Verify Light Mode semantic tokens darken properly vs Dark Mode and pass WCAG 2.2 AA (>= 4.5:1)
        let lightMuted = Self.resolvedSRGB(Color.omniTextMuted, appearanceName: .aqua)
        let darkMuted = Self.resolvedSRGB(Color.omniTextMuted, appearanceName: .darkAqua)
        #expect(lightMuted != darkMuted)
        #expect(Self.wcagContrast(lightMuted, white) >= 4.5)
        #expect(Self.wcagContrast(darkMuted, darkCard) >= 4.5)

        let lightAccent = Self.resolvedSRGB(Color.omniAccent, appearanceName: .aqua)
        let lightEmerald = Self.resolvedSRGB(Color.omniEmerald, appearanceName: .aqua)
        let lightAmber = Self.resolvedSRGB(Color.omniAmber, appearanceName: .aqua)
        let lightRed = Self.resolvedSRGB(Color.omniRed, appearanceName: .aqua)
        #expect(Self.wcagContrast(lightAccent, white) >= 4.5)
        #expect(Self.wcagContrast(lightEmerald, white) >= 4.5)
        #expect(Self.wcagContrast(lightAmber, white) >= 4.5)
        #expect(Self.wcagContrast(lightRed, white) >= 4.5)

        // Verify destructive fill preserves >= 4.5:1 contrast with white label text
        let destructive = Self.resolvedSRGB(Color.omniDestructiveFill, appearanceName: .darkAqua)
        #expect(Self.wcagContrast(white, destructive) >= 4.5)

        // Instantiate all modernized SwiftUI views inside NSHostingController without runtime layout crashes
        let controllers: [NSViewController] = [
            NSHostingController(rootView: DynamicIslandContainerView(controller: DynamicIslandPanelController.shared)),
            NSHostingController(rootView: DashboardView()),
            NSHostingController(rootView: SettingsView()),
            NSHostingController(rootView: VoiceView(voiceService: .shared) { _ in }),
            NSHostingController(rootView: TaskListView(viewModel: MainViewModel.shared)),
            NSHostingController(rootView: ActionConfirmationModalView(policyGate: SafetyPolicyGate()))
        ]
        for vc in controllers {
            vc.view.frame = NSRect(x: 0, y: 0, width: 520, height: 600)
            vc.view.layoutSubtreeIfNeeded()
            #expect(vc.view.frame.width == 520)
            #expect(vc.view.frame.height == 600)
        }
    }
}
