import Foundation
import AVFoundation
import CoreImage
import Photos
import UIKit
import SwiftUI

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
    @Published public var lastCapturedPhoto: PhotoItem? = nil

    private let filmLock = NSLock()
    private var _lockedFilmName: String? = "Porcelain Blush"
    private var _lockedFilmIntensity: Float = 1.0

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.colorroom.camera.session")
    private let videoQueue = DispatchQueue(label: "com.colorroom.camera.video", qos: .userInteractive)
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private var currentDevice: AVCaptureDevice?
    private let pipeline = ColorPipeline()
    private var isProcessingFrame = false
    private weak var store: LibraryStore?
    private var lutsDir: URL = FileManager.default.temporaryDirectory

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
            self.session.sessionPreset = .photo

            let device = self.resolveDevice(lens: self.selectedLens, front: self.useFrontCamera)
            if let device, let input = try? AVCaptureDeviceInput(device: device), self.session.canAddInput(input) {
                self.session.addInput(input)
                self.currentDevice = device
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
        // Convert portrait view (x, y) to landscape camera sensor coordinates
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
            } catch {
                // Ignore focus lock errors
            }
        }
    }

    private func reconfigureInput() {
        let lens = selectedLens
        let front = useFrontCamera
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            for input in self.session.inputs { self.session.removeInput(input) }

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

    public func capturePhoto() {
        guard !isCapturing else { return }
        DispatchQueue.main.async { self.isCapturing = true }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        let wantRAW = captureRAW
        let flash = flashMode
        let front = useFrontCamera

        sessionQueue.async { [weak self] in
            guard let self else { return }

            // Ensure captured photo orientation & front-camera mirroring match the viewfinder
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
}

// MARK: - Live Video Frame Metal Film Preview
extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !isProcessingFrame,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let pipe = pipeline else { return }

        isProcessingFrame = true
        defer { isProcessingFrame = false }

        var ci = CIImage(cvPixelBuffer: pixelBuffer)
        let longest = max(ci.extent.width, ci.extent.height)
        if longest > 720 {
            let s = 720.0 / longest
            ci = ci.transformed(by: CGAffineTransform(scaleX: s, y: s))
        }

        guard let srcTex = pipe.makeTexture(from: ci) else { return }
        let filmSnap = snapshotFilm()
        var liveRecipe = EditRecipe()
        liveRecipe.filmSimulationName = filmSnap.name
        liveRecipe.filmIntensity = filmSnap.intensity

        guard let outTex = pipe.render(sourceTexture: srcTex, recipe: liveRecipe, lutsDirectory: lutsDir),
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
