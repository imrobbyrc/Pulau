import CoreGraphics
import Foundation
import ImageIO

/// Native ImageIO image compression pipeline running off the main thread.
///
/// Decodes with orientation baked into pixels so rotated photos stay upright
/// even when EXIF metadata is stripped, optionally downscales via ImageIO's
/// hardware-accelerated thumbnailer, and writes to the preset's destination
/// format with optional metadata stripping.
nonisolated enum ImageCompressionEngine {
    enum Outcome: Sendable {
        case completed
        case cancelled
        case failed(String)
    }

    static func run(
        job: ImageCompressJob,
        stripMetadata: Bool,
        isCancelled: @escaping @Sendable () -> Bool
    ) async -> Outcome {
        await Task.detached(priority: .userInitiated) {
            runSync(job: job, stripMetadata: stripMetadata, isCancelled: isCancelled)
        }.value
    }

    private static func runSync(
        job: ImageCompressJob,
        stripMetadata: Bool,
        isCancelled: @escaping @Sendable () -> Bool
    ) -> Outcome {
        if isCancelled() {
            return .cancelled
        }

        guard let source = CGImageSourceCreateWithURL(job.source as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else {
            return .failed("Could not open the image file.")
        }

        let sourceProperties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        let pixelWidth = (sourceProperties?[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue ?? 0
        let pixelHeight = (sourceProperties?[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue ?? 0
        let maxSourceDimension = max(pixelWidth, pixelHeight)

        guard let cgImage = decodeImage(
            from: source,
            sourceProperties: sourceProperties,
            maxSourceDimension: maxSourceDimension,
            maxPixelDimension: job.preset.maxPixelDimension
        ) else {
            return .failed("Could not decode the image.")
        }

        if isCancelled() {
            return .cancelled
        }

        guard let destination = CGImageDestinationCreateWithURL(
            job.output as CFURL,
            job.preset.utTypeIdentifier,
            1,
            nil
        ) else {
            return .failed("Could not create the output image file.")
        }

        var options: [String: Any] = [:]
        if !stripMetadata, let sourceProperties {
            options = sanitizedMetadata(
                from: sourceProperties,
                pixelWidth: cgImage.width,
                pixelHeight: cgImage.height
            )
        }
        if let quality = job.preset.compressionQuality {
            options[kCGImageDestinationLossyCompressionQuality as String] = quality
        }

        CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)

        if isCancelled() {
            try? FileManager.default.removeItem(at: job.output)
            return .cancelled
        }

        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: job.output)
            return .failed("Could not write the compressed image.")
        }

        if isCancelled() {
            try? FileManager.default.removeItem(at: job.output)
            return .cancelled
        }

        return .completed
    }

    private static func decodeImage(
        from source: CGImageSource,
        sourceProperties: [String: Any]?,
        maxSourceDimension: Int,
        maxPixelDimension: Int?
    ) -> CGImage? {
        let orientation = resolvedOrientation(from: sourceProperties)
        let needsOrientationBake = orientation != 1

        if let maxDim = maxPixelDimension, maxSourceDimension > maxDim {
            return makeOrientedThumbnail(from: source, maxPixelSize: maxDim)
        }

        if needsOrientationBake, maxSourceDimension > 0 {
            if let oriented = makeOrientedThumbnail(from: source, maxPixelSize: maxSourceDimension) {
                return oriented
            }
        }

        guard let fullImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        // Fallback when container properties omitted pixel dimensions.
        let actualMax = max(fullImage.width, fullImage.height)
        if let maxDim = maxPixelDimension, actualMax > maxDim,
           let resized = makeOrientedThumbnail(from: source, maxPixelSize: maxDim) {
            return resized
        }
        if needsOrientationBake, actualMax > 0,
           let oriented = makeOrientedThumbnail(from: source, maxPixelSize: actualMax) {
            return oriented
        }

        return fullImage
    }

    private static func makeOrientedThumbnail(from source: CGImageSource, maxPixelSize: Int) -> CGImage? {
        let options: [String: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways as String: true,
            kCGImageSourceCreateThumbnailWithTransform as String: true,
            kCGImageSourceThumbnailMaxPixelSize as String: maxPixelSize,
            kCGImageSourceShouldCacheImmediately as String: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func resolvedOrientation(from properties: [String: Any]?) -> Int {
        guard let properties else { return 1 }
        if let topLevel = (properties[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue {
            return topLevel
        }
        if let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any],
           let tiffOrientation = (tiff[kCGImagePropertyTIFFOrientation as String] as? NSNumber)?.intValue {
            return tiffOrientation
        }
        return 1
    }

    /// Copies non-conflicting source metadata while resetting orientation to 1
    /// because any rotation has already been baked into the decoded `CGImage`.
    private static func sanitizedMetadata(
        from sourceProperties: [String: Any],
        pixelWidth: Int,
        pixelHeight: Int
    ) -> [String: Any] {
        var metadata = sourceProperties
        metadata.removeValue(forKey: kCGImagePropertyFileSize as String)
        metadata.removeValue(forKey: kCGImagePropertyPixelWidth as String)
        metadata.removeValue(forKey: kCGImagePropertyPixelHeight as String)
        metadata.removeValue(forKey: kCGImagePropertyPNGDictionary as String)
        metadata.removeValue(forKey: kCGImagePropertyJFIFDictionary as String)
        metadata[kCGImagePropertyOrientation as String] = 1

        if var tiff = metadata[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            if tiff[kCGImagePropertyTIFFOrientation as String] != nil {
                tiff[kCGImagePropertyTIFFOrientation as String] = 1
            }
            metadata[kCGImagePropertyTIFFDictionary as String] = tiff
        }

        if var exif = metadata[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            if exif[kCGImagePropertyExifPixelXDimension as String] != nil {
                exif[kCGImagePropertyExifPixelXDimension as String] = pixelWidth
            }
            if exif[kCGImagePropertyExifPixelYDimension as String] != nil {
                exif[kCGImagePropertyExifPixelYDimension as String] = pixelHeight
            }
            metadata[kCGImagePropertyExifDictionary as String] = exif
        }

        return metadata
    }
}
