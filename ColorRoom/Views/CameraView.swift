import SwiftUI
import AVFoundation
import UIKit

public struct CameraView: View {
    @EnvironmentObject private var store: LibraryStore
    @StateObject private var camera = CameraManager()
    @State private var showGrid = true
    @State private var showExposureSlider = false
    @State private var shutterFlash = false
    @State private var openCapturedPhoto: PhotoItem? = nil
    @State private var openRecordedVideo: VideoItem? = nil

    // Tap-to-Focus & Pinch-to-Zoom state
    @State private var focusPoint: CGPoint? = nil
    @State private var focusPulse: Bool = false
    @State private var baseZoomFactor: CGFloat = 1.0
    @State private var cameraToast: String? = nil

    private let quickFilms: [String?] = [
        nil,
        "Porcelain Blush",
        "Velvet Crimson",
        "Velvet Flash 35",
        "Instax Soft",
        "Alpine Emerald",
        "Twilight Bloom",
        "Kodak Gold 200",
        "Kodak ColorPlus",
        "Portra 400",
        "CineStill 800T",
        "Classic Chrome",
        "Classic Neg.",
        "Positive Film",
        "Wong Kar-wai 90s",
        "Leica Monochrom"
    ]

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if camera.permissionDenied {
                permissionView
            } else {
                // 1. Live Film Metal Viewfinder with Tap-to-Focus & Pinch-to-Zoom
                GeometryReader { geo in
                    ZStack {
                        if let img = camera.previewImage {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .clipped()
                        } else {
                            DarkroomAmbientMotionView(intensity: 0.7)
                            ProgressView("Đang khởi động ColorRoom Camera...")
                                .tint(LiquidTheme.crimsonSoft)
                        }

                        if showGrid {
                            ruleOfThirdsGrid
                        }

                        // Animated Focus Reticle
                        if let pt = focusPoint {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(LiquidTheme.crimsonSoft, lineWidth: 1.6)
                                .frame(width: focusPulse ? 62 : 82, height: focusPulse ? 62 : 82)
                                .shadow(color: LiquidTheme.crimson.opacity(0.6), radius: 6)
                                .position(pt)
                                .allowsHitTesting(false)
                                .animation(.spring(response: 0.25, dampingFraction: 0.7), value: focusPulse)
                        }

                        if shutterFlash {
                            Color.white.opacity(0.65)
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        SpatialTapGesture()
                            .onEnded { value in
                                let loc = value.location
                                let norm = CGPoint(
                                    x: loc.x / max(1, geo.size.width),
                                    y: loc.y / max(1, geo.size.height)
                                )
                                camera.focusAndExpose(at: norm)
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                focusPoint = loc
                                focusPulse = false
                                DispatchQueue.main.async { focusPulse = true }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                                    if focusPoint == loc {
                                        withAnimation(.easeOut(duration: 0.25)) {
                                            focusPoint = nil
                                        }
                                    }
                                }
                            }
                    )
                    .simultaneousGesture(
                        MagnificationGesture()
                            .onChanged { val in
                                camera.setZoom(baseZoomFactor * val)
                            }
                            .onEnded { _ in
                                baseZoomFactor = camera.zoomFactor
                            }
                    )
                }
                .ignoresSafeArea()

                // 2. Floating Liquid Glass HUD
                VStack {
                    topCameraBar

                    if camera.isRecordingVideo {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color.red)
                                .frame(width: 8, height: 8)
                            Text(String(format: "%02d:%02d", camera.recordingSeconds / 60, camera.recordingSeconds % 60))
                                .font(.system(size: 13, weight: .bold).monospacedDigit())
                                .foregroundColor(.white)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .liquidGlassCapsule(highlighted: true)
                        .padding(.top, 6)
                        .transition(.scale.combined(with: .opacity))
                    }

                    if let toast = cameraToast {
                        Text(toast)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .liquidGlassCapsule(highlighted: true)
                            .padding(.top, 6)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    Spacer()

                    if showExposureSlider {
                        SliderRow(
                            title: "Bù sáng EV",
                            value: Binding(
                                get: { camera.exposureBias },
                                set: { camera.setExposureBias($0) }
                            ),
                            range: -2.0...2.0,
                            defaultValue: 0,
                            format: "%.1f EV",
                            displayMultiplier: 1
                        )
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .liquidGlassCard(cornerRadius: 18, fillOpacity: 0.12)
                        .padding(.horizontal, 20)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }

                    // Zoom indicator when pinched > 1.05x
                    if camera.zoomFactor > 1.05 {
                        Text(String(format: "%.1f×", camera.zoomFactor))
                            .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .liquidGlassCapsule()
                            .padding(.bottom, 4)
                    }

                    // Lens Switcher (0.5x | 1x | 2.5x)
                    if !camera.useFrontCamera {
                        HStack(spacing: 6) {
                            ForEach(CameraLensOption.allCases) { lens in
                                let active = camera.selectedLens == lens
                                Button {
                                    withAnimation(LiquidTheme.springSnappy) {
                                        baseZoomFactor = 1.0
                                        camera.switchLens(lens)
                                    }
                                    UISelectionFeedbackGenerator().selectionChanged()
                                } label: {
                                    Text(lens.rawValue)
                                        .font(.system(size: 11.5, weight: active ? .bold : .medium))
                                        .foregroundColor(active ? .white : .white.opacity(0.72))
                                        .frame(width: 42, height: 30)
                                        .liquidGlassCapsule(highlighted: active)
                                }
                            }
                        }
                        .padding(.bottom, 8)
                    }

                    // Live Film Strip Selector
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(quickFilms, id: \.self) { film in
                                let active = camera.activeFilmName == film
                                Button {
                                    withAnimation(LiquidTheme.springSnappy) {
                                        camera.activeFilmName = film
                                    }
                                    UISelectionFeedbackGenerator().selectionChanged()
                                } label: {
                                    Text(film ?? "Gốc")
                                        .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .liquidGlassCapsule(highlighted: active)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                    }
                    .padding(.bottom, 10)

                    // Photo | Video Mode Switcher
                    HStack(spacing: 6) {
                        ForEach(CameraCaptureMode.allCases) { mode in
                            let active = camera.captureMode == mode
                            Button {
                                withAnimation(LiquidTheme.springSnappy) {
                                    camera.setCaptureMode(mode)
                                }
                                UISelectionFeedbackGenerator().selectionChanged()
                            } label: {
                                Text(mode.rawValue.uppercased())
                                    .font(.system(size: 11, weight: active ? .bold : .medium))
                                    .tracking(0.8)
                                    .foregroundColor(active ? .white : .white.opacity(0.55))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 5)
                                    .liquidGlassCapsule(highlighted: active)
                            }
                            .disabled(camera.isRecordingVideo)
                        }
                    }
                    .padding(.bottom, 10)

                    // Bottom Shutter Control Bar
                    HStack {
                        // Last captured photo or recorded video thumbnail -> tap to open immediately!
                        Button {
                            if camera.captureMode == .video, let lastVid = camera.lastRecordedVideo {
                                openRecordedVideo = lastVid
                            } else if let last = camera.lastCapturedPhoto {
                                openCapturedPhoto = last
                            }
                        } label: {
                            ZStack {
                                if camera.captureMode == .video,
                                   let lastVid = camera.lastRecordedVideo,
                                   let thumb = store.videoThumbnails[lastVid.id] {
                                    Image(uiImage: thumb)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 50, height: 50)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                } else if let last = camera.lastCapturedPhoto, let thumb = store.thumbnails[last.id] {
                                    Image(uiImage: thumb)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 50, height: 50)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                } else {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(.ultraThinMaterial)
                                        .frame(width: 50, height: 50)
                                        .overlay(
                                            Image(systemName: camera.captureMode == .video ? "film" : "photo")
                                                .foregroundColor(.white.opacity(0.5))
                                        )
                                }
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(Color.white.opacity(0.35), lineWidth: 1)
                            )
                        }

                        Spacer()

                        // Tactile Leica-inspired Crimson Shutter / Video Record Button
                        Button {
                            if camera.captureMode == .photo {
                                withAnimation(.easeOut(duration: 0.08)) { shutterFlash = true }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) {
                                    withAnimation(.easeIn(duration: 0.15)) { shutterFlash = false }
                                }
                            }
                            camera.triggerShutter()
                        } label: {
                            ZStack {
                                Circle()
                                    .stroke(Color.white.opacity(0.9), lineWidth: 3.5)
                                    .frame(width: 74, height: 74)
                                if camera.isRecordingVideo {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color.red)
                                        .frame(width: 30, height: 30)
                                } else {
                                    Circle()
                                        .fill(
                                            LinearGradient(
                                                colors: [LiquidTheme.crimsonSoft, LiquidTheme.crimson],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                        .frame(width: 60, height: 60)
                                        .scaleEffect(camera.isCapturing ? 0.88 : 1.0)
                                }
                            }
                            .animation(LiquidTheme.springSnappy, value: camera.isRecordingVideo)
                        }
                        .buttonStyle(LiquidPressButtonStyle())
                        .disabled(camera.isCapturing)

                        Spacer()

                        // Flip Front/Back Camera
                        Button {
                            baseZoomFactor = 1.0
                            camera.toggleFrontBack()
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath.camera")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 50, height: 50)
                                .liquidGlassCapsule()
                        }
                        .buttonStyle(LiquidPressButtonStyle())
                    }
                    .padding(.horizontal, 28)
                    .padding(.bottom, 16)
                }
            }
        }
        .onAppear {
            camera.configure(store: store)
        }
        .onDisappear {
            camera.stopSession()
        }
        .fullScreenCover(item: $openCapturedPhoto) { item in
            EditorView(photo: item)
                .environmentObject(store)
        }
        .fullScreenCover(item: $openRecordedVideo) { item in
            VideoEditorView(videoItem: item)
                .environmentObject(store)
        }
    }

    private var topCameraBar: some View {
        HStack(spacing: 8) {
            Button {
                switch camera.flashMode {
                case .off: camera.flashMode = .auto
                case .auto: camera.flashMode = .on
                default: camera.flashMode = .off
                }
            } label: {
                Image(systemName: camera.flashMode == .off ? "bolt.slash" : (camera.flashMode == .auto ? "bolt.badge.a" : "bolt.fill"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(camera.flashMode == .on ? .yellow : .white)
                    .frame(width: 36, height: 36)
                    .liquidGlassCapsule()
            }

            Button {
                withAnimation(LiquidTheme.springSnappy) {
                    camera.captureRAW.toggle()
                }
            } label: {
                Text(camera.captureRAW ? (camera.isProRAWSupported ? "ProRAW" : "RAW") : "JPG")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .liquidGlassCapsule(highlighted: camera.captureRAW)
            }

            Spacer()

            // Toggle Auto-Save Graded Film Photo straight to Apple Photos
            Button {
                withAnimation(LiquidTheme.springSnappy) {
                    camera.autoSaveToPhotos.toggle()
                }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showCameraToast(camera.autoSaveToPhotos ? "Tự lưu ảnh màu vào Photos: BẬT" : "Chỉ lưu trong Thư viện ColorRoom")
            } label: {
                Image(systemName: "square.and.arrow.down.on.square")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(camera.autoSaveToPhotos ? LiquidTheme.crimsonSoft : .white)
                    .frame(width: 36, height: 36)
                    .liquidGlassCapsule(highlighted: camera.autoSaveToPhotos)
            }

            Button {
                withAnimation(LiquidTheme.springSnappy) { showExposureSlider.toggle() }
            } label: {
                Image(systemName: "plusminus.circle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(showExposureSlider ? LiquidTheme.crimsonSoft : .white)
                    .frame(width: 36, height: 36)
                    .liquidGlassCapsule()
            }

            Button {
                withAnimation(LiquidTheme.springSnappy) { showGrid.toggle() }
            } label: {
                Image(systemName: "grid")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(showGrid ? LiquidTheme.crimsonSoft : .white)
                    .frame(width: 36, height: 36)
                    .liquidGlassCapsule()
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    private func showCameraToast(_ msg: String) {
        withAnimation(LiquidTheme.springSnappy) {
            cameraToast = msg
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            withAnimation(LiquidTheme.springSnappy) {
                if cameraToast == msg { cameraToast = nil }
            }
        }
    }

    private var ruleOfThirdsGrid: some View {
        GeometryReader { geo in
            Path { p in
                let w = geo.size.width
                let h = geo.size.height
                p.move(to: CGPoint(x: w / 3, y: 0)); p.addLine(to: CGPoint(x: w / 3, y: h))
                p.move(to: CGPoint(x: 2 * w / 3, y: 0)); p.addLine(to: CGPoint(x: 2 * w / 3, y: h))
                p.move(to: CGPoint(x: 0, y: h / 3)); p.addLine(to: CGPoint(x: w, y: h / 3))
                p.move(to: CGPoint(x: 0, y: 2 * h / 3)); p.addLine(to: CGPoint(x: w, y: 2 * h / 3))
            }
            .stroke(Color.white.opacity(0.22), lineWidth: 0.6)
        }
        .allowsHitTesting(false)
    }

    private var permissionView: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.fill")
                .font(.system(size: 42))
                .foregroundColor(LiquidTheme.crimsonSoft)
            Text("Chưa cấp quyền Camera")
                .font(.headline)
                .foregroundColor(.white)
            Text("Vào Cài đặt → ColorRoom → bật quyền Camera để chụp ảnh RAW với giả lập màu phim trực tiếp.")
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.65))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
    }
}
