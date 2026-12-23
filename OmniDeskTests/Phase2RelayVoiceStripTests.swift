//
//  Phase2RelayVoiceStripTests.swift
//  OmniDeskTests
//
//  Created by Dhruvil Patel on 23/12/26.
//

import Testing
import Foundation
import AppKit
import SwiftUI
@testable import OmniDesk

@Suite(.serialized)
struct Phase2RelayVoiceStripTests {

    @Test func testRelayWaveformMetricsStrictClampingAndSymmetry() {
        #expect(RelayWaveformMetrics.barHeights(
            count: 0,
            level: 0.5,
            isActive: true,
            reduceMotion: false,
            maxHeight: 14
        ).isEmpty)

        for barCount in [7, 17] {
            for maxHeight in [CGFloat(13), CGFloat(14), CGFloat(28)] {
                for level in [Float(-0.5), Float(0.0), Float(0.42), Float(0.85), Float(1.0), Float(2.0)] {
                    for isActive in [false, true] {
                        for reduceMotion in [false, true] {
                            let heights = RelayWaveformMetrics.barHeights(
                                count: barCount,
                                level: level,
                                isActive: isActive,
                                reduceMotion: reduceMotion,
                                maxHeight: maxHeight
                            )
                            #expect(heights.count == barCount)
                            for h in heights {
                                #expect(h >= 4.0)
                                #expect(h <= maxHeight)
                            }
                            let center = heights[barCount / 2]
                            #expect(center >= heights[0])
                            #expect(center >= heights[barCount - 1])
                        }
                    }
                }
            }
        }
    }

    @MainActor
    @Test func testRelayHUDVoiceStripFitsWidthBudgetAcrossStatesAndSchemes() {
        let states: [OmniMarkState] = [
            .idle(wakeArmed: false),
            .idle(wakeArmed: true),
            .awake,
            .listening(level: 0.72),
            .thinking,
            .dictating,
            .approvalRequired,
            .muted,
            .error
        ]
        let statuses = ["", "Thinking...", "Listening...", "Dictating -> Chrome", "Audio Error"]

        for state in states {
            for isRecording in [false, true] {
                for status in statuses {
                    for scheme in [ColorScheme.dark, ColorScheme.light] {
                        let strip = RelayHUDVoiceStrip(
                            isRecording: isRecording,
                            audioLevel: isRecording ? 0.76 : 0.0,
                            markState: state,
                            statusMessage: status,
                            onToggleRecording: {}
                        )
                        .environment(\.colorScheme, scheme)

                        let host = NSHostingView(rootView: strip)
                        host.layoutSubtreeIfNeeded()
                        #expect(host.fittingSize.width > 0)
                        #expect(host.fittingSize.width <= 416)
                        #expect(host.fittingSize.height >= 38)
                    }
                }
            }
        }
    }

    @MainActor
    @Test func testRelayTranscriptSurfaceAndVoiceViewDarkLightHosting() {
        for scheme in [ColorScheme.dark, ColorScheme.light] {
            let transcriptHost = NSHostingView(
                rootView: RelayTranscriptSurface(transcript: "Summarize my unread emails and schedule a focus block")
                    .frame(maxWidth: 416)
                    .environment(\.colorScheme, scheme)
            )
            transcriptHost.layoutSubtreeIfNeeded()
            #expect(transcriptHost.fittingSize.width > 0)
            #expect(transcriptHost.fittingSize.width <= 416)
            #expect(transcriptHost.fittingSize.height > 0)

            let voiceHost = NSHostingView(
                rootView: VoiceView(voiceService: .shared, isShortcutsDisabled: true) { _ in }
                    .frame(width: 480)
                    .environment(\.colorScheme, scheme)
            )
            voiceHost.layoutSubtreeIfNeeded()
            #expect(voiceHost.fittingSize.width > 0)
            #expect(voiceHost.fittingSize.height > 0)
        }

        let controller = DynamicIslandPanelController()
        controller.setExpanded(true, reason: .hover)
        controller.activeIslandTab = .assistant
        let islandHost = NSHostingView(rootView: DynamicIslandContainerView(controller: controller))
        islandHost.setFrameSize(NSSize(width: 480, height: 320))
        islandHost.layoutSubtreeIfNeeded()
        #expect(islandHost.fittingSize.width > 0)
        #expect(islandHost.fittingSize.height > 0)
    }
}
