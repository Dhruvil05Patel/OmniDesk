//
//  Phase2InletTabSwitcherTests.swift
//  OmniDeskTests
//
//  Created by Dhruvil Patel on 18/12/26.
//

import Testing
import Foundation
import AppKit
import SwiftUI
@testable import OmniDesk

@Suite(.serialized)
struct Phase2InletTabSwitcherTests {

    @MainActor
    @Test func testInletTabSwitcherFitsMinimumHudWidthWithAllBadges() {
        let allTabs: [DynamicIslandTab] = [.assistant, .meetings, .clipboard, .shelf]
        let markStates: [OmniMarkState] = [
            .idle(wakeArmed: true),
            .listening(level: 0.65),
            .thinking,
            .approvalRequired
        ]
        let badgeCounts: [DynamicIslandTab: Int] = [
            .assistant: 0,
            .meetings: 14,
            .clipboard: 100,
            .shelf: 999
        ]

        for selectedTab in allTabs {
            for markState in markStates {
                for hostScheme in [ColorScheme.dark, ColorScheme.light] {
                    let view = InletTabSwitcherView(
                        tabs: allTabs,
                        selectedTab: selectedTab,
                        markState: markState,
                        badgeCounts: badgeCounts,
                        helpText: { $0.displayName },
                        accessibilityValue: { tab, isSelected, count in
                            let unit = (count == 1) ? "item" : "items"
                            return count > 0 && tab != .assistant
                                ? "\(isSelected ? "Selected" : "Available"), \(count) \(unit)"
                                : (isSelected ? "Selected" : "Available")
                        },
                        onSelect: { _ in }
                    )
                    .environment(\.colorScheme, hostScheme)
                    let host = NSHostingView(rootView: view)
                    host.layoutSubtreeIfNeeded()
                    #expect(host.fittingSize.width > 0)
                    #expect(host.fittingSize.width <= 416)
                    #expect(host.fittingSize.height >= 26)
                }
            }
        }
    }

    @MainActor
    @Test func testInletTabSwitcherThreeTabAndZeroBadgeConfigurations() {
        let threeTabs: [DynamicIslandTab] = [.assistant, .meetings, .clipboard]
        for selectedTab in threeTabs {
            let view = InletTabSwitcherView(
                tabs: threeTabs,
                selectedTab: selectedTab,
                markState: .idle(wakeArmed: false),
                badgeCounts: [:],
                helpText: { $0.displayName },
                accessibilityValue: { tab, isSelected, _ in
                    "\(tab.displayName) \(isSelected ? "selected" : "available")"
                },
                onSelect: { _ in }
            )
            let host = NSHostingView(rootView: view)
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize.width > 0)
            #expect(host.fittingSize.width <= 416)
            #expect(host.fittingSize.height >= 26)
        }
    }

    @MainActor
    @Test func testDynamicIslandContainerViewExpandedTabsHostCleanly() {
        let controller = DynamicIslandPanelController()
        controller.setExpanded(true, reason: .hover)

        for shelfEnabled in [false, true] {
            controller.enableNotchFileShelf = shelfEnabled
            let tabsToHost: [DynamicIslandTab] = shelfEnabled
                ? [.assistant, .meetings, .clipboard, .shelf]
                : [.assistant, .meetings, .clipboard]
            for tab in tabsToHost {
                controller.activeIslandTab = tab
                let host = NSHostingView(rootView: DynamicIslandContainerView(controller: controller))
                host.setFrameSize(NSSize(width: 480, height: 320))
                host.layoutSubtreeIfNeeded()
                #expect(host.fittingSize.width > 0)
                #expect(host.fittingSize.height > 0)
            }
        }
    }
}
