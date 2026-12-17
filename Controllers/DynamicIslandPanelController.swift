//
//  DynamicIslandPanelController.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 31/10/26.
//

import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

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

private let shelfFilePromiseQueue: OperationQueue = {
    let queue = OperationQueue()
    queue.name = "com.omnidesk.notchshelf.filepromises"
    queue.maxConcurrentOperationCount = 2
    return queue
}()

/// Hosting view that delivers pointer clicks on first mouse, forwards local mouse tracking events,
/// and acts as a non-activating `NSDraggingDestination` for the Notch Drop Shelf.
final class InteractiveIslandHostingView<Content: View>: NSHostingView<Content> {
    var onHoverStateChanged: ((Bool) -> Void)?
    var isShelfDropEnabled: (() -> Bool)?
    var isPanelExpanded: (() -> Bool)?
    var shouldAcceptCollapsedDrop: (() -> Bool)?
    var isInternalDragActive: (() -> Bool)?
    var shouldAllowTabAutoSwitchOnDropHover: (() -> Bool)?
    var onDragHoverStateChanged: ((Bool) -> Void)?
    var onShelfDropCompleted: (() -> Void)?

    private var trackingArea: NSTrackingArea?

    required init(rootView: Content) {
        super.init(rootView: rootView)
        configureDraggedTypes()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureDraggedTypes()
    }

    private func configureDraggedTypes() {
        var types: [NSPasteboard.PasteboardType] = [
            .fileURL,
            .URL,
            .png,
            .tiff,
            .string,
            NSPasteboard.PasteboardType(UTType.utf8PlainText.identifier)
        ]
        types.append(contentsOf: NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        registerForDraggedTypes(types)
    }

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

    // MARK: - NSDraggingDestination

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard canAcceptDrop(from: sender) else {
            return []
        }
        onDragHoverStateChanged?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard canAcceptDrop(from: sender) else {
            return []
        }
        onDragHoverStateChanged?(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragHoverStateChanged?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onDragHoverStateChanged?(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        canAcceptDrop(from: sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { onDragHoverStateChanged?(false) }
        guard canAcceptDrop(from: sender) else {
            return false
        }

        let pasteboard = sender.draggingPasteboard
        var handledAny = false

        // 1. Local file URLs (Finder drops)
        if let fileURLs = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] {
            let localFiles = fileURLs.filter(\.isFileURL)
            if !localFiles.isEmpty {
                let added = NotchShelfManager.shared.addFileURLs(localFiles)
                if !added.isEmpty {
                    handledAny = true
                }
            }
        }

        // 2. Promised files (e.g. Safari/Photos/Mail dragged items)
        if !handledAny,
           let promiseReceivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver],
           !promiseReceivers.isEmpty {
            let destinationDir = NotchShelfManager.shared.temporaryCacheDirectoryURL
            try? FileManager.default.createDirectory(at: destinationDir, withIntermediateDirectories: true)
            for receiver in promiseReceivers {
                receiver.receivePromisedFiles(atDestination: destinationDir, options: [:], operationQueue: shelfFilePromiseQueue) { [weak self] url, error in
                    guard error == nil else { return }
                    DispatchQueue.main.async {
                        _ = NotchShelfManager.shared.addFileURLs([url])
                        self?.onShelfDropCompleted?()
                    }
                }
            }
            handledAny = true
        }

        // 3. Web URLs (Safari / Chrome address bar or links)
        var capturedWebURL: URL?
        if !handledAny {
            if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
               let firstWeb = urls.first(where: { !$0.isFileURL && $0.scheme != nil }) {
                capturedWebURL = firstWeb
            } else if let rawURLStr = pasteboard.string(forType: .URL)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      let parsed = URL(string: rawURLStr),
                      !parsed.isFileURL {
                capturedWebURL = parsed
            }
        }

        // 4. Raw image payloads (PNG / TIFF / NSImage)
        let pngData = handledAny ? nil : pasteboard.data(forType: .png)
        let tiffData: Data?
        if !handledAny && pngData == nil {
            if let rawTiff = pasteboard.data(forType: .tiff) {
                tiffData = rawTiff
            } else if let images = pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
                      let firstImage = images.first {
                tiffData = firstImage.tiffRepresentation
            } else {
                tiffData = nil
            }
        } else {
            tiffData = nil
        }

        // 5. Raw plain text snippet
        let plainText: String?
        if !handledAny && pngData == nil && tiffData == nil {
            plainText = pasteboard.string(forType: .string)
                ?? pasteboard.string(forType: NSPasteboard.PasteboardType(UTType.utf8PlainText.identifier))
        } else {
            plainText = nil
        }

        if let capturedWebURL {
            Task { @MainActor [weak self] in
                _ = NotchShelfManager.shared.addDroppedURL(capturedWebURL)
                self?.onShelfDropCompleted?()
            }
            return true
        }

        if let pngData, !pngData.isEmpty {
            Task { @MainActor [weak self] in
                _ = NotchShelfManager.shared.addDroppedImageData(pngData, formatExtension: "png")
                self?.onShelfDropCompleted?()
            }
            return true
        }

        if let tiffData, !tiffData.isEmpty {
            Task { @MainActor [weak self] in
                let convertedPNG = await Task.detached(priority: .userInitiated) {
                    SystemPasteboardObserver.downscaledPNGData(from: tiffData, maxBytes: 8_000_000)
                }.value
                if let convertedPNG {
                    _ = NotchShelfManager.shared.addDroppedImageData(convertedPNG, formatExtension: "png")
                } else {
                    _ = NotchShelfManager.shared.addDroppedImageData(tiffData, formatExtension: "tiff")
                }
                self?.onShelfDropCompleted?()
            }
            return true
        }

        if let plainText, !plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let trimmed = plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            Task { @MainActor [weak self] in
                if trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
                   let url = URL(string: trimmed),
                   let scheme = url.scheme?.lowercased(),
                   scheme == "http" || scheme == "https" {
                    _ = NotchShelfManager.shared.addDroppedURL(url)
                } else {
                    _ = NotchShelfManager.shared.addDroppedText(plainText)
                }
                self?.onShelfDropCompleted?()
            }
            return true
        }

        if handledAny {
            onShelfDropCompleted?()
        }
        return handledAny
    }

    private func canAcceptDrop(from sender: NSDraggingInfo) -> Bool {
        guard isShelfDropEnabled?() ?? true else {
            return false
        }
        if isInternalDragActive?() == true {
            return false
        }
        // Avoid re-accepting an active drag-out originating from our own panel window
        if let sourceView = sender.draggingSource as? NSView, sourceView.window === self.window {
            return false
        }
        let expanded = isPanelExpanded?() ?? true
        if !expanded {
            guard shouldAcceptCollapsedDrop?() ?? true else {
                return false
            }
        } else if !(shouldAllowTabAutoSwitchOnDropHover?() ?? true) {
            return false
        }
        let pb = sender.draggingPasteboard
        let supportedTypes: Set<NSPasteboard.PasteboardType> = [
            .fileURL,
            .URL,
            .png,
            .tiff,
            .string,
            NSPasteboard.PasteboardType(UTType.utf8PlainText.identifier)
        ]
        if let pbTypes = pb.types, !Set(pbTypes).isDisjoint(with: supportedTypes) {
            return true
        }
        return pb.canReadObject(forClasses: [NSURL.self, NSImage.self, NSString.self, NSFilePromiseReceiver.self], options: nil)
    }
}

/// Marker protocol adopted by AppKit shelf drag-out views so clicking or dragging items out
/// keeps the Dynamic Island non-activating and preserves background drop-target focus.
public protocol ShelfDragInitiatingView: AnyObject {}

/// Describes how the Dynamic Island was expanded so hover-away auto-collapse preserves user-pinned sessions.
public enum IslandExpansionReason: Equatable, Sendable {
    case collapsed
    case hover
    case pinned
}

/// Custom borderless NSPanel living inside the menu-bar/notch layer with dark HUD appearance and non-activating drag support.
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
        self.becomesKeyOnlyIfNeeded = true
    }
    
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            let controller = DynamicIslandPanelController.shared
            controller.pinExpansion()
            let hitView = contentView?.hitTest(event.locationInWindow)
            let isDragInitiator = Self.isShelfDragInitiatingHit(hitView)
            if event.type == .leftMouseDown && isDragInitiator {
                controller.beginInternalPanelDragInteraction()
            }
            if !isDragInitiator && !controller.isInternalShelfDragInProgress && !self.isKeyWindow {
                self.makeKeyAndOrderFront(nil)
            }
        }
        super.sendEvent(event)
    }
    
    private static func isShelfDragInitiatingHit(_ view: NSView?) -> Bool {
        var current = view
        while let candidate = current {
            if candidate is ShelfDragInitiatingView || candidate is NSDraggingSource {
                return true
            }
            current = candidate.superview
        }
        return false
    }
}

/// Central controller managing the Dynamic Island NSPanel, notch geometry, hover pop-out, and expansion transitions.
@MainActor
public final class DynamicIslandPanelController: NSObject, ObservableObject, NSWindowDelegate {
    
    public static let shared = DynamicIslandPanelController(isShared: true)
    public static let fullscreenBehaviorDefaultsKey = "omni_fullscreen_behavior"
    public static let enableNotchFileShelfDefaultsKey = "omni_enable_notch_file_shelf"
    public static let enableDragToNotchAutoExpandDefaultsKey = "omni_enable_drag_to_notch_auto_expand"
    
    @Published public private(set) var isExpanded: Bool = false
    @Published public private(set) var expansionReason: IslandExpansionReason = .collapsed
    @Published public var activeIslandTab: DynamicIslandTab = .assistant
    @Published public var isFileDragHoveredOverNotch: Bool = false
    @Published public var isInternalShelfDragInProgress: Bool = false {
        didSet {
            lastIdleDragPasteboardChangeCount = NSPasteboard(name: .drag).changeCount
            if isInternalShelfDragInProgress {
                isFileDragHoveredOverNotch = false
            }
        }
    }
    @Published public var enableNotchFileShelf: Bool {
        didSet {
            if isSharedInstance {
                UserDefaults.standard.set(enableNotchFileShelf, forKey: Self.enableNotchFileShelfDefaultsKey)
            }
            if !enableNotchFileShelf {
                isFileDragHoveredOverNotch = false
                if activeIslandTab == .shelf {
                    activeIslandTab = .assistant
                }
            }
        }
    }
    @Published public var enableDragToNotchAutoExpand: Bool {
        didSet {
            if isSharedInstance {
                UserDefaults.standard.set(enableDragToNotchAutoExpand, forKey: Self.enableDragToNotchAutoExpandDefaultsKey)
            }
        }
    }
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
    private var isInternalPanelDragInteraction: Bool = false
    private var lastIdleDragPasteboardChangeCount: Int = NSPasteboard(name: .drag).changeCount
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
        if UserDefaults.standard.object(forKey: Self.enableNotchFileShelfDefaultsKey) == nil {
            self.enableNotchFileShelf = true
        } else {
            self.enableNotchFileShelf = UserDefaults.standard.bool(forKey: Self.enableNotchFileShelfDefaultsKey)
        }
        if UserDefaults.standard.object(forKey: Self.enableDragToNotchAutoExpandDefaultsKey) == nil {
            self.enableDragToNotchAutoExpand = true
        } else {
            self.enableDragToNotchAutoExpand = UserDefaults.standard.bool(forKey: Self.enableDragToNotchAutoExpandDefaultsKey)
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
        hostingView.isShelfDropEnabled = { [weak self] in
            self?.enableNotchFileShelf ?? true
        }
        hostingView.isPanelExpanded = { [weak self] in
            self?.isExpanded ?? false
        }
        hostingView.shouldAcceptCollapsedDrop = { [weak self] in
            self?.shouldAcceptCollapsedNotchDrop ?? false
        }
        hostingView.isInternalDragActive = { [weak self] in
            guard let self else { return false }
            return self.isInternalShelfDragInProgress || self.isInternalPanelDragInteraction
        }
        hostingView.shouldAllowTabAutoSwitchOnDropHover = { [weak self] in
            guard let self, self.enableNotchFileShelf else { return false }
            return self.activeIslandTab == .shelf || self.enableDragToNotchAutoExpand
        }
        hostingView.onDragHoverStateChanged = { [weak self] hovering in
            self?.handleDragDropHover(hovering)
        }
        hostingView.onShelfDropCompleted = { [weak self] in
            guard let self else { return }
            self.lastIdleDragPasteboardChangeCount = NSPasteboard(name: .drag).changeCount
            self.isFileDragHoveredOverNotch = false
            if self.activeIslandTab == .shelf || self.enableDragToNotchAutoExpand {
                self.openIslandTab(.shelf, pinned: false)
            }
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
        if !isExpanded {
            activeIslandTab = .assistant
        }
        setExpanded(!isExpanded, reason: isExpanded ? .collapsed : .pinned)
    }
    
    /// Opens a specific Dynamic Island tab (`assistant`, `clipboard`, or `shelf`) and expands the panel.
    public func openIslandTab(_ tab: DynamicIslandTab, pinned: Bool = true) {
        let resolvedTab: DynamicIslandTab = (tab == .shelf && !enableNotchFileShelf) ? .assistant : tab
        activeIslandTab = resolvedTab
        if pinned {
            revealForUrgentPrompt()
        } else {
            setExpanded(true, reason: .hover)
        }
    }
    
    /// True when the collapsed notch strip should accept an incoming drag-and-drop hover/drop.
    public var shouldAcceptCollapsedNotchDrop: Bool {
        enableNotchFileShelf
            && enableDragToNotchAutoExpand
            && (!isFullscreenSpaceActive || fullscreenBehavior == .alwaysShow)
    }

    /// Toggles the Clipboard History tab in the Dynamic Island (`⌥⇧V`).
    public func toggleClipboardHistory() {
        if SafetyPolicyGate.shared.activeRequest != nil {
            revealForUrgentPrompt()
            return
        }
        if isExpanded && activeIslandTab == .clipboard {
            setExpanded(false, reason: .collapsed)
        } else {
            openIslandTab(.clipboard, pinned: true)
        }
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
            if !expanded {
                isFileDragHoveredOverNotch = false
                applyFullscreenVisibility()
            } else if expanded && reason == .pinned {
                expansionReason = .pinned
                if !NSApp.isActive {
                    NSApp.activate(ignoringOtherApps: true)
                }
                panel?.makeKeyAndOrderFront(nil)
            }
            return
        }
        
        if !expanded {
            isFileDragHoveredOverNotch = false
        }
        isExpanded = expanded
        expansionReason = expanded ? reason : .collapsed
        let hasActiveMeetingRecording = MeetingNotesManager.shared.isRecordingOrPaused
        let shouldHideAfterCollapse = !expanded
            && isFullscreenSpaceActive
            && fullscreenBehavior == .autoHide
            && !shouldRemainExpanded
            && !hasActiveMeetingRecording
        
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
            let hasActiveMeetingRecording = MeetingNotesManager.shared.isRecordingOrPaused
            let isPinnedOrUrgent = allowTemporarilyInFullscreen
                || hasActiveMeetingRecording
                || (isExpanded && expansionReason == .pinned)
                || shouldRemainExpanded
            if isPinnedOrUrgent {
                if hasActiveMeetingRecording && isExpanded && expansionReason != .pinned && !allowTemporarilyInFullscreen && !shouldRemainExpanded {
                    isExpanded = false
                    expansionReason = .collapsed
                    repositionPanel(animated: false)
                }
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
            globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
                self?.handleMonitoredPointerEvent(isMouseUp: event.type == .leftMouseUp)
            }
        }
        if localMouseMonitor == nil {
            localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
                self?.handleMonitoredPointerEvent(isMouseUp: event.type == .leftMouseUp)
                return event
            }
        }
    }
    
    private nonisolated func handleMonitoredPointerEvent(isMouseUp: Bool = false) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                if isMouseUp {
                    self.handleDragSessionEnded()
                } else {
                    self.evaluatePointerLocationIfRelevant()
                }
            }
        } else {
            DispatchQueue.main.async { [weak self] in
                if isMouseUp {
                    self?.handleDragSessionEnded()
                } else {
                    self?.evaluatePointerLocationIfRelevant()
                }
            }
        }
    }
    
    internal func beginInternalPanelDragInteraction() {
        isInternalPanelDragInteraction = true
        lastIdleDragPasteboardChangeCount = NSPasteboard(name: .drag).changeCount
        isFileDragHoveredOverNotch = false
    }

    public func endInternalPanelDragInteraction() {
        handleDragSessionEnded()
    }

    private func handleDragSessionEnded() {
        lastIdleDragPasteboardChangeCount = NSPasteboard(name: .drag).changeCount
        isInternalPanelDragInteraction = false
        if isFileDragHoveredOverNotch {
            isFileDragHoveredOverNotch = false
        }
        if isExpanded && expansionReason == .hover {
            evaluatePointerLocation(NSEvent.mouseLocation, isExternalDragActive: false)
        }
    }
    
    private func handleDragDropHover(_ hovering: Bool) {
        if hovering {
            guard enableNotchFileShelf else { return }
            guard !isInternalShelfDragInProgress && !isInternalPanelDragInteraction else { return }
            guard isExpanded || (enableDragToNotchAutoExpand && (!isFullscreenSpaceActive || fullscreenBehavior == .alwaysShow)) else {
                return
            }
            if !isExpanded {
                isFileDragHoveredOverNotch = true
                isCursorInsideNotch = true
                activeIslandTab = .shelf
                cancelHoverCollapse()
                setExpanded(true, reason: .hover)
            } else if activeIslandTab == .shelf || enableDragToNotchAutoExpand {
                isFileDragHoveredOverNotch = true
                isCursorInsideNotch = true
                if enableDragToNotchAutoExpand {
                    activeIslandTab = .shelf
                }
                cancelHoverCollapse()
            }
        } else {
            lastIdleDragPasteboardChangeCount = NSPasteboard(name: .drag).changeCount
            isFileDragHoveredOverNotch = false
            evaluatePointerLocation(NSEvent.mouseLocation)
        }
    }
    
    private func isSystemDragSessionActive() -> Bool {
        if (NSEvent.pressedMouseButtons & 1) == 0 && isInternalPanelDragInteraction {
            isInternalPanelDragInteraction = false
        }
        if isInternalShelfDragInProgress || isInternalPanelDragInteraction {
            lastIdleDragPasteboardChangeCount = NSPasteboard(name: .drag).changeCount
            return false
        }
        let dragPasteboard = NSPasteboard(name: .drag)
        guard (NSEvent.pressedMouseButtons & 1) != 0 else {
            lastIdleDragPasteboardChangeCount = dragPasteboard.changeCount
            return false
        }
        let dragCount = dragPasteboard.changeCount
        guard dragCount != lastIdleDragPasteboardChangeCount else {
            return false
        }
        guard let types = dragPasteboard.types, !types.isEmpty else {
            return false
        }
        return true
    }
    
    private func evaluatePointerLocationIfRelevant() {
        guard let panel = panel else { return }
        if !isSystemDragSessionActive() && isFileDragHoveredOverNotch {
            isFileDragHoveredOverNotch = false
        }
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
                isFileDragHoveredOverNotch = false
                cancelHoverExpansion()
                return
            }
            isCursorInsideNotch = true
            cancelHoverCollapse()
            if !isExpanded {
                if isSystemDragSessionActive() {
                    if enableNotchFileShelf && enableDragToNotchAutoExpand {
                        isFileDragHoveredOverNotch = true
                        activeIslandTab = .shelf
                        cancelHoverExpansion()
                        setExpanded(true, reason: .hover)
                    }
                } else if !(isInternalShelfDragInProgress || isInternalPanelDragInteraction) {
                    scheduleHoverExpansion()
                }
            }
        } else {
            evaluatePointerLocation(NSEvent.mouseLocation)
        }
    }
    
    internal func evaluatePointerLocation(_ location: NSPoint, isExternalDragActive: Bool? = nil) {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(location) }) ?? NSScreen.main ?? NSScreen.screens.first
        guard let activeScreen = screen else { return }
        if isExternalDragActive == nil && (NSEvent.pressedMouseButtons & 1) == 0 && isInternalPanelDragInteraction {
            isInternalPanelDragInteraction = false
        }
        let computedDragActive = isExternalDragActive ?? isSystemDragSessionActive()
        let internalDrag = isInternalShelfDragInProgress || isInternalPanelDragInteraction
        let dragActive = !internalDrag && computedDragActive
        
        if !isExpanded {
            if isHiddenForFullscreen || (isFullscreenSpaceActive && fullscreenBehavior != .alwaysShow) {
                isCursorInsideNotch = false
                isFileDragHoveredOverNotch = false
                cancelHoverExpansion()
                return
            }
            // Extend trigger rect right up to screen.maxY so moving cursor into hardware camera notch always fires.
            // During collapse morph or headless testing, evaluate against collapsed notch bounds rather than a wider clear panel.
            let collapsedSize = effectiveCollapsedSize(on: activeScreen)
            let baseTriggerFrame: NSRect
            if let panel, collapseFinalizeWorkItem == nil {
                baseTriggerFrame = panel.frame
            } else {
                baseTriggerFrame = calculateFrame(width: collapsedSize.width, height: collapsedSize.height, on: activeScreen)
            }
            var triggerRect = baseTriggerFrame.insetBy(dx: -12, dy: -6)
            let topGap = max(0, activeScreen.frame.maxY - triggerRect.maxY)
            triggerRect.size.height += topGap + 4
            
            let inside = triggerRect.contains(location)
            isCursorInsideNotch = inside
            if inside {
                if dragActive {
                    if enableNotchFileShelf && enableDragToNotchAutoExpand {
                        isFileDragHoveredOverNotch = true
                        activeIslandTab = .shelf
                        cancelHoverExpansion()
                        cancelHoverCollapse()
                        setExpanded(true, reason: .hover)
                    } else {
                        isFileDragHoveredOverNotch = false
                        cancelHoverExpansion()
                    }
                } else if !internalDrag {
                    isFileDragHoveredOverNotch = false
                    scheduleHoverExpansion()
                }
            } else {
                isFileDragHoveredOverNotch = false
                cancelHoverExpansion()
            }
        } else {
            let activeBaseFrame = panel?.frame ?? expandedWindowFrame(on: activeScreen)
            var activeRect = activeBaseFrame.insetBy(dx: -24, dy: -24)
            let topGap = max(0, activeScreen.frame.maxY - activeRect.maxY)
            activeRect.size.height += topGap + 8
            
            let inside = activeRect.contains(location)
            isCursorInsideNotch = inside
            if inside {
                isFileDragHoveredOverNotch = dragActive
                    && enableNotchFileShelf
                    && (activeIslandTab == .shelf || enableDragToNotchAutoExpand)
                cancelHoverCollapse()
            } else {
                isFileDragHoveredOverNotch = false
                if expansionReason == .hover {
                    scheduleHoverCollapse()
                }
            }
        }
    }
    
    private func scheduleHoverExpansion() {
        guard hoverExpandWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.hoverExpandWorkItem = nil
            guard !self.isExpanded, self.isCursorInsideNotch else { return }
            self.activeIslandTab = .assistant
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
        if isCommandInputActive || isFileDragHoveredOverNotch || SafetyPolicyGate.shared.activeRequest != nil {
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
        
        MeetingNotesManager.shared.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.applyFullscreenVisibility()
            }
            .store(in: &cancellables)
    }
}
