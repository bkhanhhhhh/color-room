import Foundation
import Metal
import MetalKit
import CoreImage
import UIKit

/// Zero-backlog latest-only coalescer: guarantees 60fps live slider response by
/// running at most one GPU frame at a time and dropping stale intermediate drag ticks.
public final class RenderCoalescer: @unchecked Sendable {
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var isBusy = false
    private var pendingWork: (() -> Void)? = nil

    public init(label: String, qos: DispatchQoS = .userInteractive) {
        self.queue = DispatchQueue(label: label, qos: qos)
    }

    public func schedule(_ work: @escaping () -> Void) {
        lock.lock()
        if isBusy {
            pendingWork = work
            lock.unlock()
            return
        }
        isBusy = true
        lock.unlock()
        dispatch(work)
    }

    private func dispatch(_ work: @escaping () -> Void) {
        queue.async { [weak self] in
            work()
            guard let self else { return }
            self.lock.lock()
            if let next = self.pendingWork {
                self.pendingWork = nil
                self.lock.unlock()
                self.dispatch(next)
            } else {
                self.isBusy = false
                self.lock.unlock()
            }
        }
    }
}

public final class ColorPipeline {
    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    public let ciContext: CIContext

    private let colorGradingPSO: MTLComputePipelineState
    private let aiDenoisePSO: MTLComputePipelineState
    private let localMaskPSO: MTLComputePipelineState
    private let portraitRetouchPSO: MTLComputePipelineState
    private let inpaintStepPSO: MTLComputePipelineState
    private let geometricMaskPSO: MTLComputePipelineState

    private var dummy2DTexture: MTLTexture
    private var dummy3DTexture: MTLTexture
    private var curveTexture: MTLTexture
    private var lutCache: [String: MTLTexture] = [:]
    private var cachedPing: MTLTexture? = nil
    private var cachedPong: MTLTexture? = nil
    private var cachedWidth: Int = 0
    private var cachedHeight: Int = 0
    private var cachedVideoIn: MTLTexture? = nil
    private var cachedVideoOut: MTLTexture? = nil
    private var cachedVideoW: Int = 0
    private var cachedVideoH: Int = 0

    public init?() {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue(),
              let library = dev.makeDefaultLibrary() else {
            return nil
        }
        self.device = dev
        self.commandQueue = queue
        // Use sRGB working space so CIImage <-> MTLTexture <-> Metal shaders
        // have a 100% exact 1:1 identity round-trip with zero gamma shift.
        let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        self.ciContext = CIContext(mtlDevice: dev, options: [
            .workingColorSpace: srgbSpace,
            .outputColorSpace: srgbSpace,
            .cacheIntermediates: false
        ])

        do {
            guard let fGrade = library.makeFunction(name: "colorGradingKernel"),
                  let fDenoise = library.makeFunction(name: "aiDenoiseKernel"),
                  let fMask = library.makeFunction(name: "localMaskKernel"),
                  let fPortrait = library.makeFunction(name: "portraitRetouchKernel"),
                  let fInpaint = library.makeFunction(name: "inpaintStepKernel"),
                  let fGeoMask = library.makeFunction(name: "geometricMaskKernel") else {
                return nil
            }
            self.colorGradingPSO = try dev.makeComputePipelineState(function: fGrade)
            self.aiDenoisePSO = try dev.makeComputePipelineState(function: fDenoise)
            self.localMaskPSO = try dev.makeComputePipelineState(function: fMask)
            self.portraitRetouchPSO = try dev.makeComputePipelineState(function: fPortrait)
            self.inpaintStepPSO = try dev.makeComputePipelineState(function: fInpaint)
            self.geometricMaskPSO = try dev.makeComputePipelineState(function: fGeoMask)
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

    private func acquireScratchTextures(width: Int, height: Int) -> (MTLTexture, MTLTexture)? {
        if cachedWidth == width, cachedHeight == height, let p1 = cachedPing, let p2 = cachedPong {
            return (p1, p2)
        }
        guard let p1 = makeScratchTexture(width: width, height: height),
              let p2 = makeScratchTexture(width: width, height: height) else {
            return nil
        }
        cachedPing = p1
        cachedPong = p2
        cachedWidth = width
        cachedHeight = height
        return (p1, p2)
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

    private func isIdentityCurve(_ c: ToneCurveSettings) -> Bool {
        func isLinear(_ pts: [CurvePoint]) -> Bool {
            pts.count == 2 &&
            abs(pts[0].x) < 0.001 && abs(pts[0].y) < 0.001 &&
            abs(pts[1].x - 1) < 0.001 && abs(pts[1].y - 1) < 0.001
        }
        return isLinear(c.rgb) && isLinear(c.red) && isLinear(c.green) && isLinear(c.blue)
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
        // Fast exact-identity bypass: when nothing is modified, return sourceTexture untouched
        let hasColorEdits =
            recipe.filmSimulationName != nil ||
            recipe.lutFileName != nil ||
            abs(recipe.exposure) > 0.0005 || abs(recipe.contrast) > 0.0005 ||
            abs(recipe.highlights) > 0.0005 || abs(recipe.shadows) > 0.0005 ||
            abs(recipe.whites) > 0.0005 || abs(recipe.blacks) > 0.0005 ||
            abs(recipe.temperature) > 0.0005 || abs(recipe.tint) > 0.0005 ||
            abs(recipe.vibrance) > 0.0005 || abs(recipe.saturation) > 0.0005 ||
            abs(recipe.clarity) > 0.0005 || recipe.sharpening > 0.0005 ||
            abs(recipe.dehaze) > 0.0005 || abs(recipe.vignette) > 0.0005 ||
            recipe.grain > 0.0005 || recipe.fade > 0.0005 ||
            recipe.halation > 0.0005 || recipe.bloom > 0.0005 ||
            recipe.aiDenoise > 0.005 ||
            recipe.hsl.contains(where: { !$0.isIdentity }) ||
            !isIdentityCurve(recipe.toneCurve) ||
            recipe.colorGrading.shadows.saturation > 0.001 || abs(recipe.colorGrading.shadows.luminance) > 0.001 ||
            recipe.colorGrading.midtones.saturation > 0.001 || abs(recipe.colorGrading.midtones.luminance) > 0.001 ||
            recipe.colorGrading.highlights.saturation > 0.001 || abs(recipe.colorGrading.highlights.luminance) > 0.001 ||
            recipe.subjectMask.enabled || recipe.backgroundMask.enabled ||
            recipe.linearMask.enabled || recipe.radialMask.enabled ||
            recipe.portraitRetouch.hasEffect || !recipe.healStrokes.isEmpty

        if !hasColorEdits {
            return sourceTexture
        }

        let w = sourceTexture.width
        let h = sourceTexture.height

        guard let scratch = acquireScratchTextures(width: w, height: h),
              let cmdBuf = commandQueue.makeCommandBuffer() else {
            return nil
        }
        var ping = scratch.0
        var pong = scratch.1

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
        let curveActive = !isIdentityCurve(effectiveRecipe.toneCurve)
        if curveActive {
            updateCurveTexture(from: effectiveRecipe.toneCurve)
        }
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
        u.hasToneCurve = curveActive ? 1 : 0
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

        // Pass 6: Linear Sky Gradient Mask
        if recipe.linearMask.enabled {
            var gu = GeometricMaskUniforms(
                mode: 0,
                invertMask: recipe.linearMask.invert ? 1 : 0,
                paramA: recipe.linearMask.startY,
                paramB: recipe.linearMask.endY,
                paramC: 0,
                paramD: 0,
                exposure: recipe.linearMask.exposure,
                contrast: recipe.linearMask.contrast,
                temperature: recipe.linearMask.temperature,
                saturation: recipe.linearMask.saturation,
                pad0: 0,
                pad1: 0
            )
            if let enc = cmdBuf.makeComputeCommandEncoder() {
                enc.setComputePipelineState(geometricMaskPSO)
                enc.setTexture(currentInput, index: 0)
                enc.setTexture(pong, index: 1)
                enc.setBytes(&gu, length: MemoryLayout<GeometricMaskUniforms>.stride, index: 0)
                enc.dispatchThreadgroups(tgCount, threadsPerThreadgroup: tgSize)
                enc.endEncoding()
            }
            swap(&ping, &pong)
            currentInput = ping
        }

        // Pass 7: Radial Spotlight Mask
        if recipe.radialMask.enabled {
            var gu = GeometricMaskUniforms(
                mode: 1,
                invertMask: recipe.radialMask.invert ? 1 : 0,
                paramA: recipe.radialMask.centerX,
                paramB: recipe.radialMask.centerY,
                paramC: recipe.radialMask.radius,
                paramD: recipe.radialMask.feather,
                exposure: recipe.radialMask.exposure,
                contrast: recipe.radialMask.contrast,
                temperature: recipe.radialMask.temperature,
                saturation: recipe.radialMask.saturation,
                pad0: 0,
                pad1: 0
            )
            if let enc = cmdBuf.makeComputeCommandEncoder() {
                enc.setComputePipelineState(geometricMaskPSO)
                enc.setTexture(currentInput, index: 0)
                enc.setTexture(pong, index: 1)
                enc.setBytes(&gu, length: MemoryLayout<GeometricMaskUniforms>.stride, index: 0)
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

    // MARK: - Single-CommandBuffer Turbo Video Frame Render (Zero Per-Frame Allocation, 2x Bandwidth)
    public func renderVideoFrame(
        ciImage: CIImage,
        recipe: EditRecipe,
        lutsDirectory: URL
    ) -> MTLTexture? {
        let w = max(1, Int(ciImage.extent.width))
        let h = max(1, Int(ciImage.extent.height))

        // Reuse 8-bit sRGB/UNorm textures (half the VRAM bandwidth of 16-bit float for 4K video!)
        if cachedVideoW != w || cachedVideoH != h || cachedVideoIn == nil || cachedVideoOut == nil {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm,
                width: w,
                height: h,
                mipmapped: false
            )
            desc.usage = [.shaderRead, .shaderWrite]
            desc.storageMode = .private
            cachedVideoIn = device.makeTexture(descriptor: desc)
            cachedVideoOut = device.makeTexture(descriptor: desc)
            cachedVideoW = w
            cachedVideoH = h
        }

        guard let inTex = cachedVideoIn,
              let outTex = cachedVideoOut,
              let cmdBuf = commandQueue.makeCommandBuffer() else {
            return nil
        }

        let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        ciContext.render(
            ciImage,
            to: inTex,
            commandBuffer: cmdBuf,
            bounds: CGRect(x: 0, y: 0, width: w, height: h),
            colorSpace: srgbSpace
        )

        // Fast exact-identity bypass (zero compute shader work if no edits)
        let hasColorEdits =
            recipe.filmSimulationName != nil ||
            recipe.lutFileName != nil ||
            abs(recipe.exposure) > 0.0005 || abs(recipe.contrast) > 0.0005 ||
            abs(recipe.highlights) > 0.0005 || abs(recipe.shadows) > 0.0005 ||
            abs(recipe.whites) > 0.0005 || abs(recipe.blacks) > 0.0005 ||
            abs(recipe.temperature) > 0.0005 || abs(recipe.tint) > 0.0005 ||
            abs(recipe.vibrance) > 0.0005 || abs(recipe.saturation) > 0.0005 ||
            abs(recipe.clarity) > 0.0005 || recipe.sharpening > 0.0005 ||
            abs(recipe.dehaze) > 0.0005 || abs(recipe.vignette) > 0.0005 ||
            recipe.grain > 0.0005 || recipe.fade > 0.0005 ||
            recipe.halation > 0.0005 || recipe.bloom > 0.0005 ||
            recipe.hsl.contains(where: { !$0.isIdentity }) ||
            !isIdentityCurve(recipe.toneCurve) ||
            recipe.colorGrading.shadows.saturation > 0.001 || abs(recipe.colorGrading.shadows.luminance) > 0.001 ||
            recipe.colorGrading.midtones.saturation > 0.001 || abs(recipe.colorGrading.midtones.luminance) > 0.001 ||
            recipe.colorGrading.highlights.saturation > 0.001 || abs(recipe.colorGrading.highlights.luminance) > 0.001

        if !hasColorEdits {
            cmdBuf.commit()
            cmdBuf.waitUntilCompleted()
            return inTex
        }

        let effectiveRecipe: EditRecipe
        if let filmName = recipe.filmSimulationName,
           let filmPreset = ColorPreset.builtInPresets.first(where: { $0.name == filmName }) {
            effectiveRecipe = ColorPreset.blend(base: recipe, film: filmPreset.recipe, intensity: recipe.filmIntensity)
        } else {
            effectiveRecipe = recipe
        }

        let curveActive = !isIdentityCurve(effectiveRecipe.toneCurve)
        if curveActive {
            updateCurveTexture(from: effectiveRecipe.toneCurve)
        }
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
        u.hasToneCurve = curveActive ? 1 : 0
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

        let tgSize = MTLSize(width: 16, height: 16, depth: 1)
        let tgCount = MTLSize(
            width: (w + tgSize.width - 1) / tgSize.width,
            height: (h + tgSize.height - 1) / tgSize.height,
            depth: 1
        )

        if let enc = cmdBuf.makeComputeCommandEncoder() {
            enc.setComputePipelineState(colorGradingPSO)
            enc.setTexture(inTex, index: 0)
            enc.setTexture(outTex, index: 1)
            enc.setTexture(curveTexture, index: 2)
            enc.setTexture(lutTex ?? dummy3DTexture, index: 3)
            enc.setBytes(&u, length: MemoryLayout<ColorGradingUniforms>.stride, index: 0)
            enc.dispatchThreadgroups(tgCount, threadsPerThreadgroup: tgSize)
            enc.endEncoding()
        }

        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
        return outTex
    }

    // MARK: - Pre-baked Uniforms + Zero-Copy Direct CVPixelBuffer Grading (Hardware Export)
    public struct PreparedVideoGrade {
        public let uniforms: ColorGradingUniforms
        public let lutTexture: MTLTexture
        public let isIdentity: Bool
    }

    public func prepareVideoGrading(recipe: EditRecipe, lutsDirectory: URL) -> PreparedVideoGrade {
        let hasColorEdits =
            recipe.filmSimulationName != nil ||
            recipe.lutFileName != nil ||
            abs(recipe.exposure) > 0.0005 || abs(recipe.contrast) > 0.0005 ||
            abs(recipe.highlights) > 0.0005 || abs(recipe.shadows) > 0.0005 ||
            abs(recipe.whites) > 0.0005 || abs(recipe.blacks) > 0.0005 ||
            abs(recipe.temperature) > 0.0005 || abs(recipe.tint) > 0.0005 ||
            abs(recipe.vibrance) > 0.0005 || abs(recipe.saturation) > 0.0005 ||
            abs(recipe.clarity) > 0.0005 || recipe.sharpening > 0.0005 ||
            abs(recipe.dehaze) > 0.0005 || abs(recipe.vignette) > 0.0005 ||
            recipe.grain > 0.0005 || recipe.fade > 0.0005 ||
            recipe.halation > 0.0005 || recipe.bloom > 0.0005 ||
            recipe.hsl.contains(where: { !$0.isIdentity }) ||
            !isIdentityCurve(recipe.toneCurve) ||
            recipe.colorGrading.shadows.saturation > 0.001 || abs(recipe.colorGrading.shadows.luminance) > 0.001 ||
            recipe.colorGrading.midtones.saturation > 0.001 || abs(recipe.colorGrading.midtones.luminance) > 0.001 ||
            recipe.colorGrading.highlights.saturation > 0.001 || abs(recipe.colorGrading.highlights.luminance) > 0.001

        let effectiveRecipe: EditRecipe
        if let filmName = recipe.filmSimulationName,
           let filmPreset = ColorPreset.builtInPresets.first(where: { $0.name == filmName }) {
            effectiveRecipe = ColorPreset.blend(base: recipe, film: filmPreset.recipe, intensity: recipe.filmIntensity)
        } else {
            effectiveRecipe = recipe
        }

        let curveActive = !isIdentityCurve(effectiveRecipe.toneCurve)
        if curveActive {
            updateCurveTexture(from: effectiveRecipe.toneCurve)
        }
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
        u.hasToneCurve = curveActive ? 1 : 0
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

        return PreparedVideoGrade(
            uniforms: u,
            lutTexture: lutTex ?? dummy3DTexture,
            isIdentity: !hasColorEdits
        )
    }

    public func gradeDirect(
        inputTexture: MTLTexture,
        outputTexture: MTLTexture,
        prepared: PreparedVideoGrade
    ) -> Bool {
        guard let cmdBuf = commandQueue.makeCommandBuffer() else { return false }

        if prepared.isIdentity {
            if let blit = cmdBuf.makeBlitCommandEncoder() {
                let copyW = min(inputTexture.width, outputTexture.width)
                let copyH = min(inputTexture.height, outputTexture.height)
                blit.copy(
                    from: inputTexture,
                    sourceSlice: 0,
                    sourceLevel: 0,
                    sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                    sourceSize: MTLSize(width: copyW, height: copyH, depth: 1),
                    to: outputTexture,
                    destinationSlice: 0,
                    destinationLevel: 0,
                    destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
                )
                blit.endEncoding()
            }
            cmdBuf.commit()
            cmdBuf.waitUntilCompleted()
            return true
        }

        var u = prepared.uniforms
        let w = outputTexture.width
        let h = outputTexture.height
        let tgSize = MTLSize(width: 16, height: 16, depth: 1)
        let tgCount = MTLSize(
            width: (w + tgSize.width - 1) / tgSize.width,
            height: (h + tgSize.height - 1) / tgSize.height,
            depth: 1
        )

        if let enc = cmdBuf.makeComputeCommandEncoder() {
            enc.setComputePipelineState(colorGradingPSO)
            enc.setTexture(inputTexture, index: 0)
            enc.setTexture(outputTexture, index: 1)
            enc.setTexture(curveTexture, index: 2)
            enc.setTexture(prepared.lutTexture, index: 3)
            enc.setBytes(&u, length: MemoryLayout<ColorGradingUniforms>.stride, index: 0)
            enc.dispatchThreadgroups(tgCount, threadsPerThreadgroup: tgSize)
            enc.endEncoding()
        }

        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
        return true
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
