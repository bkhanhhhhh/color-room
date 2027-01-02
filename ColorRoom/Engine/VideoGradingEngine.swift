import Foundation
import AVFoundation
import CoreImage
import CoreVideo
import Metal
import Photos
import UIKit

public enum VideoExportQuality: String, CaseIterable, Identifiable {
    case original = "4K / Gốc"
    case hd1080 = "1080p HD"
    case hevcHigh = "HEVC Nhẹ"

    public var id: String { rawValue }

    public var avPreset: String {
        switch self {
        case .original: return AVAssetExportPresetHighestQuality
        case .hd1080: return AVAssetExportPreset1920x1080
        case .hevcHigh: return AVAssetExportPresetHEVCHighestQuality
        }
    }
}

/// Thread-safe state box read on AVFoundation's background video compositor queue
/// and used for instant zero-latency paused frame grading.
public final class VideoGradeState: @unchecked Sendable {
    private let lock = NSLock()
    private var _recipe: EditRecipe = EditRecipe()
    private var _isComparingBefore: Bool = false
    private var _cinemaLetterbox: Bool = false
    private var _lastRawFrame: CIImage? = nil

    public init() {}

    public func update(recipe: EditRecipe, isComparingBefore: Bool, cinemaLetterbox: Bool) {
        lock.lock()
        _recipe = recipe
        _isComparingBefore = isComparingBefore
        _cinemaLetterbox = cinemaLetterbox
        lock.unlock()
    }

    public func snapshot() -> (recipe: EditRecipe, isComparingBefore: Bool, cinemaLetterbox: Bool) {
        lock.lock()
        let snap = (_recipe, _isComparingBefore, _cinemaLetterbox)
        lock.unlock()
        return snap
    }

    public func setLastRawFrame(_ image: CIImage) {
        lock.lock()
        _lastRawFrame = image
        lock.unlock()
    }

    public func getLastRawFrame() -> CIImage? {
        lock.lock()
        let img = _lastRawFrame
        lock.unlock()
        return img
    }
}

public enum VideoGradingError: LocalizedError {
    case pipelineUnavailable
    case exportSessionFailed
    case exportFailed(String)
    case photoLibraryDenied

    public var errorDescription: String? {
        switch self {
        case .pipelineUnavailable: return "Không khởi tạo được GPU Metal cho video."
        case .exportSessionFailed: return "Không thể tạo phiên xuất video."
        case .exportFailed(let msg): return "Xuất video thất bại: \(msg)"
        case .photoLibraryDenied: return "Chưa cấp quyền lưu video vào Photos."
        }
    }
}

public final class VideoGradingEngine {
    /// Instant zero-copy AVAsset resolution directly from Apple Photos (no 500MB file copy!).
    public static func resolveAVAsset(forPHAssetID localIdentifier: String) async -> AVAsset? {
        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        guard let phAsset = fetch.firstObject else { return nil }
        let opts = PHVideoRequestOptions()
        opts.version = .current
        opts.deliveryMode = .highQualityFormat
        opts.isNetworkAccessAllowed = true

        return await withCheckedContinuation { continuation in
            var resumed = false
            PHImageManager.default().requestAVAsset(forVideo: phAsset, options: opts) { avAsset, _, _ in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: avAsset)
            }
        }
    }

    public static func loadDuration(of asset: AVAsset) async -> Double {
        if let dur = try? await asset.load(.duration) {
            let secs = CMTimeGetSeconds(dur)
            return secs.isFinite && secs > 0 ? secs : 0
        }
        return 0
    }

    public static func generatePreviewThumbnail(from asset: AVAsset, maxDimension: CGFloat = 260) async -> UIImage? {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: maxDimension, height: maxDimension)
        let time = CMTime(seconds: 0.05, preferredTimescale: 600)
        return await withCheckedContinuation { continuation in
            gen.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { _, cgImage, _, _, _ in
                if let cg = cgImage {
                    continuation.resume(returning: UIImage(cgImage: cg))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    /// Single source of truth for grading any video frame (live playback, paused preview, or export).
    public static func gradeFrame(
        _ src: CIImage,
        recipe: EditRecipe,
        isComparingBefore: Bool,
        cinemaLetterbox: Bool,
        lutsDirectory: URL,
        using pipeline: ColorPipeline
    ) -> CIImage {
        if isComparingBefore {
            return src
        }

        let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let extent = src.extent
        let origin = extent.origin
        let normalizedSrc = (origin == .zero)
            ? src
            : src.transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))

        var finalCI: CIImage
        if let outTex = pipeline.renderVideoFrame(ciImage: normalizedSrc, recipe: recipe, lutsDirectory: lutsDirectory),
           var ci = CIImage(mtlTexture: outTex, options: [.colorSpace: srgbSpace]) {
            if origin != .zero {
                ci = ci.transformed(by: CGAffineTransform(translationX: origin.x, y: origin.y))
            }
            finalCI = ci.cropped(to: extent)
        } else {
            finalCI = src
        }

        // Optional 2.39:1 Anamorphic Cinema Letterbox bars
        if cinemaLetterbox && extent.width > 0 && extent.height > 0 {
            let targetH = extent.width / 2.39
            if extent.height > targetH + 4 {
                let barH = (extent.height - targetH) / 2.0
                let black = CIImage(color: .black)
                let bottomBar = black.cropped(to: CGRect(x: extent.minX, y: extent.minY, width: extent.width, height: barH))
                let topBar = black.cropped(to: CGRect(x: extent.minX, y: extent.maxY - barH, width: extent.width, height: barH))
                finalCI = topBar.composited(over: bottomBar.composited(over: finalCI)).cropped(to: extent)
            }
        }

        return finalCI
    }

    /// Instant Metal render of the currently paused video frame (zero AVPlayer seek lag).
    public static func renderPausedPreview(
        state: VideoGradeState,
        lutsDirectory: URL,
        using pipeline: ColorPipeline,
        maxPreviewDim: CGFloat = 840
    ) -> UIImage? {
        guard let rawFrame = state.getLastRawFrame() else { return nil }
        let snap = state.snapshot()

        // Downscale gently for instant 60fps paused preview if source is 4K
        let extent = rawFrame.extent
        let maxSide = max(extent.width, extent.height)
        let workingFrame: CIImage
        if maxSide > maxPreviewDim {
            let scale = maxPreviewDim / maxSide
            workingFrame = rawFrame.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        } else {
            workingFrame = rawFrame
        }

        let graded = gradeFrame(
            workingFrame,
            recipe: snap.recipe,
            isComparingBefore: snap.isComparingBefore,
            cinemaLetterbox: snap.cinemaLetterbox,
            lutsDirectory: lutsDirectory,
            using: pipeline
        )
        guard let cg = pipeline.ciContext.createCGImage(graded, from: graded.extent) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }

    /// Creates a real-time Metal-powered AVVideoComposition for live playback & export.
    public static func makeVideoComposition(
        for asset: AVAsset,
        state: VideoGradeState,
        lutsDirectory: URL,
        captureLastFrame: Bool = true
    ) -> AVVideoComposition? {
        guard let pipeline = ColorPipeline() else { return nil }
        let renderLock = NSLock()

        return AVVideoComposition(asset: asset, applyingCIFiltersWithHandler: { request in
            let src = request.sourceImage
            if captureLastFrame {
                state.setLastRawFrame(src)
            }
            let snap = state.snapshot()

            renderLock.lock()
            let finalCI = gradeFrame(
                src,
                recipe: snap.recipe,
                isComparingBefore: snap.isComparingBefore,
                cinemaLetterbox: snap.cinemaLetterbox,
                lutsDirectory: lutsDirectory,
                using: pipeline
            )
            renderLock.unlock()

            request.finish(with: finalCI, context: pipeline.ciContext)
        })
    }

    /// Exports graded & trimmed video to a temporary MP4 URL with live progress updates.
    /// Uses Zero-Copy Hardware Metal (AVAssetReader + CVMetalTextureCache + AVAssetWriter HEVC)
    /// for 3x-5x faster export than AVAssetExportSession, with automatic fallback for letterbox.
    public static func exportVideo(
        asset: AVAsset,
        recipe: EditRecipe,
        cinemaLetterbox: Bool,
        trimStart: Double,
        trimEnd: Double,
        muteAudio: Bool,
        quality: VideoExportQuality,
        lutsDirectory: URL,
        onProgress: @escaping @Sendable (Float) -> Void
    ) async throws -> URL {
        let totalDuration = await loadDuration(of: asset)
        let safeStart = max(0, min(trimStart, max(0, totalDuration - 0.1)))
        let safeEnd = max(safeStart + 0.1, min(trimEnd > 0 ? trimEnd : totalDuration, totalDuration))
        let timeRange = CMTimeRange(
            start: CMTime(seconds: safeStart, preferredTimescale: 600),
            end: CMTime(seconds: safeEnd, preferredTimescale: 600)
        )

        // FAST PATH: Zero-Copy Hardware Metal + VideoToolbox HEVC (3x-5x faster!)
        if !cinemaLetterbox {
            if let fastURL = try? await exportVideoHardwareMetal(
                asset: asset,
                recipe: recipe,
                timeRange: timeRange,
                muteAudio: muteAudio,
                quality: quality,
                lutsDirectory: lutsDirectory,
                onProgress: onProgress
            ) {
                return fastURL
            }
        }

        // FALLBACK PATH: AVAssetExportSession (handles Cinema 2.39 letterbox & exotic containers)
        let exportAsset: AVAsset
        if muteAudio {
            let mutable = AVMutableComposition()
            if let videoTrack = try? await asset.loadTracks(withMediaType: .video).first,
               let compVideo = mutable.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                let fullDur = try await asset.load(.duration)
                try compVideo.insertTimeRange(CMTimeRange(start: .zero, duration: fullDur), of: videoTrack, at: .zero)
                compVideo.preferredTransform = try await videoTrack.load(.preferredTransform)
            }
            exportAsset = mutable
        } else {
            exportAsset = asset
        }

        let frozenState = VideoGradeState()
        frozenState.update(recipe: recipe, isComparingBefore: false, cinemaLetterbox: cinemaLetterbox)

        guard let videoComp = makeVideoComposition(
            for: exportAsset,
            state: frozenState,
            lutsDirectory: lutsDirectory,
            captureLastFrame: false
        ) else {
            throw VideoGradingError.pipelineUnavailable
        }

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ColorRoom_\(Int(Date().timeIntervalSince1970)).mp4")
        try? FileManager.default.removeItem(at: outURL)

        let preset = AVAssetExportSession.exportPresets(compatibleWith: exportAsset).contains(quality.avPreset)
            ? quality.avPreset
            : AVAssetExportPresetHighestQuality

        guard let session = AVAssetExportSession(asset: exportAsset, presetName: preset) else {
            throw VideoGradingError.exportSessionFailed
        }
        session.outputURL = outURL
        session.outputFileType = .mp4
        session.videoComposition = videoComp
        session.timeRange = timeRange
        session.shouldOptimizeForNetworkUse = true

        let progressTask = Task {
            while !Task.isCancelled {
                onProgress(session.progress)
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously {
                continuation.resume()
            }
        }
        progressTask.cancel()
        onProgress(1.0)

        if session.status == .completed {
            return outURL
        } else {
            let errMsg = session.error?.localizedDescription ?? "Không rõ nguyên nhân"
            throw VideoGradingError.exportFailed(errMsg)
        }
    }

    // MARK: - Zero-Copy Hardware Metal Exporter (AVAssetReader + CVMetalTextureCache + AVAssetWriter HEVC)
    private static func exportVideoHardwareMetal(
        asset: AVAsset,
        recipe: EditRecipe,
        timeRange: CMTimeRange,
        muteAudio: Bool,
        quality: VideoExportQuality,
        lutsDirectory: URL,
        onProgress: @escaping @Sendable (Float) -> Void
    ) async throws -> URL {
        guard let pipeline = ColorPipeline(),
              let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw VideoGradingError.pipelineUnavailable
        }

        let naturalSize = try await videoTrack.load(.naturalSize)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let srcW = max(2, Int(abs(naturalSize.width)))
        let srcH = max(2, Int(abs(naturalSize.height)))

        // Determine target encode resolution (VideoToolbox hardware scales smoothly if hd1080)
        var encodeW = srcW
        var encodeH = srcH
        if quality == .hd1080 && max(srcW, srcH) > 1920 {
            let scale = 1920.0 / Double(max(srcW, srcH))
            encodeW = max(2, Int((Double(srcW) * scale).rounded()) & ~1)
            encodeH = max(2, Int((Double(srcH) * scale).rounded()) & ~1)
        }

        let targetBitrate: Int
        switch quality {
        case .original: targetBitrate = max(encodeW, encodeH) > 2000 ? 32_000_000 : 14_000_000
        case .hd1080:   targetBitrate = 12_000_000
        case .hevcHigh: targetBitrate = max(encodeW, encodeH) > 2000 ? 18_000_000 : 8_000_000
        }

        var textureCacheRef: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, pipeline.device, nil, &textureCacheRef) == kCVReturnSuccess,
              let textureCache = textureCacheRef else {
            throw VideoGradingError.pipelineUnavailable
        }

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = timeRange

        let readerVideoSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: readerVideoSettings)
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { throw VideoGradingError.exportSessionFailed }
        reader.add(videoOutput)

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ColorRoom_Fast_\(Int(Date().timeIntervalSince1970)).mp4")
        try? FileManager.default.removeItem(at: outURL)

        let writer = try AVAssetWriter(outputURL: outURL, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        let writerVideoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: encodeW,
            AVVideoHeightKey: encodeH,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: targetBitrate
            ]
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: writerVideoSettings)
        videoInput.expectsMediaDataInRealTime = false
        videoInput.transform = preferredTransform

        let poolAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: srcW,
            kCVPixelBufferHeightKey as String: srcH,
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: poolAttrs
        )
        guard writer.canAdd(videoInput) else { throw VideoGradingError.exportSessionFailed }
        writer.add(videoInput)

        // Optional zero-reencode Audio Passthrough
        var audioOutput: AVAssetReaderTrackOutput? = nil
        var audioInput: AVAssetWriterInput? = nil
        if !muteAudio, let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first {
            let aOut = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
            aOut.alwaysCopiesSampleData = false
            let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: nil)
            aIn.expectsMediaDataInRealTime = false
            if reader.canAdd(aOut) && writer.canAdd(aIn) {
                reader.add(aOut)
                writer.add(aIn)
                audioOutput = aOut
                audioInput = aIn
            }
        }

        let prepared = pipeline.prepareVideoGrading(recipe: recipe, lutsDirectory: lutsDirectory)

        guard reader.startReading(), writer.startWriting() else {
            throw VideoGradingError.exportSessionFailed
        }
        writer.startSession(atSourceTime: timeRange.start)

        let startSec = CMTimeGetSeconds(timeRange.start)
        let clipDuration = max(0.1, CMTimeGetSeconds(timeRange.duration))

        let group = DispatchGroup()
        let videoQueue = DispatchQueue(label: "com.colorroom.export.video", qos: .userInitiated)
        let audioQueue = DispatchQueue(label: "com.colorroom.export.audio", qos: .userInitiated)

        group.enter()
        videoInput.requestMediaDataWhenReady(on: videoQueue) {
            while videoInput.isReadyForMoreMediaData {
                guard let sample = videoOutput.copyNextSampleBuffer() else {
                    videoInput.markAsFinished()
                    group.leave()
                    return
                }
                autoreleasepool {
                    guard let inPB = CMSampleBufferGetImageBuffer(sample),
                          let pool = adaptor.pixelBufferPool else { return }
                    let pts = CMSampleBufferGetPresentationTimeStamp(sample)

                    var outPBRef: CVPixelBuffer?
                    guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &outPBRef) == kCVReturnSuccess,
                          let outPB = outPBRef else { return }

                    let w = CVPixelBufferGetWidth(inPB)
                    let h = CVPixelBufferGetHeight(inPB)

                    var inCVTex: CVMetalTexture?
                    var outCVTex: CVMetalTexture?
                    let s1 = CVMetalTextureCacheCreateTextureFromImage(
                        kCFAllocatorDefault, textureCache, inPB, nil, .bgra8Unorm, w, h, 0, &inCVTex
                    )
                    let s2 = CVMetalTextureCacheCreateTextureFromImage(
                        kCFAllocatorDefault, textureCache, outPB, nil, .bgra8Unorm, w, h, 0, &outCVTex
                    )
                    if s1 == kCVReturnSuccess, s2 == kCVReturnSuccess,
                       let inMTLTex = inCVTex.flatMap({ CVMetalTextureGetTexture($0) }),
                       let outMTLTex = outCVTex.flatMap({ CVMetalTextureGetTexture($0) }) {
                        _ = pipeline.gradeDirect(inputTexture: inMTLTex, outputTexture: outMTLTex, prepared: prepared)
                        adaptor.append(outPB, withPresentationTime: pts)
                    }

                    let pct = Float(max(0, min(0.99, (CMTimeGetSeconds(pts) - startSec) / clipDuration)))
                    onProgress(pct)
                }
            }
        }

        if let aOut = audioOutput, let aIn = audioInput {
            group.enter()
            aIn.requestMediaDataWhenReady(on: audioQueue) {
                while aIn.isReadyForMoreMediaData {
                    guard let sample = aOut.copyNextSampleBuffer() else {
                        aIn.markAsFinished()
                        group.leave()
                        return
                    }
                    aIn.append(sample)
                }
            }
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            group.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                continuation.resume()
            }
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting {
                continuation.resume()
            }
        }

        CVMetalTextureCacheFlush(textureCache, 0)
        onProgress(1.0)

        if writer.status == .completed {
            return outURL
        } else {
            try? FileManager.default.removeItem(at: outURL)
            throw VideoGradingError.exportFailed(writer.error?.localizedDescription ?? "Hardware writer failed")
        }
    }

    public static func saveToPhotos(videoURL: URL) async throws {
        let auth = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard auth == .authorized || auth == .limited else {
            throw VideoGradingError.photoLibraryDenied
        }
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCreationRequest.forAsset()
            req.addResource(with: .video, fileURL: videoURL, options: nil)
        }
    }
}
