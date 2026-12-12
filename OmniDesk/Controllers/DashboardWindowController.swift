//
//  DashboardWindowController.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 20/11/26.
//

import AppKit
import SwiftUI

/// Window controller that reliably manages and displays the standalone Dashboard & Task Management window
/// across accessory (LSUIElement) and menu-bar application lifecycles.
@MainActor
public final class DashboardWindowController: NSWindowController {
    
    public static let shared = DashboardWindowController()
    
    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "OmniDesk Dashboard"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 540, height: 620)
        window.appearance = ThemeManager.shared.targetNSAppearance
        window.center()
        
        let hosting = NSHostingController(rootView: DashboardView())
        window.contentViewController = hosting
        
        super.init(window: window)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    /// Presents the Dashboard window, centering it and bringing OmniDesk to the foreground.
    public func show() {
        guard let window = self.window else { return }
        DynamicIslandPanelController.shared.setExpanded(false)
        window.appearance = ThemeManager.shared.targetNSAppearance
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
    }
}
