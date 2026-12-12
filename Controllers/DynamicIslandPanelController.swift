//
//  DynamicIslandPanelController.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 31/10/26.
//

import AppKit
import SwiftUI
import Combine

/// Hardware display helper detecting macOS camera housing ("notch") geometry.
public extension NSScreen {
    var hasHardwareNotch: Bool {
        if #available(macOS 12.0, *) {
            return auxiliaryTopLeftArea != nil && auxiliaryTopRightArea != nil
        }
        return false
    }
    
    var notchRect: NSRect? {
        guard #available(macOS 12.0, *),
              let left = auxiliaryTopLeftArea,
              let right = auxiliaryTopRightArea else { return nil }
        let notchWidth = frame.width - (left.width + right.width)
        let notchHeight = left.height
        let notchX = left.maxX
        let notchY = frame.maxY - notchHeight
        return NSRect(x: notchX, y: notchY, width: notchWidth, height: notchHeight)
    }
}

/// Hosting view that delivers pointer clicks immediately on first click without requiring prior window focus.
final class InteractiveIslandHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }
}

/// Custom borderless NSPanel that floats at status/floating level, enforces dark HUD appearance, and activates cleanly on click.
final class DynamicIslandPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.appearance = NSAppearance(named: .darkAqua)
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        self.isMovable = false
        self.isMovableByWindowBackground = false
        self.hidesOnDeactivate = false
        self.acceptsMouseMovedEvents = true
        self.becomesKeyOnlyIfNeeded = false
    }
    
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            if !NSApp.isActive {
                NSApp.activate(ignoringOtherApps: true)
            }
            if !self.isKeyWindow {
                self.makeKeyAndOrderFront(nil)
            }
        }
        super.sendEvent(event)
    }
}

/// Central controller managing the Dynamic Island NSPanel, notch detection, and expansion transitions.
@MainActor
public final class DynamicIslandPanelController: NSObject, ObservableObject, NSWindowDelegate {
    
    public static let shared = DynamicIslandPanelController()
    
    @Published public private(set) var isExpanded: Bool = false
    @Published public private(set) var hasNotch: Bool = false
    @Published public private(set) var activeNotchRect: NSRect = .zero
    @Published public private(set) var expandedContentHeight: CGFloat = 176
    
    private var panel: DynamicIslandPanel?
    private var cancellables = Set<AnyCancellable>()
    
    internal var activePanel: NSPanel? {
        panel
    }
    
    public override init() {
        super.init()
        setupNotifications()
    }
    
    public func start() {
        guard panel == nil else { return }
        guard let targetScreen = NSScreen.main ?? NSScreen.screens.first else { return }
        
        let hasNotch = targetScreen.hasHardwareNotch
        self.hasNotch = hasNotch
        
        let notchW = targetScreen.notchRect?.width ?? 180
        let initialWidth: CGFloat = hasNotch ? max(260, notchW + 130) : 200
        let initialHeight: CGFloat = hasNotch ? max(34, targetScreen.notchRect?.height ?? 34) : 34
        let initialRect = calculateFrame(width: initialWidth, height: initialHeight, on: targetScreen)
        
        let panel = DynamicIslandPanel(contentRect: initialRect)
        panel.delegate = self
        
        let containerView = DynamicIslandContainerView(controller: self)
        panel.contentView = InteractiveIslandHostingView(rootView: containerView)
        
        self.panel = panel
        repositionPanel(animated: false)
        panel.orderFrontRegardless()
    }
    
    public func toggleExpanded() {
        setExpanded(!isExpanded)
    }
    
    public func setExpanded(_ expanded: Bool) {
        guard isExpanded != expanded else {
            if expanded {
                panel?.makeKeyAndOrderFront(nil)
                if !NSApp.isActive {
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
            return
        }
        isExpanded = expanded
        repositionPanel(animated: true)
        
        if expanded {
            if !NSApp.isActive {
                NSApp.activate(ignoringOtherApps: true)
            }
            panel?.makeKeyAndOrderFront(nil)
        }
    }
    
    /// Dynamically adjusts expanded panel height to match SwiftUI content bounds and avoid dead transparent hit areas.
    public func updateExpandedHeight(_ height: CGFloat) {
        let clamped = min(max(ceil(height), 140), 460)
        guard abs(clamped - expandedContentHeight) > 2 else { return }
        expandedContentHeight = clamped
        if isExpanded {
            repositionPanel(animated: false)
        }
    }
    
    public func repositionPanel(animated: Bool = true) {
        guard let panel = panel else { return }
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let hasNotch = screen.hasHardwareNotch
        self.hasNotch = hasNotch
        
        if let rect = screen.notchRect {
            self.activeNotchRect = rect
        }
        
        let notchW = screen.notchRect?.width ?? 180
        let targetWidth: CGFloat = isExpanded ? 440 : (hasNotch ? max(260, notchW + 130) : 200)
        let targetHeight: CGFloat = isExpanded ? expandedContentHeight : (hasNotch ? max(34, screen.notchRect?.height ?? 34) : 34)
        
        let targetRect = calculateFrame(width: targetWidth, height: targetHeight, on: screen)
        
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(targetRect, display: true)
            }
        } else {
            panel.setFrame(targetRect, display: true)
        }
    }
    
    private func calculateFrame(width: CGFloat, height: CGFloat, on screen: NSScreen) -> NSRect {
        let hasNotch = screen.hasHardwareNotch
        let screenFrame = screen.frame
        let x = screenFrame.origin.x + (screenFrame.width - width) / 2.0
        
        if hasNotch && !isExpanded {
            // Span cleanly across the top bezel / flanking ears when collapsed
            let y = screenFrame.maxY - height
            return NSRect(x: x, y: y, width: width, height: height)
        } else {
            // Anchor cleanly just below the menu bar / hardware notch so expanded UI controls are never occluded
            let menuBarHeight = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
            let y = screenFrame.maxY - menuBarHeight - height - 6
            return NSRect(x: x, y: y, width: width, height: height)
        }
    }
    
    private func setupNotifications() {
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.repositionPanel(animated: false)
            }
            .store(in: &cancellables)
            
        NotificationCenter.default.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.repositionPanel(animated: false)
            }
            .store(in: &cancellables)
    }
}
