//
//  VellumDropShelfViews.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 23/12/26.
//

import AppKit
import CoreGraphics
import Foundation
import SwiftUI

// MARK: - Vellum Pocket Fan-Out Geometry

/// Deterministic transform describing one stacked mini-card inside the Vellum Drop Shelf pocket.
public nonisolated struct VellumCardTransform: Sendable, Equatable {
    public let angleDegrees: Double
    public let offsetX: CGFloat
    public let offsetY: CGFloat
    public let scale: CGFloat
    public let opacity: Double

    public init(
        angleDegrees: Double,
        offsetX: CGFloat,
        offsetY: CGFloat,
        scale: CGFloat,
        opacity: Double
    ) {
        self.angleDegrees = angleDegrees
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.scale = scale
        self.opacity = opacity
    }
}

/// Computes bounded card-stack transforms for up to `3` cards in the Vellum pocket preview.
public nonisolated enum VellumPocketMetrics: Sendable {

    /// Returns bounded transforms (`0...3` items); clamps rotation and lateral fan offsets to zero when `reduceMotion == true`.
    public static func cardTransforms(
        count: Int,
        isDropActive: Bool,
        reduceMotion: Bool
    ) -> [VellumCardTransform] {
        let clampedCount = min(max(count, 0), 3)
        guard clampedCount > 0 else { return [] }

        if reduceMotion {
            return (0..<clampedCount).map { idx in
                let depth = clampedCount - 1 - idx
                return VellumCardTransform(
                    angleDegrees: 0.0,
                    offsetX: 0.0,
                    offsetY: CGFloat(-depth) * (isDropActive ? 2.5 : 1.5),
                    scale: max(0.88, 1.0 - CGFloat(depth) * 0.04),
                    opacity: max(0.68, 1.0 - Double(depth) * 0.14)
                )
            }
        }

        let angles: [Double]
        let xOffsets: [CGFloat]
        switch clampedCount {
        case 1:
            angles = [0.0]
            xOffsets = [0.0]
        case 2:
            angles = isDropActive ? [-10.0, 10.0] : [-6.0, 6.0]
            xOffsets = isDropActive ? [-7.5, 7.5] : [-4.5, 4.5]
        default:
            angles = isDropActive ? [-11.0, 0.0, 11.0] : [-7.0, 0.0, 7.0]
            xOffsets = isDropActive ? [-8.5, 0.0, 8.5] : [-5.5, 0.0, 5.5]
        }

        let activeLift: CGFloat = isDropActive ? -3.0 : 0.0
        return (0..<clampedCount).map { idx in
            let isCenter = (clampedCount == 3 && idx == 1) || clampedCount == 1
            return VellumCardTransform(
                angleDegrees: angles[idx],
                offsetX: xOffsets[idx],
                offsetY: activeLift + (isCenter ? -1.5 : 0.0),
                scale: isCenter ? 1.0 : 0.94,
                opacity: isCenter ? 1.0 : 0.88
            )
        }
    }
}

// MARK: - Vellum Stack Preview Badge

/// Miniature layered glass pocket folder fanning up to 3 preview cards when dragging or empty.
public struct VellumPocketStackPreview: View {
    public let previewIcons: [NSImage]
    public let isEmpty: Bool
    public let isDropActive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(previewIcons: [NSImage], isEmpty: Bool, isDropActive: Bool) {
        self.previewIcons = previewIcons
        self.isEmpty = isEmpty
        self.isDropActive = isDropActive
    }

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    public var body: some View {
        let cardCount = isEmpty ? 3 : max(1, min(previewIcons.count, 3))
        let transforms = VellumPocketMetrics.cardTransforms(
            count: cardCount,
            isDropActive: isDropActive,
            reduceMotion: reduceMotion
        )
        let strokeColor = isDropActive
            ? Color.omniAccent.opacity(increaseContrast ? 0.95 : 0.72)
            : (increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.surfaceStroke)

        ZStack(alignment: .bottom) {
            // Back Vellum Pocket Silhouette
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(reduceTransparency ? DynamicIslandPalette.opaqueSurface : DynamicIslandPalette.controlFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(strokeColor.opacity(0.65), lineWidth: increaseContrast ? 1.25 : 0.8)
                )
                .frame(width: 34, height: 26)
                .offset(y: -2)

            // Fanned Mini File Cards
            ZStack {
                ForEach(0..<transforms.count, id: \.self) { index in
                    let transform = transforms[index]
                    let icon: NSImage? = (!isEmpty && index < previewIcons.count) ? previewIcons[index] : nil

                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(
                            reduceTransparency
                                ? DynamicIslandPalette.opaqueSurface
                                : DynamicIslandPalette.surface
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.omniAccent.opacity(isDropActive ? 0.24 : 0.12))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(
                                    Color.white.opacity(increaseContrast ? 0.55 : 0.26),
                                    lineWidth: increaseContrast ? 1.0 : 0.6
                                )
                        )
                        .overlay {
                            if let icon {
                                Image(nsImage: icon)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 11, height: 11)
                            } else {
                                Image(systemName: index == transforms.count - 1 ? "doc.fill" : "photo.fill")
                                    .font(.system(size: 7.5, weight: .semibold))
                                    .foregroundColor(isDropActive ? Color.omniAccent : DynamicIslandPalette.textSecondary)
                            }
                        }
                        .frame(width: 16, height: 19)
                        .scaleEffect(transform.scale)
                        .opacity(transform.opacity)
                        .rotationEffect(.degrees(transform.angleDegrees), anchor: .bottom)
                        .offset(x: transform.offsetX, y: transform.offsetY - 5)
                }
            }

            // Front Translucent Vellum Pocket Lip
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(
                    reduceTransparency
                        ? DynamicIslandPalette.opaqueSurface
                        : DynamicIslandPalette.inputFill
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    (isDropActive ? Color.omniAccent : Color.white).opacity(isDropActive ? 0.26 : 0.12),
                                    Color.clear
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(strokeColor, lineWidth: increaseContrast ? 1.5 : 0.9)
                )
                .overlay {
                    Image(systemName: isDropActive ? "arrow.down.circle.fill" : "tray.and.arrow.down.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(isDropActive ? Color.omniAccent : DynamicIslandPalette.textPrimary)
                }
                .frame(width: 36, height: 17)
        }
        .frame(width: 44, height: 34)
        .animation(
            reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78),
            value: isDropActive
        )
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }
}

// MARK: - Vellum Pocket Drop Zone

/// Layered Vellum pocket drop surface preserving compact height when staged items populate the shelf.
public struct VellumPocketDropZone: View {
    public let isEmpty: Bool
    public let isDropActive: Bool
    public let stagedCount: Int
    public let previewIcons: [NSImage]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(
        isEmpty: Bool,
        isDropActive: Bool,
        stagedCount: Int,
        previewIcons: [NSImage] = []
    ) {
        self.isEmpty = isEmpty
        self.isDropActive = isDropActive
        self.stagedCount = stagedCount
        self.previewIcons = previewIcons
    }

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var borderColor: Color {
        if isDropActive {
            return Color.omniAccent
        }
        return increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.surfaceStroke
    }

    private var borderWidth: CGFloat {
        if isDropActive {
            return increaseContrast ? 2.5 : 2.0
        }
        return increaseContrast ? 1.5 : 1.0
    }

    private var useDashedStroke: Bool {
        isEmpty || isDropActive || differentiateWithoutColor
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let stagedUnit = stagedCount == 1 ? "item" : "items"

        VStack(spacing: 0) {
            // Subtle Top Folder Back-Lip Tab contained strictly inside layout bounds
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(reduceTransparency ? DynamicIslandPalette.opaqueSurface : DynamicIslandPalette.controlFill.opacity(0.65))
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(
                            borderColor.opacity(increaseContrast ? 0.85 : 0.40),
                            lineWidth: increaseContrast ? 1.0 : 0.6
                        )
                )
                .frame(width: 92, height: 4)
                .padding(.bottom, -1)
                .accessibilityHidden(true)

            HStack(spacing: 10) {
                if isEmpty || isDropActive {
                    VellumPocketStackPreview(
                        previewIcons: previewIcons,
                        isEmpty: isEmpty,
                        isDropActive: isDropActive
                    )
                } else {
                    Image(systemName: "tray.and.arrow.down.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(Color.omniAccent)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(reduceTransparency ? DynamicIslandPalette.opaqueSurface : DynamicIslandPalette.controlFill)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(
                                    increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke,
                                    lineWidth: increaseContrast ? 1.25 : 0.8
                                )
                        )
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(isDropActive ? "Release to Stage on Notch Shelf" : "Drop Files, Links, Images, or Snippets")
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                        .foregroundColor(increaseContrast ? .white : DynamicIslandPalette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text(
                        isEmpty
                            ? "Drag anything from Finder, Safari, or screenshots here — drag out anytime without moving originals."
                            : "Drop more items above, or drag staged files straight out to Finder, Mail, Slack, or Xcode."
                    )
                    .font(.system(size: 9.5))
                    .foregroundColor(increaseContrast ? DynamicIslandPalette.textPrimary : DynamicIslandPalette.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, isEmpty || isDropActive ? 12 : 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                ZStack {
                    shape.fill(reduceTransparency ? DynamicIslandPalette.opaqueSurface : DynamicIslandPalette.inputFill)

                    if !reduceTransparency {
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    (isDropActive ? Color.omniAccent : Color.white).opacity(isDropActive ? 0.20 : 0.08),
                                    Color.clear
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
                }
            )
            .overlay(
                shape
                    .inset(by: borderWidth * 0.5)
                    .stroke(
                        borderColor,
                        style: useDashedStroke
                            ? StrokeStyle(lineWidth: borderWidth, dash: [6, 4])
                            : StrokeStyle(lineWidth: borderWidth)
                    )
            )
            .overlay(
                shape
                    .inset(by: 0.75)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(increaseContrast ? 0.30 : 0.14),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
            )
        }
        .animation(
            reduceMotion ? nil : .easeInOut(duration: 0.16),
            value: isDropActive
        )
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Notch Drop Shelf drop zone")
        .accessibilityValue(isDropActive ? "Drop target active" : "\(stagedCount) \(stagedUnit) staged")
        .accessibilityHint("Drag files, URLs, images, or text snippets here to stage them")
    }
}

// MARK: - Vellum Staged Item Card

/// Tactile Vellum file card isolating the AppKit `NSDraggingSource` left zone from quick-action buttons.
public struct VellumShelfItemCard<DragOverlay: View>: View {
    public let item: NotchShelfItem
    public let fileIcon: NSImage
    public let onAskAI: () -> Void
    public let onRevealInFinder: () -> Void
    public let onRemove: () -> Void
    @ViewBuilder public let dragOverlay: () -> DragOverlay

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var isHovered: Bool = false

    public init(
        item: NotchShelfItem,
        fileIcon: NSImage,
        onAskAI: @escaping () -> Void,
        onRevealInFinder: @escaping () -> Void,
        onRemove: @escaping () -> Void,
        @ViewBuilder dragOverlay: @escaping () -> DragOverlay
    ) {
        self.item = item
        self.fileIcon = fileIcon
        self.onAskAI = onAskAI
        self.onRevealInFinder = onRevealInFinder
        self.onRemove = onRemove
        self.dragOverlay = dragOverlay
    }

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var strokeColor: Color {
        if isHovered {
            return increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.surfaceStroke
        }
        return increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
    }

    private var strokeWidth: CGFloat {
        increaseContrast ? 1.5 : 1.0
    }

    private var baseActionStroke: Color {
        increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
    }

    public var body: some View {
        let exists = item.existsOnDisk
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        HStack(spacing: 8) {
            // Left Draggable Region (AppKit NSDraggingSource overlay isolated cleanly from SwiftUI buttons)
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(reduceTransparency ? DynamicIslandPalette.opaqueSurface : DynamicIslandPalette.controlFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(
                                    increaseContrast ? DynamicIslandPalette.highContrastInputStroke : Color.white.opacity(0.14),
                                    lineWidth: increaseContrast ? 1.25 : 0.75
                                )
                        )

                    Image(nsImage: fileIcon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 24, height: 24)
                        .opacity(exists ? 1.0 : 0.55)
                }
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(item.displayName)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundColor(exists ? (increaseContrast ? .white : DynamicIslandPalette.textPrimary) : DynamicIslandPalette.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: 4.5) {
                        vellumBadge(item.kindBadge, tint: Color.omniAccent, bold: true)

                        if item.fileSizeBytes > 0 {
                            Text(item.formattedFileSize)
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundColor(DynamicIslandPalette.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }

                        if item.isTemporaryMaterializedFile {
                            vellumBadge("Snippet", tint: Color.omniAmber, bold: false)
                        }

                        if !exists {
                            vellumBadge("Missing", tint: Color.omniRed, bold: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay {
                if exists {
                    dragOverlay()
                        .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(item.displayName), \(item.kindBadge)")
            .accessibilityValue(
                [
                    item.fileSizeBytes > 0 ? item.formattedFileSize : nil,
                    exists ? "Ready to drag out" : "Missing on disk"
                ]
                .compactMap { $0 }
                .joined(separator: ", ")
            )
            .accessibilityHint("Drag this item out onto another app such as Finder, Mail, or Slack")

            // Right Quick Action Buttons (spaced >= 7pt so -2pt focus rings remain distinct and unclipped)
            HStack(spacing: 7) {
                Button(action: onAskAI) {
                    HStack(spacing: 3) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(Color.omniAccent)
                            .accessibilityHidden(true)
                        Text("Ask AI")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(increaseContrast ? .white : DynamicIslandPalette.textPrimary)
                    }
                    .padding(.horizontal, 7)
                    .frame(minHeight: 24)
                    .background(Capsule().fill(DynamicIslandPalette.controlFill))
                    .overlay(Capsule().stroke(baseActionStroke, lineWidth: strokeWidth))
                    .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .disabled(!exists)
                .help("Ask OmniDesk Assistant about \(item.displayName)")
                .accessibilityLabel("Ask AI about \(item.displayName)")
                .accessibilityHint("Switches to Assistant and inspects this file")

                Button(action: onRevealInFinder) {
                    Image(systemName: "folder")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(exists ? (increaseContrast ? .white : DynamicIslandPalette.textPrimary) : DynamicIslandPalette.textMuted)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(DynamicIslandPalette.controlFill))
                        .overlay(Circle().stroke(baseActionStroke, lineWidth: strokeWidth))
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .disabled(!exists)
                .help("Reveal \(item.displayName) in Finder")
                .accessibilityLabel("Reveal \(item.displayName) in Finder")
                .accessibilityHint("Opens a Finder window selecting this file")

                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(Color.omniRed)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.omniRed.opacity(reduceTransparency ? 0.24 : 0.14)))
                        .overlay(
                            Circle().stroke(
                                Color.omniRed.opacity(increaseContrast ? 0.85 : 0.42),
                                lineWidth: strokeWidth
                            )
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Remove \(item.displayName) from shelf")
                .accessibilityLabel("Remove \(item.displayName)")
                .accessibilityHint("Removes this item from the shelf without deleting original files")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            ZStack {
                shape.fill(
                    reduceTransparency
                        ? DynamicIslandPalette.opaqueSurface
                        : (isHovered ? DynamicIslandPalette.controlFill : DynamicIslandPalette.inputFill)
                )

                if !reduceTransparency {
                    shape.fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isHovered ? 0.08 : 0.04),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
            }
        )
        .overlay(
            shape
                .inset(by: strokeWidth * 0.5)
                .stroke(strokeColor, lineWidth: strokeWidth)
                .allowsHitTesting(false)
        )
        .overlay(
            shape
                .inset(by: 0.75)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(increaseContrast ? 0.24 : 0.12),
                            Color.clear
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
        )
        .environment(\.colorScheme, .dark)
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeInOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }
        }
    }

    private func vellumBadge(_ text: String, tint: Color, bold: Bool) -> some View {
        Text(text)
            .font(.system(size: 8.5, weight: bold ? .bold : .semibold, design: bold ? .monospaced : .rounded))
            .fixedSize(horizontal: true, vertical: false)
            .foregroundColor(increaseContrast ? .white : DynamicIslandPalette.textPrimary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(tint.opacity(reduceTransparency ? 0.30 : 0.20)))
            .overlay(
                Capsule().stroke(
                    tint.opacity(increaseContrast ? 0.85 : 0.50),
                    lineWidth: increaseContrast ? 1.25 : 0.8
                )
            )
    }
}
