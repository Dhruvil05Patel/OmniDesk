//
//  OmniNotchEdgeLightTests.swift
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
struct OmniNotchEdgeLightTests {

    @Test func testEdgeLightModeResolutionPrecedenceMatrix() {
        // Drag hover overrides every state
        #expect(OmniNotchEdgeLightMode.resolve(
            markState: .muted,
            isHovered: false,
            isDragHovered: true,
            isMeetingRecording: true,
            isMeetingPaused: false,
            hasHardwareNotch: true,
            hasWings: false
        ) == .dragDropReady)

        // Muted beats error, approval, dictating, awake, listening, thinking, meeting
        #expect(OmniNotchEdgeLightMode.resolve(
            markState: .muted,
            isHovered: false,
            isDragHovered: false,
            isMeetingRecording: true,
            isMeetingPaused: false,
            hasHardwareNotch: true,
            hasWings: true
        ) == .muted)

        // Error and approval propagate directly
        #expect(OmniNotchEdgeLightMode.resolve(
            markState: .error,
            isHovered: false,
            isDragHovered: false,
            isMeetingRecording: false,
            isMeetingPaused: false,
            hasHardwareNotch: true,
            hasWings: false
        ) == .error)

        #expect(OmniNotchEdgeLightMode.resolve(
            markState: .approvalRequired,
            isHovered: false,
            isDragHovered: false,
            isMeetingRecording: true,
            isMeetingPaused: true,
            hasHardwareNotch: true,
            hasWings: false
        ) == .approvalRequired)

        // Dictating, awake, listening clamping, and thinking
        #expect(OmniNotchEdgeLightMode.resolve(
            markState: .dictating,
            isHovered: false,
            isDragHovered: false,
            isMeetingRecording: false,
            isMeetingPaused: false,
            hasHardwareNotch: true,
            hasWings: false
        ) == .dictating)

        #expect(OmniNotchEdgeLightMode.resolve(
            markState: .awake,
            isHovered: false,
            isDragHovered: false,
            isMeetingRecording: false,
            isMeetingPaused: false,
            hasHardwareNotch: true,
            hasWings: false
        ) == .awake)

        #expect(OmniNotchEdgeLightMode.resolve(
            markState: .listening(level: 1.75),
            isHovered: false,
            isDragHovered: false,
            isMeetingRecording: false,
            isMeetingPaused: false,
            hasHardwareNotch: true,
            hasWings: false
        ) == .listening(level: 1.0))

        #expect(OmniNotchEdgeLightMode.resolve(
            markState: .listening(level: -0.4),
            isHovered: false,
            isDragHovered: false,
            isMeetingRecording: false,
            isMeetingPaused: false,
            hasHardwareNotch: true,
            hasWings: false
        ) == .listening(level: 0.0))

        let thinkingMode = OmniNotchEdgeLightMode.resolve(
            markState: .thinking,
            isHovered: false,
            isDragHovered: false,
            isMeetingRecording: false,
            isMeetingPaused: false,
            hasHardwareNotch: true,
            hasWings: false
        )
        #expect(thinkingMode == .thinking)
        #expect(thinkingMode.isAnimatedBeam == true)
        #expect(OmniNotchEdgeLightMode.stealth.isAnimatedBeam == false)

        // Meeting recording activates crimson/amber Edge Light when mark is idle
        #expect(OmniNotchEdgeLightMode.resolve(
            markState: .idle(wakeArmed: true),
            isHovered: false,
            isDragHovered: false,
            isMeetingRecording: true,
            isMeetingPaused: false,
            hasHardwareNotch: true,
            hasWings: true
        ) == .meetingRecording(paused: false))

        #expect(OmniNotchEdgeLightMode.resolve(
            markState: .idle(wakeArmed: false),
            isHovered: false,
            isDragHovered: false,
            isMeetingRecording: true,
            isMeetingPaused: true,
            hasHardwareNotch: true,
            hasWings: true
        ) == .meetingRecording(paused: true))

        // Stealth guarantee on hardware-notch idle without hover or wings
        for wakeArmed in [false, true] {
            #expect(OmniNotchEdgeLightMode.resolve(
                markState: .idle(wakeArmed: wakeArmed),
                isHovered: false,
                isDragHovered: false,
                isMeetingRecording: false,
                isMeetingPaused: false,
                hasHardwareNotch: true,
                hasWings: false
            ) == .stealth)
        }

        // Hover or active wings elevate hardware notch to brushed titanium specular edge
        #expect(OmniNotchEdgeLightMode.resolve(
            markState: .idle(wakeArmed: true),
            isHovered: true,
            isDragHovered: false,
            isMeetingRecording: false,
            isMeetingPaused: false,
            hasHardwareNotch: true,
            hasWings: false
        ) == .titaniumSpecular)

        #expect(OmniNotchEdgeLightMode.resolve(
            markState: .idle(wakeArmed: false),
            isHovered: false,
            isDragHovered: false,
            isMeetingRecording: false,
            isMeetingPaused: false,
            hasHardwareNotch: true,
            hasWings: true
        ) == .titaniumSpecular)

        // Non-notch pill always defines a subtle titanium specular perimeter
        #expect(OmniNotchEdgeLightMode.resolve(
            markState: .idle(wakeArmed: false),
            isHovered: false,
            isDragHovered: false,
            isMeetingRecording: false,
            isMeetingPaused: false,
            hasHardwareNotch: false,
            hasWings: false
        ) == .titaniumSpecular)
    }

    @Test func testOmniMarkStateWingMetadata() {
        let idleStates: [OmniMarkState] = [.idle(wakeArmed: false), .idle(wakeArmed: true)]
        let activeStates: [OmniMarkState] = [
            .awake,
            .listening(level: 0.45),
            .thinking,
            .dictating,
            .approvalRequired,
            .muted,
            .error
        ]

        for idle in idleStates {
            #expect(idle.isIdle == true)
            #expect(!idle.compactWingLabel.isEmpty)
            #expect(idle.compactWingLabel.count <= 8)
        }

        for active in activeStates {
            #expect(active.isIdle == false)
            #expect(!active.compactWingLabel.isEmpty)
            #expect(active.compactWingLabel.count <= 8)
        }
    }

    @MainActor
    @Test func testEdgeLightOverlayAndWingMicroBadgeHostCleanly() {
        let modes: [OmniNotchEdgeLightMode] = [
            .stealth,
            .titaniumSpecular,
            .awake,
            .listening(level: 0.65),
            .thinking,
            .dictating,
            .approvalRequired,
            .muted,
            .error,
            .dragDropReady,
            .meetingRecording(paused: false),
            .meetingRecording(paused: true)
        ]

        let stealthShape = DynamicIslandNotchShape(topCurveRadius: 2, bottomCornerRadius: 8)
        for mode in modes {
            for hovered in [false, true] {
                let overlay = OmniNotchEdgeLightOverlay(
                    shape: stealthShape,
                    mode: mode,
                    isHovered: hovered
                )
                .frame(width: 183, height: 32)
                let host = NSHostingView(rootView: overlay)
                host.setFrameSize(NSSize(width: 183, height: 32))
                host.layoutSubtreeIfNeeded()
                #expect(host.frame.size == NSSize(width: 183, height: 32))
            }
        }

        let allMarkStates: [OmniMarkState] = [
            .idle(wakeArmed: false),
            .idle(wakeArmed: true),
            .awake,
            .listening(level: 0.7),
            .thinking,
            .dictating,
            .approvalRequired,
            .muted,
            .error
        ]

        for state in allMarkStates {
            for showMark in [true, false] {
                let badge = OmniNotchWingMicroBadge(state: state, showMark: showMark)
                    .frame(width: 64, height: 24)
                let host = NSHostingView(rootView: badge)
                host.setFrameSize(NSSize(width: 64, height: 24))
                host.layoutSubtreeIfNeeded()
                #expect(host.fittingSize.width <= 64)
                #expect(host.fittingSize.height > 0)
            }
        }
    }

    @MainActor
    @Test func testDynamicIslandContainerViewCollapsedStealthAndWingedHosting() {
        let controller = DynamicIslandPanelController()

        controller.updateLiveActivityWings(requestedWidth: 0)
        let stealthHost = NSHostingView(rootView: DynamicIslandContainerView(controller: controller))
        stealthHost.layoutSubtreeIfNeeded()
        #expect(stealthHost.fittingSize.width >= 100)
        #expect(stealthHost.fittingSize.height >= 24)

        controller.updateLiveActivityWings(requestedWidth: 76)
        let wingHost = NSHostingView(rootView: DynamicIslandContainerView(controller: controller))
        wingHost.layoutSubtreeIfNeeded()
        #expect(wingHost.fittingSize.width >= 100)
        #expect(wingHost.fittingSize.height >= 24)
    }
}
