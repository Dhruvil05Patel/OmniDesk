//
//  DashboardTodayHeader.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 23/12/26.
//

import CoreGraphics
import Foundation
import SwiftUI

/// Pure date, task ratio, and schedule formatting helpers for `DashboardTodayHeader`.
public nonisolated enum DashboardTodayHeaderMetrics: Sendable {

    /// Returns a localized weekday, month, and day headline (e.g., `"Wednesday, Dec 23"`).
    public static func formattedDateHeadline(for date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    /// Summarizes open vs completed tasks strictly from local task state.
    public static func taskRatioLabel(openCount: Int, completedCount: Int) -> String {
        let safeOpen = max(0, openCount)
        let safeCompleted = max(0, completedCount)
        if safeOpen == 0 && safeCompleted == 0 {
            return "No tasks"
        }
        if safeCompleted == 0 {
            return "\(safeOpen) open"
        }
        return "\(safeOpen) open · \(safeCompleted) done"
    }

    /// Summarizes live staged shelf and encrypted clipboard counts without fabricated metrics.
    public static func stagedPocketLabel(shelfCount: Int, clipboardCount: Int) -> String {
        let safeShelf = max(0, shelfCount)
        let safeClipboard = max(0, clipboardCount)
        return "Shelf \(safeShelf) · Clip \(safeClipboard)"
    }
}

/// Grounded *Today* contextual overview strip displayed above Dashboard voice and task cards.
public struct DashboardTodayHeader: View {
    public let referenceDate: Date
    public let openTaskCount: Int
    public let completedTaskCount: Int
    public let nextMeeting: UpcomingMeetingSnapshot?
    public let countdownBadgeText: String
    public let shelfItemCount: Int
    public let clipboardEntryCount: Int
    public let isHUDExpanded: Bool
    public let onToggleHUD: () -> Void

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    public init(
        referenceDate: Date = Date(),
        openTaskCount: Int,
        completedTaskCount: Int,
        nextMeeting: UpcomingMeetingSnapshot? = nil,
        countdownBadgeText: String = "",
        shelfItemCount: Int,
        clipboardEntryCount: Int,
        isHUDExpanded: Bool,
        onToggleHUD: @escaping () -> Void
    ) {
        self.referenceDate = referenceDate
        self.openTaskCount = max(0, openTaskCount)
        self.completedTaskCount = max(0, completedTaskCount)
        self.nextMeeting = nextMeeting
        self.countdownBadgeText = countdownBadgeText
        self.shelfItemCount = max(0, shelfItemCount)
        self.clipboardEntryCount = max(0, clipboardEntryCount)
        self.isHUDExpanded = isHUDExpanded
        self.onToggleHUD = onToggleHUD
    }

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var borderStrokeColor: Color {
        increaseContrast ? Color.omniBorderHover : Color.omniBorder
    }

    private var borderStrokeWidth: CGFloat {
        increaseContrast ? 1.5 : 1.0
    }

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 14) {
                scheduleSummaryColumn
                Spacer(minLength: 8)
                quickSummaryPills
            }

            VStack(alignment: .leading, spacing: 10) {
                scheduleSummaryColumn
                quickSummaryPills
            }
        }
        .minimalCard(padding: 14, cornerRadius: 14)
    }

    private var scheduleSummaryColumn: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("TODAY")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.omniAccent)
                    .tracking(0.8)

                Text("•")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Color.omniTextMuted)
                    .accessibilityHidden(true)

                Text(DashboardTodayHeaderMetrics.formattedDateHeadline(for: referenceDate))
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundColor(Color.omniTextSecondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)

            if let meeting = nextMeeting {
                let badge = countdownBadgeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? meeting.countdownLabel(relativeTo: referenceDate)
                    : countdownBadgeText

                HStack(spacing: 6) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Color.omniAmber)
                        .accessibilityHidden(true)

                    Text(meeting.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(Color.omniTextPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text(badge)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(Color.omniTextPrimary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(Color.omniAmber.opacity(reduceTransparency ? 0.24 : 0.14))
                        )
                        .overlay(
                            Capsule()
                                .stroke(
                                    Color.omniAmber.opacity(increaseContrast ? 0.85 : 0.45),
                                    lineWidth: borderStrokeWidth
                                )
                        )
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Next meeting: \(meeting.title), starting \(badge)")
            } else {
                HStack(spacing: 6) {
                    Image(systemName: differentiateWithoutColor ? "checkmark.circle.fill" : "checkmark.seal.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color.omniEmerald)
                        .accessibilityHidden(true)

                    Text("Clear schedule • Voice & tasks ready")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(Color.omniTextSecondary)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var quickSummaryPills: some View {
        HStack(spacing: 8) {
            metricChip(
                icon: "checklist",
                iconColor: openTaskCount > 0 ? Color.omniAccent : Color.omniEmerald,
                label: DashboardTodayHeaderMetrics.taskRatioLabel(
                    openCount: openTaskCount,
                    completedCount: completedTaskCount
                ),
                accessibilityTitle: "Tasks: \(DashboardTodayHeaderMetrics.taskRatioLabel(openCount: openTaskCount, completedCount: completedTaskCount))"
            )

            metricChip(
                icon: "tray.2",
                iconColor: Color.omniTextSecondary,
                label: DashboardTodayHeaderMetrics.stagedPocketLabel(
                    shelfCount: shelfItemCount,
                    clipboardCount: clipboardEntryCount
                ),
                accessibilityTitle: "Notch shelf items: \(shelfItemCount), Clipboard entries: \(clipboardEntryCount)"
            )

            Button(action: onToggleHUD) {
                HStack(spacing: 5) {
                    OmniMarkView(
                        state: isHUDExpanded ? .awake : .idle(wakeArmed: false),
                        size: 12
                    )
                    .accessibilityHidden(true)

                    Text(isHUDExpanded ? "Hide Notch" : "Notch HUD")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color.omniTextPrimary)
                        .lineLimit(1)

                    KeyboardShortcutBadge(shortcut: "⌥Space")
                }
                .padding(.horizontal, 9)
                .frame(minHeight: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(reduceTransparency ? Color.omniCardSurface : Color.omniPillBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(borderStrokeColor, lineWidth: borderStrokeWidth)
                        .allowsHitTesting(false)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(OmniTactileButtonStyle(pressedScale: 0.96, focusCornerRadius: 8))
            .help("Toggle Notch HUD (⌥Space)")
            .accessibilityLabel(isHUDExpanded ? "Hide Notch HUD" : "Show Notch HUD")
            .accessibilityHint("Toggles the expanded Dynamic Island panel")
        }
    }

    private func metricChip(
        icon: String,
        iconColor: Color,
        label: String,
        accessibilityTitle: String
    ) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(iconColor)
                .accessibilityHidden(true)

            Text(label)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundColor(Color.omniTextPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .frame(minHeight: 28)
        .background(
            Capsule()
                .fill(reduceTransparency ? Color.omniCardSurface : Color.omniInputSurface)
        )
        .overlay(
            Capsule()
                .stroke(borderStrokeColor, lineWidth: borderStrokeWidth)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityTitle)
    }
}
