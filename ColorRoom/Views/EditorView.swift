import SwiftUI
import UniformTypeIdentifiers
import UIKit
import Metal
import CoreImage

public enum EditorTool: String, CaseIterable, Identifiable {
    case light = "Ánh sáng"
    case color = "Màu sắc"
    case hsl = "HSL"
    case curve = "Curve"
    case grade = "Color Wheel"
    case detail = "Chi tiết"
    case presets = "Preset/LUT"
    case ai = "AI & Mask"
    case crop = "Cắt/Xoay"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .light: return "sun.max"
        case .color: return "paintpalette"
        case .hsl: return "circle.hexagongrid"
        case .curve: return "waveform.path.ecg"
        case .grade: return "circle.lefthalf.filled"
        case .detail: return "triangle"
        case .presets: return "camera.filters"
        case .ai: return "sparkles"
        case .crop: return "crop.rotate"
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

    @State private var selectedTool: EditorTool = .light
    @State private var showHistogram: Bool = true
    @State private var showBefore: Bool = false
    @State private var showEXIFSheet: Bool = false
    @State private var showExportSheet: Bool = false
    @State private var showSavePresetAlert: Bool = false
    @State private var newPresetName: String = ""
    @State private var showLUTImporter: Bool = false

    // Render state
    @State private var pipeline: ColorPipeline? = ColorPipeline()
    @State private var sourceCI: CIImage? = nil
    @State private var sourceTexture: MTLTexture? = nil
    @State private var originalPreviewImage: UIImage? = nil
    @State private var renderedImage: UIImage? = nil
    @State private var histogram: HistogramData = .empty

    // AI masks
    @State private var subjectMaskTexture: MTLTexture? = nil
    @State private var portraitMaskTexture: MTLTexture? = nil
    @State private var isComputingAI: Bool = false

    // Object Removal Brush
    @State private var isBrushRemovalActive: Bool = false
    @State private var brushRadius: Float = 0.035
    @State private var activeStrokePoints: [NormalizedPoint] = []

    // Zoom & Pan
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0

    public init(photo: PhotoItem) {
        self.photo = photo
        self._recipe = State(initialValue: photo.recipe)
    }

    public var body: some View {
        ZStack {
            Color(red: 0.05, green: 0.05, blue: 0.06).ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                canvasArea
                toolInspectorPanel
                bottomToolRail
            }
        }
        .navigationBarHidden(true)
        .onAppear {
            loadSourceImage()
        }
        .onChange(of: recipe) { newRecipe in
            store.updateRecipe(newRecipe, for: photo.id)
            renderPreview()
        }
        .onChange(of: recipe.raw) { _ in
            loadSourceImage()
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
        .sheet(isPresented: $showEXIFSheet) {
            exifSheet
        }
        .alert("Lưu Preset mới", isPresented: $showSavePresetAlert) {
            TextField("Tên preset (vd: Film Sài Gòn)", text: $newPresetName)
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

    // MARK: - Top Bar
    private var topBar: some View {
        HStack(spacing: 14) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.headline)
                    .foregroundColor(.white)
            }

            if photo.isRAW {
                Text("RAW")
                    .font(.caption2.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.25))
                    .foregroundColor(Color.accentColor)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }

            Spacer()

            Button { performUndo() } label: {
                Image(systemName: "arrow.uturn.backward")
                    .foregroundColor(undoStack.isEmpty ? .gray.opacity(0.4) : .white)
            }
            .disabled(undoStack.isEmpty)

            Button { performRedo() } label: {
                Image(systemName: "arrow.uturn.forward")
                    .foregroundColor(redoStack.isEmpty ? .gray.opacity(0.4) : .white)
            }
            .disabled(redoStack.isEmpty)

            Button { showHistogram.toggle() } label: {
                Image(systemName: "chart.bar.xaxis")
                    .foregroundColor(showHistogram ? Color.accentColor : .white)
            }

            Button { showEXIFSheet = true } label: {
                Image(systemName: "info.circle")
                    .foregroundColor(.white)
            }

            Button {
                pushUndo()
                recipe.reset()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .foregroundColor(.white)
            }

            Button {
                showExportSheet = true
            } label: {
                Text("Xuất")
                    .font(.caption.bold())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.accentColor)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(red: 0.08, green: 0.08, blue: 0.10))
    }

    // MARK: - Main Interactive Canvas
    private var canvasArea: some View {
        GeometryReader { geo in
            ZStack {
                Color.black

                if let displayImg = (showBefore ? originalPreviewImage : renderedImage) ?? originalPreviewImage {
                    let imgAspect = displayImg.size.width / max(1, displayImg.size.height)
                    let fitSize = aspectFitSize(aspect: imgAspect, in: geo.size)

                    ZStack {
                        Image(uiImage: displayImg)
                            .resizable()
                            .scaledToFit()
                            .frame(width: fitSize.width, height: fitSize.height)

                        // Brush stroke live preview when Object Removal is active
                        if isBrushRemovalActive && !activeStrokePoints.isEmpty {
                            Path { path in
                                for (idx, pt) in activeStrokePoints.enumerated() {
                                    let p = CGPoint(x: CGFloat(pt.x) * fitSize.width, y: CGFloat(pt.y) * fitSize.height)
                                    if idx == 0 { path.move(to: p) } else { path.addLine(to: p) }
                                }
                            }
                            .stroke(Color.red.opacity(0.65), style: StrokeStyle(lineWidth: CGFloat(brushRadius) * fitSize.width, lineCap: .round, lineJoin: .round))
                            .frame(width: fitSize.width, height: fitSize.height)
                        }
                    }
                    .scaleEffect(zoomScale)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { val in
                                zoomScale = max(1.0, min(5.0, lastZoomScale * val))
                            }
                            .onEnded { _ in
                                lastZoomScale = zoomScale
                            }
                    )
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { val in
                                guard isBrushRemovalActive else { return }
                                let nx = Float(max(0, min(1, val.location.x / max(1, fitSize.width))))
                                let ny = Float(max(0, min(1, val.location.y / max(1, fitSize.height))))
                                activeStrokePoints.append(NormalizedPoint(x: nx, y: ny))
                            }
                            .onEnded { _ in
                                guard isBrushRemovalActive, !activeStrokePoints.isEmpty else { return }
                                pushUndo()
                                recipe.healStrokes.append(HealStroke(points: activeStrokePoints, radius: brushRadius))
                                activeStrokePoints = []
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            zoomScale = 1.0
                            lastZoomScale = 1.0
                        }
                    }
                } else {
                    ProgressView("Đang giải mã ảnh...")
                        .tint(Color.accentColor)
                }

                // Top-left Histogram & Before/After badge
                VStack {
                    HStack(alignment: .top) {
                        if showHistogram {
                            HistogramView(data: histogram)
                        }
                        Spacer()
                        Button {
                            // Tap toggles Before/After
                            showBefore.toggle()
                        } label: {
                            Text(showBefore ? "TRƯỚC" : "SAU")
                                .font(.caption2.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(showBefore ? Color.accentColor : Color.black.opacity(0.65))
                                .foregroundColor(showBefore ? .black : .white)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 0.5))
                        }
                    }
                    .padding(10)
                    Spacer()
                }
            }
        }
    }

    // MARK: - Tool Inspector Panel
    private var toolInspectorPanel: some View {
        ScrollView {
            VStack(spacing: 8) {
                switch selectedTool {
                case .light:
                    SliderRow(title: "Exposure (EV)", value: $recipe.exposure, range: -4...4, onEditingChanged: trackUndo)
                    SliderRow(title: "Contrast", value: $recipe.contrast, range: -1...1, onEditingChanged: trackUndo)
                    SliderRow(title: "Highlights", value: $recipe.highlights, range: -1...1, onEditingChanged: trackUndo)
                    SliderRow(title: "Shadows", value: $recipe.shadows, range: -1...1, onEditingChanged: trackUndo)
                    SliderRow(title: "Whites", value: $recipe.whites, range: -1...1, onEditingChanged: trackUndo)
                    SliderRow(title: "Blacks", value: $recipe.blacks, range: -1...1, onEditingChanged: trackUndo)
                    if photo.isRAW {
                        Divider().background(Color.white.opacity(0.12))
                        Text("Giải mã RAW (16-bit CIRAWFilter)")
                            .font(.caption2.bold())
                            .foregroundColor(Color.accentColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        SliderRow(title: "RAW Boost", value: $recipe.raw.boostAmount, range: 0...1, defaultValue: 0.5)
                        SliderRow(title: "RAW Shadow Bias", value: $recipe.raw.shadowBias, range: -1...1, defaultValue: 0)
                    }

                case .color:
                    SliderRow(title: "Temperature (Nhiệt độ màu)", value: $recipe.temperature, range: -1...1, onEditingChanged: trackUndo)
                    SliderRow(title: "Tint (Sắc xanh/hồng)", value: $recipe.tint, range: -1...1, onEditingChanged: trackUndo)
                    SliderRow(title: "Vibrance (Sống động)", value: $recipe.vibrance, range: -1...1, onEditingChanged: trackUndo)
                    SliderRow(title: "Saturation (Bão hòa)", value: $recipe.saturation, range: -1...1, onEditingChanged: trackUndo)

                case .hsl:
                    HSLPanelView(hsl: $recipe.hsl)

                case .curve:
                    ToneCurveEditor(curve: $recipe.toneCurve)

                case .grade:
                    ColorWheelView(grading: $recipe.colorGrading)

                case .detail:
                    SliderRow(title: "Clarity (Độ nổi khối)", value: $recipe.clarity, range: -1...1, onEditingChanged: trackUndo)
                    SliderRow(title: "Sharpening (Độ nét)", value: $recipe.sharpening, range: 0...1, onEditingChanged: trackUndo)
                    SliderRow(title: "Dehaze (Khử mù)", value: $recipe.dehaze, range: -1...1, onEditingChanged: trackUndo)
                    SliderRow(title: "Vignette (Tối góc)", value: $recipe.vignette, range: -1...1, onEditingChanged: trackUndo)
                    SliderRow(title: "Film Grain (Hạt phim)", value: $recipe.grain, range: 0...1, onEditingChanged: trackUndo)
                    SliderRow(title: "Fade (Mờ đen)", value: $recipe.fade, range: 0...1, onEditingChanged: trackUndo)

                case .presets:
                    presetsAndLUTPanel

                case .ai:
                    AIPanelView(
                        recipe: $recipe,
                        isBrushRemovalActive: $isBrushRemovalActive,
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

                case .crop:
                    let aspect = (originalPreviewImage?.size.width ?? 4) / max(1, (originalPreviewImage?.size.height ?? 3))
                    CropPanelView(crop: $recipe.crop, imageAspect: aspect)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(height: 220)
        .background(Color(red: 0.08, green: 0.08, blue: 0.10))
    }

    // MARK: - Presets & 3D LUT Panel
    private var presetsAndLUTPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Bộ màu Preset")
                    .font(.caption.bold())
                    .foregroundColor(.white)
                Spacer()
                Button {
                    showSavePresetAlert = true
                } label: {
                    Label("Lưu Preset", systemImage: "plus.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Color.accentColor)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(store.allPresets) { preset in
                        Button {
                            pushUndo()
                            let keepCrop = recipe.crop
                            let keepMasks = (recipe.subjectMask, recipe.backgroundMask, recipe.portraitRetouch, recipe.healStrokes)
                            recipe = preset.recipe
                            recipe.crop = keepCrop
                            recipe.subjectMask = keepMasks.0
                            recipe.backgroundMask = keepMasks.1
                            recipe.portraitRetouch = keepMasks.2
                            recipe.healStrokes = keepMasks.3
                        } label: {
                            VStack(spacing: 4) {
                                Text(preset.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.white)
                                Text(preset.category)
                                    .font(.caption2)
                                    .foregroundColor(.gray)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.09))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.15), lineWidth: 0.5))
                        }
                    }
                }
            }

            Divider().background(Color.white.opacity(0.12))

            HStack {
                Text("3D LUT (.cube)")
                    .font(.caption.bold())
                    .foregroundColor(.white)
                Spacer()
                Button {
                    showLUTImporter = true
                } label: {
                    Label("Nhập .cube", systemImage: "square.and.arrow.down")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Color.accentColor)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        recipe.lutFileName = nil
                    } label: {
                        Text("Không dùng")
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(recipe.lutFileName == nil ? Color.accentColor : Color.white.opacity(0.08))
                            .foregroundColor(recipe.lutFileName == nil ? .black : .white)
                            .clipShape(Capsule())
                    }
                    ForEach(store.availableLUTs, id: \.self) { lut in
                        let active = recipe.lutFileName == lut
                        Button {
                            pushUndo()
                            recipe.lutFileName = lut
                        } label: {
                            Text(lut.replacingOccurrences(of: ".cube", with: ""))
                                .font(.caption)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(active ? Color.accentColor : Color.white.opacity(0.08))
                                .foregroundColor(active ? .black : .white)
                                .clipShape(Capsule())
                        }
                    }
                }
            }

            if recipe.lutFileName != nil {
                SliderRow(title: "Cường độ LUT", value: $recipe.lutIntensity, range: 0...1, defaultValue: 1.0)
            }
        }
    }

    // MARK: - Bottom Tool Rail
    private var bottomToolRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(EditorTool.allCases) { tool in
                    let active = selectedTool == tool
                    Button {
                        selectedTool = tool
                        if tool != .ai { isBrushRemovalActive = false }
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: tool.icon)
                                .font(.system(size: 17))
                            Text(tool.rawValue)
                                .font(.system(size: 10, weight: .medium))
                        }
                        .frame(width: 64, height: 52)
                        .foregroundColor(active ? Color.accentColor : .white.opacity(0.65))
                        .background(active ? Color.accentColor.opacity(0.14) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(Color(red: 0.06, green: 0.06, blue: 0.07))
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

    // MARK: - Pipeline Actions
    private func loadSourceImage() {
        guard let pipe = pipeline else { return }
        let url = store.photoURL(for: photo)
        let rawCfg = recipe.raw
        DispatchQueue.global(qos: .userInitiated).async {
            guard let ci = RAWLoader.loadCIImage(from: url, rawSettings: rawCfg, maxDimension: 1600),
                  let tex = pipe.makeTexture(from: ci),
                  let origCG = pipe.makeCGImage(from: tex, crop: CropSettings()) else {
                return
            }
            let origUI = UIImage(cgImage: origCG)
            DispatchQueue.main.async {
                self.sourceCI = ci
                self.sourceTexture = tex
                self.originalPreviewImage = origUI
                self.renderPreview()
            }
        }
    }

    private func renderPreview() {
        guard let pipe = pipeline, let srcTex = sourceTexture else { return }
        let currentRecipe = recipe
        let sMask = subjectMaskTexture
        let pMask = portraitMaskTexture
        let lutsDir = store.lutsDir

        DispatchQueue.global(qos: .userInteractive).async {
            let healMask = AIEngine.rasterizeHealMask(
                strokes: currentRecipe.healStrokes,
                width: srcTex.width,
                height: srcTex.height,
                pipeline: pipe
            )
            guard let outTex = pipe.render(
                sourceTexture: srcTex,
                recipe: currentRecipe,
                subjectMaskTexture: sMask,
                portraitMaskTexture: pMask,
                inpaintMaskTexture: healMask,
                lutsDirectory: lutsDir
            ),
            let cg = pipe.makeCGImage(from: outTex, crop: currentRecipe.crop) else {
                return
            }
            let hist = HistogramCalculator.compute(from: cg)
            let ui = UIImage(cgImage: cg)
            DispatchQueue.main.async {
                self.renderedImage = ui
                self.histogram = hist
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
                if mask != nil {
                    self.recipe.subjectMask.enabled = true
                }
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
                if mask != nil {
                    self.recipe.portraitRetouch.enabled = true
                }
                self.renderPreview()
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
        recipe = prev
    }

    private func performRedo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(recipe)
        recipe = next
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
