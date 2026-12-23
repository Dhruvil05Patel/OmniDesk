//
//  Phase2VellumDropShelfTests.swift
//  OmniDeskTests
//
//  Created by Dhruvil Patel on 23/12/26.
//

import Testing
import Foundation
import AppKit
import SwiftUI
@testable import OmniDesk

@Suite(.serialized)
struct Phase2VellumDropShelfTests {

    @Test func testVellumPocketMetricsFanOutAndReduceMotionClamping() {
        #expect(VellumPocketMetrics.cardTransforms(count: 0, isDropActive: false, reduceMotion: false).isEmpty)
        #expect(VellumPocketMetrics.cardTransforms(count: -2, isDropActive: true, reduceMotion: true).isEmpty)

        // Caps stacked card count cleanly at 3
        let capped = VellumPocketMetrics.cardTransforms(count: 7, isDropActive: false, reduceMotion: false)
        #expect(capped.count == 3)
        #expect(capped[0].angleDegrees == -7.0)
        #expect(capped[1].angleDegrees == 0.0)
        #expect(capped[2].angleDegrees == 7.0)

        // Drop hover widens fan angles and lifts cards
        let dragFanned = VellumPocketMetrics.cardTransforms(count: 3, isDropActive: true, reduceMotion: false)
        #expect(dragFanned.count == 3)
        #expect(dragFanned[0].angleDegrees == -11.0)
        #expect(dragFanned[2].angleDegrees == 11.0)
        #expect(dragFanned[1].offsetY < capped[1].offsetY)

        // Reduce motion eliminates rotation and lateral fan offsets cleanly
        for count in 1...3 {
            for isDropActive in [false, true] {
                let reduced = VellumPocketMetrics.cardTransforms(
                    count: count,
                    isDropActive: isDropActive,
                    reduceMotion: true
                )
                #expect(reduced.count == count)
                for card in reduced {
                    #expect(card.angleDegrees == 0.0)
                    #expect(card.offsetX == 0.0)
                    #expect(card.offsetY <= 0.0)
                    #expect(card.scale >= 0.88 && card.scale <= 1.0)
                }
            }
        }
    }

    @MainActor
    @Test func testVellumDropZoneAndItemCardsFitHudBudgetAcrossSchemes() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omnidesk-vellum-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let existingFile = tempDir.appendingPathComponent("QuarterlyArchitectureNotes.md")
        try Data("# Q4 Notes".utf8).write(to: existingFile)

        let snippetFile = tempDir.appendingPathComponent("snippet.txt")
        try Data("Quick pasted snippet".utf8).write(to: snippetFile)

        let missingFile = tempDir.appendingPathComponent("RemovedFile.pdf")
        let defaultIcon = NSWorkspace.shared.icon(forFile: existingFile.path)

        for scheme in [ColorScheme.dark, ColorScheme.light] {
            for isEmpty in [true, false] {
                for isDropActive in [false, true] {
                    let dropZone = VellumPocketDropZone(
                        isEmpty: isEmpty,
                        isDropActive: isDropActive,
                        stagedCount: isEmpty ? 0 : 2,
                        previewIcons: isEmpty ? [] : [defaultIcon, defaultIcon]
                    )
                    .frame(maxWidth: 436)
                    .environment(\.colorScheme, scheme)

                    let host = NSHostingView(rootView: dropZone)
                    host.layoutSubtreeIfNeeded()
                    #expect(host.fittingSize.width > 0)
                    #expect(host.fittingSize.width <= 436)
                    #expect(host.fittingSize.height > 0)
                }
            }

            let items: [NotchShelfItem] = [
                NotchShelfItem(
                    displayName: existingFile.lastPathComponent,
                    fileURL: existingFile,
                    isTemporaryMaterializedFile: false,
                    fileSizeBytes: 2048,
                    kindBadge: "MARKDOWN"
                ),
                NotchShelfItem(
                    displayName: snippetFile.lastPathComponent,
                    fileURL: snippetFile,
                    isTemporaryMaterializedFile: true,
                    fileSizeBytes: 256,
                    kindBadge: "TEXT"
                ),
                NotchShelfItem(
                    displayName: missingFile.lastPathComponent,
                    fileURL: missingFile,
                    isTemporaryMaterializedFile: false,
                    fileSizeBytes: 4096,
                    kindBadge: "PDF"
                )
            ]

            for item in items {
                let card = VellumShelfItemCard(
                    item: item,
                    fileIcon: defaultIcon,
                    onAskAI: {},
                    onRevealInFinder: {},
                    onRemove: {},
                    dragOverlay: { Color.clear }
                )
                .frame(width: 436)
                .environment(\.colorScheme, scheme)

                let host = NSHostingView(rootView: card)
                host.layoutSubtreeIfNeeded()
                #expect(host.fittingSize.width <= 436)
                #expect(host.fittingSize.height >= 44)
            }
        }
    }

    @MainActor
    @Test func testDynamicIslandNotchShelfViewEmptyAndPopulatedHosting() throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omnidesk-vellum-host-\(UUID().uuidString)", isDirectory: true)
        let cacheDir = rootDir.appendingPathComponent("Cache", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let sampleFile = rootDir.appendingPathComponent("DesignSpec.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: sampleFile)

        let shelfManager = NotchShelfManager(temporaryCacheDirectoryURL: cacheDir, maxItems: 10)
        let controller = DynamicIslandPanelController()
        let viewModel = MainViewModel()

        // Empty pocket hosting
        let emptyHost = NSHostingView(
            rootView: DynamicIslandNotchShelfView(
                controller: controller,
                viewModel: viewModel,
                shelfManager: shelfManager,
                maxAvailableHeight: 320
            )
            .frame(width: 436)
        )
        emptyHost.layoutSubtreeIfNeeded()
        #expect(emptyHost.fittingSize.width <= 436)
        #expect(emptyHost.fittingSize.height > 0)

        // Populated shelf hosting with real file + snippet
        _ = shelfManager.addFileURLs([sampleFile])
        _ = shelfManager.addDroppedText("Hosted Vellum pocket note")
        let populatedHost = NSHostingView(
            rootView: DynamicIslandNotchShelfView(
                controller: controller,
                viewModel: viewModel,
                shelfManager: shelfManager,
                maxAvailableHeight: 320
            )
            .frame(width: 436)
        )
        populatedHost.layoutSubtreeIfNeeded()
        #expect(populatedHost.fittingSize.width <= 436)
        #expect(populatedHost.fittingSize.height > 0)
    }
}
