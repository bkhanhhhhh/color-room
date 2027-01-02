import Foundation
import AVFoundation
import CoreImage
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
