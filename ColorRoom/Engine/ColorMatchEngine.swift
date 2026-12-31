import Foundation
import CoreGraphics
import UIKit

/// On-device perceptual Color Match engine (Reinhard-inspired Tone + 3-Way Split-Toning + 8-Band HSL transfer).
/// Runs 100% offline in ~20-60ms on iPhone and produces an editable, non-destructive EditRecipe.
public enum ColorMatchEngine {
    private struct ZoneTint {
        var r: Float = 0
        var g: Float = 0
        var b: Float = 0
        var count: Float = 0

        mutating func add(r: Float, g: Float, b: Float, luma: Float) {
            self.r += (r - luma)
            self.g += (g - luma)
            self.b += (b - luma)
            self.count += 1
        }

        var mean: SIMD3<Float> {
            guard count > 8 else { return SIMD3<Float>(0, 0, 0) }
            return SIMD3<Float>(r / count, g / count, b / count)
        }
    }

    private struct BandAcc {
        var hueSum: Float = 0
        var satSum: Float = 0
        var lumSum: Float = 0
        var count: Float = 0
    }

    private struct ImageColorStats {
        var p02: Float = 0
        var p15: Float = 0.15
        var p50: Float = 0.50
        var p85: Float = 0.85
        var p98: Float = 0.98
        var warmth: Float = 0       // mean (R - B)
        var greenBias: Float = 0    // mean (G - 0.5*(R + B))
        var meanSat: Float = 0.3
        var shadowTint = SIMD3<Float>(0, 0, 0)
        var midTint = SIMD3<Float>(0, 0, 0)
        var highTint = SIMD3<Float>(0, 0, 0)
        var bands: [BandAcc] = Array(repeating: BandAcc(), count: 8)
    }

    /// Analyzes both source and reference images and generates a balanced EditRecipe matching the reference look.
    public static func match(source: CGImage, reference: CGImage) -> EditRecipe {
        let src = analyze(cgImage: source)
        let ref = analyze(cgImage: reference)

        var r = EditRecipe()

        // 1. Tone & Exposure & Contrast
        r.exposure = clamp((ref.p50 - src.p50) * 1.35, -0.85, 0.85)
        let srcRange = max(0.05, src.p85 - src.p15)
        let refRange = max(0.05, ref.p85 - ref.p15)
        r.contrast = clamp((refRange - srcRange) * 1.15, -0.42, 0.45)

        let srcHighRoll = src.p98 - src.p85
        let refHighRoll = ref.p98 - ref.p85
        r.highlights = clamp((refHighRoll - srcHighRoll) * 1.25, -0.45, 0.35)

        let srcShadRoll = src.p15 - src.p02
        let refShadRoll = ref.p15 - ref.p02
        r.shadows = clamp((refShadRoll - srcShadRoll) * 1.10, -0.35, 0.45)

        if ref.p02 > 0.035 {
            r.fade = clamp((ref.p02 - 0.02) * 1.55, 0.0, 0.26)
            r.blacks = clamp((ref.p02 - src.p02) * 0.70, -0.20, 0.22)
        } else {
            r.blacks = clamp((ref.p02 - src.p02) * 0.90, -0.28, 0.15)
        }
        r.whites = clamp((ref.p98 - src.p98) * 0.85, -0.25, 0.25)

        // 2. White Balance & Saturation
        r.temperature = clamp((ref.warmth - src.warmth) * 1.85, -0.48, 0.48)
        r.tint = clamp(-(ref.greenBias - src.greenBias) * 1.65, -0.35, 0.35)

        let satDelta = ref.meanSat - src.meanSat
        if ref.meanSat < 0.045 {
            // Reference is monochrome / B&W
            r.saturation = -1.0
        } else {
            r.saturation = clamp(satDelta * 1.25, -0.45, 0.38)
            r.vibrance = clamp(satDelta * 0.65, -0.28, 0.35)
        }

        // 3. 3-Way Split-Toning (Shadows / Midtones / Highlights Color Wheels)
        r.colorGrading.shadows = wheelFromTintDelta(ref.shadowTint - src.shadowTint, gain: 2.2, maxSat: 0.40)
        r.colorGrading.midtones = wheelFromTintDelta(ref.midTint - src.midTint, gain: 1.5, maxSat: 0.26)
        r.colorGrading.highlights = wheelFromTintDelta(ref.highTint - src.highTint, gain: 2.0, maxSat: 0.36)

        // 4. 8-Band HSL Statistical Transfer (with gentle skin-tone protection on Orange)
        if r.saturation > -0.95 {
            for i in 0..<8 {
                let sb = src.bands[i]
                let rb = ref.bands[i]
                guard sb.count >= 24 && rb.count >= 24 else { continue }

                let sHue = sb.hueSum / sb.count
                let rHue = rb.hueSum / rb.count
                let sSat = sb.satSum / sb.count
                let rSat = rb.satSum / rb.count
                let sLum = sb.lumSum / sb.count
                let rLum = rb.lumSum / rb.count

                let isSkinBand = (i == HSLColorBand.orange.rawValue)
                let hueCap: Float = isSkinBand ? 0.10 : 0.28
                let satCap: Float = isSkinBand ? 0.16 : 0.36
                let lumCap: Float = isSkinBand ? 0.16 : 0.22

                let dHue = clamp((rHue - sHue) * (isSkinBand ? 0.45 : 0.75), -hueCap, hueCap)
                let dSat = clamp((rSat - sSat) * (isSkinBand ? 0.55 : 0.95), -satCap, satCap)
                let dLum = clamp((rLum - sLum) * 0.65, -lumCap, lumCap)

                r.hsl[i] = HSLAdjustment(hue: dHue, saturation: dSat, luminance: dLum)
            }
        }

        // 5. Subtle analog film texture when reference has lifted matte blacks
        if r.fade > 0.06 {
            r.grain = 0.09
            r.bloom = 0.10
        }

        return r
    }

    // MARK: - Private Pixel Analysis (128x128 sRGB)
    private static func analyze(cgImage: CGImage) -> ImageColorStats {
        let size = 128
        let bytesPerPixel = 4
        let bytesPerRow = size * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: size * size * bytesPerPixel)

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: &pixels,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return ImageColorStats()
        }

        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

        var stats = ImageColorStats()
        var lumaHist = [Int](repeating: 0, count: 256)
        let total = size * size

        var warmthSum: Float = 0
        var greenSum: Float = 0
        var satSum: Float = 0
        var shadowsAcc = ZoneTint()
        var midsAcc = ZoneTint()
        var highsAcc = ZoneTint()

        let bandCenters: [Float] = HSLColorBand.allCases.map(\.centerHue)

        for idx in 0..<total {
            let off = idx * 4
            let r = Float(pixels[off]) / 255.0
            let g = Float(pixels[off + 1]) / 255.0
            let b = Float(pixels[off + 2]) / 255.0

            let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
            let bin = max(0, min(255, Int(luma * 255.0)))
            lumaHist[bin] += 1

            warmthSum += (r - b)
            greenSum += (g - 0.5 * (r + b))

            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let delta = maxC - minC
            let sat = maxC > 0.001 ? (delta / maxC) : 0
            satSum += sat

            if luma < 0.28 {
                shadowsAcc.add(r: r, g: g, b: b, luma: luma)
            } else if luma < 0.72 {
                midsAcc.add(r: r, g: g, b: b, luma: luma)
            } else {
                highsAcc.add(r: r, g: g, b: b, luma: luma)
            }

            if sat > 0.08 && luma > 0.06 && luma < 0.94 && delta > 0.001 {
                var hueDeg: Float
                if maxC == r {
                    hueDeg = 60.0 * (((g - b) / delta).truncatingRemainder(dividingBy: 6.0))
                } else if maxC == g {
                    hueDeg = 60.0 * (((b - r) / delta) + 2.0)
                } else {
                    hueDeg = 60.0 * (((r - g) / delta) + 4.0)
                }
                if hueDeg < 0 { hueDeg += 360.0 }

                // Find nearest of the 8 HSL bands
                var bestBand = 0
                var bestSignedDist: Float = 180.0
                for bIdx in 0..<8 {
                    var d = hueDeg - bandCenters[bIdx]
                    if d > 180 { d -= 360 }
                    if d < -180 { d += 360 }
                    if abs(d) < abs(bestSignedDist) {
                        bestSignedDist = d
                        bestBand = bIdx
                    }
                }
                // Normalize local hue offset around band center into [-1, 1]
                let normOffset = clamp(bestSignedDist / 30.0, -1, 1)
                stats.bands[bestBand].hueSum += normOffset
                stats.bands[bestBand].satSum += sat
                stats.bands[bestBand].lumSum += luma
                stats.bands[bestBand].count += 1
            }
        }

        let invN = 1.0 / Float(total)
        stats.warmth = warmthSum * invN
        stats.greenBias = greenSum * invN
        stats.meanSat = satSum * invN
        stats.shadowTint = shadowsAcc.mean
        stats.midTint = midsAcc.mean
        stats.highTint = highsAcc.mean

        stats.p02 = percentile(from: lumaHist, total: total, p: 0.02)
        stats.p15 = percentile(from: lumaHist, total: total, p: 0.15)
        stats.p50 = percentile(from: lumaHist, total: total, p: 0.50)
        stats.p85 = percentile(from: lumaHist, total: total, p: 0.85)
        stats.p98 = percentile(from: lumaHist, total: total, p: 0.98)

        return stats
    }

    private static func percentile(from hist: [Int], total: Int, p: Float) -> Float {
        let target = Int(Float(total) * p)
        var acc = 0
        for i in 0..<256 {
            acc += hist[i]
            if acc >= target {
                return Float(i) / 255.0
            }
        }
        return 1.0
    }

    private static func wheelFromTintDelta(_ delta: SIMD3<Float>, gain: Float, maxSat: Float) -> ColorWheelValue {
        // Convert RGB tint vector to angle on color wheel (R=0, G=120deg, B=240deg)
        let x = delta.x - 0.5 * delta.y - 0.5 * delta.z
        let y = 0.8660254 * (delta.y - delta.z)
        let mag = sqrt(x * x + y * y)
        guard mag > 0.006 else { return ColorWheelValue() }

        var angle = atan2(y, x)
        if angle < 0 { angle += 2.0 * .pi }
        let hue = angle / (2.0 * .pi)
        let sat = clamp(mag * gain, 0, maxSat)
        return ColorWheelValue(hue: hue, saturation: sat, luminance: 0)
    }

    private static func clamp(_ v: Float, _ lo: Float, _ hi: Float) -> Float {
        max(lo, min(hi, v))
    }
}
