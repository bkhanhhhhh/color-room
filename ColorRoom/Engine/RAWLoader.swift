import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers
import UIKit

public enum ExportFormat: String, CaseIterable, Identifiable {
    case jpeg = "JPEG"
    case heic = "HEIC"
    case png = "PNG"
    case tiff16 = "TIFF 16-bit"

    public var id: String { rawValue }

    public var utType: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .png: return .png
        case .tiff16: return .tiff
        }
    }

    public var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .heic: return "heic"
        case .png: return "png"
        case .tiff16: return "tiff"
        }
    }
}

public enum RAWLoader {
    public static let rawExtensions: Set<String> = [
        "dng", "cr2", "cr3", "nef", "nrw", "arw", "srf", "sr2",
        "raf", "orf", "rw2", "pef", "srw", "raw", "3fr", "iiq"
    ]

    public static func isRAW(url: URL) -> Bool {
        rawExtensions.contains(url.pathExtension.lowercased())
    }

    /// Loads either a RAW file (via Apple CIRAWFilter) or a standard image into a CIImage
    public static func loadCIImage(
        from url: URL,
        rawSettings: RAWSettings,
        maxDimension: CGFloat? = nil
    ) -> CIImage? {
        var image: CIImage?

        if isRAW(url: url), let rawFilter = CIRAWFilter(imageURL: url) {
            rawFilter.boostAmount = rawSettings.boostAmount
            rawFilter.shadowBias = rawSettings.shadowBias
            rawFilter.luminanceNoiseReductionAmount = rawSettings.luminanceNoise
            rawFilter.colorNoiseReductionAmount = rawSettings.colorNoise
            image = rawFilter.outputImage
        } else {
            image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true])
        }

        guard let baseImage = image else { return nil }

        // Normalize origin to (0, 0)
        var normalized = baseImage
        if normalized.extent.origin != .zero {
            normalized = normalized.transformed(
                by: CGAffineTransform(translationX: -normalized.extent.origin.x, y: -normalized.extent.origin.y)
            )
        }

        // Optional downsample for snappy real-time preview
        if let maxDim = maxDimension {
            let longest = max(normalized.extent.width, normalized.extent.height)
            if longest > maxDim {
                let scale = maxDim / longest
                normalized = normalized.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            }
        }
        return normalized
    }

    /// Extracts EXIF / TIFF metadata from any photo or RAW file
    public static func extractMetadata(from url: URL) -> EXIFMetadata {
        var meta = EXIFMetadata()
        meta.fileExtension = url.pathExtension.uppercased()
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? Int64 {
            meta.fileSizeBytes = size
        }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return meta
        }

        meta.pixelWidth = props[kCGImagePropertyPixelWidth] as? Int ?? 0
        meta.pixelHeight = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        meta.colorSpace = props[kCGImagePropertyColorModel] as? String

        if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            meta.cameraMake = (tiff[kCGImagePropertyTIFFMake] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            meta.cameraModel = (tiff[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            meta.lensModel = exif[kCGImagePropertyExifLensModel] as? String
            if let fl = exif[kCGImagePropertyExifFocalLength] as? Double {
                meta.focalLength = String(format: "%.0fmm", fl)
            }
            if let fNum = exif[kCGImagePropertyExifFNumber] as? Double {
                meta.aperture = String(format: "f/%.1f", fNum)
            }
            if let exp = exif[kCGImagePropertyExifExposureTime] as? Double, exp > 0 {
                if exp < 1.0 {
                    meta.shutterSpeed = "1/\(Int(round(1.0 / exp)))s"
                } else {
                    meta.shutterSpeed = String(format: "%.1fs", exp)
                }
            }
            if let isos = exif[kCGImagePropertyExifISOSpeedRatings] as? [Int], let firstISO = isos.first {
                meta.iso = "\(firstISO)"
            }
            meta.dateTaken = exif[kCGImagePropertyExifDateTimeOriginal] as? String
        }
        return meta
    }

    /// Exports CGImage to Data while preserving original EXIF/TIFF/GPS metadata
    public static func exportImage(
        cgImage: CGImage,
        originalURL: URL?,
        format: ExportFormat,
        quality: Double,
        preserveEXIF: Bool
    ) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data as CFMutableData,
            format.utType.identifier as CFString,
            1,
            nil
        ) else { return nil }

        var options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]

        if preserveEXIF,
           let origURL = originalURL,
           let src = CGImageSourceCreateWithURL(origURL as CFURL, nil),
           let origProps = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            if let exif = origProps[kCGImagePropertyExifDictionary] {
                options[kCGImagePropertyExifDictionary] = exif
            }
            if let tiff = origProps[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                var cleanTiff = tiff
                cleanTiff[kCGImagePropertyTIFFOrientation] = 1
                cleanTiff[kCGImagePropertyTIFFSoftware] = "ColorRoom iOS"
                options[kCGImagePropertyTIFFDictionary] = cleanTiff
            }
            if let gps = origProps[kCGImagePropertyGPSDictionary] {
                options[kCGImagePropertyGPSDictionary] = gps
            }
        }

        CGImageDestinationAddImage(dest, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
