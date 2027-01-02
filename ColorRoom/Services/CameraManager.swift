import Foundation
import AVFoundation
import CoreImage
import CoreVideo
import Metal
import Photos
import UIKit
import SwiftUI

public enum CameraCaptureMode: String, CaseIterable, Identifiable {
    case photo = "Ảnh"
    case video = "Video"

    public var id: String { rawValue }
}

public enum CameraLensOption: String, CaseIterable, Identifiable {
    case ultraWide = "0.5×"
    case wide = "1×"
    case telephoto = "2.5×"

    public var id: String { rawValue }

    public var deviceType: AVCaptureDevice.DeviceType {
        switch self {
        case .ultraWide: return .builtInUltraWideCamera
        case .wide: return .builtInWideAngleCamera
        case .telephoto: return .builtInTelephotoCamera
        }
    }
}

public final class CameraManager: NSObject, ObservableObject {
    @Published public var previewImage: UIImage? = nil
    @Published public var isRunning: Bool = false
    @Published public var permissionDenied: Bool = false
    @Published public var captureMode: CameraCaptureMode = .photo
    @Published public var selectedLens: CameraLensOption = .wide
    @Published public var useFrontCamera: Bool = false
    @Published public var captureRAW: Bool = true
    @Published public var isProRAWSupported: Bool = false
    @Published public var flashMode: AVCaptureDevice.FlashMode = .off
    @Published public var exposureBias: Float = 0.0
    @Published public var zoomFactor: CGFloat = 1.0
    @Published public var autoSaveToPhotos: Bool = false
    @Published public var activeFilmName: String? = "Porcelain Blush" {
        didSet { syncFilmLock() }
    }
    @Published public var filmIntensity: Float = 1.0 {
        didSet { syncFilmLock() }
    }
    @Published public var isCapturing: Bool = false
    @Published public var isRecordingVideo: Bool = false
    @Published public var recordingSeconds: Int = 0
    @Published public var lastCapturedPhoto: PhotoItem? = nil
    @Published public var lastRecordedVideo: VideoItem? = nil

    private let filmLock = NSLock()
    private var _lockedFilmName: String? = "Porcelain Blush"
    private var _lockedFilmIntensity: Float = 1.0

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.colorroom.camera.session")
    private let videoQueue = DispatchQueue(label: "com.colorroom.camera.video", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "com.colorroom.camera.audio", qos: .userInitiated)
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private var hasAudioInput = false
    private var currentDevice: AVCaptureDevice?
    private let pipeline = ColorPipeline()
    private let recordPipeline = ColorPipeline()
    private var recordTextureCache: CVMetalTextureCache?
    private var isProcessingFrame = false
    private weak var store: LibraryStore?
    private var lutsDir: URL = FileManager.default.temporaryDirectory

    // Live Film Video Recording state (guarded by writerLock)
    private let writerLock = NSLock()
    private var assetWriter: AVAssetWriter? = nil
    private var videoWriterInput: AVAssetWriterInput? = nil
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor? = nil
    private var audioWriterInput: AVAssetWriterInput? = nil
    private var recordingURL: URL? = nil
    private var recordingSessionStarted: Bool = false
    private var isAcceptingRecordFrames: Bool = false
    private var recordingTimer: Timer? = nil

    private func syncFilmLock() {
        filmLock.lock()
        _lockedFilmName = activeFilmName
        _lockedFilmIntensity = filmIntensity
        filmLock.unlock()
    }

    private func snapshotFilm() -> (name: String?, intensity: Float) {
        filmLock.lock()
        let snap = (_lockedFilmName, _lockedFilmIntensity)
        filmLock.unlock()
        return snap
    }

    public func configure(store: LibraryStore) {
        self.store = store
        self.lutsDir = store.lutsDir
        syncFilmLock()

        if let dev = recordPipeline?.device, recordTextureCache == nil {
            CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, dev, nil, &recordTextureCache)
        }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted { self?.startSession() }
                    else { self?.permissionDenied = true }
                }
            }
        default:
            DispatchQueue.main.async { self.permissionDenied = true }
        }
    }

    public func setCaptureMode(_ mode: CameraCaptureMode) {
        guard !isRecordingVideo else { return }
        captureMode = mode
        if mode == .video {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                if granted {
                    self?.attachAudioIfNeeded()
                }
            }
        }
        sessionQueue.async { [weak self] in
            guard let self, !self.session.inputs.isEmpty else { return }
            self.session.beginConfiguration()
            let targetPreset: AVCaptureSession.Preset = (mode == .video) ? .hd1920x1080 : .photo
            if self.session.canSetSessionPreset(targetPreset) {
                self.session.sessionPreset = targetPreset
            }
            self.session.commitConfiguration()
        }
    }

    private func attachAudioIfNeeded() {
        sessionQueue.async { [weak self] in
            guard let self, !self.hasAudioInput else { return }
            guard let mic = AVCaptureDevice.default(for: .audio),
                  let micInput = try? AVCaptureDeviceInput(device: mic) else { return }
            self.session.beginConfiguration()
            if self.session.canAddInput(micInput) {
                self.session.addInput(micInput)
                self.audioOutput.setSampleBufferDelegate(self, queue: self.audioQueue)
                if self.session.canAddOutput(self.audioOutput) {
                    self.session.addOutput(self.audioOutput)
                    self.hasAudioInput = true
                }
            }
            self.session.commitConfiguration()
        }
    }

    public func startSession() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.session.inputs.isEmpty {
                if !self.session.isRunning {
                    self.session.startRunning()
                    DispatchQueue.main.async { self.isRunning = true }
                }
                return
            }

            self.session.beginConfiguration()
            self.session.sessionPreset = (self.captureMode == .video) ? .hd1920x1080 : .photo

            let device = self.resolveDevice(lens: self.selectedLens, front: self.useFrontCamera)
            if let device, let input = try? AVCaptureDeviceInput(device: device), self.session.canAddInput(input) {
                self.session.addInput(input)
                self.currentDevice = device
            }

            // Attach microphone if already authorized
            if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
               let mic = AVCaptureDevice.default(for: .audio),
               let micInput = try? AVCaptureDeviceInput(device: mic),
               self.session.canAddInput(micInput) {
                self.session.addInput(micInput)
                self.audioOutput.setSampleBufferDelegate(self, queue: self.audioQueue)
                if self.session.canAddOutput(self.audioOutput) {
                    self.session.addOutput(self.audioOutput)
                    self.hasAudioInput = true
                }
            }

            self.videoOutput.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
            self.videoOutput.alwaysDiscardsLateVideoFrames = true
            self.videoOutput.setSampleBufferDelegate(self, queue: self.videoQueue)
            if self.session.canAddOutput(self.videoOutput) {
                self.session.addOutput(self.videoOutput)
            }
            if let conn = self.videoOutput.connection(with: .video) {
                if conn.isVideoOrientationSupported { conn.videoOrientation = .portrait }
                if conn.isVideoMirroringSupported { conn.isVideoMirrored = self.useFrontCamera }
            }

            if self.session.canAddOutput(self.photoOutput) {
                self.session.addOutput(self.photoOutput)
                self.photoOutput.isHighResolutionCaptureEnabled = true
                let proRaw = self.photoOutput.isAppleProRAWSupported
                if proRaw {
                    self.photoOutput.isAppleProRAWEnabled = true
                }
                DispatchQueue.main.async { self.isProRAWSupported = proRaw }
            }

            self.session.commitConfiguration()
            self.session.startRunning()
            DispatchQueue.main.async { self.isRunning = true }
        }
    }

    public func stopSession() {
        if isRecordingVideo {
            stopRecordingVideo()
        }
        sessionQueue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
            DispatchQueue.main.async { self.isRunning = false }
        }
    }

    public func switchLens(_ lens: CameraLensOption) {
        selectedLens = lens
        useFrontCamera = false
        zoomFactor = 1.0
        reconfigureInput()
    }

    public func toggleFrontBack() {
        guard !isRecordingVideo else { return }
        useFrontCamera.toggle()
        zoomFactor = 1.0
        reconfigureInput()
    }

    public func setExposureBias(_ ev: Float) {
        exposureBias = ev
        sessionQueue.async { [weak self] in
            guard let dev = self?.currentDevice else { return }
            let clamped = max(dev.minExposureTargetBias, min(dev.maxExposureTargetBias, ev))
            try? dev.lockForConfiguration()
            dev.setExposureTargetBias(clamped, completionHandler: nil)
            dev.unlockForConfiguration()
        }
    }

    public func setZoom(_ factor: CGFloat) {
        sessionQueue.async { [weak self] in
            guard let self, let dev = self.currentDevice else { return }
            let maxZoom = min(6.0, dev.activeFormat.videoMaxZoomFactor)
            let clamped = max(1.0, min(maxZoom, factor))
            try? dev.lockForConfiguration()
            dev.videoZoomFactor = clamped
            dev.unlockForConfiguration()
            DispatchQueue.main.async { self.zoomFactor = clamped }
        }
    }

    /// Tap-to-Focus & Auto-Expose at normalized portrait screen coordinates [0...1]
    public func focusAndExpose(at normalizedPortraitPoint: CGPoint) {
        let isFront = useFrontCamera
        let sensorPoint = CGPoint(
            x: max(0, min(1, normalizedPortraitPoint.y)),
            y: max(0, min(1, isFront ? normalizedPortraitPoint.x : (1.0 - normalizedPortraitPoint.x)))
        )

        sessionQueue.async { [weak self] in
            guard let dev = self?.currentDevice else { return }
            do {
                try dev.lockForConfiguration()
                if dev.isFocusPointOfInterestSupported && dev.isFocusModeSupported(.autoFocus) {
                    dev.focusPointOfInterest = sensorPoint
                    dev.focusMode = .autoFocus
                }
                if dev.isExposurePointOfInterestSupported && dev.isExposureModeSupported(.autoExpose) {
                    dev.exposurePointOfInterest = sensorPoint
                    dev.exposureMode = .autoExpose
                }
                dev.isSubjectAreaChangeMonitoringEnabled = true
                dev.unlockForConfiguration()
            } catch {}
        }
    }

    private func reconfigureInput() {
        let lens = selectedLens
        let front = useFrontCamera
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            for input in self.session.inputs {
                if let devInput = input as? AVCaptureDeviceInput, devInput.device.hasMediaType(.video) {
                    self.session.removeInput(input)
                }
            }

            if let dev = self.resolveDevice(lens: lens, front: front),
               let input = try? AVCaptureDeviceInput(device: dev),
               self.session.canAddInput(input) {
                self.session.addInput(input)
                self.currentDevice = dev
            }

            if let conn = self.videoOutput.connection(with: .video) {
                if conn.isVideoOrientationSupported { conn.videoOrientation = .portrait }
                if conn.isVideoMirroringSupported { conn.isVideoMirrored = front }
            }

            let proRaw = self.photoOutput.isAppleProRAWSupported
            if proRaw { self.photoOutput.isAppleProRAWEnabled = true }
            DispatchQueue.main.async { self.isProRAWSupported = proRaw }

            self.session.commitConfiguration()
        }
    }

    private func resolveDevice(lens: CameraLensOption, front: Bool) -> AVCaptureDevice? {
        if front {
            return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        }
        if let exact = AVCaptureDevice.default(lens.deviceType, for: .video, position: .back) {
            return exact
        }
        return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    }

    // MARK: - Shutter Action (Photo or Live Film Video)
    public func triggerShutter() {
        if captureMode == .photo {
            capturePhoto()
        } else {
            if isRecordingVideo {
                stopRecordingVideo()
            } else {
                startRecordingVideo()
            }
        }
    }

    public func capturePhoto() {
        guard !isCapturing else { return }
        DispatchQueue.main.async { self.isCapturing = true }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        let wantRAW = captureRAW
        let flash = flashMode
        let front = useFrontCamera

        sessionQueue.async { [weak self] in
            guard let self else { return }

            if let conn = self.photoOutput.connection(with: .video) {
                if conn.isVideoOrientationSupported { conn.videoOrientation = .portrait }
                if conn.isVideoMirroringSupported { conn.isVideoMirrored = front }
            }

            let settings: AVCapturePhotoSettings
            if wantRAW,
               self.photoOutput.isAppleProRAWEnabled,
               let rawFormat = self.photoOutput.availableRawPhotoPixelFormatTypes.first(where: { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }) {
                settings = AVCapturePhotoSettings(rawPixelFormatType: rawFormat)
            } else if wantRAW,
                      let bayerFormat = self.photoOutput.availableRawPhotoPixelFormatTypes.first {
                settings = AVCapturePhotoSettings(rawPixelFormatType: bayerFormat)
            } else {
                settings = AVCapturePhotoSettings()
            }

            if self.photoOutput.supportedFlashModes.contains(flash) {
                settings.flashMode = flash
            }
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    // MARK: - Live Film Video Recording (Real-Time Zero-Copy Metal HEVC)
    public func startRecordingVideo() {
        guard !isRecordingVideo else { return }
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("CR_Cinema_\(Int(Date().timeIntervalSince1970)).mp4")
        try? FileManager.default.removeItem(at: outURL)

        writerLock.lock()
        recordingURL = outURL
        assetWriter = nil
        videoWriterInput = nil
        pixelBufferAdaptor = nil
        audioWriterInput = nil
        recordingSessionStarted = false
        isAcceptingRecordFrames = true
        writerLock.unlock()

        DispatchQueue.main.async {
            self.isRecordingVideo = true
            self.recordingSeconds = 0
            self.recordingTimer?.invalidate()
            self.recordingTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.recordingSeconds += 1
            }
        }
    }

    public func stopRecordingVideo() {
        guard isRecordingVideo else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        DispatchQueue.main.async {
            self.recordingTimer?.invalidate()
            self.recordingTimer = nil
            self.isRecordingVideo = false
        }

        writerLock.lock()
        isAcceptingRecordFrames = false
        let writer = assetWriter
        let vIn = videoWriterInput
        let aIn = audioWriterInput
        let url = recordingURL
        let started = recordingSessionStarted
        assetWriter = nil
        videoWriterInput = nil
        pixelBufferAdaptor = nil
        audioWriterInput = nil
        recordingSessionStarted = false
        writerLock.unlock()

        guard let writer, started, let outURL = url else { return }

        vIn?.markAsFinished()
        aIn?.markAsFinished()

        writer.finishWriting { [weak self] in
            guard let self, writer.status == .completed else { return }
            let shouldSavePhotos = self.autoSaveToPhotos
            Task { @MainActor in
                guard let store = self.store else { return }
                if shouldSavePhotos {
                    try? await VideoGradingEngine.saveToPhotos(videoURL: outURL)
                }
                if let imported = await store.importVideoURL(
                    outURL,
                    originalName: outURL.lastPathComponent,
                    moveInsteadOfCopy: true
                ) {
                    self.lastRecordedVideo = imported
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
            }
        }
    }

    private func setupWriterIfNeeded(width: Int, height: Int, startTime: CMTime) {
        guard assetWriter == nil, let url = recordingURL else { return }
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return }

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 14_000_000
            ]
        ]
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vIn.expectsMediaDataInRealTime = true

        let poolAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: vIn,
            sourcePixelBufferAttributes: poolAttrs
        )
        if writer.canAdd(vIn) {
            writer.add(vIn)
        }

        var aIn: AVAssetWriterInput? = nil
        if hasAudioInput {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: 1,
                AVSampleRateKey: 44100,
                AVEncoderBitRateKey: 128_000
            ]
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.expectsMediaDataInRealTime = true
            if writer.canAdd(input) {
                writer.add(input)
                aIn = input
            }
        }

        if writer.startWriting() {
            writer.startSession(atSourceTime: startTime)
            self.assetWriter = writer
            self.videoWriterInput = vIn
            self.pixelBufferAdaptor = adaptor
            self.audioWriterInput = aIn
            self.recordingSessionStarted = true
        }
    }
}

// MARK: - Live Video Frame Metal Film Preview + Real-Time Film Video Recorder
extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        // 1. Handle live audio capture during Video recording
        if output === audioOutput {
            writerLock.lock()
            if isAcceptingRecordFrames, recordingSessionStarted,
               let aIn = audioWriterInput, aIn.isReadyForMoreMediaData {
                aIn.append(sampleBuffer)
            }
            writerLock.unlock()
            return
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let filmSnap = snapshotFilm()

        var liveRecipe = EditRecipe()
        liveRecipe.filmSimulationName = filmSnap.name
        liveRecipe.filmIntensity = filmSnap.intensity

        // 2. Real-time Zero-Copy Metal Grading into Video Writer while recording
        writerLock.lock()
        let recordingNow = isAcceptingRecordFrames
        if recordingNow {
            let w = CVPixelBufferGetWidth(pixelBuffer)
            let h = CVPixelBufferGetHeight(pixelBuffer)
            if assetWriter == nil {
                setupWriterIfNeeded(width: w, height: h, startTime: pts)
            }
            if recordingSessionStarted,
               let vIn = videoWriterInput, vIn.isReadyForMoreMediaData,
               let adaptor = pixelBufferAdaptor,
               let pool = adaptor.pixelBufferPool,
               let recPipe = recordPipeline,
               let cache = recordTextureCache {
                var outPBRef: CVPixelBuffer?
                if CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &outPBRef) == kCVReturnSuccess,
                   let outPB = outPBRef {
                    var inCVTex: CVMetalTexture?
                    var outCVTex: CVMetalTexture?
                    let s1 = CVMetalTextureCacheCreateTextureFromImage(
                        kCFAllocatorDefault, cache, pixelBuffer, nil, .bgra8Unorm, w, h, 0, &inCVTex
                    )
                    let s2 = CVMetalTextureCacheCreateTextureFromImage(
                        kCFAllocatorDefault, cache, outPB, nil, .bgra8Unorm, w, h, 0, &outCVTex
                    )
                    if s1 == kCVReturnSuccess, s2 == kCVReturnSuccess,
                       let inMTL = inCVTex.flatMap({ CVMetalTextureGetTexture($0) }),
                       let outMTL = outCVTex.flatMap({ CVMetalTextureGetTexture($0) }) {
                        let prepared = recPipe.prepareVideoGrading(recipe: liveRecipe, lutsDirectory: lutsDir)
                        _ = recPipe.gradeDirect(inputTexture: inMTL, outputTexture: outMTL, prepared: prepared)
                        adaptor.append(outPB, withPresentationTime: pts)
                    }
                }
            }
        }
        writerLock.unlock()

        // 3. Live Viewfinder Preview (720px smooth GPU display)
        guard !isProcessingFrame, let pipe = pipeline else { return }
        isProcessingFrame = true
        defer { isProcessingFrame = false }

        var ci = CIImage(cvPixelBuffer: pixelBuffer)
        let longest = max(ci.extent.width, ci.extent.height)
        if longest > 720 {
            let s = 720.0 / longest
            ci = ci.transformed(by: CGAffineTransform(scaleX: s, y: s))
        }

        guard let outTex = pipe.renderVideoFrame(ciImage: ci, recipe: liveRecipe, lutsDirectory: lutsDir),
              let cg = pipe.makeCGImage(from: outTex, crop: CropSettings()) else {
            return
        }

        let ui = UIImage(cgImage: cg)
        DispatchQueue.main.async {
            self.previewImage = ui
        }
    }
}

// MARK: - Photo Capture Delegate (Saves RAW/JPG + Film Recipe directly to Library & optionally Apple Photos)
extension CameraManager: AVCapturePhotoCaptureDelegate {
    public func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        defer {
            DispatchQueue.main.async { self.isCapturing = false }
        }
        guard error == nil, let data = photo.fileDataRepresentation() else { return }

        let isRaw = photo.isRawPhoto
        let ext = isRaw ? "dng" : "jpg"
        let name = "CR_\(Int(Date().timeIntervalSince1970)).\(ext)"
        let filmSnap = snapshotFilm()

        Task { @MainActor [weak self] in
            guard let self, let store = self.store else { return }
            let shouldAutoSave = self.autoSaveToPhotos
            if let imported = store.importPhotoData(data, originalName: name) {
                var r = imported.recipe
                r.filmSimulationName = filmSnap.name
                r.filmIntensity = filmSnap.intensity
                store.updateRecipe(r, for: imported.id)
                var updated = imported
                updated.recipe = r
                self.lastCapturedPhoto = updated
                UINotificationFeedbackGenerator().notificationOccurred(.success)

                if shouldAutoSave {
                    let photoURL = store.photoURL(for: updated)
                    let lutsDirectory = store.lutsDir
                    let finalRecipe = r
                    Task.detached(priority: .utility) {
                        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                        guard status == .authorized || status == .limited,
                              let pipe = ColorPipeline(),
                              let fullCI = RAWLoader.loadCIImage(from: photoURL, rawSettings: finalRecipe.raw, maxDimension: nil),
                              let srcTex = pipe.makeTexture(from: fullCI),
                              let outTex = pipe.render(sourceTexture: srcTex, recipe: finalRecipe, lutsDirectory: lutsDirectory),
                              let cg = pipe.makeCGImage(from: outTex, crop: finalRecipe.crop),
                              let outData = RAWLoader.exportImage(cgImage: cg, originalURL: photoURL, format: .jpeg, quality: 0.94, preserveEXIF: true) else {
                            return
                        }
                        try? await PHPhotoLibrary.shared().performChanges {
                            let req = PHAssetCreationRequest.forAsset()
                            req.addResource(with: .photo, data: outData, options: nil)
                        }
                    }
                }
            }
        }
    }
}
