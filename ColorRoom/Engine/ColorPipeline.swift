import Foundation
import Metal
import MetalKit
import CoreImage
import UIKit

public final class ColorPipeline {
    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    public let ciContext: CIContext

    private let colorGradingPSO: MTLComputePipelineState
    private let aiDenoisePSO: MTLComputePipelineState
    private let localMaskPSO: MTLComputePipelineState
    private let portraitRetouchPSO: MTLComputePipelineState
    private let inpaintStepPSO: MTLComputePipelineState

    private var dummy2DTexture: MTLTexture
    private var dummy3DTexture: MTLTexture
    private var curveTexture: MTLTexture
    private var lutCache: [String: MTLTexture] = [:]

    public init?() {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue(),
              let library = dev.makeDefaultLibrary() else {
            return nil
        }
        self.device = dev
        self.commandQueue = queue
        self.ciContext = CIContext(mtlDevice: dev, options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedSRGB) as Any,
            .cacheIntermediates: false
        ])

        do {
            guard let fGrade = library.makeFunction(name: "colorGradingKernel"),
                  let fDenoise = library.makeFunction(name: "aiDenoiseKernel"),
                  let fMask = library.makeFunction(name: "localMaskKernel"),
                  let fPortrait = library.makeFunction(name: "portraitRetouchKernel"),
                  let fInpaint = library.makeFunction(name: "inpaintStepKernel") else {
                return nil
            }
            self.colorGradingPSO = try dev.makeComputePipelineState(function: fGrade)
            self.aiDenoisePSO = try dev.makeComputePipelineState(function: fDenoise)
            self.localMaskPSO = try dev.makeComputePipelineState(function: fMask)
            self.portraitRetouchPSO = try dev.makeComputePipelineState(function: fPortrait)
            self.inpaintStepPSO = try dev.makeComputePipelineState(function: fInpaint)
        } catch {
            print("ColorPipeline PSO init error: \(error)")
            return nil
        }

        // Create 1x1 dummy 2D texture
        let d2 = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        d2.usage = [.shaderRead]
        guard let dt2 = dev.makeTexture(descriptor: d2) else { return nil }
        self.dummy2DTexture = dt2

        // Create 2x2x2 dummy 3D LUT texture
        let d3 = MTLTextureDescriptor()
        d3.textureType = .type3D
        d3.pixelFormat = .rgba32Float
        d3.width = 2; d3.height = 2; d3.depth = 2
        d3.usage = [.shaderRead]
        guard let dt3 = dev.makeTexture(descriptor: d3) else { return nil }
        self.dummy3DTexture = dt3

        // Create 256x4 1D-rows Tone Curve texture (row 0=RGB, 1=R, 2=G, 3=B)
        let cd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: 256, height: 4, mipmapped: false)
        cd.usage = [.shaderRead]
        cd.storageMode = .shared
        guard let ct = dev.makeTexture(descriptor: cd) else { return nil }
        self.curveTexture = ct
    }

    // MARK: - Texture Creation Helpers
    public func makeTexture(from ciImage: CIImage) -> MTLTexture? {
        let width = max(1, Int(ciImage.extent.width))
        let height = max(1, Int(ciImage.extent.height))
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        guard let texture = device.makeTexture(descriptor: desc),
              let cmdBuf = commandQueue.makeCommandBuffer() else {
            return nil
        }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        ciContext.render(
            ciImage,
            to: texture,
            commandBuffer: cmdBuf,
            bounds: CGRect(x: 0, y: 0, width: width, height: height),
            colorSpace: colorSpace
        )
        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
        return texture
    }

    private func makeScratchTexture(width: Int, height: Int, pixelFormat: MTLPixelFormat = .rgba16Float) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        return device.makeTexture(descriptor: desc)
    }

    private func updateCurveTexture(from curve: ToneCurveSettings) {
        let rows = [
            ToneCurveSettings.sampleLUT(points: curve.rgb),
            ToneCurveSettings.sampleLUT(points: curve.red),
            ToneCurveSettings.sampleLUT(points: curve.green),
            ToneCurveSettings.sampleLUT(points: curve.blue)
        ]
        var flat = [Float]()
        flat.reserveCapacity(256 * 4)
        for r in rows { flat.append(contentsOf: r) }
        flat.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            curveTexture.replace(
                region: MTLRegionMake2D(0, 0, 256, 4),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: 256 * MemoryLayout<Float>.stride
            )
        }
    }

    public func loadLUTTexture(fileName: String?, lutsDirectory: URL) -> MTLTexture? {
        guard let name = fileName, !name.isEmpty else { return nil }
        if let cached = lutCache[name] { return cached }
        let url = lutsDirectory.appendingPathComponent(name)
        guard let cube = try? CubeLUTParser.parse(url: url),
              let tex = cube.makeMetalTexture(device: device) else {
            return nil
        }
        lutCache[name] = tex
        return tex
    }

    // MARK: - Full Render Pass
    public func render(
        sourceTexture: MTLTexture,
        recipe: EditRecipe,
        subjectMaskTexture: MTLTexture? = nil,
        portraitMaskTexture: MTLTexture? = nil,
        inpaintMaskTexture: MTLTexture? = nil,
        lutsDirectory: URL
    ) -> MTLTexture? {
        let w = sourceTexture.width
        let h = sourceTexture.height

        guard var ping = makeScratchTexture(width: w, height: h),
              var pong = makeScratchTexture(width: w, height: h),
              let cmdBuf = commandQueue.makeCommandBuffer() else {
            return nil
        }

        var currentInput: MTLTexture = sourceTexture

        let tgSize = MTLSize(width: 16, height: 16, depth: 1)
        let tgCount = MTLSize(
            width: (w + tgSize.width - 1) / tgSize.width,
            height: (h + tgSize.height - 1) / tgSize.height,
            depth: 1
        )

        // Pass 0: On-Device Object Removal (multi-step diffusion inpaint)
        if let healMask = inpaintMaskTexture, !recipe.healStrokes.isEmpty {
            // Seed ping from source
            if let blit = cmdBuf.makeBlitCommandEncoder() {
                blit.copy(from: currentInput, to: ping)
                blit.endEncoding()
            }
            for _ in 0..<48 {
                if let enc = cmdBuf.makeComputeCommandEncoder() {
                    enc.setComputePipelineState(inpaintStepPSO)
                    enc.setTexture(ping, index: 0)
                    enc.setTexture(healMask, index: 1)
                    enc.setTexture(pong, index: 2)
                    enc.dispatchThreadgroups(tgCount, threadsPerThreadgroup: tgSize)
                    enc.endEncoding()
                }
                swap(&ping, &pong)
            }
            currentInput = ping
        }

        // Pass 1: Edge-Preserving AI Denoise
        if recipe.aiDenoise > 0.01 {
            var dUniforms = DenoiseUniforms(strength: recipe.aiDenoise, pad0: 0, pad1: 0, pad2: 0)
            if let enc = cmdBuf.makeComputeCommandEncoder() {
                enc.setComputePipelineState(aiDenoisePSO)
                enc.setTexture(currentInput, index: 0)
                enc.setTexture(pong, index: 1)
                enc.setBytes(&dUniforms, length: MemoryLayout<DenoiseUniforms>.stride, index: 0)
                enc.dispatchThreadgroups(tgCount, threadsPerThreadgroup: tgSize)
                enc.endEncoding()
            }
            swap(&ping, &pong)
            currentInput = ping
        }

        // Pass 2: AI Portrait Retouch
        if recipe.portraitRetouch.hasEffect, let faceMask = portraitMaskTexture {
            var pUniforms = PortraitUniforms(
                skinSmooth: recipe.portraitRetouch.skinSmooth,
                eyeBrighten: recipe.portraitRetouch.eyeBrighten,
                teethWhiten: recipe.portraitRetouch.teethWhiten,
                faceRelight: recipe.portraitRetouch.faceRelight
            )
            if let enc = cmdBuf.makeComputeCommandEncoder() {
                enc.setComputePipelineState(portraitRetouchPSO)
                enc.setTexture(currentInput, index: 0)
                enc.setTexture(faceMask, index: 1)
                enc.setTexture(pong, index: 2)
                enc.setBytes(&pUniforms, length: MemoryLayout<PortraitUniforms>.stride, index: 0)
                enc.dispatchThreadgroups(tgCount, threadsPerThreadgroup: tgSize)
                enc.endEncoding()
            }
            swap(&ping, &pong)
            currentInput = ping
        }

        // Resolve non-destructive Film Simulation blending
        let effectiveRecipe: EditRecipe
        if let filmName = recipe.filmSimulationName,
           let filmPreset = ColorPreset.builtInPresets.first(where: { $0.name == filmName }) {
            effectiveRecipe = ColorPreset.blend(base: recipe, film: filmPreset.recipe, intensity: recipe.filmIntensity)
        } else {
            effectiveRecipe = recipe
        }

        // Pass 3: Master Color Grading
        updateCurveTexture(from: effectiveRecipe.toneCurve)
        let lutTex = loadLUTTexture(fileName: effectiveRecipe.lutFileName, lutsDirectory: lutsDirectory)

        var u = ColorGradingUniforms()
        u.exposure = effectiveRecipe.exposure
        u.contrast = effectiveRecipe.contrast
        u.highlights = effectiveRecipe.highlights
        u.shadows = effectiveRecipe.shadows
        u.whites = effectiveRecipe.whites
        u.blacks = effectiveRecipe.blacks
        u.temperature = effectiveRecipe.temperature
        u.tint = effectiveRecipe.tint
        u.vibrance = effectiveRecipe.vibrance
        u.saturation = effectiveRecipe.saturation
        u.clarity = effectiveRecipe.clarity
        u.sharpening = effectiveRecipe.sharpening
        u.dehaze = effectiveRecipe.dehaze
        u.vignette = effectiveRecipe.vignette
        u.grain = effectiveRecipe.grain
        u.fade = effectiveRecipe.fade
        u.lutIntensity = effectiveRecipe.lutIntensity
        u.hasLUT = lutTex != nil ? 1 : 0
        u.hasToneCurve = 1
        u.grainSeed = 1.0

        withUnsafeMutablePointer(to: &u.hsl) { tuplePtr in
            let ptr = UnsafeMutableRawPointer(tuplePtr).assumingMemoryBound(to: SIMD4<Float>.self)
            for i in 0..<min(8, effectiveRecipe.hsl.count) {
                let adj = effectiveRecipe.hsl[i]
                ptr[i] = SIMD4<Float>(adj.hue, adj.saturation, adj.luminance, 0)
            }
        }

        let sTint = effectiveRecipe.colorGrading.shadows.rgbTint
        let mTint = effectiveRecipe.colorGrading.midtones.rgbTint
        let hTint = effectiveRecipe.colorGrading.highlights.rgbTint
        u.cgShadows = SIMD4<Float>(sTint.x, sTint.y, sTint.z, effectiveRecipe.colorGrading.shadows.luminance)
        u.cgMidtones = SIMD4<Float>(mTint.x, mTint.y, mTint.z, effectiveRecipe.colorGrading.midtones.luminance)
        u.cgHighlights = SIMD4<Float>(hTint.x, hTint.y, hTint.z, effectiveRecipe.colorGrading.highlights.luminance)
        u.cgBalance = effectiveRecipe.colorGrading.balance
        u.halation = effectiveRecipe.halation
        u.bloom = effectiveRecipe.bloom

        if let enc = cmdBuf.makeComputeCommandEncoder() {
            enc.setComputePipelineState(colorGradingPSO)
            enc.setTexture(currentInput, index: 0)
            enc.setTexture(pong, index: 1)
            enc.setTexture(curveTexture, index: 2)
            enc.setTexture(lutTex ?? dummy3DTexture, index: 3)
            enc.setBytes(&u, length: MemoryLayout<ColorGradingUniforms>.stride, index: 0)
            enc.dispatchThreadgroups(tgCount, threadsPerThreadgroup: tgSize)
            enc.endEncoding()
        }
        swap(&ping, &pong)
        currentInput = ping

        // Pass 4: Local AI Subject Mask
        if recipe.subjectMask.enabled, let sMask = subjectMaskTexture {
            var mu = LocalMaskUniforms(
                exposure: recipe.subjectMask.exposure,
                contrast: recipe.subjectMask.contrast,
                temperature: recipe.subjectMask.temperature,
                saturation: recipe.subjectMask.saturation,
                clarity: recipe.subjectMask.clarity,
                invertMask: 0,
                pad0: 0,
                pad1: 0
            )
            if let enc = cmdBuf.makeComputeCommandEncoder() {
                enc.setComputePipelineState(localMaskPSO)
                enc.setTexture(currentInput, index: 0)
                enc.setTexture(sMask, index: 1)
                enc.setTexture(pong, index: 2)
                enc.setBytes(&mu, length: MemoryLayout<LocalMaskUniforms>.stride, index: 0)
                enc.dispatchThreadgroups(tgCount, threadsPerThreadgroup: tgSize)
                enc.endEncoding()
            }
            swap(&ping, &pong)
            currentInput = ping
        }

        // Pass 5: Local AI Background Mask (inverted subject matte)
        if recipe.backgroundMask.enabled, let sMask = subjectMaskTexture {
            var mu = LocalMaskUniforms(
                exposure: recipe.backgroundMask.exposure,
                contrast: recipe.backgroundMask.contrast,
                temperature: recipe.backgroundMask.temperature,
                saturation: recipe.backgroundMask.saturation,
                clarity: recipe.backgroundMask.clarity,
                invertMask: 1,
                pad0: 0,
                pad1: 0
            )
            if let enc = cmdBuf.makeComputeCommandEncoder() {
                enc.setComputePipelineState(localMaskPSO)
                enc.setTexture(currentInput, index: 0)
                enc.setTexture(sMask, index: 1)
                enc.setTexture(pong, index: 2)
                enc.setBytes(&mu, length: MemoryLayout<LocalMaskUniforms>.stride, index: 0)
                enc.dispatchThreadgroups(tgCount, threadsPerThreadgroup: tgSize)
                enc.endEncoding()
            }
            swap(&ping, &pong)
            currentInput = ping
        }

        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
        return currentInput
    }

    // MARK: - Convert MTLTexture + Crop/Rotate to CGImage
    public func makeCGImage(from texture: MTLTexture, crop: CropSettings) -> CGImage? {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard var ci = CIImage(mtlTexture: texture, options: [.colorSpace: colorSpace]) else {
            return nil
        }

        // Apply geometry transforms
        let w = ci.extent.width
        let h = ci.extent.height

        if crop.flipHorizontal {
            ci = ci.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -w, y: 0))
        }
        if crop.flipVertical {
            ci = ci.transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -h))
        }
        let turns = ((crop.quarterTurns % 4) + 4) % 4
        if turns > 0 {
            let angle = -CGFloat(turns) * .pi / 2.0
            ci = ci.transformed(by: CGAffineTransform(rotationAngle: angle))
            ci = ci.transformed(by: CGAffineTransform(translationX: -ci.extent.origin.x, y: -ci.extent.origin.y))
        }
        if abs(crop.straightenDegrees) > 0.05 {
            let rad = CGFloat(crop.straightenDegrees) * .pi / 180.0
            let cx = ci.extent.midX
            let cy = ci.extent.midY
            let t = CGAffineTransform(translationX: cx, y: cy)
                .rotated(by: rad)
                .translatedBy(x: -cx, y: -cy)
            let rotated = ci.transformed(by: t)
            // Auto-zoom slightly to avoid empty corners
            let scale = abs(cos(rad)) + abs(sin(rad))
            let innerW = ci.extent.width / scale
            let innerH = ci.extent.height / scale
            let innerRect = CGRect(
                x: rotated.extent.midX - innerW / 2,
                y: rotated.extent.midY - innerH / 2,
                width: innerW,
                height: innerH
            )
            ci = rotated.cropped(to: innerRect)
            ci = ci.transformed(by: CGAffineTransform(translationX: -ci.extent.origin.x, y: -ci.extent.origin.y))
        }

        // Apply normalized crop rect
        let cropRect = CGRect(
            x: ci.extent.origin.x + CGFloat(crop.cropX) * ci.extent.width,
            y: ci.extent.origin.y + CGFloat(crop.cropY) * ci.extent.height,
            width: max(1, CGFloat(crop.cropWidth) * ci.extent.width),
            height: max(1, CGFloat(crop.cropHeight) * ci.extent.height)
        )
        ci = ci.cropped(to: cropRect)

        return ciContext.createCGImage(ci, from: ci.extent)
    }
}
