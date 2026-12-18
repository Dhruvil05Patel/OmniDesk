//
//  OmniBrandMarkTests.swift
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
struct OmniBrandMarkTests {

    @MainActor
    @Test func testMenuBarTemplateImageRendersCrispMonochromeMark() throws {
        let image = OmniBrandIconRenderer.menuBarTemplateImage(size: NSSize(width: 18, height: 18))
        #expect(image.isTemplate == true)
        #expect(image.size == NSSize(width: 18, height: 18))

        let rep = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: 36,
                pixelsHigh: 36,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
        )
        rep.size = NSSize(width: 18, height: 18)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18))
        NSGraphicsContext.restoreGraphicsState()

        // Outer corner pixel must be transparent, center prism core must have solid ink.
        let corner = try #require(rep.colorAt(x: 1, y: 1)?.usingColorSpace(.sRGB))
        #expect(corner.alphaComponent < 0.05)

        let center = try #require(rep.colorAt(x: 18, y: 18)?.usingColorSpace(.sRGB))
        #expect(center.alphaComponent > 0.85)
    }

    @Test func testOmniMarkStatePrecedenceResolution() {
        // Muted beats everything
        #expect(OmniMarkState.resolve(
            isMuted: true,
            hasError: true,
            isDictating: true,
            isAwake: true,
            isRecording: true,
            audioLevel: 0.8,
            hasApprovalRequest: true,
            isProcessing: true,
            isWakeWordEnabled: true
        ) == .muted)

        // Error beats approval/dictating/awake/recording/thinking
        #expect(OmniMarkState.resolve(
            isMuted: false,
            hasError: true,
            isDictating: true,
            isAwake: true,
            isRecording: true,
            audioLevel: 0.5,
            hasApprovalRequest: true,
            isProcessing: true,
            isWakeWordEnabled: true
        ) == .error)

        // Approval beats dictating/awake/recording/thinking
        #expect(OmniMarkState.resolve(
            isMuted: false,
            hasError: false,
            isDictating: true,
            isAwake: true,
            isRecording: true,
            audioLevel: 0.5,
            hasApprovalRequest: true,
            isProcessing: true,
            isWakeWordEnabled: true
        ) == .approvalRequired)

        // Dictating beats awake/recording/thinking
        #expect(OmniMarkState.resolve(
            isMuted: false,
            hasError: false,
            isDictating: true,
            isAwake: true,
            isRecording: true,
            audioLevel: 0.5,
            hasApprovalRequest: false,
            isProcessing: true,
            isWakeWordEnabled: true
        ) == .dictating)

        // Awake beats recording/thinking
        #expect(OmniMarkState.resolve(
            isMuted: false,
            hasError: false,
            isDictating: false,
            isAwake: true,
            isRecording: true,
            audioLevel: 0.5,
            hasApprovalRequest: false,
            isProcessing: true,
            isWakeWordEnabled: true
        ) == .awake)

        // Recording clamps audio level cleanly to [0, 1]
        #expect(OmniMarkState.resolve(
            isMuted: false,
            hasError: false,
            isDictating: false,
            isAwake: false,
            isRecording: true,
            audioLevel: 1.8,
            hasApprovalRequest: false,
            isProcessing: true,
            isWakeWordEnabled: true
        ) == .listening(level: 1.0))

        // Thinking beats idle
        #expect(OmniMarkState.resolve(
            isMuted: false,
            hasError: false,
            isDictating: false,
            isAwake: false,
            isRecording: false,
            audioLevel: 0.0,
            hasApprovalRequest: false,
            isProcessing: true,
            isWakeWordEnabled: true
        ) == .thinking)

        // Idle preserves wake-armed distinction
        #expect(OmniMarkState.resolve(
            isMuted: false,
            hasError: false,
            isDictating: false,
            isAwake: false,
            isRecording: false,
            audioLevel: 0.0,
            hasApprovalRequest: false,
            isProcessing: false,
            isWakeWordEnabled: true
        ) == .idle(wakeArmed: true))
        #expect(OmniMarkState.resolve(
            isMuted: false,
            hasError: false,
            isDictating: false,
            isAwake: false,
            isRecording: false,
            audioLevel: 0.0,
            hasApprovalRequest: false,
            isProcessing: false,
            isWakeWordEnabled: false
        ) == .idle(wakeArmed: false))
    }

    @MainActor
    @Test func testOmniMarkViewHostsAllStatesAcrossDarkAndLightAppearances() throws {
        let allStates: [OmniMarkState] = [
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

        for state in allStates {
            #expect(!state.accessibilityDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            for forceDark in [false, true] {
                let host = NSHostingView(
                    rootView: OmniMarkView(state: state, size: 16, forceDarkSurface: forceDark)
                )
                host.setFrameSize(NSSize(width: 24, height: 24))
                host.layoutSubtreeIfNeeded()
                #expect(host.fittingSize.width >= 16)
                #expect(host.fittingSize.height >= 16)
            }
        }
    }

    @Test func testWaveformBarRectsStayStrictlyInsideCompactBounds() {
        let testSizes: [CGFloat] = [11, 12, 16, 28]
        let levels: [Float] = [0.0, 0.25, 0.72, 1.0, 1.5]

        for side in testSizes {
            let bounds = CGRect(x: 0, y: 0, width: side, height: side)
            for level in levels {
                for reduceMotion in [false, true] {
                    let bars = OmniBrandPrismGeometry.waveformBarRects(
                        in: bounds,
                        level: level,
                        reduceMotion: reduceMotion
                    )
                    #expect(bars.count == 5)
                    for bar in bars {
                        #expect(bar.width >= 1.0)
                        #expect(bar.height > 0)
                        #expect(bounds.contains(bar))
                    }
                }
            }
        }
    }

    @MainActor
    @Test func testMenuBarExtraControllerNSMenuDelegateLifecycle() {
        let controller = MenuBarExtraController()
        let delegate: NSMenuDelegate = controller
        let menu = NSMenu()
        menu.delegate = delegate
        controller.menuDidClose(menu)
        #expect(menu.delegate === controller)
    }
}
