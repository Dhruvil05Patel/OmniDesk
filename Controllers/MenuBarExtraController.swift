//
//  MenuBarExtraController.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 31/10/26.
//

import AppKit

/// Manages the system status bar item (`NSStatusItem`) providing quick menu access and fallback.
@MainActor
public final class MenuBarExtraController: NSObject, NSMenuDelegate {
    
    public static let shared = MenuBarExtraController()
    
    private var statusItem: NSStatusItem?
    
    public override init() {
        super.init()
    }
    
    public func start() {
        guard statusItem == nil else { return }
        
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let brandImage = OmniBrandIconRenderer.menuBarTemplateImage()
            brandImage.accessibilityDescription = "OmniDesk Assistant"
            button.image = brandImage
            button.imagePosition = .imageOnly
            button.toolTip = "OmniDesk Assistant (⌥ Space)"
            button.setAccessibilityLabel("OmniDesk Assistant")
            button.setAccessibilityHelp("Click to toggle Dynamic Island; right-click or Control-click for menu options")
            button.action = #selector(statusItemClicked(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        
        self.statusItem = item
    }
    
    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || (event?.modifierFlags.contains(.control) == true) {
            showContextMenu(from: sender)
        } else {
            // Left click toggles the Dynamic Island panel
            DynamicIslandPanelController.shared.toggleExpanded()
        }
    }
    
    public func showContextMenu(from button: NSStatusBarButton) {
        let menu = NSMenu()
        menu.delegate = self
        
        let toggleItem = NSMenuItem(title: "Toggle OmniDesk", action: #selector(toggleAssistant), keyEquivalent: " ")
        toggleItem.keyEquivalentModifierMask = [.option]
        toggleItem.target = self
        menu.addItem(toggleItem)
        
        let dashboardItem = NSMenuItem(title: "Open Dashboard & Tasks...", action: #selector(openDashboardWindow), keyEquivalent: "d")
        dashboardItem.keyEquivalentModifierMask = [.command]
        dashboardItem.target = self
        menu.addItem(dashboardItem)
        
        let wakeWordEnabled = VoiceActivationEngine.shared.isWakeWordEnabled
        let kw = VoiceActivationEngine.shared.wakeDetector.config.activeKeyword
        let kwDisplay = kw == "HEY NEXUS" ? "Hey Nexus" : (kw == "NEXUS" ? "Nexus" : "Dhuli")
        let wakeWordItem = NSMenuItem(
            title: wakeWordEnabled ? "Disable Wake Word ('\(kwDisplay)')" : "Enable Wake Word ('\(kwDisplay)')",
            action: #selector(toggleWakeWord),
            keyEquivalent: ""
        )
        wakeWordItem.target = self
        wakeWordItem.state = wakeWordEnabled ? .on : .off
        menu.addItem(wakeWordItem)
        
        let isMuted = VoiceActivationEngine.shared.isMuted
        let muteItem = NSMenuItem(
            title: isMuted ? "Unmute Microphone" : "Mute Microphone",
            action: #selector(toggleMute),
            keyEquivalent: "m"
        )
        muteItem.keyEquivalentModifierMask = [.option, .shift]
        muteItem.target = self
        menu.addItem(muteItem)
        
        menu.addItem(NSMenuItem.separator())
        
        let settingsItem = NSMenuItem(title: "Settings & Activity History...", action: #selector(openSettingsWindow), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        
        let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin(_:)), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = LoginItemManager.shared.isEnabled ? .on : .off
        menu.addItem(loginItem)
        
        let clearApprovals = NSMenuItem(title: "Clear Session Approvals", action: #selector(clearSessionApprovals), keyEquivalent: "")
        clearApprovals.target = self
        menu.addItem(clearApprovals)
        
        menu.addItem(NSMenuItem.separator())
        
        let quitItem = NSMenuItem(title: "Quit OmniDesk", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        
        statusItem?.menu = menu
        button.performClick(nil)
    }

    public func menuDidClose(_ menu: NSMenu) {
        statusItem?.menu = nil
    }
    
    @objc private func toggleAssistant() {
        DynamicIslandPanelController.shared.toggleExpanded()
    }
    
    @objc private func toggleWakeWord() {
        VoiceActivationEngine.shared.isWakeWordEnabled.toggle()
    }
    
    @objc private func toggleMute() {
        VoiceActivationEngine.shared.toggleMute()
    }
    
    @objc private func openDashboardWindow() {
        DashboardWindowController.shared.show()
    }
    
    @objc private func openSettingsWindow() {
        SettingsWindowController.shared.show()
    }
    
    @objc private func toggleLaunchAtLogin(_ sender: NSMenuItem) {
        LoginItemManager.shared.toggle()
        sender.state = LoginItemManager.shared.isEnabled ? .on : .off
    }
    
    @objc private func clearSessionApprovals() {
        SafetyPolicyGate.shared.clearSessionWhitelist()
    }
    
    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
