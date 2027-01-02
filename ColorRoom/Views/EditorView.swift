import SwiftUI
import UniformTypeIdentifiers
import UIKit
import Metal
import CoreImage

public enum EditorTab: String, CaseIterable, Identifiable {
    case film = "Giả lập màu"
    case edit = "Chỉnh sửa"
    case mask = "Theo vùng"
    case erase = "Tẩy xóa"
    case crop = "Cắt xoay"
    case frame = "Khung ảnh"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .film: return "camera.filters"
        case .edit: return "slider.horizontal.3"
        case .mask: return "circle.dashed.inset.filled"
        case .erase: return "eraser.line.dashed"
        case .crop: return "crop.rotate"
        case .frame: return "photo.artframe"
        }
    }
}

public enum EditAccordionSection: String, CaseIterable, Identifiable {
    case light = "Ánh sáng"
    case curve = "Đường cong"
    case color = "Màu sắc"
    case grading = "Phân màu & HSL"
    case detail = "Chi tiết & Hiệu ứng"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .light: return "sun.max"
        case .curve: return "waveform.path.ecg"
        case .color: return "thermometer.medium"
        case .grading: return "circle.lefthalf.filled"
        case .detail: return "sparkles"
        }
    }
}

public struct EditorView: View {
    public let photo: PhotoItem
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var recipe: EditRecipe
    @State private var undoStack: [EditRecipe] = []
    @State private var redoStack: [EditRecipe] = []

    @State private var selectedTab: EditorTab = .film
    @State private var expandedSection: EditAccordionSection = .light
    @Namespace private var tabNamespace

    @State private var showHistogram: Bool = false
    @State private var isHoldingBefore: Bool = false
    @State private var isSplitCompare: Bool = false
    @State private var splitPosition: CGFloat = 0.5
    @State private var showEXIFSheet: Bool = false
    @State private var showExportSheet: Bool = false
    @State private var showColorMatchSheet: Bool = false
    @State private var showLUTExportSheet: Bool = false
    @State private var showSavePresetAlert: Bool = false
    @State private var newPresetName: String = ""
    @State private var showLUTImporter: Bool = false
    @State private var toastMessage: String? = nil
    @State private var saveDebounceTask: Task<Void, Never>? = nil
    @State private var highResRefineTask: Task<Void, Never>? = nil
    @State private var interactiveTexture: MTLTexture? = nil
    private let renderCoalescer = RenderCoalescer(label: "com.colorroom.editor.render", qos: .userInteractive)

    // Render state
    @State private var pipeline: ColorPipeline? = ColorPipeline()
    @State private var sourceCI: CIImage? = nil
    @State private var sourceTexture: MTLTexture? = nil
    @State private var originalPreviewImage: UIImage? = nil
    @State private var renderedImage: UIImage? = nil
    @State private var histogram: HistogramData = .empty

    // Live Film Simulation Thumbnails
    @State private var originalThumb: UIImage? = nil
    @State private var filmThumbnails: [String: UIImage] = [:]

    // AI masks
    @State private var subjectMaskTexture: MTLTexture? = nil
    @State private var portraitMaskTexture: MTLTexture? = nil
    @State private var isComputingAI: Bool = false

    // Object Removal Brush
    @State private var brushRadius: Float = 0.035
    @State private var activeStrokePoints: [NormalizedPoint] = []

    // Zoom & Pan
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var lastPanOffset: CGSize = .zero

    public init(photo: PhotoItem) {
        self.photo = photo
        self._recipe = State(initialValue: photo.recipe)
    }

    private var isBrushRemovalActive: Bool {
        selectedTab == .erase
    }

    public var body: some View {
        ZStack {
            LiquidTheme.oledBlack.ignoresSafeArea()

            VStack(spacing: 8) {
                liquidTopBar
                canvasArea
                liquidInspectorCard
                liquidBottomDock
            }
            .padding(.bottom, 4)
        }
        .navigationBarHidden(true)
        .onAppear {
            loadSourceImage()
        }
        .onDisappear {
            saveDebounceTask?.cancel()
            highResRefineTask?.cancel()
            store.updateRecipe(recipe, for: photo.id, refreshThumbnail: true)
        }
        .onChange(of: recipe) { newRecipe in
            // Fast 860px interactive render for silky 60fps continuous slider updates
            renderPreview(highRes: false)
            highResRefineTask?.cancel()
            highResRefineTask = Task {
                try? await Task.sleep(nanoseconds: 140_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    renderPreview(highRes: true)
                }
            }
            saveDebounceTask?.cancel()
            saveDebounceTask = Task {
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    store.updateRecipe(newRecipe, for: photo.id, refreshThumbnail: false)
                }
            }
        }
        .onChange(of: selectedTab) { newTab in
            if newTab == .crop {
                withAnimation(LiquidTheme.springSnappy) {
                    zoomScale = 1.0
                    lastZoomScale = 1.0
                    panOffset = .zero
                    lastPanOffset = .zero
                }
            }
            renderPreview()
        }
        .onChange(of: showHistogram) { visible in
            if visible { renderPreview() }
        }
        .onChange(of: recipe.raw) { _ in
            loadSourceImage()
        }
        .sheet(isPresented: $showColorMatchSheet) {
            if let orig = originalPreviewImage {
                ColorMatchSheetView(
                    sourceImage: orig,
                    pipeline: pipeline,
                    lutsDir: store.lutsDir
                ) { matched, presetName in
                    pushUndo()
                    var next = matched
                    next.crop = recipe.crop
                    next.frame = recipe.frame
                    next.raw = recipe.raw
                    recipe = next
                    if let name = presetName {
                        store.addCustomPreset(name: name, recipe: next)
                        showToast("Đã khớp màu & lưu Preset \(name)!")
                    } else {
                        showToast("Đã khớp màu AI từ ảnh mẫu!")
                    }
                }
            }
        }
        .sheet(isPresented: $showExportSheet) {
            if let pipe = pipeline {
                ExportSheetView(
                    photo: photo,
                    originalURL: store.photoURL(for: photo),
                    recipe: recipe,
                    pipeline: pipe,
                    lutsDir: store.lutsDir,
                    subjectMask: subjectMaskTexture,
                    portraitMask: portraitMaskTexture
                )
            }
        }
        .sheet(isPresented: $showLUTExportSheet) {
            LUTExportSheetView(
                recipe: recipe,
                defaultTitle: recipe.filmSimulationName ?? (photo.originalName as NSString).deletingPathExtension,
                lutsDir: store.lutsDir
            )
        }
        .sheet(isPresented: $showEXIFSheet) {
            exifSheet
        }
        .alert("Lưu Preset mới", isPresented: $showSavePresetAlert) {
            TextField("Tên preset (vd: Fuji Đà Lạt)", text: $newPresetName)
            Button("Hủy", role: .cancel) { newPresetName = "" }
            Button("Lưu") {
                let clean = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    store.addCustomPreset(name: clean, recipe: recipe)
                }
                newPresetName = ""
            }
        }
        .fileImporter(
            isPresented: $showLUTImporter,
            allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let first = urls.first {
                if store.importLUT(from: first) {
                    pushUndo()
                    recipe.lutFileName = first.lastPathComponent
                }
            }
        }
    }

    // MARK: - 1. Floating Liquid Glass Top Bar
    private var liquidTopBar: some View {
        HStack(spacing: 8) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .liquidGlassCapsule()
            }
            .buttonStyle(LiquidPressButtonStyle())

            if photo.isRAW {
                Text("RAW")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(LiquidTheme.crimsonSoft)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .liquidGlassCapsule()
            }

            Spacer()

            // Floating Glass Action Cluster
            HStack(spacing: 12) {
                Button { performUndo() } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(undoStack.isEmpty ? .white.opacity(0.28) : .white)
                }
                .disabled(undoStack.isEmpty)

                Button { performRedo() } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(redoStack.isEmpty ? .white.opacity(0.28) : .white)
                }
                .disabled(redoStack.isEmpty)

                Button {
                    resetAllToOriginal()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(recipe == EditRecipe() ? .white.opacity(0.28) : LiquidTheme.crimsonSoft)
                }
                .disabled(recipe == EditRecipe())

                Button {
                    withAnimation(LiquidTheme.springSnappy) { isSplitCompare.toggle() }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Image(systemName: "rectangle.lefthalf.inset.filled.arrow.left")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(isSplitCompare ? LiquidTheme.crimsonSoft : .white)
                }

                Button {
                    showColorMatchSheet = true
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(LiquidTheme.crimsonSoft)
                }

                Button {
                    applyAutoTone()
                } label: {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.white)
                }

                Button {
                    withAnimation(LiquidTheme.springSnappy) { showHistogram.toggle() }
                } label: {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(showHistogram ? LiquidTheme.crimsonSoft : .white)
                }

                Menu {
                    Button {
                        store.copiedRecipe = recipe
                        showToast("Đã sao chép công thức màu")
                    } label: {
                        Label("Sao chép công thức màu", systemImage: "doc.on.doc")
                    }
                    Button {
                        if let copied = store.copiedRecipe {
                            pushUndo()
                            let keepCrop = recipe.crop
                            recipe = copied
                            recipe.crop = keepCrop
                            showToast("Đã dán công thức màu")
                        }
                    } label: {
                        Label("Dán công thức màu", systemImage: "doc.on.clipboard")
                    }
                    .disabled(store.copiedRecipe == nil)

                    Button { showSavePresetAlert = true } label: {
                        Label("Lưu thành Preset của tôi", systemImage: "star.circle")
                    }
                    Button { showLUTExportSheet = true } label: {
                        Label("Xuất file 3D LUT (.cube)", systemImage: "cube.transparent")
                    }
                    Button { showEXIFSheet = true } label: {
                        Label("Thông số Camera & EXIF", systemImage: "info.circle")
                    }
                    Divider()
                    Button(role: .destructive) {
                        resetAllToOriginal()
                    } label: {
                        Label("Đặt lại toàn bộ về ảnh gốc", systemImage: "arrow.counterclockwise")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundColor(.white)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .liquidGlassCapsule()

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                showExportSheet = true
            } label: {
                Text("Xuất ảnh")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .liquidGlassCapsule(highlighted: true)
            }
            .buttonStyle(LiquidPressButtonStyle())
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }

    // MARK: - 2. Interactive Photo Canvas
    private var canvasArea: some View {
        GeometryReader { geo in
            ZStack {
                Color.clear

                if let afterImg = renderedImage ?? originalPreviewImage {
                    let displayImg = isHoldingBefore ? (originalPreviewImage ?? afterImg) : afterImg
                    let imgAspect = displayImg.size.width / max(1, displayImg.size.height)
                    let fitSize = aspectFitSize(aspect: imgAspect, in: geo.size)

                    ZStack {
                        if isSplitCompare, let beforeImg = originalPreviewImage, !isHoldingBefore {
                            // Interactive Split Before / After Curtain
                            ZStack {
                                Image(uiImage: afterImg)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: fitSize.width, height: fitSize.height)

                                Image(uiImage: beforeImg)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: fitSize.width, height: fitSize.height)
                                    .mask(
                                        HStack(spacing: 0) {
                                            Rectangle().frame(width: max(0, fitSize.width * splitPosition))
                                            Spacer(minLength: 0)
                                        }
                                    )

                                // Glowing Liquid Glass divider line + handle
                                let xPos = fitSize.width * splitPosition
                                Rectangle()
                                    .fill(Color.white.opacity(0.92))
                                    .frame(width: 1.6, height: fitSize.height)
                                    .shadow(color: .black.opacity(0.6), radius: 4)
                                    .position(x: xPos, y: fitSize.height / 2)

                                Circle()
                                    .fill(.ultraThinMaterial)
                                    .frame(width: 30, height: 30)
                                    .overlay(
                                        Image(systemName: "chevron.left.chevron.right")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundColor(.white)
                                    )
                                    .overlay(Circle().stroke(Color.white.opacity(0.75), lineWidth: 1.2))
                                    .shadow(color: .black.opacity(0.55), radius: 6)
                                    .position(x: xPos, y: fitSize.height / 2)
                            }
                            .frame(width: fitSize.width, height: fitSize.height)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { v in
                                        splitPosition = max(0.05, min(0.95, v.location.x / max(1, fitSize.width)))
                                    }
                            )
                        } else {
                            Image(uiImage: displayImg)
                                .resizable()
                                .scaledToFit()
                                .frame(width: fitSize.width, height: fitSize.height)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .shadow(color: Color.black.opacity(0.65), radius: 18, x: 0, y: 10)
                        }

                        if selectedTab == .crop {
                            CropOverlayView(crop: $recipe.crop, canvasSize: fitSize)
                        }

                        if isBrushRemovalActive && !activeStrokePoints.isEmpty {
                            Path { path in
                                for (idx, pt) in activeStrokePoints.enumerated() {
                                    let p = CGPoint(x: CGFloat(pt.x) * fitSize.width, y: CGFloat(pt.y) * fitSize.height)
                                    if idx == 0 { path.move(to: p) } else { path.addLine(to: p) }
                                }
                            }
                            .stroke(
                                LiquidTheme.crimson.opacity(0.70),
                                style: StrokeStyle(lineWidth: CGFloat(brushRadius) * fitSize.width, lineCap: .round, lineJoin: .round)
                            )
                            .frame(width: fitSize.width, height: fitSize.height)
                        }
                    }
                    .scaleEffect(zoomScale)
                    .offset(panOffset)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { val in
                                guard selectedTab != .crop else { return }
                                zoomScale = max(0.75, min(6.0, lastZoomScale * val))
                            }
                            .onEnded { _ in
                                guard selectedTab != .crop else { return }
                                withAnimation(LiquidTheme.springSnappy) {
                                    if zoomScale < 1.0 {
                                        zoomScale = 1.0
                                        panOffset = .zero
                                        lastPanOffset = .zero
                                    }
                                    lastZoomScale = zoomScale
                                }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture(minimumDistance: isBrushRemovalActive ? 0 : 6)
                            .onChanged { val in
                                if isBrushRemovalActive {
                                    let nx = Float(max(0, min(1, val.location.x / max(1, fitSize.width))))
                                    let ny = Float(max(0, min(1, val.location.y / max(1, fitSize.height))))
                                    activeStrokePoints.append(NormalizedPoint(x: nx, y: ny))
                                } else if !isSplitCompare && selectedTab != .crop {
                                    let maxX = max(geo.size.width * 0.45, (fitSize.width * zoomScale) / 2.0)
                                    let maxY = max(geo.size.height * 0.45, (fitSize.height * zoomScale) / 2.0)
                                    let nextW = max(-maxX, min(maxX, lastPanOffset.width + val.translation.width))
                                    let nextH = max(-maxY, min(maxY, lastPanOffset.height + val.translation.height))
                                    panOffset = CGSize(width: nextW, height: nextH)
                                }
                            }
                            .onEnded { _ in
                                if isBrushRemovalActive {
                                    guard !activeStrokePoints.isEmpty else { return }
                                    pushUndo()
                                    recipe.healStrokes.append(HealStroke(points: activeStrokePoints, radius: brushRadius))
                                    activeStrokePoints = []
                                } else if !isSplitCompare && selectedTab != .crop {
                                    lastPanOffset = panOffset
                                }
                            }
                    )
                    .onLongPressGesture(minimumDuration: 0.24, maximumDistance: 12, pressing: { pressing in
                        guard !isBrushRemovalActive && !isSplitCompare && selectedTab != .crop else { return }
                        if pressing != isHoldingBefore {
                            if pressing {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            }
                            withAnimation(.easeInOut(duration: 0.12)) {
                                isHoldingBefore = pressing
                            }
                        }
                    }, perform: {})
                    .onTapGesture(count: 2) {
                        guard selectedTab != .crop else { return }
                        withAnimation(LiquidTheme.springSnappy) {
                            if zoomScale > 1.05 || abs(panOffset.width) > 4 || abs(panOffset.height) > 4 {
                                zoomScale = 1.0
                                lastZoomScale = 1.0
                                panOffset = .zero
                                lastPanOffset = .zero
                            } else {
                                zoomScale = 2.5
                                lastZoomScale = 2.5
                                panOffset = .zero
                                lastPanOffset = .zero
                            }
                        }
                    }
                } else {
                    VStack(spacing: 10) {
                        ProgressView().tint(LiquidTheme.crimsonSoft)
                        Text("Đang giải mã ảnh 16-bit...")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.6))
                    }
                }

                // Floating Histogram + Active Film Badge
                VStack {
                    HStack(alignment: .top) {
                        if showHistogram {
                            HistogramView(data: histogram)
                                .transition(.scale(scale: 0.9).combined(with: .opacity))
                        }
                        Spacer()
                        if isHoldingBefore {
                            Text("TRƯỚC (GIỮ)")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .liquidGlassCapsule(highlighted: true)
                                .transition(.opacity)
                        } else if isSplitCompare {
                            Text("TRƯỚC  |  SAU")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .liquidGlassCapsule(highlighted: true)
                                .transition(.opacity)
                        } else if let film = recipe.filmSimulationName {
                            Text("\(film) · \(Int(recipe.filmIntensity * 100))%")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(.white.opacity(0.92))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .liquidGlassCapsule()
                                .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                    Spacer()

                    HStack {
                        if selectedTab != .crop && (zoomScale > 1.02 || abs(panOffset.width) > 4 || abs(panOffset.height) > 4) {
                            Button {
                                withAnimation(LiquidTheme.springSnappy) {
                                    zoomScale = 1.0
                                    lastZoomScale = 1.0
                                    panOffset = .zero
                                    lastPanOffset = .zero
                                }
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            } label: {
                                Label("Fit", systemImage: "arrow.down.right.and.arrow.up.left")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .liquidGlassCapsule(highlighted: true)
                            }
                            .buttonStyle(LiquidPressButtonStyle())
                            .transition(.scale(scale: 0.85).combined(with: .opacity))
                        }

                        Spacer()

                        if let msg = toastMessage {
                            Text(msg)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .liquidGlassCapsule(highlighted: true)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                }
            }
        }
        .clipped()
    }

    // MARK: - 3. Floating Liquid Glass Inspector Panel
    private var liquidInspectorCard: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 10) {
                switch selectedTab {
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
                            pushUndo()
                            let keepCrop = recipe.crop
                            let keepFrame = recipe.frame
                            recipe = preset.recipe
                            recipe.crop = keepCrop
                            recipe.frame = keepFrame
                        }
                    )

                case .edit:
                    editAccordionPanel

                case .mask:
                    AIPanelView(
                        recipe: $recipe,
                        isBrushRemovalActive: .constant(false),
                        brushRadius: $brushRadius,
                        isComputingAI: isComputingAI,
                        hasSubjectMask: subjectMaskTexture != nil,
                        hasPortraitMask: portraitMaskTexture != nil,
                        onGenerateSubjectMask: runSubjectAI,
                        onGeneratePortraitMask: runPortraitAI,
                        onClearHealStrokes: {
                            pushUndo()
                            recipe.healStrokes.removeAll()
                        }
                    )

                case .erase:
                    objectRemovalQuickPanel

                case .crop:
                    let aspect = (originalPreviewImage?.size.width ?? 4) / max(1, (originalPreviewImage?.size.height ?? 3))
                    CropPanelView(crop: $recipe.crop, imageAspect: aspect)

                case .frame:
                    FramePanelView(frame: $recipe.frame)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .frame(height: inspectorPanelHeight)
        .liquidGlassCard(cornerRadius: 24, fillOpacity: 0.08)
        .padding(.horizontal, 10)
        .animation(LiquidTheme.springFluid, value: selectedTab)
        .animation(LiquidTheme.springFluid, value: recipe.filmSimulationName != nil)
    }

    private var inspectorPanelHeight: CGFloat {
        switch selectedTab {
        case .film:
            return recipe.filmSimulationName != nil ? 228 : 172
        case .erase, .frame:
            return 192
        case .edit, .mask, .crop:
            return 244
        }
    }

    // MARK: - DarkRoom Accordion Edit Panel
    private var editAccordionPanel: some View {
        VStack(spacing: 10) {
            // Section Selector Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(EditAccordionSection.allCases) { sec in
                        let active = expandedSection == sec
                        Button {
                            withAnimation(LiquidTheme.springSnappy) {
                                expandedSection = sec
                            }
                            UISelectionFeedbackGenerator().selectionChanged()
                        } label: {
                            Label(sec.rawValue, systemImage: sec.icon)
                                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                                .foregroundColor(active ? .white : .white.opacity(0.62))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .liquidGlassCapsule(highlighted: active)
                        }
                        .buttonStyle(LiquidPressButtonStyle())
                    }
                }
            }

            switch expandedSection {
            case .light:
                SliderRow(title: "Độ sáng (EV)", value: $recipe.exposure, range: -4...4, format: "%.2f", displayMultiplier: 1, onEditingChanged: trackUndo)
                SliderRow(title: "Tương phản", value: $recipe.contrast, range: -1...1, onEditingChanged: trackUndo)
                SliderRow(title: "Vùng sáng", value: $recipe.highlights, range: -1...1, onEditingChanged: trackUndo)
                SliderRow(title: "Vùng tối", value: $recipe.shadows, range: -1...1, onEditingChanged: trackUndo)
                SliderRow(title: "Điểm trắng", value: $recipe.whites, range: -1...1, onEditingChanged: trackUndo)
                SliderRow(title: "Điểm đen", value: $recipe.blacks, range: -1...1, onEditingChanged: trackUndo)
                if photo.isRAW {
                    Divider().background(Color.white.opacity(0.14))
                    SliderRow(title: "RAW Boost", value: $recipe.raw.boostAmount, range: 0...1, defaultValue: 0.5)
                    SliderRow(title: "RAW Shadow Bias", value: $recipe.raw.shadowBias, range: -1...1, defaultValue: 0)
                }

            case .curve:
                ToneCurveEditor(curve: $recipe.toneCurve)

            case .color:
                SliderRow(title: "Nhiệt độ", value: $recipe.temperature, range: -1...1, trackStyle: .temperature, onEditingChanged: trackUndo)
                SliderRow(title: "Tông màu", value: $recipe.tint, range: -1...1, trackStyle: .tint, onEditingChanged: trackUndo)
                SliderRow(title: "Độ tươi", value: $recipe.vibrance, range: -1...1, trackStyle: .vibrance, onEditingChanged: trackUndo)
                SliderRow(title: "Bão hòa", value: $recipe.saturation, range: -1...1, trackStyle: .saturation, onEditingChanged: trackUndo)

            case .grading:
                ColorWheelView(grading: $recipe.colorGrading)
                Divider().background(Color.white.opacity(0.14))
                HSLPanelView(hsl: $recipe.hsl)

            case .detail:
                SliderRow(title: "Quầng đỏ phim (Halation)", value: $recipe.halation, range: 0...1, trackStyle: .intensity, onEditingChanged: trackUndo)
                SliderRow(title: "Hào quang mềm (Pro-Mist Bloom)", value: $recipe.bloom, range: 0...1, trackStyle: .intensity, onEditingChanged: trackUndo)
                SliderRow(title: "Hạt phim (Grain)", value: $recipe.grain, range: 0...1, onEditingChanged: trackUndo)
                SliderRow(title: "Mờ đen (Fade)", value: $recipe.fade, range: 0...1, onEditingChanged: trackUndo)
                Divider().background(Color.white.opacity(0.14))
                SliderRow(title: "Độ nổi khối (Clarity)", value: $recipe.clarity, range: -1...1, onEditingChanged: trackUndo)
                SliderRow(title: "Độ nét (Sharpen)", value: $recipe.sharpening, range: 0...1, onEditingChanged: trackUndo)
                SliderRow(title: "Khử mù (Dehaze)", value: $recipe.dehaze, range: -1...1, onEditingChanged: trackUndo)
                SliderRow(title: "AI Khử nhiễu", value: $recipe.aiDenoise, range: 0...1, onEditingChanged: trackUndo)
                SliderRow(title: "Tối góc (Vignette)", value: $recipe.vignette, range: -1...1, onEditingChanged: trackUndo)
            }
        }
    }

    private var objectRemovalQuickPanel: some View {
        VStack(spacing: 10) {
            Text("Tô trực tiếp ngón tay lên vật thể cần xóa trên ảnh. GPU Metal sẽ tái tạo vùng nền tự động.")
                .font(.caption)
                .foregroundColor(.white.opacity(0.68))
                .frame(maxWidth: .infinity, alignment: .leading)

            SliderRow(
                title: "Kích thước cọ tẩy",
                value: $brushRadius,
                range: 0.01...0.12,
                defaultValue: 0.035,
                format: "%.0f",
                displayMultiplier: 1000,
                trackStyle: .intensity
            )

            HStack {
                Text("Số nét đã tẩy: \(recipe.healStrokes.count)")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.78))
                Spacer()
                Button("Hoàn tác nét cuối") {
                    if !recipe.healStrokes.isEmpty { recipe.healStrokes.removeLast() }
                }
                .font(.caption.weight(.semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .liquidGlassCapsule()
                .disabled(recipe.healStrokes.isEmpty)

                Button("Xóa hết") {
                    pushUndo()
                    recipe.healStrokes.removeAll()
                }
                .font(.caption.weight(.semibold))
                .foregroundColor(LiquidTheme.crimsonSoft)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .liquidGlassCapsule()
                .disabled(recipe.healStrokes.isEmpty)
            }
        }
    }

    // MARK: - 4. Floating Liquid Glass Bottom Dock
    private var liquidBottomDock: some View {
        HStack(spacing: 2) {
            ForEach(EditorTab.allCases) { tab in
                let active = selectedTab == tab
                Button {
                    withAnimation(LiquidTheme.springSnappy) {
                        selectedTab = tab
                    }
                    UISelectionFeedbackGenerator().selectionChanged()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 16, weight: active ? .semibold : .regular))
                        Text(tab.rawValue)
                            .font(.system(size: 9.5, weight: active ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .foregroundColor(active ? .white : .white.opacity(0.55))
                    .background {
                        if active {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(LiquidTheme.crimson.opacity(0.28))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .stroke(LiquidTheme.crimsonSoft.opacity(0.65), lineWidth: 0.9)
                                )
                                .matchedGeometryEffect(id: "activeEditorTab", in: tabNamespace)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(5)
        .liquidGlassCard(cornerRadius: 22, fillOpacity: 0.10)
        .padding(.horizontal, 10)
    }

    // MARK: - EXIF Sheet
    private var exifSheet: some View {
        NavigationStack {
            List {
                LabeledContent("Tệp", value: photo.originalName)
                LabeledContent("Định dạng", value: photo.isRAW ? "RAW (\(photo.metadata.fileExtension))" : photo.metadata.fileExtension)
                LabeledContent("Kích thước", value: "\(photo.metadata.pixelWidth) × \(photo.metadata.pixelHeight)")
                LabeledContent("Dung lượng", value: ByteCountFormatter.string(fromByteCount: photo.metadata.fileSizeBytes, countStyle: .file))
                LabeledContent("Camera", value: photo.metadata.cameraDisplay)
                if let lens = photo.metadata.lensModel { LabeledContent("Ống kính", value: lens) }
                if let fl = photo.metadata.focalLength { LabeledContent("Tiêu cự", value: fl) }
                if let ap = photo.metadata.aperture { LabeledContent("Khẩu độ", value: ap) }
                if let sh = photo.metadata.shutterSpeed { LabeledContent("Tốc độ màn trập", value: sh) }
                if let iso = photo.metadata.iso { LabeledContent("ISO", value: iso) }
                if let dt = photo.metadata.dateTaken { LabeledContent("Ngày chụp", value: dt) }
            }
            .navigationTitle("Thông số EXIF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { showEXIFSheet = false }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Pipeline & Live Film Thumbnails
    private func loadSourceImage() {
        guard let pipe = pipeline else { return }
        let url = store.photoURL(for: photo)
        let rawCfg = recipe.raw
        let lutsDir = store.lutsDir

        DispatchQueue.global(qos: .userInitiated).async {
            guard let ci = RAWLoader.loadCIImage(from: url, rawSettings: rawCfg, maxDimension: 1600),
                  let tex = pipe.makeTexture(from: ci),
                  let origCG = pipe.makeCGImage(from: tex, crop: CropSettings()) else {
                return
            }
            // Build fast 860px interactive texture (3.5x fewer pixels for 60fps live slider scrubbing)
            let longest = max(ci.extent.width, ci.extent.height)
            let fastCI: CIImage
            if longest > 860 {
                let s = 860.0 / longest
                fastCI = ci.transformed(by: CGAffineTransform(scaleX: s, y: s))
            } else {
                fastCI = ci
            }
            let fastTex = pipe.makeTexture(from: fastCI)
            let origUI = UIImage(cgImage: origCG)
            DispatchQueue.main.async {
                self.sourceCI = ci
                self.sourceTexture = tex
                self.interactiveTexture = fastTex ?? tex
                self.originalPreviewImage = origUI
                self.renderPreview(highRes: true)
            }

            // Generate tiny 150px live preview thumbnails on a dedicated pipeline (zero thread contention)
            if let thumbPipe = ColorPipeline(),
               let smallCI = RAWLoader.loadCIImage(from: url, rawSettings: rawCfg, maxDimension: 150),
               let smallTex = thumbPipe.makeTexture(from: smallCI),
               let smallOrigCG = thumbPipe.makeCGImage(from: smallTex, crop: CropSettings()) {
                let smallOrigUI = UIImage(cgImage: smallOrigCG)
                DispatchQueue.main.async {
                    self.originalThumb = smallOrigUI
                }

                for preset in ColorPreset.builtInPresets {
                    var previewRecipe = EditRecipe()
                    previewRecipe.filmSimulationName = preset.name
                    previewRecipe.filmIntensity = 1.0
                    if let outTex = thumbPipe.render(
                        sourceTexture: smallTex,
                        recipe: previewRecipe,
                        lutsDirectory: lutsDir
                    ), let cg = thumbPipe.makeCGImage(from: outTex, crop: CropSettings()) {
                        let thumbUI = UIImage(cgImage: cg)
                        DispatchQueue.main.async {
                            self.filmThumbnails[preset.name] = thumbUI
                        }
                    }
                }
            }
        }
    }

    private func renderPreview(highRes: Bool = true) {
        guard let pipe = pipeline,
              let srcTex = (highRes ? sourceTexture : (interactiveTexture ?? sourceTexture)) else { return }
        let currentRecipe = recipe
        let isCroppingNow = (selectedTab == .crop)
        let computeHist = highRes && showHistogram
        let sMask = subjectMaskTexture
        let pMask = portraitMaskTexture
        let lutsDir = store.lutsDir
        let meta = photo.metadata

        renderCoalescer.schedule {
            let healMask = currentRecipe.healStrokes.isEmpty
                ? nil
                : AIEngine.rasterizeHealMask(
                    strokes: currentRecipe.healStrokes,
                    width: srcTex.width,
                    height: srcTex.height,
                    pipeline: pipe
                )

            // When in Crop tab, show full uncropped photo (with rotation/flip/straighten)
            // so the user can interactively drag & resize the CropOverlayView box!
            var effectiveCrop = currentRecipe.crop
            if isCroppingNow {
                effectiveCrop.cropX = 0
                effectiveCrop.cropY = 0
                effectiveCrop.cropWidth = 1
                effectiveCrop.cropHeight = 1
            }

            guard let outTex = pipe.render(
                sourceTexture: srcTex,
                recipe: currentRecipe,
                subjectMaskTexture: sMask,
                portraitMaskTexture: pMask,
                inpaintMaskTexture: healMask,
                lutsDirectory: lutsDir
            ),
            let rawCG = pipe.makeCGImage(from: outTex, crop: effectiveCrop) else {
                return
            }
            let finalCG = isCroppingNow
                ? rawCG
                : FrameRenderer.apply(to: rawCG, frame: currentRecipe.frame, metadata: meta)
            let hist = computeHist ? HistogramCalculator.compute(from: rawCG) : nil
            let ui = UIImage(cgImage: finalCG)
            DispatchQueue.main.async {
                self.renderedImage = ui
                if let hist { self.histogram = hist }
            }
        }
    }

    private func runSubjectAI() {
        guard let pipe = pipeline, let ci = sourceCI else { return }
        isComputingAI = true
        Task {
            let mask = await AIEngine.generateSubjectMask(from: ci, pipeline: pipe)
            await MainActor.run {
                self.subjectMaskTexture = mask
                self.isComputingAI = false
                if mask != nil { self.recipe.subjectMask.enabled = true }
                self.renderPreview()
            }
        }
    }

    private func runPortraitAI() {
        guard let pipe = pipeline, let ci = sourceCI else { return }
        isComputingAI = true
        Task {
            let mask = await AIEngine.generatePortraitMask(from: ci, pipeline: pipe)
            await MainActor.run {
                self.portraitMaskTexture = mask
                self.isComputingAI = false
                if mask != nil { self.recipe.portraitRetouch.enabled = true }
                self.renderPreview()
            }
        }
    }

    // MARK: - Auto Tone & Toast Helpers
    private func applyAutoTone() {
        let luma = histogram.luma
        guard !luma.isEmpty else { return }
        pushUndo()

        // Compute weighted mean luminance [0...1]
        var sumW: Float = 0
        var sumV: Float = 0
        for (i, v) in luma.enumerated() {
            let binCenter = Float(i) / Float(max(1, luma.count - 1))
            sumV += binCenter * v
            sumW += v
        }
        let meanLum = sumW > 0 ? (sumV / sumW) : 0.5
        let targetLum: Float = 0.48
        let evDelta = max(-0.85, min(0.85, (targetLum - meanLum) * 2.1))

        withAnimation(LiquidTheme.springSnappy) {
            recipe.exposure = evDelta
            recipe.contrast = 0.12
            recipe.highlights = -0.18
            recipe.shadows = 0.22
            recipe.vibrance = 0.14
            recipe.clarity = 0.08
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        showToast("Đã cân bằng sáng thông minh")
    }

    private func showToast(_ text: String) {
        withAnimation(LiquidTheme.springSnappy) {
            toastMessage = text
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            withAnimation(LiquidTheme.springSnappy) {
                if toastMessage == text { toastMessage = nil }
            }
        }
    }

    // MARK: - Undo / Redo
    private func trackUndo(_ isEditing: Bool) {
        if isEditing { pushUndo() }
    }

    private func pushUndo() {
        if undoStack.last != recipe {
            undoStack.append(recipe)
            if undoStack.count > 30 { undoStack.removeFirst() }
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

    private func resetAllToOriginal() {
        guard recipe != EditRecipe() else { return }
        pushUndo()
        withAnimation(LiquidTheme.springSnappy) {
            recipe.reset()
            activeStrokePoints = []
            isSplitCompare = false
            isHoldingBefore = false
            zoomScale = 1.0
            lastZoomScale = 1.0
            panOffset = .zero
            lastPanOffset = .zero
        }
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        showToast("Đã khôi phục toàn bộ về ảnh gốc")
    }

    private func aspectFitSize(aspect: CGFloat, in container: CGSize) -> CGSize {
        let cAspect = container.width / max(1, container.height)
        if aspect > cAspect {
            return CGSize(width: container.width, height: container.width / max(0.01, aspect))
        } else {
            return CGSize(width: container.height * aspect, height: container.height)
        }
    }
}
