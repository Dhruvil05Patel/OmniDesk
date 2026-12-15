//
//  CalendarCountdownMonitor.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 15/12/26.
//

import Foundation
import Combine
import EventKit

/// Read-only EventKit bridge that checks authorization passively and never triggers TCC dialogs.
public nonisolated final class SystemEventStoreLiveReader: EventStoreLiveReading, @unchecked Sendable {

    private let store: EKEventStore

    public init(store: EKEventStore = EKEventStore()) {
        self.store = store
    }

    public func isCalendarAuthorized() -> Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14.0, *) {
            return status == .fullAccess
        }
        return status.rawValue == 3
    }

    public func fetchEvents(from start: Date, to end: Date) -> [UpcomingMeetingSnapshot] {
        guard isCalendarAuthorized() else { return [] }

        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let events = store.events(matching: predicate)

        return events.compactMap { event in
            guard !event.isAllDay else { return nil }
            let trimmedTitle = event.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = (trimmedTitle?.isEmpty == false ? trimmedTitle : nil) ?? "Upcoming Meeting"
            let meetingURL = UpcomingMeetingSnapshot.extractSafeMeetingURL(from: event.url?.absoluteString)
                ?? UpcomingMeetingSnapshot.extractSafeMeetingURL(from: event.location)
                ?? UpcomingMeetingSnapshot.extractSafeMeetingURL(from: event.notes)

            return UpcomingMeetingSnapshot(
                id: event.eventIdentifier ?? UUID().uuidString,
                title: resolvedTitle,
                startDate: event.startDate,
                endDate: event.endDate,
                calendarTitle: event.calendar?.title,
                location: event.location,
                meetingURL: meetingURL,
                isAllDay: event.isAllDay
            )
        }
    }
}

/// Nonisolated cleanup container for CalendarCountdownMonitor timers and NotificationCenter tokens.
private nonisolated final class CalendarMonitorResourceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var refreshTimer: Timer?
    private var storeObserver: NSObjectProtocol?

    func setTimer(_ newTimer: Timer?) {
        lock.lock()
        let old = refreshTimer
        refreshTimer = newTimer
        lock.unlock()
        old?.invalidate()
    }

    func setStoreObserver(_ observer: NSObjectProtocol?) {
        lock.lock()
        let old = storeObserver
        storeObserver = observer
        lock.unlock()
        if let old {
            NotificationCenter.default.removeObserver(old)
        }
    }

    deinit {
        lock.lock()
        let timer = refreshTimer
        let observer = storeObserver
        refreshTimer = nil
        storeObserver = nil
        lock.unlock()

        timer?.invalidate()
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}

/// Passive EventKit monitor surfacing the soonest imminent non-all-day meeting within the configured lead window.
@MainActor
public final class CalendarCountdownMonitor: ObservableObject {

    public static let shared = CalendarCountdownMonitor()

    @Published public private(set) var nextMeeting: UpcomingMeetingSnapshot?
    @Published public private(set) var countdownBadgeText: String = ""
    @Published public private(set) var isCalendarAccessGranted: Bool = false

    @Published public var leadMinutes: Int {
        didSet {
            let clamped = max(0, leadMinutes)
            if leadMinutes != clamped {
                leadMinutes = clamped
                return
            }
            refresh()
        }
    }

    /// Indicates whether the lightweight 60s refresh timer is currently active.
    public private(set) var hasActiveRefreshTimer: Bool = false

    private let eventReader: any EventStoreLiveReading
    private let nowProvider: @Sendable () -> Date
    private let observeSystem: Bool
    private let resources = CalendarMonitorResourceBox()

    public init(
        eventReader: (any EventStoreLiveReading)? = nil,
        nowProvider: (@Sendable () -> Date)? = nil,
        observeSystem: Bool = true,
        leadMinutes: Int = 15
    ) {
        self.eventReader = eventReader ?? SystemEventStoreLiveReader()
        self.nowProvider = nowProvider ?? { Date() }
        self.observeSystem = observeSystem
        self.leadMinutes = max(0, leadMinutes)

        if observeSystem {
            let observer = NotificationCenter.default.addObserver(
                forName: .EKEventStoreChanged,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refresh()
                }
            }
            resources.setStoreObserver(observer)
        }

        refresh()
    }

    /// Re-evaluates authorization strictly read-only and refreshes the soonest imminent meeting.
    public func refresh() {
        let authorized = eventReader.isCalendarAuthorized()
        isCalendarAccessGranted = authorized

        guard authorized, leadMinutes > 0 else {
            nextMeeting = nil
            countdownBadgeText = ""
            stopRefreshTimer()
            return
        }

        let now = nowProvider()
        let windowStart = now.addingTimeInterval(-5 * 60)
        let windowEnd = now.addingTimeInterval(TimeInterval(leadMinutes * 60))

        let candidates = eventReader.fetchEvents(from: windowStart, to: windowEnd)
            .filter { event in
                !event.isAllDay
                    && event.startDate >= windowStart
                    && event.startDate <= windowEnd
                    && event.endDate > now
            }

        let soonest = candidates.min { lhs, rhs in
            if lhs.startDate != rhs.startDate {
                return lhs.startDate < rhs.startDate
            }
            return lhs.id < rhs.id
        }

        nextMeeting = soonest
        countdownBadgeText = soonest?.countdownLabel(relativeTo: now) ?? ""

        if observeSystem {
            ensureRefreshTimerRunning()
        }
    }

    private func ensureRefreshTimerRunning() {
        guard !hasActiveRefreshTimer else { return }
        let timer = Timer(timeInterval: 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        resources.setTimer(timer)
        hasActiveRefreshTimer = true
    }

    private func stopRefreshTimer() {
        resources.setTimer(nil)
        hasActiveRefreshTimer = false
    }
}
