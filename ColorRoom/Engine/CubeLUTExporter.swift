import Foundation
import Metal
import CoreImage

/// Exports any ColorRoom EditRecipe (including Film Simulations & AI Color Match recipes)
/// as an industry-standard 33x33x33 Adobe/DaVinci `.cube` 3D LUT file using the exact Metal GPU pipeline.
public enum CubeLUTExporter {
    public static func exportCubeLUT(
        recipe: EditRecipe,
        title: String,
        lutsDirectory: URL,
        size: Int = 33
    ) -> URL? {
        guard let pipe = ColorPipeline() else { return nil }
        let width = size * size   // 1089 (R varies fastest across x = r + g*size)
        let height = size         // 33   (B varies along y)

        // Build clean pure-color recipe (disable spatial/geometric effects so 3D LUT is pure color science)
        var pureRecipe = recipe
        pureRecipe.clarity = 0
        pureRecipe.sharpening = 0
        pureRecipe.vignette = 0
        pureRecipe.grain = 0
        pureRecipe.halation = 0
        pureRecipe.bloom = 0
        pureRecipe.aiDenoise = 0
        pureRecipe.subjectMask.enabled = false
        pureRecipe.backgroundMask.enabled = false
        pureRecipe.linearMask.enabled = false
        pureRecipe.radialMask.enabled = false
        pureRecipe.portraitRetouch.enabled = false
        pureRecipe.healStrokes = []

        // Create shared rgba32Float lattice texture (1089 x 33)
        let inDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba32Float,
            width: width,
            height: height,
            mipmapped: false
        )
        inDesc.usage = [.shaderRead]
        inDesc.storageMode = .shared
        guard let inTex = pipe.device.makeTexture(descriptor: inDesc) else { return nil }

        let denom = Float(max(1, size - 1))
        var inputPixels = [Float](repeating: 0, count: width * height * 4)
        for b in 0..<size {
            let bf = Float(b) / denom
            for g in 0..<size {
                let gf = Float(g) / denom
                for r in 0..<size {
                    let rf = Float(r) / denom
                    let x = r + g * size
                    let idx = (b * width + x) * 4
                    inputPixels[idx] = rf
                    inputPixels[idx + 1] = gf
                    inputPixels[idx + 2] = bf
                    inputPixels[idx + 3] = 1.0
                }
            }
        }

        inputPixels.withUnsafeBytes { rawPtr in
            guard let base = rawPtr.baseAddress else { return }
            inTex.replace(
                region: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: width * 4 * MemoryLayout<Float>.stride
            )
        }

        // Run GPU grading into a shared rgba32Float output texture via direct prepared pass
        let outDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba32Float,
            width: width,
            height: height,
            mipmapped: false
        )
        outDesc.usage = [.shaderWrite, .shaderRead]
        outDesc.storageMode = .shared
        guard let outTex = pipe.device.makeTexture(descriptor: outDesc) else { return nil }

        let prepared = pipe.prepareVideoGrading(recipe: pureRecipe, lutsDirectory: lutsDirectory)
        guard pipe.gradeDirect(inputTexture: inTex, outputTexture: outTex, prepared: prepared) else {
            return nil
        }

        var outputPixels = [Float](repeating: 0, count: width * height * 4)
        outputPixels.withUnsafeMutableBytes { rawPtr in
            guard let base = rawPtr.baseAddress else { return }
            outTex.getBytes(
                base,
                bytesPerRow: width * 4 * MemoryLayout<Float>.stride,
                from: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0
            )
        }

        // Format standard .cube text (R fastest, then G, then B)
        let safeTitle = title
            .replacingOccurrences(of: "\"", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = safeTitle.isEmpty ? "ColorRoom LUT" : safeTitle

        var lines = [String]()
        lines.reserveCapacity(size * size * size + 8)
        lines.append("# Created by ColorRoom iOS")
        lines.append("TITLE \"\(finalTitle)\"")
        lines.append("LUT_3D_SIZE \(size)")
        lines.append("DOMAIN_MIN 0.0 0.0 0.0")
        lines.append("DOMAIN_MAX 1.0 1.0 1.0")

        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    let x = r + g * size
                    let idx = (b * width + x) * 4
                    let or = max(0, min(1, outputPixels[idx]))
                    let og = max(0, min(1, outputPixels[idx + 1]))
                    let ob = max(0, min(1, outputPixels[idx + 2]))
                    lines.append(String(format: "%.6f %.6f %.6f", or, og, ob))
                }
            }
        }

        let cleanFile = finalTitle
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "/", with: "-")
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(cleanFile)_ColorRoom.cube")

        do {
            try lines.joined(separator: "\n").write(to: outURL, atomically: true, encoding: .utf8)
            return outURL
        } catch {
            print("CubeLUTExporter write error: \(error)")
            return nil
        }
    }
}
