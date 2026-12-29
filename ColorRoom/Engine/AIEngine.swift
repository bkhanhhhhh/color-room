import Foundation
import Vision
import CoreImage
import Metal
import UIKit

public enum AIEngine {
    // MARK: - 1. AI Subject / Foreground Segmentation (Neural Engine)
    public static func generateSubjectMask(
        from ciImage: CIImage,
        pipeline: ColorPipeline
    ) async -> MTLTexture? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let handler = VNImageRequestHandler(ciImage: ciImage, options: [:])
                var maskCI: CIImage?

                if #available(iOS 17.0, *) {
                    let req = VNGenerateForegroundInstanceMaskRequest()
                    do {
                        try handler.perform([req])
                        if let obs = req.results?.first {
                            let pixelBuffer = try obs.generateScaledMaskForImage(
                                forInstances: obs.allInstances,
                                from: handler
                            )
                            maskCI = CIImage(cvPixelBuffer: pixelBuffer)
                        }
                    } catch {
                        print("ForegroundInstanceMask failed, falling back: \(error)")
                    }
                }

                // Fallback for iOS 16 or if foreground instance returned nil
                if maskCI == nil {
                    let personReq = VNGeneratePersonSegmentationRequest()
                    personReq.qualityLevel = .accurate
                    personReq.outputPixelFormat = kCVPixelFormatType_OneComponent8
                    do {
                        try handler.perform([personReq])
                        if let buf = personReq.results?.first?.pixelBuffer {
                            maskCI = CIImage(cvPixelBuffer: buf)
                        }
                    } catch {
                        print("PersonSegmentation failed: \(error)")
                    }
                }

                guard var finalMask = maskCI else {
                    continuation.resume(returning: nil)
                    return
                }

                // Scale mask to exact target extent
                let sx = ciImage.extent.width / max(1, finalMask.extent.width)
                let sy = ciImage.extent.height / max(1, finalMask.extent.height)
                finalMask = finalMask.transformed(by: CGAffineTransform(scaleX: sx, y: sy))

                // Slight Gaussian feather for smooth blending
                if let blur = CIFilter(name: "CIGaussianBlur") {
                    blur.setValue(finalMask.clampedToExtent(), forKey: kCIInputImageKey)
                    blur.setValue(2.5, forKey: kCIInputRadiusKey)
                    if let out = blur.outputImage?.cropped(to: ciImage.extent) {
                        finalMask = out
                    }
                }

                let tex = pipeline.makeTexture(from: finalMask)
                continuation.resume(returning: tex)
            }
        }
    }

    // MARK: - 2. AI Face Landmarks & Portrait Mask (R=Skin, G=Eyes, B=Teeth)
    public static func generatePortraitMask(
        from ciImage: CIImage,
        pipeline: ColorPipeline
    ) async -> MTLTexture? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let handler = VNImageRequestHandler(ciImage: ciImage, options: [:])
                let req = VNDetectFaceLandmarksRequest()
                do {
                    try handler.perform([req])
                } catch {
                    print("FaceLandmarks failed: \(error)")
                    continuation.resume(returning: nil)
                    return
                }

                guard let faces = req.results, !faces.isEmpty else {
                    continuation.resume(returning: nil)
                    return
                }

                let w = max(64, Int(ciImage.extent.width))
                let h = max(64, Int(ciImage.extent.height))
                // Render mask at max 512px for fast GPU sampling
                let scale = min(1.0, 512.0 / Double(max(w, h)))
                let mw = max(32, Int(Double(w) * scale))
                let mh = max(32, Int(Double(h) * scale))

                let colorSpace = CGColorSpaceCreateDeviceRGB()
                guard let ctx = CGContext(
                    data: nil,
                    width: mw,
                    height: mh,
                    bitsPerComponent: 8,
                    bytesPerRow: mw * 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else {
                    continuation.resume(returning: nil)
                    return
                }

                ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
                ctx.fill(CGRect(x: 0, y: 0, width: mw, height: mh))
                ctx.setBlendMode(.plusLighter)

                for face in faces {
                    let bbox = face.boundingBox
                    func toCanvas(_ pt: CGPoint) -> CGPoint {
                        let nx = bbox.origin.x + pt.x * bbox.size.width
                        let ny = bbox.origin.y + pt.y * bbox.size.height
                        return CGPoint(x: nx * CGFloat(mw), y: ny * CGFloat(mh))
                    }

                    // Red channel: Face skin region (oval + forehead)
                    let faceRect = CGRect(
                        x: bbox.origin.x * CGFloat(mw),
                        y: bbox.origin.y * CGFloat(mh),
                        width: bbox.size.width * CGFloat(mw),
                        height: bbox.size.height * CGFloat(mh)
                    )
                    ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
                    ctx.fillEllipse(in: faceRect.insetBy(dx: faceRect.width * 0.06, dy: faceRect.height * 0.04))

                    if let landmarks = face.landmarks {
                        // Green channel: Left & Right Eyes
                        ctx.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
                        for eye in [landmarks.leftEye, landmarks.rightEye].compactMap({ $0 }) {
                            let pts = eye.normalizedPoints.map(toCanvas)
                            if pts.count >= 3 {
                                ctx.beginPath()
                                ctx.move(to: pts[0])
                                for p in pts.dropFirst() { ctx.addLine(to: p) }
                                ctx.closePath()
                                ctx.fillPath()
                            }
                        }

                        // Blue channel: Inner Lips / Teeth
                        if let innerLips = landmarks.innerLips {
                            ctx.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
                            let pts = innerLips.normalizedPoints.map(toCanvas)
                            if pts.count >= 3 {
                                ctx.beginPath()
                                ctx.move(to: pts[0])
                                for p in pts.dropFirst() { ctx.addLine(to: p) }
                                ctx.closePath()
                                ctx.fillPath()
                            }
                        }
                    }
                }

                guard let cgMask = ctx.makeImage() else {
                    continuation.resume(returning: nil)
                    return
                }
                var maskCI = CIImage(cgImage: cgMask)
                if let blur = CIFilter(name: "CIGaussianBlur") {
                    blur.setValue(maskCI.clampedToExtent(), forKey: kCIInputImageKey)
                    blur.setValue(4.0, forKey: kCIInputRadiusKey)
                    if let out = blur.outputImage?.cropped(to: maskCI.extent) {
                        maskCI = out
                    }
                }
                let tex = pipeline.makeTexture(from: maskCI)
                continuation.resume(returning: tex)
            }
        }
    }

    // MARK: - 3. Rasterize Object Removal Brush Strokes into Mask MTLTexture
    public static func rasterizeHealMask(
        strokes: [HealStroke],
        width: Int,
        height: Int,
        pipeline: ColorPipeline
    ) -> MTLTexture? {
        guard !strokes.isEmpty, width > 0, height > 0 else { return nil }

        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }

        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setStrokeColor(gray: 1, alpha: 1)
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        let fw = CGFloat(width)
        let fh = CGFloat(height)

        for stroke in strokes {
            guard !stroke.points.isEmpty else { continue }
            let lineW = max(4.0, CGFloat(stroke.radius) * fw)
            ctx.setLineWidth(lineW)
            // Note: UI y=0 is top; CGContext y=0 is bottom -> flip Y to match CIImage origin
            let mapped = stroke.points.map { CGPoint(x: CGFloat($0.x) * fw, y: (1.0 - CGFloat($0.y)) * fh) }
            if mapped.count == 1 {
                let p = mapped[0]
                ctx.fillEllipse(in: CGRect(x: p.x - lineW / 2, y: p.y - lineW / 2, width: lineW, height: lineW))
            } else {
                ctx.beginPath()
                ctx.move(to: mapped[0])
                for p in mapped.dropFirst() { ctx.addLine(to: p) }
                ctx.strokePath()
            }
        }

        guard let cg = ctx.makeImage() else { return nil }
        let ci = CIImage(cgImage: cg)
        return pipeline.makeTexture(from: ci)
    }
}
