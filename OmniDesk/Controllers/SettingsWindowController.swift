//
//  SettingsWindowController.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 01/11/26.
//

import AppKit
import SwiftUI

/// Window controller that reliably manages and displays the standalone Settings & Customization window
/// across accessory (LSUIElement) and menu-bar application lifecycles.
@MainActor
public final class SettingsWindowController: NSWindowController {
    
    public static let shared = SettingsWindowController()
    
    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 580),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "OmniDesk Settings"
        window.isReleasedWhenClosed = false
        window.appearance = ThemeManager.shared.targetNSAppearance
        
        let hosting = NSHostingController(rootView: SettingsView())
        hosting.sizingOptions = [.minSize, .preferredContentSize]
        window.contentViewController = hosting
        window.contentMinSize = NSSize(width: 660, height: 500)
        window.minSize = NSSize(width: 660, height: 500)
        window.maxSize = NSSize(width: 920, height: 840)
        window.setContentSize(NSSize(width: 720, height: 580))
        window.center()
        
        super.init(window: window)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    /// Presents the Settings window, centering it and activating the application.
    public func show() {
        guard let window = self.window else { return }
        DynamicIslandPanelController.shared.setExpanded(false, reason: .collapsed)
        window.appearance = ThemeManager.shared.targetNSAppearance
        if window.minSize.width < 660 || window.minSize.height < 500 {
            window.contentMinSize = NSSize(width: 660, height: 500)
            window.minSize = NSSize(width: 660, height: 500)
        }
        if window.frame.height < 500 || window.frame.width < 660 {
            window.setContentSize(NSSize(width: 720, height: 580))
        }
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        window.appearance = ThemeManager.shared.targetNSAppearance
    }
}
