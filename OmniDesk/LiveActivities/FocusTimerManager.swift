//
//  FocusTimerManager.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 15/12/26.
//

import Foundation
import Combine
import AppKit

/// Nonisolated cleanup container ensuring timers and notification observers invalidate safely on deinit.
private nonisolated final class FocusTimerResourceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?

    func setTimer(_ newTimer: Timer?) {
        lock.lock()
        let old = timer
        timer = newTimer
        lock.unlock()
        old?.invalidate()
    }

    func setWakeObserver(_ observer: NSObjectProtocol?) {
        lock.lock()
        let old = wakeObserver
        wakeObserver = observer
        lock.unlock()
        if let old {
            NSWorkspace.shared.notificationCenter.removeObserver(old)
        }
    }

    deinit {
        lock.lock()
        let currentTimer = timer
        let currentObserver = wakeObserver
        timer = nil
        wakeObserver = nil
        lock.unlock()

        currentTimer?.invalidate()
        if let currentObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(currentObserver)
        }
    }
}

/// Wall-clock deadline countdown manager for notch focus/Pomodoro timers.
/// Runs a 1Hz tick timer strictly while `activeTimer?.state == .running`.
@MainActor
public final class FocusTimerManager: ObservableObject {

    public static let shared = FocusTimerManager()

    @Published public private(set) var activeTimer: FocusTimerSnapshot?

    /// Invoked once when a running timer reaches zero and transitions to `.completed`.
    public var onTimerCompleted: (@MainActor (FocusTimerSnapshot) -> Void)?

    private let nowProvider: @Sendable () -> Date
    private let shouldPlayCompletionSound: Bool
    private let resources = FocusTimerResourceBox()

    public init(
        nowProvider: @escaping @Sendable () -> Date = { Date() },
        playCompletionSound: Bool = true,
        observeSystemWake: Bool = true
    ) {
        self.nowProvider = nowProvider
        self.shouldPlayCompletionSound = playCompletionSound

        if observeSystemWake {
            let observer = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.syncWallClock()
                }
            }
            resources.setWakeObserver(observer)
        }
    }

    /// True while an internal 1Hz tick timer is actively scheduled.
    public var hasActiveTickTimer: Bool {
        activeTimer?.state == .running
    }

    /// Starts a new focus timer using wall-clock target end date math.
    @discardableResult
    public func startTimer(durationSeconds: Int, label: String = "Focus") -> FocusTimerSnapshot {
        let clampedDuration = max(1, durationSeconds)
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLabel = trimmedLabel.isEmpty ? "Focus" : trimmedLabel

        let now = nowProvider()
        let targetEndDate = now.addingTimeInterval(TimeInterval(clampedDuration))
        let snapshot = FocusTimerSnapshot(
            id: UUID(),
            label: resolvedLabel,
            totalDurationSeconds: clampedDuration,
            remainingSeconds: clampedDuration,
            state: .running,
            targetEndDate: targetEndDate,
            completedAt: nil
        )

        activeTimer = snapshot
        startTickTimer()
        return snapshot
    }

    /// Pauses the active running timer and preserves wall-clock remaining seconds.
    public func pauseTimer() {
        guard var snapshot = activeTimer, snapshot.state == .running else { return }
        let now = nowProvider()
        let target = snapshot.targetEndDate ?? now
        let remaining = Int(ceil(target.timeIntervalSince(now)))

        if remaining <= 0 {
            completeTimer(snapshot: snapshot, at: now)
            return
        }

        stopTickTimer()
        snapshot.remainingSeconds = remaining
        snapshot.state = .paused
        snapshot.targetEndDate = nil
        activeTimer = snapshot
    }

    /// Resumes a paused timer from its remaining seconds using a fresh wall-clock target end date.
    public func resumeTimer() {
        guard var snapshot = activeTimer, snapshot.state == .paused else { return }
        let remaining = max(1, snapshot.remainingSeconds)
        let now = nowProvider()
        snapshot.remainingSeconds = remaining
        snapshot.state = .running
        snapshot.targetEndDate = now.addingTimeInterval(TimeInterval(remaining))
        snapshot.completedAt = nil
        activeTimer = snapshot
        startTickTimer()
    }

    /// Stops and clears any active or completed timer immediately.
    public func stopTimer() {
        stopTickTimer()
        activeTimer = nil
    }

    /// Adds (or subtracts) seconds on the active timer; restarts from `seconds` if currently completed.
    public func addTime(seconds: Int) {
        guard seconds != 0, var snapshot = activeTimer else { return }
        let now = nowProvider()

        switch snapshot.state {
        case .completed:
            guard seconds > 0 else { return }
            let total = max(1, seconds)
            snapshot.totalDurationSeconds = total
            snapshot.remainingSeconds = total
            snapshot.state = .running
            snapshot.targetEndDate = now.addingTimeInterval(TimeInterval(total))
            snapshot.completedAt = nil
            activeTimer = snapshot
            startTickTimer()

        case .running:
            let currentRemaining = max(0, Int(ceil((snapshot.targetEndDate ?? now).timeIntervalSince(now))))
            let updatedRemaining = currentRemaining + seconds
            if updatedRemaining <= 0 {
                completeTimer(snapshot: snapshot, at: now)
                return
            }
            snapshot.remainingSeconds = updatedRemaining
            if seconds > 0 {
                snapshot.totalDurationSeconds = max(snapshot.totalDurationSeconds + seconds, updatedRemaining)
            }
            snapshot.targetEndDate = now.addingTimeInterval(TimeInterval(updatedRemaining))
            activeTimer = snapshot

        case .paused:
            let updatedRemaining = max(1, snapshot.remainingSeconds + seconds)
            snapshot.remainingSeconds = updatedRemaining
            if seconds > 0 {
                snapshot.totalDurationSeconds = max(snapshot.totalDurationSeconds + seconds, updatedRemaining)
            }
            activeTimer = snapshot
        }
    }

    /// Dismisses a completed timer banner without resetting other Live Activities.
    public func dismissCompletedBanner() {
        guard activeTimer?.state == .completed else { return }
        stopTickTimer()
        activeTimer = nil
    }

    /// Recomputes remaining countdown strictly from the wall-clock `targetEndDate`.
    public func syncWallClock() {
        guard var snapshot = activeTimer, snapshot.state == .running else {
            if activeTimer?.state != .running {
                stopTickTimer()
            }
            return
        }

        let now = nowProvider()
        guard let targetEndDate = snapshot.targetEndDate else {
            stopTickTimer()
            return
        }

        let remaining = Int(ceil(targetEndDate.timeIntervalSince(now)))
        if remaining <= 0 {
            completeTimer(snapshot: snapshot, at: now)
        } else if snapshot.remainingSeconds != remaining {
            snapshot.remainingSeconds = remaining
            activeTimer = snapshot
        }
    }

    // MARK: - Private Helpers

    private func completeTimer(snapshot: FocusTimerSnapshot, at completionDate: Date) {
        stopTickTimer()
        var completed = snapshot
        completed.remainingSeconds = 0
        completed.state = .completed
        completed.targetEndDate = nil
        completed.completedAt = completionDate
        activeTimer = completed

        if shouldPlayCompletionSound && !Self.isRunningUnderXCTest {
            NSSound(named: NSSound.Name("Glass"))?.play()
        }

        onTimerCompleted?(completed)
    }

    private func startTickTimer() {
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncWallClock()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        resources.setTimer(timer)
    }

    private func stopTickTimer() {
        resources.setTimer(nil)
    }

    private static var isRunningUnderXCTest: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }
}
