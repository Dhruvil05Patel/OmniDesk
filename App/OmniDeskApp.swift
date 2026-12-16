//
//  OmniDeskApp.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 31/03/26.
//

import SwiftUI
import AppKit

/// Application Delegate managing resident background life cycle, panel startup, and global hotkeys.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        ThemeManager.shared.applyTheme()
        DynamicIslandPanelController.shared.start()
        MenuBarExtraController.shared.start()
        ClipboardHistoryManager.shared.start()
        
        GlobalHotKeyManager.shared.registerDefaultHotKey {
            DynamicIslandPanelController.shared.toggleExpanded()
        }
        
        GlobalHotKeyManager.shared.registerAssistantHotKey {
            VoiceActivationEngine.shared.triggerHotkeyActivation()
        }
        
        GlobalHotKeyManager.shared.registerMuteHotKey {
            VoiceActivationEngine.shared.toggleMute()
        }
        
        GlobalHotKeyManager.shared.registerDictationHotKey {
            MainViewModel.shared.startCursorDictation()
        }
        
        GlobalHotKeyManager.shared.registerRewriteHotKey {
            MainViewModel.shared.triggerSelectionRewrite()
        }
        
        GlobalHotKeyManager.shared.registerClipboardHotKey {
            DynamicIslandPanelController.shared.toggleClipboardHistory()
        }
    }
    
    func applicationWillTerminate(_ notification: Notification) {
        ClipboardHistoryManager.shared.stop()
        DynamicIslandPanelController.shared.stop()
        VoiceActivationEngine.shared.concludeCommandRecording()
        SafetyPolicyGate.shared.abortAllPendingRequests()
        GlobalHotKeyManager.shared.unregister()
    }
}

@main
struct OmniDeskApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @ObservedObject private var themeManager = ThemeManager.shared
    
    var body: some Scene {
        Settings {
            SettingsView()
                .preferredColorScheme(themeManager.currentTheme.colorScheme)
        }
    }
}
