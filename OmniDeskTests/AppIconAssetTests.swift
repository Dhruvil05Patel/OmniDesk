//
//  AppIconAssetTests.swift
//  OmniDeskTests
//
//  Created by Dhruvil Patel on 18/12/26.
//

import Testing
import Foundation
import AppKit
@testable import OmniDesk

@Suite(.serialized)
struct AppIconAssetTests {

    @MainActor
    @Test func testLiquidTitaniumAppIconCompiledIntoAppBundle() throws {
        let appBundle = Bundle(for: ActionHandler.self)
        let icnsURL = try #require(appBundle.url(forResource: "AppIcon", withExtension: "icns"))
        let assetsCarURL = try #require(appBundle.url(forResource: "Assets", withExtension: "car"))
        #expect(FileManager.default.fileExists(atPath: assetsCarURL.path))

        // Thinned macOS AppIcon.icns includes 16px..256px bitmap representations.
        let iconImage = try #require(NSImage(contentsOf: icnsURL))
        let pixelWidths = Set(iconImage.representations.map(\.pixelsWide)).filter { $0 > 0 }
        #expect(!pixelWidths.isEmpty)
        #expect((pixelWidths.max() ?? 0) >= 256)
        #expect(pixelWidths.contains(where: { $0 <= 32 }))

        // Verify transparent macOS squircle exterior and luminous centered prism core.
        let largestRep = try #require(
            iconImage.representations
                .compactMap { $0 as? NSBitmapImageRep }
                .max(by: { $0.pixelsWide < $1.pixelsWide })
        )
        let cornerColor = try #require(largestRep.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB))
        #expect(cornerColor.alphaComponent < 0.05)

        let centerColor = try #require(
            largestRep.colorAt(x: largestRep.pixelsWide / 2, y: largestRep.pixelsHigh / 2)?
                .usingColorSpace(.sRGB)
        )
        #expect(centerColor.alphaComponent > 0.90)
        let centerLuminance = max(centerColor.redComponent, max(centerColor.greenComponent, centerColor.blueComponent))
        #expect(centerLuminance > 0.35)

        // Verify high-resolution asset catalog image resolves from Assets.car (>= 512px).
        let catalogIcon = try #require(appBundle.image(forResource: NSImage.Name("AppIcon")))
        var highResRect = NSRect(x: 0, y: 0, width: 512, height: 512)
        let highResCG = try #require(catalogIcon.cgImage(forProposedRect: &highResRect, context: nil, hints: nil))
        #expect(highResCG.width >= 512)
        #expect(highResCG.height >= 512)

        let appIcon = NSApplication.shared.applicationIconImage
        #expect(appIcon != nil)
        #expect((appIcon?.size.width ?? 0) > 0)
    }
}
