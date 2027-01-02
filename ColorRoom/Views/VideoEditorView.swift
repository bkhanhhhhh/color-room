import SwiftUI
import AVFoundation
import CoreImage
import CoreTransferable
import Metal
import Photos
import PhotosUI
import UniformTypeIdentifiers
import UIKit

// MARK: - Transferable Movie Helper for PhotosPicker
public struct PickedMovieFile: Transferable {
    public let url: URL

    public static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("PickedVideo_\(UUID().uuidString).\(ext)")
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: received.file, to: dest)
            return Self(url: dest)
        }
    }
}

// MARK: - Video Tab View (Saved Video Projects Library + Auto-Save)
public struct VideoStudioTabView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var pickerItem: PhotosPickerItem? = nil
    @State private var showFileImporter = false
    @State private var isLoadingVideo = false
    @State private var activeVideo: VideoItem? = nil
    @State private var errorMessage: String? = nil
    @State private var pulse = false

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    public var body: some View {
        NavigationStack {
            ZStack {
                DarkroomAmbientMotionView(intensity: store.videos.isEmpty ? 1.05 : 0.65)

                if store.videos.isEmpty {
                    emptyVideoState
                } else {
                    ZStack(alignment: .bottom) {
                        ScrollView {
                            LazyVGrid(columns: columns, spacing: 10) {
                                ForEach(store.videos) { item in
                                    videoCard(item)
                                        .onTapGesture {
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                            activeVideo = item
                                        }
                                        .contextMenu {
                                            Button(role: .destructive) {
                                                withAnimation(LiquidTheme.springSnappy) {
                                                    store.deleteVideo(item)
                                                }
                                            } label: {
                                                Label("Xóa dự án video", systemImage: "trash")
                                            }
                                        }
                                }
                            }
                            .padding(12)
                        }

                        if isLoadingVideo {
                            HStack(spacing: 10) {
                                ProgressView().tint(.white)
                                Text("Đang lưu video vào ColorRoom...")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundColor(.white)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .liquidGlassCapsule(highlighted: true)
                            .padding(.bottom, 16)
                        }
                    }
                }
            }
            .navigationTitle("Video")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    PhotosPicker(selection: $pickerItem, matching: .videos, photoLibrary: .shared()) {
                        Image(systemName: "video.badge.plus")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .liquidGlassCapsule(highlighted: true)
                    }

                    Button {
                        showFileImporter = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .liquidGlassCapsule()
                    }
                }
            }
            .onChange(of: pickerItem) { newItem in
                guard let newItem else { return }
                isLoadingVideo = true
                errorMessage = nil
                Task {
                    defer {
                        Task { @MainActor in
                            isLoadingVideo = false
                            pickerItem = nil
                        }
                    }

                    // FAST PATH: Zero-copy direct PHAsset import (~0.05s, no 500MB file copy!)
                    if let localID = newItem.itemIdentifier {
                        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                        if status == .authorized || status == .limited {
                            if let fastItem = await MainActor.run(body: {
                                store.importVideoFromPhotos(localIdentifier: localID)
                            }) {
                                await MainActor.run {
                                    activeVideo = fastItem
                                }
                                return
                            }
                        }
                    }

                    // FALLBACK PATH: Load transferable & instant APFS move (no double-copy)
                    do {
                        if let movie = try await newItem.loadTransferable(type: PickedMovieFile.self) {
                            let imported = await store.importVideoURL(
                                movie.url,
                                originalName: "Video_\(Int(Date().timeIntervalSince1970)).mov",
                                moveInsteadOfCopy: true
                            )
                            await MainActor.run {
                                if let imported {
                                    activeVideo = imported
                                } else {
                                    errorMessage = "Không thể lưu video vào thư viện."
                                }
                            }
                        } else {
                            await MainActor.run {
                                errorMessage = "Không đọc được file video đã chọn."
                            }
                        }
                    } catch {
                        await MainActor.run {
                            errorMessage = "Lỗi tải video: \(error.localizedDescription)"
                        }
                    }
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let srcURL = urls.first {
                    isLoadingVideo = true
                    errorMessage = nil
                    Task {
                        let accessed = srcURL.startAccessingSecurityScopedResource()
                        let imported = await store.importVideoURL(srcURL, originalName: srcURL.lastPathComponent)
                        if accessed { srcURL.stopAccessingSecurityScopedResource() }
                        await MainActor.run {
                            isLoadingVideo = false
                            if let imported {
                                activeVideo = imported
                            } else {
                                errorMessage = "Không thể sao chép file video."
                            }
                        }
                    }
                }
            }
            .fullScreenCover(item: $activeVideo) { item in
                VideoEditorView(videoItem: item)
                    .environmentObject(store)
            }
        }
    }

    private func videoCard(_ item: VideoItem) -> some View {
        ZStack(alignment: .bottomLeading) {
            if let thumb = store.videoThumbnails[item.id] {
                Image(uiImage: thumb)
                    .resizable()
                    .scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 158, maxHeight: 158)
                    .clipped()
            } else {
                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 158)
                    .overlay(ProgressView().tint(.gray))
            }

            // Subtle dark bottom gradient for readability
            LinearGradient(
                colors: [.clear, .black.opacity(0.72)],
                startPoint: .center,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    if let film = item.recipe.filmSimulationName {
                        Text(film)
                            .font(.system(size: 9.5, weight: .semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial)
                            .foregroundColor(.white)
                            .clipShape(Capsule())
                    }
                    if item.cinemaLetterbox {
                        Text("2.39")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(LiquidTheme.crimson.opacity(0.85))
                            .foregroundColor(.white)
                            .clipShape(Capsule())
                    }
                    Spacer()
                }
                Spacer()
                HStack {
                    Image(systemName: "play.fill")
                        .font(.system(size: 9))
                        .foregroundColor(.white.opacity(0.85))
                    Text(item.formattedDuration)
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundColor(.white)
                    Spacer()
                    Text("Tự lưu")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.65))
                }
            }
            .padding(8)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 0.7)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 10, x: 0, y: 5)
    }

    private var emptyVideoState: some View {
        VStack(spacing: 22) {
            ZStack {
                Circle()
                    .fill(LiquidTheme.crimson.opacity(0.30))
                    .frame(width: 132, height: 132)
                    .blur(radius: 26)
                    .scaleEffect(pulse ? 1.08 : 0.94)

                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 92, height: 92)
                    .overlay(
                        Image(systemName: "film.stack")
                            .font(.system(size: 36, weight: .medium))
                            .foregroundColor(.white)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(
                                LinearGradient(
                                    colors: [.white.opacity(0.42), .white.opacity(0.08)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.0
                            )
                    )
                    .shadow(color: Color.black.opacity(0.6), radius: 18, x: 0, y: 8)
            }
            .onAppear {
                withAnimation(.easeInOut(duration: 3.0).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }

            VStack(spacing: 6) {
                Text("Cinema Video")
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .tracking(0.6)
                    .foregroundColor(.white)

                Text("Chỉnh màu phim 35mm, tự động lưu dự án để chỉnh tiếp bất cứ lúc nào.")
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundColor(.white.opacity(0.62))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            }

            if isLoadingVideo {
                HStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text("Đang nạp video vào phòng tối...")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white.opacity(0.85))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .liquidGlassCapsule()
            } else {
                HStack(spacing: 12) {
                    PhotosPicker(selection: $pickerItem, matching: .videos, photoLibrary: .shared()) {
                        Label("Chọn Video", systemImage: "video.badge.plus")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                            .liquidGlassCapsule(highlighted: true)
                    }
                    .buttonStyle(LiquidPressButtonStyle())

                    Button {
                        showFileImporter = true
                    } label: {
                        Label("Mở file", systemImage: "folder")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                            .liquidGlassCapsule()
                    }
                    .buttonStyle(LiquidPressButtonStyle())
                }
                .padding(.top, 4)
            }

            if let err = errorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundColor(LiquidTheme.crimsonSoft)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        }
        .padding(.horizontal, 24)
    }
}

// MARK: - Video Editor Tabs
private enum VideoEditorTab: String, CaseIterable, Identifiable {
    case film = "Giả lập màu"
    case adjust = "Chỉnh sửa"
    case cinema = "Màu điện ảnh"
    case trim = "Cắt & Xuất"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .film: return "camera.filters"
        case .adjust: return "slider.horizontal.3"
        case .cinema: return "circle.hexagongrid"
        case .trim: return "scissors"
        }
    }
}

private enum VideoAdjustGroup: String, CaseIterable, Identifiable {
    case light = "Ánh sáng"
    case color = "Màu sắc"
    case filmFX = "Phim 35mm"

    var id: String { rawValue }
}

private enum VideoCinemaSubTab: String, CaseIterable, Identifiable {
    case wheels = "Color Wheels"
    case hsl = "HSL 8 dải"

    var id: String { rawValue }
}

// MARK: - Cinema Video Color Grading Studio
public struct VideoEditorView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    public let videoItem: VideoItem

    @State private var player: AVPlayer = AVPlayer()
    @State private var asset: AVAsset? = nil
    @State private var gradeState = VideoGradeState()
    @State private var timeObserver: Any? = nil
    @State private var pausedPreviewImage: UIImage? = nil
    @State private var previewPipeline: ColorPipeline? = nil
    @State private var saveDebounceTask: Task<Void, Never>? = nil
    @State private var highResRefineTask: Task<Void, Never>? = nil
    private let previewCoalescer = RenderCoalescer(label: "com.colorroom.video.pausedPreview", qos: .userInteractive)

    @State private var recipe: EditRecipe
    @State private var isPlaying: Bool = false
    @State private var currentTime: Double = 0
    @State private var duration: Double
    @State private var trimStart: Float
    @State private var trimEnd: Float
    @State private var muteAudio: Bool
    @State private var cinemaLetterbox: Bool
    @State private var isComparingBefore: Bool = false
    @State private var exportQuality: VideoExportQuality

    public init(videoItem: VideoItem) {
        self.videoItem = videoItem
        self._recipe = State(initialValue: videoItem.recipe)
        self._duration = State(initialValue: max(0.2, videoItem.duration))
        self._trimStart = State(initialValue: Float(videoItem.trimStart))
        self._trimEnd = State(initialValue: Float(videoItem.trimEnd))
        self._muteAudio = State(initialValue: videoItem.muteAudio)
        self._cinemaLetterbox = State(initialValue: videoItem.cinemaLetterbox)
        self._exportQuality = State(initialValue: VideoExportQuality(rawValue: videoItem.exportQualityRaw) ?? .original)
    }

    @State private var activeTab: VideoEditorTab = .film
    @State private var adjustGroup: VideoAdjustGroup = .light
    @State private var cinemaSubTab: VideoCinemaSubTab = .wheels

    @State private var originalThumb: UIImage? = nil
    @State private var filmThumbnails: [String: UIImage] = [:]

    @State private var showSavePresetAlert = false
    @State private var newPresetName = ""
    @State private var showLUTImporter = false
    @State private var showColorMatchSheet = false
    @State private var showLUTExportSheet = false
    @State private var undoStack: [EditRecipe] = []
    @State private var redoStack: [EditRecipe] = []

    @State private var isExporting = false
    @State private var exportProgress: Float = 0
    @State private var toastText: String? = nil

    public var body: some View {
        ZStack {
            LiquidTheme.oledBlack.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                videoCanvas
                playbackScrubber
                inspectorCard
                bottomDock
            }

            if isExporting {
                exportOverlay
            }

            if let toast = toastText {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .liquidGlassCapsule(highlighted: true)
                        .padding(.bottom, 100)
                }
                .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { setupPlayer() }
        .onDisappear { teardownPlayer() }
        .onChange(of: recipe) { _ in
            syncGradeAndRefresh()
            scheduleDebouncedSave()
        }
        .onChange(of: cinemaLetterbox) { _ in
            syncGradeAndRefresh()
            scheduleDebouncedSave()
        }
        .onChange(of: isComparingBefore) { _ in syncGradeAndRefresh() }
        .onChange(of: muteAudio) { muted in
            player.isMuted = muted
            scheduleDebouncedSave()
        }
        .onChange(of: trimStart) { _ in scheduleDebouncedSave() }
        .onChange(of: trimEnd) { _ in scheduleDebouncedSave() }
        .onChange(of: exportQuality) { _ in scheduleDebouncedSave() }
        .sheet(isPresented: $showColorMatchSheet) {
            if let orig = originalThumb {
                ColorMatchSheetView(
                    sourceImage: orig,
                    pipeline: previewPipeline ?? ColorPipeline(),
                    lutsDir: store.lutsDir
                ) { matched, presetName in
                    pushUndo()
                    recipe = matched
                    if let name = presetName {
                        store.addCustomPreset(name: name, recipe: matched)
                        showToast("Đã khớp màu Video & lưu Preset \(name)!")
                    } else {
                        showToast("Đã khớp màu AI cho Video!")
                    }
                }
            }
        }
        .sheet(isPresented: $showLUTExportSheet) {
            LUTExportSheetView(
                recipe: recipe,
                defaultTitle: recipe.filmSimulationName ?? "ColorRoom_Cinema",
                lutsDir: store.lutsDir
            )
        }
        .alert("Lưu Preset Màu", isPresented: $showSavePresetAlert) {
            TextField("Tên preset...", text: $newPresetName)
            Button("Lưu") {
                if !newPresetName.trimmingCharacters(in: .whitespaces).isEmpty {
                    store.addCustomPreset(name: newPresetName, recipe: recipe)
                    newPresetName = ""
                    showToast("Đã lưu Preset!")
                }
            }
            Button("Hủy", role: .cancel) { newPresetName = "" }
        }
        .fileImporter(
            isPresented: $showLUTImporter,
            allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                if store.importLUT(from: url) {
                    let cleanName = url.lastPathComponent.lowercased().hasSuffix(".cube")
                        ? url.lastPathComponent
                        : "\(url.lastPathComponent).cube"
                    recipe.lutFileName = cleanName
                    showToast("Đã nhập 3D LUT \(cleanName)")
                }
            }
        }
    }

    // MARK: - Top Bar
    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                teardownPlayer()
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .liquidGlassCapsule()
            }
            .buttonStyle(LiquidPressButtonStyle())

            Spacer()

            // Floating Glass Action Cluster (Undo / Redo / Reset / AI Color Match / 2.39 / Menu)
            HStack(spacing: 11) {
                Button { performUndo() } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(undoStack.isEmpty ? .white.opacity(0.28) : .white)
                }
                .disabled(undoStack.isEmpty)

                Button { performRedo() } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(redoStack.isEmpty ? .white.opacity(0.28) : .white)
                }
                .disabled(redoStack.isEmpty)

                Button {
                    pushUndo()
                    withAnimation(LiquidTheme.springSnappy) {
                        recipe.reset()
                        cinemaLetterbox = false
                    }
                    UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
                    showToast("Đã khôi phục về màu video gốc")
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(recipe == EditRecipe() && !cinemaLetterbox ? .white.opacity(0.28) : LiquidTheme.crimsonSoft)
                }
                .disabled(recipe == EditRecipe() && !cinemaLetterbox)

                Button {
                    showColorMatchSheet = true
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(LiquidTheme.crimsonSoft)
                }
                .disabled(originalThumb == nil)

                Button {
                    withAnimation(LiquidTheme.springSnappy) {
                        cinemaLetterbox.toggle()
                    }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Text("2.39")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(cinemaLetterbox ? LiquidTheme.crimsonSoft : .white.opacity(0.75))
                }

                Menu {
                    Button {
                        muteAudio.toggle()
                        showToast(muteAudio ? "Đã tắt âm thanh video" : "Đã bật âm thanh video")
                    } label: {
                        Label(muteAudio ? "Bật âm thanh" : "Tắt âm thanh (Mute)", systemImage: muteAudio ? "speaker.wave.2" : "speaker.slash")
                    }
                    Divider()
                    Button {
                        store.copiedRecipe = recipe
                        showToast("Đã sao chép công thức màu")
                    } label: {
                        Label("Sao chép công thức màu", systemImage: "doc.on.doc")
                    }
                    Button {
                        if let copied = store.copiedRecipe {
                            pushUndo()
                            recipe = copied
                            showToast("Đã dán công thức màu từ Ảnh/Video!")
                        }
                    } label: {
                        Label("Dán công thức màu", systemImage: "doc.on.clipboard")
                    }
                    .disabled(store.copiedRecipe == nil)
                    Divider()
                    Button { showSavePresetAlert = true } label: {
                        Label("Lưu thành Preset của tôi", systemImage: "star.circle")
                    }
                    Button { showLUTExportSheet = true } label: {
                        Label("Xuất file 3D LUT (.cube)", systemImage: "cube.transparent")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.white)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .liquidGlassCapsule()

            Button {
                runExport()
            } label: {
                Text("Xuất")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .liquidGlassCapsule(highlighted: true)
            }
            .buttonStyle(LiquidPressButtonStyle())
            .disabled(isExporting)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    // MARK: - Video Canvas
    private var videoCanvas: some View {
        ZStack(alignment: .topTrailing) {
            ZStack {
                MetalVideoPlayerView(player: player)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if !isPlaying, let preview = pausedPreviewImage {
                    Image(uiImage: preview)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                togglePlayback()
            }
            .onLongPressGesture(minimumDuration: 0.12, maximumDistance: 40, pressing: { pressing in
                if isComparingBefore != pressing {
                    isComparingBefore = pressing
                    if pressing { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                }
            }, perform: {})

            if isComparingBefore {
                Text("TRƯỚC (GIỮ)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .liquidGlassCapsule(highlighted: true)
                    .padding(12)
                    .transition(.opacity)
            } else if let film = recipe.filmSimulationName {
                Text(film)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.92))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .liquidGlassCapsule()
                    .padding(12)
            }
        }
        .padding(.horizontal, 10)
    }

    // MARK: - Playback Scrubber
    private var playbackScrubber: some View {
        HStack(spacing: 12) {
            Button {
                togglePlayback()
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .liquidGlassCapsule(highlighted: isPlaying)
            }
            .buttonStyle(LiquidPressButtonStyle())

            Text(formatTime(currentTime))
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundColor(.white.opacity(0.75))
                .frame(width: 40, alignment: .leading)

            Slider(
                value: Binding(
                    get: { currentTime },
                    set: { newSec in
                        pausedPreviewImage = nil
                        currentTime = newSec
                        let cm = CMTime(seconds: newSec, preferredTimescale: 600)
                        player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
                    }
                ),
                in: 0...max(0.1, duration)
            )
            .tint(LiquidTheme.crimson)

            Text(formatTime(duration))
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundColor(.white.opacity(0.55))
                .frame(width: 40, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    // MARK: - Inspector Card
    private var inspectorHeight: CGFloat {
        switch activeTab {
        case .film:
            return recipe.filmSimulationName != nil ? 228 : 172
        case .adjust, .cinema:
            return 236
        case .trim:
            return 216
        }
    }

    private var inspectorCard: some View {
        Group {
            switch activeTab {
            case .film:
                FilmSimulationPanelView(
                    recipe: $recipe,
                    customPresets: store.customPresets,
                    availableLUTs: store.availableLUTs,
                    filmThumbnails: filmThumbnails,
                    originalThumb: originalThumb,
                    onSaveCustomPreset: { showSavePresetAlert = true },
                    onImportLUT: { showLUTImporter = true },
                    onSelectCustomPreset: { preset in
                        withAnimation(LiquidTheme.springSnappy) {
                            recipe = preset.recipe
                        }
                    }
                )
            case .adjust:
                adjustPanel
            case .cinema:
                cinemaPanel
            case .trim:
                trimPanel
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(height: inspectorHeight)
        .liquidGlassCard(cornerRadius: 24, fillOpacity: 0.08)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .animation(LiquidTheme.springSnappy, value: inspectorHeight)
    }

    private var adjustPanel: some View {
        VStack(spacing: 8) {
            Picker("Nhóm", selection: $adjustGroup) {
                ForEach(VideoAdjustGroup.allCases) { g in
                    Text(g.rawValue).tag(g)
                }
            }
            .pickerStyle(.segmented)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 6) {
                    switch adjustGroup {
                    case .light:
                        SliderRow(title: "Độ sáng (EV)", value: $recipe.exposure, range: -3...3, format: "%.2f", displayMultiplier: 1, onEditingChanged: trackUndo)
                        SliderRow(title: "Tương phản", value: $recipe.contrast, range: -1...1, onEditingChanged: trackUndo)
                        SliderRow(title: "Vùng sáng", value: $recipe.highlights, range: -1...1, onEditingChanged: trackUndo)
                        SliderRow(title: "Vùng tối", value: $recipe.shadows, range: -1...1, onEditingChanged: trackUndo)
                        SliderRow(title: "Điểm trắng", value: $recipe.whites, range: -1...1, onEditingChanged: trackUndo)
                        SliderRow(title: "Điểm đen", value: $recipe.blacks, range: -1...1, onEditingChanged: trackUndo)
                    case .color:
                        SliderRow(title: "Nhiệt độ màu", value: $recipe.temperature, range: -1...1, trackStyle: .temperature, onEditingChanged: trackUndo)
                        SliderRow(title: "Sắc thái (Tint)", value: $recipe.tint, range: -1...1, trackStyle: .tint, onEditingChanged: trackUndo)
                        SliderRow(title: "Độ tươi (Vibrance)", value: $recipe.vibrance, range: -1...1, trackStyle: .vibrance, onEditingChanged: trackUndo)
                        SliderRow(title: "Bão hòa (Saturation)", value: $recipe.saturation, range: -1...1, trackStyle: .saturation, onEditingChanged: trackUndo)
                    case .filmFX:
                        SliderRow(title: "Quầng đỏ Halation", value: $recipe.halation, range: 0...1, trackStyle: .intensity, onEditingChanged: trackUndo)
                        SliderRow(title: "Tỏa sáng Pro-Mist", value: $recipe.bloom, range: 0...1, trackStyle: .intensity, onEditingChanged: trackUndo)
                        SliderRow(title: "Hạt phim (Grain)", value: $recipe.grain, range: 0...1, onEditingChanged: trackUndo)
                        SliderRow(title: "Phai phim (Fade)", value: $recipe.fade, range: 0...1, onEditingChanged: trackUndo)
                        SliderRow(title: "Tối góc (Vignette)", value: $recipe.vignette, range: -1...1, onEditingChanged: trackUndo)
                        SliderRow(title: "Độ trong (Clarity)", value: $recipe.clarity, range: -1...1, onEditingChanged: trackUndo)
                        SliderRow(title: "Khử mù (Dehaze)", value: $recipe.dehaze, range: -1...1, onEditingChanged: trackUndo)
                    }
                }
                .padding(.bottom, 6)
            }
        }
    }

    private var cinemaPanel: some View {
        VStack(spacing: 8) {
            Picker("Chế độ", selection: $cinemaSubTab) {
                ForEach(VideoCinemaSubTab.allCases) { sub in
                    Text(sub.rawValue).tag(sub)
                }
            }
            .pickerStyle(.segmented)

            ScrollView(showsIndicators: false) {
                if cinemaSubTab == .wheels {
                    ColorWheelView(grading: $recipe.colorGrading)
                } else {
                    HSLPanelView(hsl: $recipe.hsl)
                }
            }
        }
    }

    private var trimPanel: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 10) {
                SliderRow(
                    title: "Bắt đầu (\(formatTime(Double(trimStart))))",
                    value: $trimStart,
                    range: 0...max(0.2, Float(duration) - 0.1),
                    defaultValue: 0,
                    format: "%.1fs",
                    displayMultiplier: 1,
                    onEditingChanged: { _ in
                        pausedPreviewImage = nil
                        if trimEnd <= trimStart + 0.1 {
                            trimEnd = min(Float(duration), trimStart + 0.2)
                        }
                        let cm = CMTime(seconds: Double(trimStart), preferredTimescale: 600)
                        player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
                    }
                )

                SliderRow(
                    title: "Kết thúc (\(formatTime(Double(trimEnd))))",
                    value: $trimEnd,
                    range: 0.1...max(0.2, Float(duration)),
                    defaultValue: Float(duration),
                    format: "%.1fs",
                    displayMultiplier: 1,
                    onEditingChanged: { _ in
                        if trimStart >= trimEnd - 0.1 {
                            trimStart = max(0, trimEnd - 0.2)
                        }
                    }
                )

                HStack {
                    Text("Chất lượng xuất")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.85))
                    Spacer()
                    Picker("Chất lượng", selection: $exportQuality) {
                        ForEach(VideoExportQuality.allCases) { q in
                            Text(q.rawValue).tag(q)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }
                .padding(.top, 4)
            }
        }
    }

    // MARK: - Bottom Dock
    private var bottomDock: some View {
        HStack(spacing: 4) {
            ForEach(VideoEditorTab.allCases) { tab in
                let selected = activeTab == tab
                Button {
                    withAnimation(LiquidTheme.springSnappy) {
                        activeTab = tab
                    }
                    UISelectionFeedbackGenerator().selectionChanged()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 16, weight: selected ? .semibold : .regular))
                        Text(tab.rawValue)
                            .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                            .lineLimit(1)
                    }
                    .foregroundColor(selected ? .white : .white.opacity(0.55))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(selected ? LiquidTheme.crimson.opacity(0.32) : Color.clear)
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(selected ? LiquidTheme.crimsonSoft.opacity(0.6) : .clear, lineWidth: 0.8)
                            )
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .liquidGlassCard(cornerRadius: 22, fillOpacity: 0.10)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    // MARK: - Export Progress Overlay
    private var exportOverlay: some View {
        ZStack {
            Color.black.opacity(0.65).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView(value: Double(exportProgress))
                    .progressViewStyle(.linear)
                    .tint(LiquidTheme.crimson)
                    .frame(width: 220)
                Text("Đang xuất Video (\(Int(exportProgress * 100))%)")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                Text("Áp dụng màu phim Metal 16-bit...")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.65))
            }
            .padding(24)
            .liquidGlassCard(cornerRadius: 22, fillOpacity: 0.16)
        }
    }

    // MARK: - Player Lifecycle & Grading Sync
    private func setupPlayer() {
        self.previewPipeline = ColorPipeline()
        gradeState.update(recipe: recipe, isComparingBefore: isComparingBefore, cinemaLetterbox: cinemaLetterbox)

        Task {
            guard let resolvedAsset = await store.resolveVideoAsset(for: videoItem) else {
                await MainActor.run {
                    showToast("Không tìm thấy file video gốc trong Photos.")
                }
                return
            }

            let dur = await VideoGradingEngine.loadDuration(of: resolvedAsset)
            let comp = VideoGradingEngine.makeVideoComposition(
                for: resolvedAsset,
                state: gradeState,
                lutsDirectory: store.lutsDir
            )

            await MainActor.run {
                self.asset = resolvedAsset
                let item = AVPlayerItem(asset: resolvedAsset)
                if let comp { item.videoComposition = comp }
                player.replaceCurrentItem(with: item)
                player.isMuted = muteAudio

                let validDur = max(0.2, dur)
                duration = validDur
                if trimEnd <= 0.1 || Double(trimEnd) > validDur {
                    trimEnd = Float(validDur)
                }
                if trimStart > 0.05 {
                    let startCM = CMTime(seconds: Double(trimStart), preferredTimescale: 600)
                    player.seek(to: startCM, toleranceBefore: .zero, toleranceAfter: .zero)
                }

                let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
                timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
                    let sec = CMTimeGetSeconds(time)
                    if sec.isFinite {
                        currentTime = sec
                        let endBound = Double(trimEnd)
                        if isPlaying && endBound > 0.2 && sec >= endBound {
                            let startCM = CMTime(seconds: Double(trimStart), preferredTimescale: 600)
                            player.seek(to: startCM, toleranceBefore: .zero, toleranceAfter: .zero)
                        }
                    }
                }
            }

            if let thumb = await VideoGradingEngine.generatePreviewThumbnail(from: resolvedAsset, maxDimension: 1280) {
                if gradeState.getLastRawFrame() == nil, let cg = thumb.cgImage {
                    gradeState.setLastRawFrame(CIImage(cgImage: cg))
                }
                await MainActor.run {
                    originalThumb = thumb
                    refreshPausedPreview(highRes: true)
                }
                generateFilmThumbnails(from: thumb)
            }
        }
    }

    private func teardownPlayer() {
        saveDebounceTask?.cancel()
        highResRefineTask?.cancel()
        player.pause()
        isPlaying = false
        if let obs = timeObserver {
            player.removeTimeObserver(obs)
            timeObserver = nil
        }
        persistVideoState(refreshThumbnail: true)
    }

    private func scheduleDebouncedSave() {
        saveDebounceTask?.cancel()
        saveDebounceTask = Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                persistVideoState(refreshThumbnail: false)
            }
        }
    }

    private func persistVideoState(refreshThumbnail: Bool) {
        var updated = videoItem
        updated.duration = duration
        updated.recipe = recipe
        updated.trimStart = Double(trimStart)
        updated.trimEnd = Double(trimEnd)
        updated.muteAudio = muteAudio
        updated.cinemaLetterbox = cinemaLetterbox
        updated.exportQualityRaw = exportQuality.rawValue
        store.updateVideo(updated, refreshThumbnail: refreshThumbnail)
    }

    private func togglePlayback() {
        if isPlaying {
            player.pause()
            isPlaying = false
            refreshPausedPreview()
        } else {
            pausedPreviewImage = nil
            if currentTime >= Double(trimEnd) - 0.05 || currentTime < Double(trimStart) {
                let startCM = CMTime(seconds: Double(trimStart), preferredTimescale: 600)
                player.seek(to: startCM, toleranceBefore: .zero, toleranceAfter: .zero)
            }
            player.play()
            isPlaying = true
        }
    }

    private func syncGradeAndRefresh() {
        gradeState.update(recipe: recipe, isComparingBefore: isComparingBefore, cinemaLetterbox: cinemaLetterbox)
        if !isPlaying {
            refreshPausedPreview(highRes: false)
            highResRefineTask?.cancel()
            highResRefineTask = Task {
                try? await Task.sleep(nanoseconds: 140_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    if !isPlaying {
                        refreshPausedPreview(highRes: true)
                    }
                }
            }
        }
    }

    private func refreshPausedPreview(highRes: Bool = true) {
        guard let pipe = previewPipeline else { return }
        let state = gradeState
        let lutsDir = store.lutsDir
        let maxDim: CGFloat = highRes ? 1280 : 840

        previewCoalescer.schedule {
            guard let img = VideoGradingEngine.renderPausedPreview(
                state: state,
                lutsDirectory: lutsDir,
                using: pipe,
                maxPreviewDim: maxDim
            ) else { return }
            DispatchQueue.main.async {
                if !isPlaying {
                    pausedPreviewImage = img
                }
            }
        }
    }

    private func generateFilmThumbnails(from thumb: UIImage) {
        guard let cg = thumb.cgImage else { return }
        let lutsDir = store.lutsDir
        let allBuiltIns = ColorPreset.builtInPresets

        Task.detached(priority: .utility) {
            guard let pipe = ColorPipeline() else { return }
            let rawCI = CIImage(cgImage: cg)
            let maxSide = max(rawCI.extent.width, rawCI.extent.height)
            let scale = min(1.0, 200.0 / max(1.0, maxSide))
            let ci = scale < 1.0 ? rawCI.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) : rawCI
            guard let srcTex = pipe.makeTexture(from: ci) else { return }

            var results: [String: UIImage] = [:]
            for preset in allBuiltIns {
                var r = EditRecipe()
                r.filmSimulationName = preset.name
                r.filmIntensity = 1.0
                if let outTex = pipe.render(sourceTexture: srcTex, recipe: r, lutsDirectory: lutsDir),
                   let outCG = pipe.makeCGImage(from: outTex, crop: CropSettings()) {
                    results[preset.name] = UIImage(cgImage: outCG)
                }
            }

            await MainActor.run {
                filmThumbnails = results
            }
        }
    }

    private func runExport() {
        guard let urlAsset = asset else { return }
        player.pause()
        isPlaying = false
        isExporting = true
        exportProgress = 0

        let snapRecipe = recipe
        let snapLetterbox = cinemaLetterbox
        let snapStart = Double(trimStart)
        let snapEnd = Double(trimEnd)
        let snapMute = muteAudio
        let snapQuality = exportQuality
        let lutsDir = store.lutsDir

        Task.detached(priority: .userInitiated) {
            do {
                let outURL = try await VideoGradingEngine.exportVideo(
                    asset: urlAsset,
                    recipe: snapRecipe,
                    cinemaLetterbox: snapLetterbox,
                    trimStart: snapStart,
                    trimEnd: snapEnd,
                    muteAudio: snapMute,
                    quality: snapQuality,
                    lutsDirectory: lutsDir,
                    onProgress: { p in
                        Task { @MainActor in
                            exportProgress = p
                        }
                    }
                )
                try await VideoGradingEngine.saveToPhotos(videoURL: outURL)
                try? FileManager.default.removeItem(at: outURL)

                await MainActor.run {
                    isExporting = false
                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                    showToast("Đã xuất Video màu phim vào Photos!")
                }
            } catch {
                await MainActor.run {
                    isExporting = false
                    showToast(error.localizedDescription)
                }
            }
        }
    }

    private func showToast(_ text: String) {
        withAnimation(LiquidTheme.springSnappy) {
            toastText = text
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            withAnimation(LiquidTheme.springSnappy) {
                if toastText == text { toastText = nil }
            }
        }
    }

    private func formatTime(_ sec: Double) -> String {
        guard sec.isFinite && sec >= 0 else { return "0:00" }
        let total = Int(sec)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    // MARK: - Undo / Redo
    private func trackUndo(_ isEditing: Bool) {
        if isEditing { pushUndo() }
    }

    private func pushUndo() {
        if undoStack.last != recipe {
            undoStack.append(recipe)
            if undoStack.count > 25 { undoStack.removeFirst() }
            redoStack.removeAll()
        }
    }

    private func performUndo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(recipe)
        withAnimation(LiquidTheme.springSnappy) { recipe = prev }
    }

    private func performRedo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(recipe)
        withAnimation(LiquidTheme.springSnappy) { recipe = next }
    }
}

// MARK: - Clean AVPlayerLayer Viewport (Zero Native Chrome)
private struct MetalVideoPlayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.backgroundColor = .clear
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    final class PlayerContainerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
