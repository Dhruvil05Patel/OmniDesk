//
//  GlobalHotKeyManager.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 31/10/26.
//

import Carbon
import AppKit

/// Global Hotkey Manager using Carbon's `RegisterEventHotKey`.
/// Operates without requiring macOS Accessibility (AXUIElement) permissions.
public final class GlobalHotKeyManager {
    
    public static let shared = GlobalHotKeyManager()
    
    private var hotKeyRef: EventHotKeyRef?
    private var muteHotKeyRef: EventHotKeyRef?
    private var assistantHotKeyRef: EventHotKeyRef?
    private var dictationHotKeyRef: EventHotKeyRef?
    private var rewriteHotKeyRef: EventHotKeyRef?
    private var clipboardHotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var onTrigger: (@MainActor () -> Void)?
    private var onMuteTrigger: (@MainActor () -> Void)?
    private var onAssistantTrigger: (@MainActor () -> Void)?
    private var onDictationTrigger: (@MainActor () -> Void)?
    private var onRewriteTrigger: (@MainActor () -> Void)?
    private var onClipboardTrigger: (@MainActor () -> Void)?
    
    private init() {}
    
    /// Registers a global hotkey (default: Option + Space = Keycode 49 with optionKey) to toggle the panel.
    public func registerDefaultHotKey(onTrigger: @escaping @MainActor () -> Void) {
        self.onTrigger = onTrigger
        setupEventHandlerIfNeeded()
        
        let hotKeyID = EventHotKeyID(signature: OSType(0x4F4D4E49), id: 1) // 'OMNI'
        let modifiers = UInt32(optionKey)
        let keyCode = UInt32(kVK_Space) // 49
        
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetEventDispatcherTarget(),
            0,
            &hotKeyRef
        )
        
        if status != noErr {
            print("⚠️ [GlobalHotKeyManager] Failed to register Option+Space hotkey, error code:", status)
        }
    }
    
    /// Registers the voice copilot activation hotkey (Command + Option + O = Keycode 31).
    public func registerAssistantHotKey(onTrigger: @escaping @MainActor () -> Void) {
        self.onAssistantTrigger = onTrigger
        setupEventHandlerIfNeeded()
        
        let hotKeyID = EventHotKeyID(signature: OSType(0x4F4D4E49), id: 3) // 'OMNI' id 3
        let modifiers = UInt32(cmdKey | optionKey)
        let keyCode = UInt32(kVK_ANSI_O) // 31
        
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetEventDispatcherTarget(),
            0,
            &assistantHotKeyRef
        )
        
        if status != noErr {
            print("⚠️ [GlobalHotKeyManager] Failed to register Cmd+Opt+O assistant hotkey, error code:", status)
        }
    }
    
    /// Registers a global mute hotkey (Option + Shift + M = Keycode 46 with optionKey | shiftKey).
    public func registerMuteHotKey(onTrigger: @escaping @MainActor () -> Void) {
        self.onMuteTrigger = onTrigger
        setupEventHandlerIfNeeded()
        
        let hotKeyID = EventHotKeyID(signature: OSType(0x4F4D4E49), id: 2) // 'OMNI' id 2
        let modifiers = UInt32(optionKey | shiftKey)
        let keyCode = UInt32(kVK_ANSI_M) // 46
        
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetEventDispatcherTarget(),
            0,
            &muteHotKeyRef
        )
        
        if status != noErr {
            print("⚠️ [GlobalHotKeyManager] Failed to register Option+Shift+M mute hotkey, error code:", status)
        }
    }
    
    /// Registers the cursor-anywhere dictation hotkey (Option + Shift + D = kVK_ANSI_D, ID 4).
    public func registerDictationHotKey(onTrigger: @escaping @MainActor () -> Void) {
        self.onDictationTrigger = onTrigger
        setupEventHandlerIfNeeded()
        
        if let existing = dictationHotKeyRef {
            UnregisterEventHotKey(existing)
            dictationHotKeyRef = nil
        }
        
        let hotKeyID = EventHotKeyID(signature: OSType(0x4F4D4E49), id: 4) // 'OMNI' id 4
        let modifiers = UInt32(optionKey | shiftKey)
        let keyCode = UInt32(kVK_ANSI_D)
        
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetEventDispatcherTarget(),
            0,
            &dictationHotKeyRef
        )
        
        if status != noErr {
            print("⚠️ [GlobalHotKeyManager] Failed to register Option+Shift+D dictation hotkey, error code:", status)
        }
    }
    
    /// Registers the inline selection rewrite hotkey (Option + Shift + R = kVK_ANSI_R, ID 5).
    public func registerRewriteHotKey(onTrigger: @escaping @MainActor () -> Void) {
        self.onRewriteTrigger = onTrigger
        setupEventHandlerIfNeeded()
        
        if let existing = rewriteHotKeyRef {
            UnregisterEventHotKey(existing)
            rewriteHotKeyRef = nil
        }
        
        let hotKeyID = EventHotKeyID(signature: OSType(0x4F4D4E49), id: 5) // 'OMNI' id 5
        let modifiers = UInt32(optionKey | shiftKey)
        let keyCode = UInt32(kVK_ANSI_R)
        
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetEventDispatcherTarget(),
            0,
            &rewriteHotKeyRef
        )
        
        if status != noErr {
            print("⚠️ [GlobalHotKeyManager] Failed to register Option+Shift+R rewrite hotkey, error code:", status)
        }
    }
    
    /// Registers the Clipboard History notch toggle hotkey (Option + Shift + V = kVK_ANSI_V, ID 6).
    public func registerClipboardHotKey(onTrigger: @escaping @MainActor () -> Void) {
        self.onClipboardTrigger = onTrigger
        setupEventHandlerIfNeeded()
        
        if let existing = clipboardHotKeyRef {
            UnregisterEventHotKey(existing)
            clipboardHotKeyRef = nil
        }
        
        let hotKeyID = EventHotKeyID(signature: OSType(0x4F4D4E49), id: 6) // 'OMNI' id 6
        let modifiers = UInt32(optionKey | shiftKey)
        let keyCode = UInt32(kVK_ANSI_V)
        
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetEventDispatcherTarget(),
            0,
            &clipboardHotKeyRef
        )
        
        if status != noErr {
            print("⚠️ [GlobalHotKeyManager] Failed to register Option+Shift+V clipboard hotkey, error code:", status)
        }
    }
    
    private func setupEventHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        
        InstallEventHandler(
            GetEventDispatcherTarget(),
            { (_, event, userData) -> OSStatus in
                guard let userData = userData else { return noErr }
                let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                
                var hotKeyID = EventHotKeyID()
                GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                
                if hotKeyID.id == 1 {
                    Task { @MainActor in
                        manager.onTrigger?()
                    }
                } else if hotKeyID.id == 2 {
                    Task { @MainActor in
                        manager.onMuteTrigger?()
                    }
                } else if hotKeyID.id == 3 {
                    Task { @MainActor in
                        manager.onAssistantTrigger?()
                    }
                } else if hotKeyID.id == 4 {
                    Task { @MainActor in
                        manager.onDictationTrigger?()
                    }
                } else if hotKeyID.id == 5 {
                    Task { @MainActor in
                        manager.onRewriteTrigger?()
                    }
                } else if hotKeyID.id == 6 {
                    Task { @MainActor in
                        manager.onClipboardTrigger?()
                    }
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandler
        )
    }
    
    public func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        if let ref = muteHotKeyRef {
            UnregisterEventHotKey(ref)
            muteHotKeyRef = nil
        }
        if let ref = assistantHotKeyRef {
            UnregisterEventHotKey(ref)
            assistantHotKeyRef = nil
        }
        if let ref = dictationHotKeyRef {
            UnregisterEventHotKey(ref)
            dictationHotKeyRef = nil
        }
        if let ref = rewriteHotKeyRef {
            UnregisterEventHotKey(ref)
            rewriteHotKeyRef = nil
        }
        if let ref = clipboardHotKeyRef {
            UnregisterEventHotKey(ref)
            clipboardHotKeyRef = nil
        }
        if let handler = eventHandler {
            RemoveEventHandler(handler)
            eventHandler = nil
        }
    }
    
    deinit {
        unregister()
    }
}
