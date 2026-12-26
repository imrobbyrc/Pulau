import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Pulau

final class ImageCompressTests: XCTestCase {
    private func url(_ path: String) -> URL {
        URL(fileURLWithPath: path)
    }

    func testOnlyKnownImageExtensionsAreAccepted() {
        for ext in ["png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "webp", "bmp", "PNG", "JPEG", "HEIC"] {
            XCTAssertTrue(
                ImageCompressPlan.isAcceptedFile(url("/tmp/photo.\(ext)")),
                "Expected .\(ext) to be accepted"
            )
        }
        for ext in ["mp4", "mov", "pdf", "txt", "gif", "svg"] {
            XCTAssertFalse(
                ImageCompressPlan.isAcceptedFile(url("/tmp/file.\(ext)")),
                "Expected .\(ext) to be rejected"
            )
        }
    }

    func testOutputURLSitsNextToSourceWithPresetExtension() {
        let source = url("/Pictures/vacation.png")

        let balanced = ImageCompressPlan.outputURL(for: source, preset: .jpegBalanced, fileExists: { _ in false })
        XCTAssertEqual(balanced.deletingLastPathComponent().path, "/Pictures")
        XCTAssertEqual(balanced.lastPathComponent, "vacation-compressed.jpg")

        let web = ImageCompressPlan.outputURL(for: source, preset: .web1920, fileExists: { _ in false })
        XCTAssertEqual(web.lastPathComponent, "vacation-compressed.jpg")

        let heic = ImageCompressPlan.outputURL(for: source, preset: .heicCompact, fileExists: { _ in false })
        XCTAssertEqual(heic.lastPathComponent, "vacation-compressed.heic")

        let png = ImageCompressPlan.outputURL(for: source, preset: .pngLossless, fileExists: { _ in false })
        XCTAssertEqual(png.lastPathComponent, "vacation-compressed.png")
    }

    func testOutputURLBumpsSuffixOnConflicts() {
        let occupied = Set([
            "/Pictures/vacation-compressed.jpg",
            "/Pictures/vacation-compressed-2.jpg",
        ])
        let output = ImageCompressPlan.outputURL(
            for: url("/Pictures/vacation.png"),
            preset: .jpegBalanced,
            fileExists: { occupied.contains($0.path) }
        )
        XCTAssertEqual(output.lastPathComponent, "vacation-compressed-3.jpg")
    }

    func testQueueCapAndNonImageFiltering() {
        let urls = (1...20).map { url("/Pictures/img\($0).png") }
        let accepted = ImageCompressPlan.acceptedQueuedURLs(urls)
        XCTAssertEqual(accepted.count, ImageCompressPlan.maximumQueuedJobs)
        XCTAssertEqual(ImageCompressPlan.maximumQueuedJobs, 10)

        let mixed = [url("/Pictures/a.heic"), url("/Movies/clip.mp4"), url("/Documents/doc.pdf"), url("/Pictures/b.webp")]
        let filtered = ImageCompressPlan.acceptedQueuedURLs(mixed)
        XCTAssertEqual(filtered, [url("/Pictures/a.heic").standardizedFileURL, url("/Pictures/b.webp").standardizedFileURL])
    }

    func testPresetMetadataMatchesTargets() {
        XCTAssertEqual(ImageCompressPreset.allCases.count, 4)

        XCTAssertEqual(ImageCompressPreset.jpegBalanced.fileExtension, "jpg")
        XCTAssertEqual(ImageCompressPreset.jpegBalanced.compressionQuality, 0.80)
        XCTAssertNil(ImageCompressPreset.jpegBalanced.maxPixelDimension)
        XCTAssertEqual(ImageCompressPreset.jpegBalanced.utTypeIdentifier as String, UTType.jpeg.identifier)

        XCTAssertEqual(ImageCompressPreset.web1920.fileExtension, "jpg")
        XCTAssertEqual(ImageCompressPreset.web1920.compressionQuality, 0.75)
        XCTAssertEqual(ImageCompressPreset.web1920.maxPixelDimension, 1920)
        XCTAssertEqual(ImageCompressPreset.web1920.resolutionLabel, "Up to 1920 px")

        XCTAssertEqual(ImageCompressPreset.heicCompact.fileExtension, "heic")
        XCTAssertEqual(ImageCompressPreset.heicCompact.compressionQuality, 0.70)
        XCTAssertNil(ImageCompressPreset.heicCompact.maxPixelDimension)
        XCTAssertEqual(ImageCompressPreset.heicCompact.utTypeIdentifier as String, UTType.heic.identifier)

        XCTAssertEqual(ImageCompressPreset.pngLossless.fileExtension, "png")
        XCTAssertNil(ImageCompressPreset.pngLossless.compressionQuality)
        XCTAssertNil(ImageCompressPreset.pngLossless.maxPixelDimension)
        XCTAssertEqual(ImageCompressPreset.pngLossless.utTypeIdentifier as String, UTType.png.identifier)

        for preset in ImageCompressPreset.allCases {
            XCTAssertFalse(preset.label.isEmpty)
            XCTAssertFalse(preset.summary.isEmpty)
            XCTAssertFalse(preset.shortLabel.isEmpty)
            XCTAssertFalse(preset.formatLabel.isEmpty)
            XCTAssertFalse(preset.resolutionLabel.isEmpty)
        }
    }

    @MainActor
    func testEnqueuingDuplicateURLsProducesDistinctOutputURLs() {
        let suiteName = "ImageCompressTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ImageCompressStore(defaults: defaults)
        let directory = "/tmp/pulau-image-queue-test-\(UUID().uuidString)"
        let photo = url("\(directory)/photo.png")

        // Dropping the same file twice in one batch reserves distinct outputs.
        store.enqueue([photo, photo])
        XCTAssertEqual(store.current?.output.lastPathComponent, "photo-compressed.jpg")
        XCTAssertEqual(store.queue.count, 1)
        XCTAssertEqual(store.queue.first?.output.lastPathComponent, "photo-compressed-2.jpg")

        // A subsequent drop while current + queued are active avoids both reserved outputs.
        store.enqueue([photo, url("\(directory)/photo.heic")])
        XCTAssertEqual(store.queue.count, 3)
        XCTAssertEqual(store.queue[1].output.lastPathComponent, "photo-compressed-3.jpg")
        XCTAssertEqual(store.queue[2].output.lastPathComponent, "photo-compressed-4.jpg")

        if let currentID = store.current?.id {
            store.cancel(jobID: currentID)
        }
    }

    @MainActor
    func testDisabledStoreIgnoresDropsAndPersistsPreferences() {
        let suiteName = "ImageCompressTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ImageCompressStore(defaults: defaults)
        XCTAssertTrue(store.isEnabled)
        XCTAssertEqual(store.selectedPreset, .jpegBalanced)
        XCTAssertTrue(store.stripMetadata)

        store.isEnabled = false
        store.selectedPreset = .heicCompact
        store.stripMetadata = false

        store.enqueue([url("/Pictures/photo.png")])
        XCTAssertNil(store.current)
        XCTAssertTrue(store.queue.isEmpty)

        let reloaded = ImageCompressStore(defaults: defaults)
        XCTAssertFalse(reloaded.isEnabled)
        XCTAssertEqual(reloaded.selectedPreset, .heicCompact)
        XCTAssertFalse(reloaded.stripMetadata)

        // Unknown persisted preset falls back cleanly to .jpegBalanced.
        defaults.set("unknownPreset", forKey: ImageCompressStore.presetKey)
        let fallback = ImageCompressStore(defaults: defaults)
        XCTAssertEqual(fallback.selectedPreset, .jpegBalanced)
    }

    func testEndToEndCompressionWeb1920HeicCompactAndPngLossless() async throws {
        let tempDir = URL(fileURLWithPath: "/tmp/pulau-image-e2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sourceURL = tempDir.appendingPathComponent("landscape.png")
        try createSyntheticImage(
            at: sourceURL,
            width: 2400,
            height: 1600,
            utType: UTType.png.identifier as CFString,
            includeMetadata: true
        )
        let sourceSize = try fileSize(at: sourceURL)
        XCTAssertGreaterThan(sourceSize, 50_000, "Synthetic PNG should have realistic non-trivial size")

        // 1. Web 1920px JPEG with metadata stripped.
        let webOutput = ImageCompressPlan.outputURL(for: sourceURL, preset: .web1920)
        let webJob = ImageCompressJob(
            id: UUID(),
            source: sourceURL,
            output: webOutput,
            preset: .web1920,
            sourceBytes: sourceSize
        )
        let webOutcome = await ImageCompressionEngine.run(job: webJob, stripMetadata: true, isCancelled: { false })
        guard case .completed = webOutcome else {
            return XCTFail("Expected .web1920 compression to complete, got \(webOutcome)")
        }

        let webProps = try imageProperties(at: webOutput)
        let webWidth = (webProps[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue ?? 0
        let webHeight = (webProps[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue ?? 0
        XCTAssertLessThanOrEqual(max(webWidth, webHeight), 1920)
        XCTAssertEqual(webWidth, 1920)
        XCTAssertEqual(webHeight, 1280)

        let webSize = try fileSize(at: webOutput)
        XCTAssertGreaterThan(webSize, 0)
        XCTAssertLessThan(webSize, sourceSize, "Web 1920px JPEG should be smaller than source 2400x1600 PNG")

        // Verify GPS and custom EXIF metadata were stripped.
        XCTAssertNil(webProps[kCGImagePropertyGPSDictionary as String], "GPS metadata must be stripped")
        let webExif = webProps[kCGImagePropertyExifDictionary as String] as? [String: Any]
        XCTAssertNil(webExif?[kCGImagePropertyExifUserComment as String], "EXIF UserComment must be stripped")
        XCTAssertNil(webExif?[kCGImagePropertyExifDateTimeOriginal as String], "EXIF DateTimeOriginal must be stripped")

        // 2. Smallest HEIC with metadata stripped.
        let heicOutput = ImageCompressPlan.outputURL(for: sourceURL, preset: .heicCompact)
        let heicJob = ImageCompressJob(
            id: UUID(),
            source: sourceURL,
            output: heicOutput,
            preset: .heicCompact,
            sourceBytes: sourceSize
        )
        let heicOutcome = await ImageCompressionEngine.run(job: heicJob, stripMetadata: true, isCancelled: { false })
        guard case .completed = heicOutcome else {
            return XCTFail("Expected .heicCompact compression to complete, got \(heicOutcome)")
        }

        let heicProps = try imageProperties(at: heicOutput)
        XCTAssertEqual((heicProps[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue, 2400)
        XCTAssertEqual((heicProps[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue, 1600)
        let heicSize = try fileSize(at: heicOutput)
        XCTAssertGreaterThan(heicSize, 0)
        XCTAssertLessThan(heicSize, sourceSize, "HEIC output should be smaller than source PNG")
        XCTAssertNil(heicProps[kCGImagePropertyGPSDictionary as String])

        // 3. Lossless PNG.
        let pngOutput = ImageCompressPlan.outputURL(for: sourceURL, preset: .pngLossless)
        let pngJob = ImageCompressJob(
            id: UUID(),
            source: sourceURL,
            output: pngOutput,
            preset: .pngLossless,
            sourceBytes: sourceSize
        )
        let pngOutcome = await ImageCompressionEngine.run(job: pngJob, stripMetadata: true, isCancelled: { false })
        guard case .completed = pngOutcome else {
            return XCTFail("Expected .pngLossless compression to complete, got \(pngOutcome)")
        }

        let pngProps = try imageProperties(at: pngOutput)
        XCTAssertEqual((pngProps[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue, 2400)
        XCTAssertEqual((pngProps[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue, 1600)
        XCTAssertGreaterThan(try fileSize(at: pngOutput), 0)
        XCTAssertNil(pngProps[kCGImagePropertyGPSDictionary as String])
    }

    func testCancellationLeavesNoOutputFile() async throws {
        let tempDir = URL(fileURLWithPath: "/tmp/pulau-image-cancel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sourceURL = tempDir.appendingPathComponent("sample.png")
        try createSyntheticImage(
            at: sourceURL,
            width: 400,
            height: 300,
            utType: UTType.png.identifier as CFString,
            includeMetadata: false
        )
        let outputURL = ImageCompressPlan.outputURL(for: sourceURL, preset: .jpegBalanced)
        let job = ImageCompressJob(
            id: UUID(),
            source: sourceURL,
            output: outputURL,
            preset: .jpegBalanced,
            sourceBytes: try fileSize(at: sourceURL)
        )

        let outcome = await ImageCompressionEngine.run(job: job, stripMetadata: true, isCancelled: { true })
        guard case .cancelled = outcome else {
            return XCTFail("Expected .cancelled outcome, got \(outcome)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: outputURL.path))
    }

    func testRotatedImageBakesOrientationWhenStrippingMetadata() async throws {
        let tempDir = URL(fileURLWithPath: "/tmp/pulau-image-orient-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sourceURL = tempDir.appendingPathComponent("rotated.jpg")
        try createSyntheticImage(
            at: sourceURL,
            width: 400,
            height: 200,
            utType: UTType.jpeg.identifier as CFString,
            includeMetadata: true,
            orientation: 6
        )

        let outputURL = ImageCompressPlan.outputURL(for: sourceURL, preset: .jpegBalanced)
        let job = ImageCompressJob(
            id: UUID(),
            source: sourceURL,
            output: outputURL,
            preset: .jpegBalanced,
            sourceBytes: try fileSize(at: sourceURL)
        )

        let outcome = await ImageCompressionEngine.run(job: job, stripMetadata: true, isCancelled: { false })
        guard case .completed = outcome else {
            return XCTFail("Expected .completed outcome, got \(outcome)")
        }

        let props = try imageProperties(at: outputURL)
        // Orientation 6 (90° CW) on a 400×200 raw buffer displays as 200×400 once baked.
        XCTAssertEqual((props[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue, 200)
        XCTAssertEqual((props[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue, 400)
        XCTAssertNil(props[kCGImagePropertyGPSDictionary as String])

        // With stripMetadata: false, orientation is still baked (reset to 1) while GPS/EXIF survive.
        let keepOutputURL = tempDir.appendingPathComponent("rotated-keep-meta.jpg")
        let keepJob = ImageCompressJob(
            id: UUID(),
            source: sourceURL,
            output: keepOutputURL,
            preset: .jpegBalanced,
            sourceBytes: try fileSize(at: sourceURL)
        )
        let keepOutcome = await ImageCompressionEngine.run(job: keepJob, stripMetadata: false, isCancelled: { false })
        guard case .completed = keepOutcome else {
            return XCTFail("Expected .completed outcome, got \(keepOutcome)")
        }

        let keepProps = try imageProperties(at: keepOutputURL)
        XCTAssertEqual((keepProps[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue, 200)
        XCTAssertEqual((keepProps[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue, 400)
        XCTAssertEqual((keepProps[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1, 1)
        XCTAssertNotNil(keepProps[kCGImagePropertyGPSDictionary as String])
    }

    // MARK: - Helpers

    private func createSyntheticImage(
        at url: URL,
        width: Int,
        height: Int,
        utType: CFString,
        includeMetadata: Bool,
        orientation: Int? = nil
    ) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        // Generate a small 256×256 tile with smooth color waves + subtle grain,
        // then tile + overlay a full-canvas gradient so PNG doesn't collapse to a few KB.
        let tileDim = 256
        var tileBytes = [UInt8](repeating: 255, count: tileDim * tileDim * 4)
        var rng: UInt32 = 0x1234_5678
        for y in 0..<tileDim {
            for x in 0..<tileDim {
                rng = rng &* 1_664_525 &+ 1_013_904_223
                let grain = Int((rng >> 24) & 0x0F) - 8
                let baseR = (x * 255) / tileDim
                let baseG = (y * 255) / tileDim
                let baseB = ((x + y) * 127) / tileDim
                let idx = (y * tileDim + x) * 4
                tileBytes[idx] = UInt8(clamping: baseR + grain)
                tileBytes[idx + 1] = UInt8(clamping: baseG + grain)
                tileBytes[idx + 2] = UInt8(clamping: baseB + grain)
                tileBytes[idx + 3] = 255
            }
        }

        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let tileImage: CGImage = try tileBytes.withUnsafeMutableBytes { rawBuffer in
            guard let tileContext = CGContext(
                data: rawBuffer.baseAddress,
                width: tileDim,
                height: tileDim,
                bitsPerComponent: 8,
                bytesPerRow: tileDim * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ), let img = tileContext.makeImage() else {
                throw NSError(domain: "ImageCompressTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create tile image"])
            }
            return img
        }

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw NSError(domain: "ImageCompressTests", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create canvas context"])
        }

        context.draw(tileImage, in: CGRect(x: 0, y: 0, width: tileDim, height: tileDim), byTiling: true)

        let gradientColors = [
            CGColor(srgbRed: 0.1, green: 0.3, blue: 0.8, alpha: 0.45),
            CGColor(srgbRed: 0.9, green: 0.5, blue: 0.2, alpha: 0.45),
            CGColor(srgbRed: 0.2, green: 0.7, blue: 0.4, alpha: 0.45),
        ] as CFArray
        let locations: [CGFloat] = [0.0, 0.5, 1.0]
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: gradientColors, locations: locations) {
            context.drawLinearGradient(
                gradient,
                start: .zero,
                end: CGPoint(x: CGFloat(width), y: CGFloat(height)),
                options: []
            )
        }

        guard let cgImage = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, utType, 1, nil) else {
            throw NSError(domain: "ImageCompressTests", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to create image destination"])
        }

        var options: [String: Any] = [:]
        if includeMetadata {
            options[kCGImagePropertyExifDictionary as String] = [
                kCGImagePropertyExifUserComment as String: "Pulau Test Camera Note",
                kCGImagePropertyExifDateTimeOriginal as String: "2026:12:26 10:00:00",
            ]
            options[kCGImagePropertyGPSDictionary as String] = [
                kCGImagePropertyGPSLatitude as String: 37.3349,
                kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitude as String: 122.0090,
                kCGImagePropertyGPSLongitudeRef as String: "W",
            ]
        }
        if let orientation {
            options[kCGImagePropertyOrientation as String] = orientation
        }

        CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw NSError(domain: "ImageCompressTests", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize synthetic image"])
        }
    }

    private func imageProperties(at url: URL) throws -> [String: Any] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            throw NSError(domain: "ImageCompressTests", code: 5, userInfo: [NSLocalizedDescriptionKey: "Failed to read image properties at \(url.path)"])
        }
        return properties
    }

    private func fileSize(at url: URL) throws -> Int64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.size] as? Int64) ?? 0
    }
}
