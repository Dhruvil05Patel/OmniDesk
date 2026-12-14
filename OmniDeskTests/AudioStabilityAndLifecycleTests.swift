//
//  AudioStabilityAndLifecycleTests.swift
//  OmniDeskTests
//
//  Created by Dhruvil Patel on 20/11/26.
//

import XCTest
import AppKit
@testable import OmniDesk

final class AudioStabilityAndLifecycleTests: XCTestCase {

    // MARK: - 1. Audio Resampling & Ring Buffer Ingestion Tests
    
    func testAudioRingBufferDownsampledIngestion() {
        let ringBuffer = AudioRingBuffer(sampleRate: 16000.0, windowDuration: 2.0)
        XCTAssertEqual(ringBuffer.capacity, 32000)
        
        // Simulate hardware 48kHz PCM buffer of 4800 samples (100ms)
        let count48k = 4800
        var samples48k = [Float](repeating: 0.0, count: count48k)
        for i in 0..<count48k {
            samples48k[i] = sin(Float(i) * 0.1) * 0.5
        }
        
        // Apply downsampling logic identical to VoiceService:
        // Hardware 48,000Hz -> Target 16,000Hz (downsample ratio = 3)
        let ratio = 48000.0 / 16000.0
        let targetCount = Int(Double(count48k) / ratio)
        var resampled16k = [Float](repeating: 0.0, count: targetCount)
        for i in 0..<targetCount {
            let srcIndex = min(Int(Double(i) * ratio), count48k - 1)
            resampled16k[i] = samples48k[srcIndex]
        }
        
        XCTAssertEqual(targetCount, 1600, "100ms of 48kHz audio must resample to exactly 1600 samples at 16kHz.")
        
        // Append to AudioRingBuffer
        ringBuffer.append(samples: resampled16k)
        
        // Read recent 1600 samples
        let recent = ringBuffer.readRecent(count: 1600)
        XCTAssertEqual(recent.count, 1600)
        XCTAssertEqual(recent[0], resampled16k[0], accuracy: 0.0001)
        XCTAssertEqual(recent[1599], resampled16k[1599], accuracy: 0.0001)
    }

    // MARK: - 2. Wall-Clock Silence Detection Math Tests
    
    @MainActor
    func testVoiceActivationEngineWallClockSilenceDetection() {
        let engine = VoiceActivationEngine.shared
        
        // Level > 0.05 indicates active speech
        engine.evaluateSpeechEnergy(level: 0.25)
        XCTAssertEqual(engine.currentSilenceDuration, 0.0, "Active speech must reset silence duration to 0.0.")
        
        // Simulating silence immediately after speech
        engine.evaluateSpeechEnergy(level: 0.01)
        XCTAssertGreaterThanOrEqual(engine.currentSilenceDuration, 0.0)
        XCTAssertLessThan(engine.currentSilenceDuration, 0.1, "Immediate silence should measure near 0 seconds.")
        
        // Subsequent active speech should immediately reset again
        engine.evaluateSpeechEnergy(level: 0.40)
        XCTAssertEqual(engine.currentSilenceDuration, 0.0, "Subsequent speech must immediately reset silence duration.")
    }

    // MARK: - 3. MainViewModel Singleton Callback Stability Tests
    
    @MainActor
    func testMainViewModelCallbackPersistence() {
        let engine = VoiceActivationEngine.shared
        let viewModel = MainViewModel.shared
        
        // Verify onCommandCaptured is wired
        XCTAssertNotNil(engine.onCommandCaptured, "VoiceActivationEngine.onCommandCaptured must be wired to MainViewModel.")
        
        // Simulate a secondary view observing MainViewModel.shared
        let observerVM: MainViewModel = .shared
        XCTAssertTrue(viewModel === observerVM, "MainViewModel must be a strict singleton across views.")
        
        // Ensure callback remains intact
        XCTAssertNotNil(engine.onCommandCaptured)
    }

    // MARK: - 4. Dashboard Window Controller Tests
    
    @MainActor
    func testDashboardWindowControllerPropertiesAndShow() {
        let controller = DashboardWindowController.shared
        XCTAssertNotNil(controller.window, "DashboardWindowController must have a valid window.")
        
        guard let window = controller.window else {
            XCTFail("Window was unexpectedly nil")
            return
        }
        XCTAssertEqual(window.title, "OmniDesk Dashboard")
        XCTAssertEqual(window.minSize.width, 540)
        XCTAssertEqual(window.minSize.height, 620)
        XCTAssertFalse(window.isReleasedWhenClosed)
        
        // Calling show() should center and make key without crashing
        controller.show()
        XCTAssertTrue(window.isVisible, "Window must be visible after calling show().")
    }

    // MARK: - 5. VoiceService Singleton Enforcement Tests
    
    @MainActor
    func testVoiceServiceSingletonProperties() {
        let service = VoiceService.shared
        XCTAssertNotNil(service, "VoiceService.shared must be non-nil.")
        XCTAssertEqual(service.recognizedText, "")
    }
    
    // MARK: - 6. CoreAudio AEC Safe Defaults & Toggle Tests
    
    func testTTSVoiceConfigDefaultsToSafeEchoLock() {
        let defaults = TTSVoiceConfig.default
        XCTAssertFalse(defaults.isEchoCancellationEnabled, "Hardware VoiceProcessingIO AEC should default to false to prevent unrequested downlink I/O faults.")
        XCTAssertTrue(defaults.isVoiceFeedbackEnabled)
    }
    
    @MainActor
    func testVoiceServiceSafeAECWhenEngineStopped() {
        let service = VoiceService.shared
        let activation = VoiceActivationEngine.shared
        let wasWakeWordEnabled = activation.isWakeWordEnabled
        
        defer {
            if wasWakeWordEnabled {
                activation.startBackgroundWakeWordListening()
            }
        }
        
        service.stopRecording()
        service.stopIdleListening()
        XCTAssertEqual(service.state, .idle)
        
        service.setEchoCancellationEnabled(true)
        service.setEchoCancellationEnabled(false)
        XCTAssertEqual(service.state, .idle)
    }
    
    // MARK: - 7. STT Default & Stub Fallback Readiness Tests
    
    @MainActor
    func testWhisperKitConfigDefaultsAndSafeFallbackAvailability() {
        let defaults = WhisperKitConfig.default
        XCTAssertEqual(defaults.selectedEngine, .appleSystem, "Default STT engine should be .appleSystem until local Whisper weights are bundled.")
        XCTAssertTrue(defaults.fallbackToSystemSpeech)
        XCTAssertFalse(WhisperKitEngine.shared.hasModelWeightsLoaded)
    }
    
    // MARK: - 8. VoiceActivationEngine Permission Error Transition Tests
    
    @MainActor
    func testVoiceActivationEngineTransitionsToErrorOnPermissionDenied() async {
        let engine = VoiceActivationEngine.shared
        let voiceService = VoiceService.shared
        let originalVoiceState = voiceService.state
        let originalEngineState = engine.state
        
        defer {
            voiceService.state = originalVoiceState
            engine.transition(to: originalEngineState == .muted ? .listening : originalEngineState)
        }
        
        voiceService.state = .permissionDenied("Microphone access denied for test")
        try? await Task.sleep(nanoseconds: 50_000_000)
        
        XCTAssertEqual(engine.state, .error("Microphone access denied for test"))
        XCTAssertEqual(engine.lastErrorMessage, "Microphone access denied for test")
        XCTAssertFalse(engine.isMuted, "Permission errors must not desynchronize isMuted toggle state.")
    }
    
    // MARK: - 9. Dynamic Island Panel Notch Geometry, Hover & Bounds Tests
    
    @MainActor
    func testDynamicIslandPanelAppearanceAndHeightBounds() {
        let controller = DynamicIslandPanelController.shared
        controller.start()
        defer { controller.setExpanded(false, reason: .collapsed) }
        
        guard let panel = controller.activePanel else {
            XCTFail("DynamicIslandPanelController activePanel should exist after start().")
            return
        }
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            XCTFail("Expected active NSScreen for panel placement check.")
            return
        }
        
        XCTAssertEqual(panel.appearance?.name, .darkAqua, "Dynamic Island panel must enforce darkAqua appearance.")
        XCTAssertGreaterThanOrEqual(panel.level.rawValue, NSWindow.Level.statusBar.rawValue, "Dynamic Island panel should sit at menu-bar/notch bezel level.")
        
        controller.setExpanded(false, reason: .collapsed)
        controller.repositionPanel(animated: false)
        XCTAssertEqual(panel.frame.maxY, screen.frame.maxY, accuracy: 2.0, "Collapsed Dynamic Island must live flush against the top screen bezel.")
        let collapsedSize = controller.targetCollapsedSize(on: screen)
        if let notchRect = screen.notchRect {
            XCTAssertLessThanOrEqual(collapsedSize.width, ceil(notchRect.width + 8.0), "Collapsed Dynamic Island must sit nearly flush within the MacBook notch.")
            XCTAssertLessThanOrEqual(collapsedSize.height, ceil(notchRect.height + 1.0), "Collapsed Dynamic Island height must not protrude below the notch.")
        } else {
            XCTAssertLessThanOrEqual(collapsedSize.width, 130.0)
        }
        
        controller.setExpanded(true, reason: .hover)
        XCTAssertEqual(controller.expansionReason, .hover)
        controller.repositionPanel(animated: false)
        XCTAssertEqual(panel.frame.maxY, screen.frame.maxY, accuracy: 2.0, "Expanded Dynamic Island must pop out downward directly from the top bezel.")
        
        controller.pinExpansion()
        XCTAssertEqual(controller.expansionReason, .pinned, "User interaction should pin hover-expanded panel.")
        
        controller.updateExpandedHeight(999.0)
        XCTAssertLessThanOrEqual(controller.expandedContentHeight, 460.0)
        
        controller.updateExpandedHeight(50.0)
        XCTAssertGreaterThanOrEqual(controller.expandedContentHeight, 140.0)
        
        controller.updateExpandedHeight(176.0)
        controller.setExpanded(false, reason: .collapsed)
    }
    
    // MARK: - 10. Settings Window Non-Zero Content Frame Tests
    
    @MainActor
    func testSettingsWindowControllerNonZeroContentFrame() {
        let controller = SettingsWindowController.shared
        defer { controller.window?.close() }
        
        controller.show()
        guard let window = controller.window else {
            XCTFail("SettingsWindowController window should exist.")
            return
        }
        
        XCTAssertGreaterThanOrEqual(window.frame.width, 440.0, "Settings window width must hold full SettingsView cards.")
        XCTAssertGreaterThanOrEqual(window.frame.height, 480.0, "Settings window must not collapse to titlebar-only height.")
        XCTAssertGreaterThanOrEqual(window.contentView?.frame.height ?? 0.0, 440.0, "SettingsView ScrollView must retain non-zero height.")
    }
    
    // MARK: - 11. Window Appearance Synchronization Tests
    
    @MainActor
    func testSettingsAndDashboardWindowThemeSync() {
        let themeManager = ThemeManager.shared
        let previousTheme = themeManager.currentTheme
        defer { themeManager.setTheme(previousTheme) }
        
        let settingsController = SettingsWindowController.shared
        let dashboardController = DashboardWindowController.shared
        
        themeManager.setTheme(.dark)
        XCTAssertEqual(NSApp.appearance?.name, .darkAqua)
        settingsController.show()
        XCTAssertEqual(settingsController.window?.appearance?.name, .darkAqua)
        dashboardController.show()
        XCTAssertEqual(dashboardController.window?.appearance?.name, .darkAqua)
        
        themeManager.setTheme(.light)
        XCTAssertEqual(NSApp.appearance?.name, .aqua)
        XCTAssertEqual(settingsController.window?.appearance?.name, .aqua)
        XCTAssertEqual(dashboardController.window?.appearance?.name, .aqua)
        
        settingsController.window?.close()
        dashboardController.window?.close()
    }
}
