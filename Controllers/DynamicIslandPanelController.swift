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
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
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
    
    public static let shared = DynamicIslandPanelController(isShared: true)
    public static let fullscreenBehaviorDefaultsKey = "omni_fullscreen_behavior"
    
    @Published public private(set) var isExpanded: Bool = false
    @Published public private(set) var expansionReason: IslandExpansionReason = .collapsed
    @Published public private(set) var hasNotch: Bool = false
    @Published public private(set) var activeNotchRect: NSRect = .zero
    @Published public private(set) var expandedContentHeight: CGFloat = 176
    @Published public private(set) var expandedContentWidth: CGFloat = 460
    @Published public private(set) var collapsedContentSize: NSSize = NSSize(width: 180, height: 32)
    @Published public private(set) var isCommandInputActive: Bool = false
    @Published public private(set) var isCursorInsideNotch: Bool = false
    @Published public private(set) var collapsedWingWidth: CGFloat = 0
    @Published public var fullscreenBehavior: FullscreenBehaviorMode {
        didSet {
            if isSharedInstance {
                UserDefaults.standard.set(fullscreenBehavior.rawValue, forKey: Self.fullscreenBehaviorDefaultsKey)
            }
            applyFullscreenVisibility()
        }
    }
    @Published public private(set) var isFullscreenSpaceActive: Bool = false
    @Published public private(set) var isHiddenForFullscreen: Bool = false
    
    private let isSharedInstance: Bool
    private var allowTemporarilyInFullscreen: Bool = false
    private var panel: DynamicIslandPanel?
    private var cancellables = Set<AnyCancellable>()
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var hoverExpandWorkItem: DispatchWorkItem?
    private var hoverCollapseWorkItem: DispatchWorkItem?
    private var collapseFinalizeWorkItem: DispatchWorkItem?
    private var heightShrinkFinalizeWorkItem: DispatchWorkItem?
    private var wingShrinkFinalizeWorkItem: DispatchWorkItem?
    
    internal var activePanel: NSPanel? {
        panel
    }
    
    public convenience override init() {
        self.init(isShared: false)
    }
    
    private init(isShared: Bool) {
        self.isSharedInstance = isShared
        if let rawBehavior = UserDefaults.standard.string(forKey: Self.fullscreenBehaviorDefaultsKey),
           let parsedBehavior = FullscreenBehaviorMode(rawValue: rawBehavior) {
            self.fullscreenBehavior = parsedBehavior
        } else {
            self.fullscreenBehavior = .autoHide
        }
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
        
        let initialSize = effectiveCollapsedSize(on: targetScreen)
        self.collapsedContentSize = initialSize
        let initialRect = calculateFrame(width: initialSize.width, height: initialSize.height, on: targetScreen)
        
        let panel = DynamicIslandPanel(contentRect: initialRect)
        panel.delegate = self
        
        let containerView = DynamicIslandContainerView(controller: self)
        let hostingView = InteractiveIslandHostingView(rootView: containerView)
        if #available(macOS 13.0, *) {
            // Prevent NSHostingView intrinsic/min/max constraints from vertically centering or clipping tall SwiftUI bodies.
            hostingView.sizingOptions = []
        }
        hostingView.autoresizingMask = [.width, .height]
        hostingView.onHoverStateChanged = { [weak self] inside in
            self?.handleTrackingHover(inside: inside)
        }
        panel.contentView = hostingView
        
        self.panel = panel
        repositionPanel(animated: false)
        if isFullscreenSpaceActive
            && fullscreenBehavior == .autoHide
            && !allowTemporarilyInFullscreen
            && !(isExpanded && expansionReason == .pinned)
            && !shouldRemainExpanded {
            isHiddenForFullscreen = true
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
        }
        installMouseMonitors()
    }
    
    public func stop() {
        hoverExpandWorkItem?.cancel()
        hoverCollapseWorkItem?.cancel()
        collapseFinalizeWorkItem?.cancel()
        heightShrinkFinalizeWorkItem?.cancel()
        wingShrinkFinalizeWorkItem?.cancel()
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
        
        if expanded && reason == .hover && isFullscreenSpaceActive && fullscreenBehavior != .alwaysShow {
            return
        }
        
        if expanded && reason == .pinned && isFullscreenSpaceActive && fullscreenBehavior == .autoHide {
            allowTemporarilyInFullscreen = true
            isHiddenForFullscreen = false
        } else if !expanded {
            allowTemporarilyInFullscreen = false
        }
        
        guard isExpanded != expanded else {
            if expanded && reason == .pinned {
                expansionReason = .pinned
                if !NSApp.isActive {
                    NSApp.activate(ignoringOtherApps: true)
                }
                panel?.makeKeyAndOrderFront(nil)
            } else if !expanded {
                applyFullscreenVisibility()
            }
            return
        }
        
        isExpanded = expanded
        expansionReason = expanded ? reason : .collapsed
        let shouldHideAfterCollapse = !expanded
            && isFullscreenSpaceActive
            && fullscreenBehavior == .autoHide
            && !shouldRemainExpanded
        
        if expanded {
            collapseFinalizeWorkItem?.cancel()
            collapseFinalizeWorkItem = nil
            // Resize transparent panel once immediately so SwiftUI drives 120Hz GPU morph without NSWindow resize stutter
            repositionPanel(animated: false)
            if reason == .pinned {
                if !NSApp.isActive {
                    NSApp.activate(ignoringOtherApps: true)
                }
                panel?.makeKeyAndOrderFront(nil)
            } else {
                // Pop out visibly without stealing keyboard focus from active user apps until clicked
                panel?.orderFrontRegardless()
            }
        } else if shouldHideAfterCollapse {
            collapseFinalizeWorkItem?.cancel()
            collapseFinalizeWorkItem = nil
            repositionPanel(animated: false)
            isHiddenForFullscreen = true
            panel?.orderOut(nil)
        } else if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || panel == nil {
            collapseFinalizeWorkItem?.cancel()
            collapseFinalizeWorkItem = nil
            repositionPanel(animated: false)
        } else {
            // Allow SwiftUI's top-anchored collapse morph to complete inside the clear panel before shrinking frame
            collapseFinalizeWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.collapseFinalizeWorkItem = nil
                guard !self.isExpanded else { return }
                self.repositionPanel(animated: false)
            }
            collapseFinalizeWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: work)
        }
    }
    
    /// Temporarily overrides fullscreen auto-hide when summoned by voice wake, hotkeys, or confirmation prompts.
    public func revealForUrgentPrompt() {
        if isFullscreenSpaceActive && fullscreenBehavior == .autoHide {
            allowTemporarilyInFullscreen = true
            isHiddenForFullscreen = false
        }
        setExpanded(true, reason: .pinned)
    }
    
    /// Updates fullscreen Space detection state and applies the active `FullscreenBehaviorMode`.
    public func updateFullscreenState(_ isFullscreen: Bool) {
        isFullscreenSpaceActive = isFullscreen
        applyFullscreenVisibility()
    }
    
    /// Re-evaluates whether the panel should be hidden under the current fullscreen behavior and expansion state.
    public func reevaluateFullscreenVisibility() {
        applyFullscreenVisibility()
    }
    
    private func applyFullscreenVisibility() {
        guard isFullscreenSpaceActive else {
            allowTemporarilyInFullscreen = false
            if isHiddenForFullscreen {
                isHiddenForFullscreen = false
                repositionPanel(animated: false)
                panel?.orderFrontRegardless()
            }
            return
        }
        
        switch fullscreenBehavior {
        case .alwaysShow:
            allowTemporarilyInFullscreen = false
            if isHiddenForFullscreen {
                isHiddenForFullscreen = false
                repositionPanel(animated: false)
                panel?.orderFrontRegardless()
            }
            
        case .suppressHoverOnly:
            allowTemporarilyInFullscreen = false
            cancelHoverExpansion()
            if isExpanded && expansionReason == .hover && !shouldRemainExpanded {
                isExpanded = false
                expansionReason = .collapsed
                repositionPanel(animated: false)
            }
            if isHiddenForFullscreen {
                isHiddenForFullscreen = false
                repositionPanel(animated: false)
                panel?.orderFrontRegardless()
            }
            
        case .autoHide:
            let isPinnedOrUrgent = allowTemporarilyInFullscreen
                || (isExpanded && expansionReason == .pinned)
                || shouldRemainExpanded
            if isPinnedOrUrgent {
                if isHiddenForFullscreen {
                    isHiddenForFullscreen = false
                    repositionPanel(animated: false)
                    panel?.orderFrontRegardless()
                }
            } else {
                cancelHoverExpansion()
                cancelHoverCollapse()
                if isExpanded {
                    isExpanded = false
                    expansionReason = .collapsed
                    repositionPanel(animated: false)
                }
                if !isHiddenForFullscreen {
                    isHiddenForFullscreen = true
                    panel?.orderOut(nil)
                }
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
    
    /// Minimum expanded height in points so the notch header, voice bar, and input never crowd.
    public static let minExpandedContentHeight: CGFloat = 168

    /// Maximum expanded height permitted for the active display (up to 55% of screen height, capped at 460pt).
    public var maxExpandedContentHeight: CGFloat {
        let screen = NSScreen.main ?? NSScreen.screens.first
        return maxExpandedContentHeight(on: screen)
    }

    private func maxExpandedContentHeight(on screen: NSScreen?) -> CGFloat {
        let screenHeight = screen?.frame.height ?? 800
        let proportionalCap = floor(screenHeight * 0.55)
        return min(460, max(240, proportionalCap))
    }

    /// Computes the notch-anchored expanded panel frame for a given screen.
    public func expandedWindowFrame(on screen: NSScreen) -> NSRect {
        let hasNotch = screen.hasHardwareNotch
        let expandedW: CGFloat = hasNotch ? max(508, (screen.notchRect?.width ?? 180) + 320) : 480
        let clampedHeight = min(
            max(expandedContentHeight, Self.minExpandedContentHeight),
            maxExpandedContentHeight(on: screen)
        )
        return calculateFrame(width: expandedW, height: clampedHeight, on: screen)
    }

    /// Dynamically adjusts expanded panel height to match SwiftUI content bounds and avoid dead transparent hit areas.
    public func updateExpandedHeight(_ height: CGFloat, deferShrink: Bool = false) {
        let clamped = min(max(ceil(height), Self.minExpandedContentHeight), maxExpandedContentHeight)
        guard abs(clamped - expandedContentHeight) > 2 else { return }
        let isShrinking = clamped < expandedContentHeight
        expandedContentHeight = clamped
        guard isExpanded else { return }

        if isShrinking && deferShrink && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            heightShrinkFinalizeWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.heightShrinkFinalizeWorkItem = nil
                guard self.isExpanded else { return }
                self.repositionPanel(animated: false)
            }
            heightShrinkFinalizeWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: work)
        } else {
            repositionPanel(animated: false)
        }
    }
    
    public func repositionPanel(animated: Bool = true) {
        collapseFinalizeWorkItem?.cancel()
        collapseFinalizeWorkItem = nil
        heightShrinkFinalizeWorkItem?.cancel()
        heightShrinkFinalizeWorkItem = nil
        wingShrinkFinalizeWorkItem?.cancel()
        wingShrinkFinalizeWorkItem = nil
        guard let panel = panel else { return }
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let hasNotch = screen.hasHardwareNotch
        if self.hasNotch != hasNotch {
            self.hasNotch = hasNotch
        }
        
        let nextNotchRect = screen.notchRect ?? .zero
        if self.activeNotchRect != nextNotchRect {
            self.activeNotchRect = nextNotchRect
        }
        
        let collapsedSize = effectiveCollapsedSize(on: screen)
        if collapsedContentSize != collapsedSize {
            collapsedContentSize = collapsedSize
        }
        let expandedRect = expandedWindowFrame(on: screen)
        if abs(expandedContentWidth - expandedRect.width) > 1 {
            expandedContentWidth = expandedRect.width
        }
        let targetRect: NSRect = isExpanded
            ? expandedRect
            : calculateFrame(width: collapsedSize.width, height: collapsedSize.height, on: screen)
        
        if panel.frame != targetRect {
            // Single-step frame update lets Metal/CoreAnimation animate SwiftUI smoothly at 120Hz without AppKit frame-stepping
            panel.setFrame(targetRect, display: true)
        }
    }
    
    /// Clamps requested symmetrical Live Activity wing width safely inside `NSScreen` auxiliary areas.
    public func clampedWingWidth(requested: CGFloat, on screen: NSScreen) -> CGFloat {
        guard requested > 0 else { return 0 }
        if #available(macOS 12.0, *),
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            let minAuxWidth = min(left.width, right.width)
            guard minAuxWidth > 0 else { return 0 }
            let maxSafeSide = floor(minAuxWidth * 0.35)
            return min(requested, min(82, max(28, maxSafeSide)))
        }
        let maxSafeSide = floor(screen.frame.width * 0.14)
        return min(requested, min(82, max(28, maxSafeSide)))
    }
    
    /// Computes collapsed panel size including symmetrical hardware-notch wings or compact non-notch active width.
    public func effectiveCollapsedSize(on screen: NSScreen) -> NSSize {
        let base = targetCollapsedSize(on: screen)
        let wing = clampedWingWidth(requested: collapsedWingWidth, on: screen)
        guard wing > 0 else { return base }
        if screen.hasHardwareNotch {
            return NSSize(width: base.width + (wing * 2), height: base.height)
        } else {
            return NSSize(width: base.width + wing, height: base.height)
        }
    }
    
    /// Updates the requested collapsed Live Activity wing width and resizes the collapsed notch pill cleanly.
    public func updateLiveActivityWings(requestedWidth: CGFloat) {
        let normalized = max(0, requestedWidth)
        let targetScreen = NSScreen.main ?? NSScreen.screens.first
        let resolved = targetScreen.map { clampedWingWidth(requested: normalized, on: $0) } ?? min(82, normalized)
        guard abs(collapsedWingWidth - resolved) > 0.5 else { return }
        let isShrinkingWing = resolved < collapsedWingWidth
        collapsedWingWidth = resolved
        if let targetScreen {
            collapsedContentSize = effectiveCollapsedSize(on: targetScreen)
        }
        guard !isExpanded && collapseFinalizeWorkItem == nil else { return }
        if isShrinkingWing && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            wingShrinkFinalizeWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.wingShrinkFinalizeWorkItem = nil
                guard !self.isExpanded && self.collapseFinalizeWorkItem == nil else { return }
                self.repositionPanel(animated: false)
            }
            wingShrinkFinalizeWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
        } else {
            repositionPanel(animated: false)
        }
    }
    
    /// Computes the notch-anchored collapsed panel size for a given screen.
    public func targetCollapsedSize(on screen: NSScreen) -> NSSize {
        let menuBarH = max(24, min(36, screen.frame.maxY - screen.visibleFrame.maxY))
        if screen.hasHardwareNotch {
            let notchW = screen.notchRect?.width ?? 176
            let notchH = max(28, screen.notchRect?.height ?? menuBarH)
            // Sit flush inside the physical camera housing (+2pt per side for hover bezel, exact notch height)
            return NSSize(width: max(168, ceil(notchW + 4)), height: ceil(notchH))
        } else {
            return NSSize(width: 122, height: ceil(menuBarH))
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
    
    private var lastPointerEvalTime: CFTimeInterval = 0
    
    private func installMouseMonitors() {
        if globalMouseMonitor == nil {
            globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
                self?.handleMonitoredPointerEvent()
            }
        }
        if localMouseMonitor == nil {
            localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
                self?.handleMonitoredPointerEvent()
                return event
            }
        }
    }
    
    private nonisolated func handleMonitoredPointerEvent() {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                self.evaluatePointerLocationIfRelevant()
            }
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.evaluatePointerLocationIfRelevant()
            }
        }
    }
    
    private func evaluatePointerLocationIfRelevant() {
        guard let panel = panel else { return }
        if !isExpanded && (isHiddenForFullscreen || (isFullscreenSpaceActive && fullscreenBehavior != .alwaysShow)) {
            return
        }
        let location = NSEvent.mouseLocation
        if !isExpanded && !isCursorInsideNotch {
            let triggerAnchor: NSRect
            if collapseFinalizeWorkItem != nil, let activeScreen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first {
                let collapsedSize = effectiveCollapsedSize(on: activeScreen)
                triggerAnchor = calculateFrame(width: collapsedSize.width, height: collapsedSize.height, on: activeScreen)
            } else {
                triggerAnchor = panel.frame
            }
            if location.y < triggerAnchor.minY - 24 || location.x < triggerAnchor.minX - 28 || location.x > triggerAnchor.maxX + 28 {
                return
            }
        }
        if isExpanded && isCursorInsideNotch {
            let now = CFAbsoluteTimeGetCurrent()
            if (now - lastPointerEvalTime) < 0.04 {
                return
            }
            lastPointerEvalTime = now
        } else {
            lastPointerEvalTime = CFAbsoluteTimeGetCurrent()
        }
        evaluatePointerLocation(location)
    }
    
    private func handleTrackingHover(inside: Bool) {
        if inside {
            guard !(isFullscreenSpaceActive && fullscreenBehavior != .alwaysShow) else {
                isCursorInsideNotch = false
                cancelHoverExpansion()
                return
            }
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
            if isHiddenForFullscreen || (isFullscreenSpaceActive && fullscreenBehavior != .alwaysShow) {
                isCursorInsideNotch = false
                cancelHoverExpansion()
                return
            }
            // Extend trigger rect right up to screen.maxY so moving cursor into hardware camera notch always fires.
            // During collapse morph, evaluate against collapsed notch bounds rather than the temporarily wider clear panel.
            let collapsedSize = effectiveCollapsedSize(on: activeScreen)
            let baseTriggerFrame = collapseFinalizeWorkItem != nil
                ? calculateFrame(width: collapsedSize.width, height: collapsedSize.height, on: activeScreen)
                : panel.frame
            var triggerRect = baseTriggerFrame.insetBy(dx: -12, dy: -6)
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
