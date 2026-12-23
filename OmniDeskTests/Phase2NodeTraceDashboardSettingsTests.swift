//
//  Phase2NodeTraceDashboardSettingsTests.swift
//  OmniDeskTests
//
//  Created by Dhruvil Patel on 23/12/26.
//

import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import OmniDesk

@Suite("Phase 2 Node Trace, Today Header & Settings Sidebar", .serialized)
@MainActor
struct Phase2NodeTraceDashboardSettingsTests {

    private func sampleSteps() -> [AgentToolTraceStep] {
        [
            AgentToolTraceStep(
                toolName: "calendar_list_events",
                connectorId: "com.omnidesk.calendar",
                riskLevel: .safeReadOnly,
                success: true,
                summary: "Listed 3 meetings for today",
                durationMs: 450.0
            ),
            AgentToolTraceStep(
                toolName: "tasks_create",
                connectorId: "com.omnidesk.tasks",
                riskLevel: .reversibleWrite,
                success: false,
                summary: "Skipped duplicate reminder title",
                durationMs: 1050.0
            )
        ]
    }

    @Test("ObsidianNodeTraceMetrics aggregates durations, failures, and formats labels cleanly")
    func testObsidianNodeTraceMetrics() {
        #expect(ObsidianNodeTraceMetrics.totalDurationMs(for: []) == 0.0)
        #expect(ObsidianNodeTraceMetrics.formattedDuration(ms: 0.0) == "0ms")
        #expect(ObsidianNodeTraceMetrics.formattedDuration(ms: 0.4) == "<1ms")
        #expect(ObsidianNodeTraceMetrics.formattedDuration(ms: -12.0) == "0ms")
        #expect(ObsidianNodeTraceMetrics.formattedDuration(ms: 1500.0) == "1.5s")
        #expect(ObsidianNodeTraceMetrics.workflowSummaryText(for: []) == "0 steps")

        let steps = sampleSteps()
        #expect(ObsidianNodeTraceMetrics.totalDurationMs(for: steps) == 1500.0)
        #expect(ObsidianNodeTraceMetrics.failureCount(in: steps) == 1)
        #expect(ObsidianNodeTraceMetrics.workflowSummaryText(for: steps) == "2 steps • 1.5s • 1 failed")

        let singlePass = [steps[0]]
        #expect(ObsidianNodeTraceMetrics.failureCount(in: singlePass) == 0)
        #expect(ObsidianNodeTraceMetrics.workflowSummaryText(for: singlePass) == "1 step • 450ms")
    }

    @Test("ObsidianNodeTraceStrip and AgentToolTraceStrip host cleanly in HUD and Dashboard styles across dark and light schemes")
    func testObsidianNodeTraceStripHosting() {
        let steps = sampleSteps()

        for style in [ObsidianNodeTraceStyle.dynamicIsland, .dashboard] {
            for scheme in [ColorScheme.dark, .light] {
                let host = NSHostingView(
                    rootView: ObsidianNodeTraceStrip(steps: steps, style: style)
                        .frame(width: 440)
                        .environment(\.colorScheme, scheme)
                )
                host.layoutSubtreeIfNeeded()
                #expect(host.fittingSize.width > 0)
                #expect(host.fittingSize.height > 20)
            }
        }

        let wrapperHost = NSHostingView(
            rootView: AgentToolTraceStrip(steps: steps, style: .dashboard)
                .frame(width: 480)
        )
        wrapperHost.layoutSubtreeIfNeeded()
        #expect(wrapperHost.fittingSize.height > 20)

        let emptyHost = NSHostingView(
            rootView: ObsidianNodeTraceStrip(steps: [], style: .dashboard)
                .frame(width: 440)
        )
        emptyHost.layoutSubtreeIfNeeded()
        #expect(emptyHost.fittingSize.height <= 4)
    }

    @Test("DashboardTodayHeaderMetrics formats dates, open vs completed task ratios, and pocket counts")
    func testDashboardTodayHeaderMetrics() {
        let date = Date(timeIntervalSince1970: 1_798_012_800)
        #expect(!DashboardTodayHeaderMetrics.formattedDateHeadline(for: date).isEmpty)
        #expect(DashboardTodayHeaderMetrics.taskRatioLabel(openCount: 0, completedCount: 0) == "No tasks")
        #expect(DashboardTodayHeaderMetrics.taskRatioLabel(openCount: 3, completedCount: 0) == "3 open")
        #expect(DashboardTodayHeaderMetrics.taskRatioLabel(openCount: 2, completedCount: 5) == "2 open · 5 done")
        #expect(DashboardTodayHeaderMetrics.stagedPocketLabel(shelfCount: 1, clipboardCount: 4) == "Shelf 1 · Clip 4")
    }

    @Test("DashboardTodayHeader and DashboardView fit without horizontal overflow in Dark and Light modes")
    func testDashboardTodayHeaderAndDashboardViewHosting() {
        let now = Date()
        let meeting = UpcomingMeetingSnapshot(
            id: "meeting-1",
            title: "Design Critique with Platform Systems",
            startDate: now.addingTimeInterval(600),
            endDate: now.addingTimeInterval(2400)
        )

        for scheme in [ColorScheme.dark, .light] {
            for targetWidth in [CGFloat(560), CGFloat(360)] {
                let headerHost = NSHostingView(
                    rootView: DashboardTodayHeader(
                        referenceDate: now,
                        openTaskCount: 3,
                        completedTaskCount: 2,
                        nextMeeting: targetWidth > 400 ? meeting : nil,
                        countdownBadgeText: "in 10m",
                        shelfItemCount: 2,
                        clipboardEntryCount: 6,
                        isHUDExpanded: false,
                        onToggleHUD: {}
                    )
                    .frame(width: targetWidth)
                    .environment(\.colorScheme, scheme)
                )
                headerHost.layoutSubtreeIfNeeded()
                #expect(headerHost.fittingSize.width <= targetWidth)
                #expect(headerHost.fittingSize.height > 40)
            }

            let dashboardHost = NSHostingView(
                rootView: DashboardView()
                    .frame(width: 600, height: 680)
                    .environment(\.colorScheme, scheme)
            )
            dashboardHost.layoutSubtreeIfNeeded()
            #expect(dashboardHost.fittingSize.height > 0)
        }
    }

    @Test("SettingsCategory and all 6 SettingsView sidebar panes host cleanly across Dark and Light modes")
    func testSettingsSidebarAndCategoriesHosting() {
        let categories = SettingsCategory.allCases
        #expect(categories.count == 6)
        #expect(Set(categories.map(\.id)).count == 6)

        for category in categories {
            #expect(!category.title.isEmpty)
            #expect(!category.fullTitle.isEmpty)
            #expect(!category.subtitle.isEmpty)
            #expect(!category.symbolName.isEmpty)

            for scheme in [ColorScheme.dark, .light] {
                let settingsHost = NSHostingView(
                    rootView: SettingsView(initialCategory: category)
                        .frame(width: 720, height: 580)
                        .environment(\.colorScheme, scheme)
                )
                settingsHost.layoutSubtreeIfNeeded()
                #expect(settingsHost.fittingSize.width >= 660)
                #expect(settingsHost.fittingSize.height >= 500)
            }
        }

        let railHost = NSHostingView(
            rootView: SettingsSidebarRail(
                selection: .constant(.aiProviders),
                offlinePrivacyLocked: true
            )
            .frame(height: 540)
        )
        railHost.layoutSubtreeIfNeeded()
        #expect(railHost.fittingSize.width > 190)
        #expect(railHost.fittingSize.height > 200)

        let window = SettingsWindowController.shared.window
        #expect(window != nil)
        #expect((window?.minSize.width ?? 0) >= 660)
        #expect((window?.minSize.height ?? 0) >= 500)
    }
}
