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

/// Hosting view that delivers pointer clicks on first mouse and forwards local mouse tracking events.
final class InteractiveIslandHostingView<Content: View>: NSHostingView<Content> {
    var onHoverStateChanged: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?
    
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }
    
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }
    
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHoverStateChanged?(true)
    }
    
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverStateChanged?(false)
    }
}

/// Describes how the Dynamic Island was expanded so hover-away auto-collapse preserves user-pinned sessions.
public enum IslandExpansionReason: Equatable, Sendable {
    case collapsed
    case hover
    case pinned
}

/// Custom borderless NSPanel living inside the menu-bar/notch layer with dark HUD appearance and click activation.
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
        // Float at menu-bar/notch bezel level (CGWindowLevelForKey(.mainMenuWindow) + 3 == 27)
        self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        self.isMovable = false
        self.isMovableByWindowBackground = false
        self.hidesOnDeactivate = false
        self.acceptsMouseMovedEvents = true
        self.becomesKeyOnlyIfNeeded = false
    }
    
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            DynamicIslandPanelController.shared.pinExpansion()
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

/// Central controller managing the Dynamic Island NSPanel, notch geometry, hover pop-out, and expansion transitions.
@MainActor
public final class DynamicIslandPanelController: NSObject, ObservableObject, NSWindowDelegate {
    
    public static let shared = DynamicIslandPanelController()
    
    @Published public private(set) var isExpanded: Bool = false
    @Published public private(set) var expansionReason: IslandExpansionReason = .collapsed
    @Published public private(set) var hasNotch: Bool = false
    @Published public private(set) var activeNotchRect: NSRect = .zero
    @Published public private(set) var expandedContentHeight: CGFloat = 176
    @Published public private(set) var expandedContentWidth: CGFloat = 460
    @Published public private(set) var isCommandInputActive: Bool = false
    @Published public private(set) var isCursorInsideNotch: Bool = false
    
    private var panel: DynamicIslandPanel?
    private var cancellables = Set<AnyCancellable>()
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var hoverExpandWorkItem: DispatchWorkItem?
    private var hoverCollapseWorkItem: DispatchWorkItem?
    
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
        if let rect = targetScreen.notchRect {
            self.activeNotchRect = rect
        }
        
        let initialSize = targetCollapsedSize(on: targetScreen)
        let initialRect = calculateFrame(width: initialSize.width, height: initialSize.height, on: targetScreen)
        
        let panel = DynamicIslandPanel(contentRect: initialRect)
        panel.delegate = self
        
        let containerView = DynamicIslandContainerView(controller: self)
        let hostingView = InteractiveIslandHostingView(rootView: containerView)
        hostingView.onHoverStateChanged = { [weak self] inside in
            Task { @MainActor [weak self] in
                self?.handleTrackingHover(inside: inside)
            }
        }
        panel.contentView = hostingView
        
        self.panel = panel
        repositionPanel(animated: false)
        panel.orderFrontRegardless()
        installMouseMonitors()
    }
    
    public func stop() {
        hoverExpandWorkItem?.cancel()
        hoverCollapseWorkItem?.cancel()
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
    }
    
    public func toggleExpanded() {
        setExpanded(!isExpanded, reason: isExpanded ? .collapsed : .pinned)
    }
    
    public func setExpanded(_ expanded: Bool) {
        setExpanded(expanded, reason: expanded ? .pinned : .collapsed)
    }
    
    public func setExpanded(_ expanded: Bool, reason: IslandExpansionReason) {
        hoverExpandWorkItem?.cancel()
        hoverCollapseWorkItem?.cancel()
        
        guard isExpanded != expanded else {
            if expanded && reason == .pinned {
                expansionReason = .pinned
                panel?.makeKeyAndOrderFront(nil)
                if !NSApp.isActive {
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
            return
        }
        
        isExpanded = expanded
        expansionReason = expanded ? reason : .collapsed
        repositionPanel(animated: true)
        
        if expanded {
            if reason == .pinned {
                if !NSApp.isActive {
                    NSApp.activate(ignoringOtherApps: true)
                }
                panel?.makeKeyAndOrderFront(nil)
            } else {
                // Pop out visibly without stealing keyboard focus from active user apps until clicked
                panel?.orderFrontRegardless()
            }
        }
    }
    
    /// Promotes a hover-triggered expansion to pinned when the user clicks, types, or speaks.
    public func pinExpansion() {
        hoverCollapseWorkItem?.cancel()
        if isExpanded && expansionReason == .hover {
            expansionReason = .pinned
        }
    }
    
    /// Tracks active command TextField focus or non-empty draft so hover-out does not discard user input.
    public func setCommandInputActive(_ active: Bool) {
        isCommandInputActive = active
        if active {
            pinExpansion()
        } else if isExpanded && expansionReason == .hover && !isCursorInsideNotch {
            scheduleHoverCollapse()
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
        } else {
            self.activeNotchRect = .zero
        }
        
        let collapsedSize = targetCollapsedSize(on: screen)
        let expandedW: CGFloat = hasNotch ? max(480, (screen.notchRect?.width ?? 180) + 280) : 460
        if abs(expandedContentWidth - expandedW) > 1 {
            expandedContentWidth = expandedW
        }
        let targetWidth: CGFloat = isExpanded ? expandedW : collapsedSize.width
        let targetHeight: CGFloat = isExpanded ? expandedContentHeight : collapsedSize.height
        
        let targetRect = calculateFrame(width: targetWidth, height: targetHeight, on: screen)
        
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.24
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(targetRect, display: true)
            }
        } else {
            panel.setFrame(targetRect, display: true)
        }
    }
    
    private func targetCollapsedSize(on screen: NSScreen) -> NSSize {
        let menuBarH = max(26, min(36, screen.frame.maxY - screen.visibleFrame.maxY))
        if screen.hasHardwareNotch {
            let notchW = screen.notchRect?.width ?? 176
            let notchH = max(32, screen.notchRect?.height ?? menuBarH)
            // Include +4pt bottom clearance for unclipped curved corner rim & shadow, plus generous side wings for concave ears
            return NSSize(width: max(256, notchW + 84), height: notchH + 4)
        } else {
            return NSSize(width: 184, height: menuBarH + 4)
        }
    }
    
    private func calculateFrame(width: CGFloat, height: CGFloat, on screen: NSScreen) -> NSRect {
        let screenFrame = screen.frame
        let x = screenFrame.origin.x + (screenFrame.width - width) / 2.0
        // Anchor directly against the top physical edge of the screen so it lives inside the notch / top bezel
        let y = screenFrame.maxY - height
        return NSRect(x: x, y: y, width: width, height: height)
    }
    
    // MARK: - Global & Local Hover Pop-Out Logic
    
    private func installMouseMonitors() {
        if globalMouseMonitor == nil {
            globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.evaluatePointerLocation(NSEvent.mouseLocation)
                }
            }
        }
        if localMouseMonitor == nil {
            localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
                Task { @MainActor [weak self] in
                    self?.evaluatePointerLocation(NSEvent.mouseLocation)
                }
                return event
            }
        }
    }
    
    private func handleTrackingHover(inside: Bool) {
        if inside {
            isCursorInsideNotch = true
            cancelHoverCollapse()
            if !isExpanded {
                scheduleHoverExpansion()
            }
        } else {
            evaluatePointerLocation(NSEvent.mouseLocation)
        }
    }
    
    internal func evaluatePointerLocation(_ location: NSPoint) {
        guard let panel = panel else { return }
        let screen = NSScreen.screens.first(where: { $0.frame.contains(location) }) ?? NSScreen.main ?? NSScreen.screens.first
        guard let activeScreen = screen else { return }
        
        if !isExpanded {
            // Extend trigger rect right up to screen.maxY so moving cursor into hardware camera notch always fires
            var triggerRect = panel.frame.insetBy(dx: -12, dy: -6)
            let topGap = max(0, activeScreen.frame.maxY - triggerRect.maxY)
            triggerRect.size.height += topGap + 4
            
            let inside = triggerRect.contains(location)
            isCursorInsideNotch = inside
            if inside {
                scheduleHoverExpansion()
            } else {
                cancelHoverExpansion()
            }
        } else {
            var activeRect = panel.frame.insetBy(dx: -24, dy: -24)
            let topGap = max(0, activeScreen.frame.maxY - activeRect.maxY)
            activeRect.size.height += topGap + 8
            
            let inside = activeRect.contains(location)
            isCursorInsideNotch = inside
            if inside {
                cancelHoverCollapse()
            } else if expansionReason == .hover {
                scheduleHoverCollapse()
            }
        }
    }
    
    private func scheduleHoverExpansion() {
        guard hoverExpandWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.hoverExpandWorkItem = nil
            guard !self.isExpanded, self.isCursorInsideNotch else { return }
            self.setExpanded(true, reason: .hover)
        }
        hoverExpandWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }
    
    private func cancelHoverExpansion() {
        hoverExpandWorkItem?.cancel()
        hoverExpandWorkItem = nil
    }
    
    private func scheduleHoverCollapse() {
        guard hoverCollapseWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.hoverCollapseWorkItem = nil
            guard self.isExpanded, self.expansionReason == .hover, !self.isCursorInsideNotch else { return }
            guard !self.shouldRemainExpanded else { return }
            self.setExpanded(false, reason: .collapsed)
        }
        hoverCollapseWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }
    
    private func cancelHoverCollapse() {
        hoverCollapseWorkItem?.cancel()
        hoverCollapseWorkItem = nil
    }
    
    private var shouldRemainExpanded: Bool {
        let voice = VoiceActivationEngine.shared
        if isCommandInputActive || SafetyPolicyGate.shared.activeRequest != nil {
            return true
        }
        switch voice.state {
        case .awake, .recording, .processing, .awaitingApproval:
            return true
        default:
            return false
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
