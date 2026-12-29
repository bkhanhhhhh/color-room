import Foundation
import Accelerate
import CoreGraphics

public struct HistogramData: Equatable {
    public let red: [Float]
    public let green: [Float]
    public let blue: [Float]
    public let luma: [Float]

    public static let empty = HistogramData(
        red: Array(repeating: 0, count: 64),
        green: Array(repeating: 0, count: 64),
        blue: Array(repeating: 0, count: 64),
        luma: Array(repeating: 0, count: 64)
    )
}

public enum HistogramCalculator {
    public static func compute(from cgImage: CGImage, bins: Int = 64) -> HistogramData {
        // Downsample to small buffer for <2ms real-time calculation
        let width = 160
        let height = max(1, Int(Double(cgImage.height) / Double(max(1, cgImage.width)) * Double(width)))
        let bytesPerRow = width * 4
        var rawData = [UInt8](repeating: 0, count: height * bytesPerRow)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rawData,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return .empty
        }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var rBins = [Float](repeating: 0, count: bins)
        var gBins = [Float](repeating: 0, count: bins)
        var bBins = [Float](repeating: 0, count: bins)
        var lBins = [Float](repeating: 0, count: bins)

        let scale = Float(bins - 1) / 255.0
        let pixelCount = width * height

        for i in 0..<pixelCount {
            let offset = i * 4
            let r = Float(rawData[offset])
            let g = Float(rawData[offset + 1])
            let b = Float(rawData[offset + 2])
            let l = 0.2126 * r + 0.7152 * g + 0.0722 * b

            rBins[Int(r * scale)] += 1
            gBins[Int(g * scale)] += 1
            bBins[Int(b * scale)] += 1
            lBins[Int(l * scale)] += 1
        }

        let maxVal = max(1.0, max(rBins.max() ?? 1, max(gBins.max() ?? 1, max(bBins.max() ?? 1, lBins.max() ?? 1))))
        return HistogramData(
            red: rBins.map { $0 / maxVal },
            green: gBins.map { $0 / maxVal },
            blue: bBins.map { $0 / maxVal },
            luma: lBins.map { $0 / maxVal }
        )
    }
}
