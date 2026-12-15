//
//  DesignTokens.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 28/10/26.
//

import SwiftUI
import AppKit
import Combine

// MARK: - App Theme Mode (System, Dark, Light)
enum AppTheme: String, CaseIterable, Identifiable, Codable {
    case system = "system"
    case dark = "dark"
    case light = "light"
    
    var id: String { rawValue }
    
    var displayName: String {
        switch self {
        case .system:
            return "System"
        case .dark:
            return "Dark"
        case .light:
            return "Light"
        }
    }
    
    var iconName: String {
        switch self {
        case .system:
            return "laptopcomputer"
        case .dark:
            return "moon.fill"
        case .light:
            return "sun.max.fill"
        }
    }
    
    var description: String {
        switch self {
        case .system:
            return "Follows your macOS system appearance automatically."
        case .dark:
            return "Always use high-contrast dark mode."
        case .light:
            return "Always use clean, crisp light mode."
        }
    }
    
    var colorScheme: ColorScheme? {
        switch self {
        case .system:
            return nil
        case .dark:
            return .dark
        case .light:
            return .light
        }
    }
}

// MARK: - Global Theme Manager
@MainActor
final class ThemeManager: ObservableObject {
    static let shared = ThemeManager()
    
    @Published var currentTheme: AppTheme {
        didSet {
            UserDefaults.standard.set(currentTheme.rawValue, forKey: "app_theme")
            applyTheme()
        }
    }
    
    /// Resolved AppKit appearance for standard application windows (`nil` tracks macOS System Appearance).
    public var targetNSAppearance: NSAppearance? {
        switch currentTheme {
        case .system:
            return nil
        case .dark:
            return NSAppearance(named: .darkAqua)
        case .light:
            return NSAppearance(named: .aqua)
        }
    }
    
    init() {
        let raw = UserDefaults.standard.string(forKey: "app_theme") ?? AppTheme.system.rawValue
        self.currentTheme = AppTheme(rawValue: raw) ?? .system
        applyTheme()
    }
    
    func setTheme(_ theme: AppTheme) {
        currentTheme = theme
    }
    
    func applyTheme() {
        let targetAppearance = targetNSAppearance
        NSApplication.shared.appearance = targetAppearance
        for window in NSApplication.shared.windows {
            if window is DynamicIslandPanel {
                window.appearance = NSAppearance(named: .darkAqua)
            } else {
                window.appearance = targetAppearance
            }
        }
    }
}

// MARK: - Dynamic Island High-Contrast Obsidian HUD Palette
/// Explicit high-contrast colors for the dark notch-anchored HUD so text never falls back to Light Mode ink.
enum DynamicIslandPalette {
    static let surface = Color(.sRGB, red: 0.07, green: 0.08, blue: 0.11).opacity(0.92)
    static let opaqueSurface = Color(.sRGB, red: 0.06, green: 0.07, blue: 0.09)
    static let surfaceStroke = Color.white.opacity(0.18)
    static let highContrastSurfaceStroke = Color.white.opacity(0.42)
    static let specularHighlight = Color.white.opacity(0.24)
    static let controlFill = Color.white.opacity(0.11)
    static let controlHoverFill = Color.white.opacity(0.20)
    static let inputFill = Color.white.opacity(0.08)
    static let inputStroke = Color.white.opacity(0.16)
    static let highContrastInputStroke = Color.white.opacity(0.38)
    static let textPrimary = Color(white: 0.96)
    static let textSecondary = Color(.sRGB, red: 0.80, green: 0.84, blue: 0.90)
    static let textMuted = Color(.sRGB, red: 0.63, green: 0.67, blue: 0.75)
}

// MARK: - Frosted Material Backdrop Helper
struct VisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var forcedAppearance: NSAppearance? = NSAppearance(named: .darkAqua)
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = reduceTransparency ? .inactive : .active
        view.appearance = forcedAppearance
        return view
    }
    
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = reduceTransparency ? .inactive : .active
        nsView.appearance = forcedAppearance
    }
}

// MARK: - Semantic Adaptive Color Tokens (Dynamic Light / Dark)
extension Color {
    /// Native AppKit dynamic color that respects NSApplication, vibrant HUD, and system appearances
    static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let darkNames: [NSAppearance.Name] = [
                .darkAqua,
                .vibrantDark,
                .accessibilityHighContrastDarkAqua,
                .accessibilityHighContrastVibrantDark
            ]
            let candidates: [NSAppearance.Name] = darkNames + [
                .aqua,
                .vibrantLight,
                .accessibilityHighContrastAqua,
                .accessibilityHighContrastVibrantLight
            ]
            if let match = appearance.bestMatch(from: candidates) {
                return darkNames.contains(match) ? dark : light
            }
            return light
        })
    }
    
    /// Canvas background: Deep obsidian in dark mode, clean slate off-white in light mode
    static let omniBackground = Color.adaptive(
        light: NSColor(srgbRed: 0.96, green: 0.97, blue: 0.98, alpha: 1.0),
        dark: NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1.0)
    )
    
    /// Card surface: Solid pure white in light mode, deep charcoal in dark mode
    static let omniCardSurface = Color.adaptive(
        light: NSColor.white,
        dark: NSColor(srgbRed: 0.12, green: 0.13, blue: 0.16, alpha: 1.0)
    )
    
    /// Card surface hover state
    static let omniCardSurfaceHover = Color.adaptive(
        light: NSColor(srgbRed: 0.97, green: 0.98, blue: 0.99, alpha: 1.0),
        dark: NSColor(srgbRed: 0.15, green: 0.16, blue: 0.20, alpha: 1.0)
    )
    
    /// Recessed background for textfields, inputs, and transcription container
    static let omniInputSurface = Color.adaptive(
        light: NSColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1.0),
        dark: NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 1.0)
    )
    
    /// Precision 1px border stroke
    static let omniBorder = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.09),
        dark: NSColor(white: 1.0, alpha: 0.12)
    )
    
    /// Active or hovered 1px border stroke
    static let omniBorderHover = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.18),
        dark: NSColor(white: 1.0, alpha: 0.22)
    )
    
    // MARK: High-Contrast Typography Tokens
    /// Crisp, high-contrast primary text
    static let omniTextPrimary = Color.adaptive(
        light: NSColor(srgbRed: 0.06, green: 0.09, blue: 0.15, alpha: 1.0), // Deep ink/navy
        dark: NSColor(white: 0.96, alpha: 1.0)
    )
    
    /// Clean, readable secondary text
    static let omniTextSecondary = Color.adaptive(
        light: NSColor(srgbRed: 0.28, green: 0.33, blue: 0.42, alpha: 1.0), // Clean medium slate
        dark: NSColor(srgbRed: 0.76, green: 0.80, blue: 0.86, alpha: 1.0)
    )
    
    /// Muted tertiary text and subtle metadata
    static let omniTextMuted = Color.adaptive(
        light: NSColor(srgbRed: 0.45, green: 0.50, blue: 0.58, alpha: 1.0),
        dark: NSColor(srgbRed: 0.58, green: 0.62, blue: 0.70, alpha: 1.0)
    )
    
    /// Sub-surface background for interactive badges & pills
    static let omniPillBackground = Color.adaptive(
        light: NSColor(white: 0.0, alpha: 0.05),
        dark: NSColor(white: 1.0, alpha: 0.08)
    )
    
    /// Bottom status footer background
    static let omniFooterBackground = Color.adaptive(
        light: NSColor(srgbRed: 0.94, green: 0.95, blue: 0.97, alpha: 0.95),
        dark: NSColor(white: 0.0, alpha: 0.40)
    )
    
    // MARK: Accent Colors
    /// Primary brand accent (Electric Indigo)
    static let omniAccent = Color(red: 99/255, green: 102/255, blue: 241/255)
    
    /// Active / Success Emerald
    static let omniEmerald = Color(red: 52/255, green: 211/255, blue: 153/255)
    
    /// Warning Amber
    static let omniAmber = Color(red: 251/255, green: 191/255, blue: 36/255)
    
    /// Recording / Error Crimson
    static let omniRed = Color(red: 248/255, green: 113/255, blue: 113/255)
}

// MARK: - Minimalist Card Modifier (Linear / Raycast Style)
struct MinimalCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var padding: CGFloat = 16
    var cornerRadius: CGFloat = 12
    var isHovered: Bool = false
    
    func body(content: Content) -> some View {
        let increaseContrast = (colorSchemeContrast == .increased)
        let baseStroke = isHovered ? Color.omniBorderHover : Color.omniBorder
        let strokeColor: Color = increaseContrast ? Color.omniBorderHover.opacity(0.95) : baseStroke
        let lineWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        content
            .padding(padding)
            .background(
                reduceTransparency
                    ? Color.omniCardSurface
                    : (isHovered ? Color.omniCardSurfaceHover : Color.omniCardSurface)
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(strokeColor, lineWidth: lineWidth)
            )
            .shadow(
                color: colorScheme == .dark ? Color.black.opacity(0.35) : Color.black.opacity(0.05),
                radius: increaseContrast ? 4 : (colorScheme == .dark ? 10 : 6),
                x: 0,
                y: colorScheme == .dark ? 4 : 2
            )
    }
}

// MARK: - Tactile & Accessible Button Styles
struct OmniTactileButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var pressedScale: CGFloat = 0.96
    
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect((configuration.isPressed && !reduceMotion) ? pressedScale : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(
                reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72),
                value: configuration.isPressed
            )
    }
}

// MARK: - Keyboard Shortcut Badge View
struct KeyboardShortcutBadge: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let shortcut: String
    
    var body: some View {
        let increaseContrast = (colorSchemeContrast == .increased)
        Text(shortcut)
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .foregroundColor(Color.omniTextSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(Color.omniPillBackground)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(increaseContrast ? Color.omniBorderHover : Color.omniBorder, lineWidth: increaseContrast ? 1 : 0.6)
            )
    }
}

// MARK: - View Extensions
extension View {
    /// Wraps content in a Linear/Raycast style container with adaptive 1px border and elevation
    func minimalCard(padding: CGFloat = 16, cornerRadius: CGFloat = 12, isHovered: Bool = false) -> some View {
        self.modifier(MinimalCardModifier(padding: padding, cornerRadius: cornerRadius, isHovered: isHovered))
    }
}
