import SwiftUI
import PhotosUI
import Photos
import UniformTypeIdentifiers
import UIKit

public struct LibraryView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var selectedPhoto: PhotoItem? = nil
    @State private var floatPhase = false

    // Batch mode state
    @State private var isSelecting = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var showBatchFilmSheet = false
    @State private var isBatchExporting = false
    @State private var batchProgressText: String? = nil

    private let columns = [
        GridItem(.adaptive(minimum: 112), spacing: 8)
    ]

    public var body: some View {
        NavigationStack {
            ZStack {
                DarkroomAmbientMotionView(intensity: store.photos.isEmpty ? 1.15 : 0.65)

                if store.photos.isEmpty {
                    emptyState
                } else {
                    ZStack(alignment: .bottom) {
                        ScrollView {
                            LazyVGrid(columns: columns, spacing: 8) {
                                ForEach(store.photos) { item in
                                    photoCell(item)
                                        .onTapGesture {
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                            if isSelecting {
                                                toggleSelection(item.id)
                                            } else {
                                                selectedPhoto = item
                                            }
                                        }
                                        .contextMenu {
                                            Button {
                                                withAnimation(LiquidTheme.springSnappy) {
                                                    isSelecting = true
                                                    selectedIDs.insert(item.id)
                                                }
                                            } label: {
                                                Label("Chọn nhiều ảnh (Batch)", systemImage: "checkmark.circle")
                                            }
                                            Button(role: .destructive) {
                                                withAnimation(LiquidTheme.springSnappy) {
                                                    store.deletePhoto(item)
                                                }
                                            } label: {
                                                Label("Xóa ảnh", systemImage: "trash")
                                            }
                                        }
                                }
                            }
                            .padding(12)
                            .padding(.bottom, isSelecting ? 84 : 12)
                        }

                        if isSelecting {
                            batchActionBar
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }

                        if let progress = batchProgressText {
                            HStack(spacing: 10) {
                                if isBatchExporting {
                                    ProgressView().tint(.white)
                                }
                                Text(progress)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundColor(.white)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .liquidGlassCapsule(highlighted: true)
                            .padding(.bottom, isSelecting ? 82 : 16)
                            .transition(.opacity)
                        }
                    }
                }
            }
            .navigationTitle(isSelecting ? "Đã chọn \(selectedIDs.count)" : "ColorRoom")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    if !store.photos.isEmpty {
                        Button {
                            withAnimation(LiquidTheme.springSnappy) {
                                if isSelecting {
                                    isSelecting = false
                                    selectedIDs.removeAll()
                                } else {
                                    isSelecting = true
                                }
                            }
                        } label: {
                            Text(isSelecting ? "Xong" : "Chọn")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .liquidGlassCapsule(highlighted: isSelecting)
                        }
                    }
                }

                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    if isSelecting {
                        Button {
                            withAnimation(LiquidTheme.springSnappy) {
                                if selectedIDs.count == store.photos.count {
                                    selectedIDs.removeAll()
                                } else {
                                    selectedIDs = Set(store.photos.map(\.id))
                                }
                            }
                        } label: {
                            Text(selectedIDs.count == store.photos.count ? "Bỏ chọn" : "Chọn hết")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .liquidGlassCapsule()
                        }
                    } else {
                        PhotosPicker(
                            selection: $pickerItems,
                            maxSelectionCount: 40,
                            matching: .images
                        ) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 34, height: 34)
                                .liquidGlassCapsule()
                        }

                        Button {
                            showFileImporter = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 34, height: 34)
                                .liquidGlassCapsule(highlighted: true)
                        }
                    }
                }
            }
            .onChange(of: pickerItems) { newItems in
                Task {
                    for item in newItems {
                        if let data = try? await item.loadTransferable(type: Data.self) {
                            let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                            let name = "IMG_\(Int(Date().timeIntervalSince1970))_\(Int.random(in: 100...999)).\(ext)"
                            store.importPhotoData(data, originalName: name)
                        }
                    }
                    pickerItems = []
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [
                    .image,
                    .rawImage,
                    UTType(filenameExtension: "dng") ?? .rawImage,
                    UTType(filenameExtension: "cr3") ?? .rawImage,
                    UTType(filenameExtension: "arw") ?? .rawImage,
                    UTType(filenameExtension: "nef") ?? .rawImage
                ],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result {
                    for url in urls {
                        store.importPhotoURL(url)
                    }
                }
            }
            .fullScreenCover(item: $selectedPhoto) { photo in
                EditorView(photo: photo)
                    .environmentObject(store)
            }
            .sheet(isPresented: $showBatchFilmSheet) {
                batchApplySheet
            }
        }
    }

    // MARK: - Batch Action Bar
    private var batchActionBar: some View {
        HStack(spacing: 10) {
            Button {
                showBatchFilmSheet = true
            } label: {
                Label("Áp màu phim", systemImage: "camera.filters")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .liquidGlassCapsule()
            }
            .disabled(selectedIDs.isEmpty || isBatchExporting)

            Button {
                runBatchExport()
            } label: {
                Label("Xuất (\(selectedIDs.count))", systemImage: "square.and.arrow.up")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .liquidGlassCapsule(highlighted: true)
            }
            .disabled(selectedIDs.isEmpty || isBatchExporting)

            Button {
                let targets = store.photos.filter { selectedIDs.contains($0.id) }
                withAnimation(LiquidTheme.springSnappy) {
                    for t in targets { store.deletePhoto(t) }
                    selectedIDs.removeAll()
                    isSelecting = false
                }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(LiquidTheme.crimsonSoft)
                    .frame(width: 38, height: 38)
                    .liquidGlassCapsule()
            }
            .disabled(selectedIDs.isEmpty || isBatchExporting)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlassCard(cornerRadius: 24, fillOpacity: 0.12)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    // MARK: - Batch Apply Film / Recipe Sheet
    private var batchApplySheet: some View {
        NavigationStack {
            List {
                if let copied = store.copiedRecipe {
                    Section("Công thức đã sao chép") {
                        Button {
                            applyBatchRecipe(copied)
                            showBatchFilmSheet = false
                        } label: {
                            Label("Dán công thức màu cho \(selectedIDs.count) ảnh", systemImage: "doc.on.clipboard")
                                .foregroundColor(LiquidTheme.crimsonSoft)
                        }
                    }
                }

                ForEach(FilmBrand.allCases.filter { $0 != .mine }) { brand in
                    Section(brand.rawValue) {
                        ForEach(ColorPreset.presets(for: brand, custom: [])) { preset in
                            Button {
                                applyBatchFilm(preset.name)
                                showBatchFilmSheet = false
                            } label: {
                                HStack {
                                    Text(preset.name).foregroundColor(.white)
                                    Spacer()
                                    Image(systemName: "sparkles").foregroundColor(LiquidTheme.crimsonSoft).font(.caption)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Áp màu cho \(selectedIDs.count) ảnh")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { showBatchFilmSheet = false }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func toggleSelection(_ id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    private func applyBatchFilm(_ filmName: String) {
        for id in selectedIDs {
            if let item = store.photos.first(where: { $0.id == id }) {
                var r = item.recipe
                r.filmSimulationName = filmName
                r.filmIntensity = 1.0
                store.updateRecipe(r, for: id)
            }
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        showBatchToast("Đã áp \(filmName) cho \(selectedIDs.count) ảnh!")
    }

    private func applyBatchRecipe(_ copied: EditRecipe) {
        for id in selectedIDs {
            if let item = store.photos.first(where: { $0.id == id }) {
                var r = copied
                r.crop = item.recipe.crop
                store.updateRecipe(r, for: id)
            }
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        showBatchToast("Đã dán công thức cho \(selectedIDs.count) ảnh!")
    }

    private func runBatchExport() {
        let targets = store.photos.filter { selectedIDs.contains($0.id) }
        guard !targets.isEmpty else { return }
        isBatchExporting = true
        batchProgressText = "Đang chuẩn bị xuất \(targets.count) ảnh..."

        let lutsDir = store.lutsDir
        let urlMap: [(PhotoItem, URL)] = targets.map { ($0, store.photoURL(for: $0)) }

        Task.detached(priority: .userInitiated) {
            let auth = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard auth == .authorized || auth == .limited else {
                await MainActor.run {
                    isBatchExporting = false
                    showBatchToast("Chưa cấp quyền lưu vào Photos")
                }
                return
            }

            guard let pipe = ColorPipeline() else {
                await MainActor.run {
                    isBatchExporting = false
                    showBatchToast("Lỗi khởi tạo GPU Metal")
                }
                return
            }

            var exportedCount = 0
            for (index, pair) in urlMap.enumerated() {
                let (item, url) = pair
                await MainActor.run {
                    batchProgressText = "Đang xuất \(index + 1)/\(urlMap.count) ảnh..."
                }

                guard let fullCI = RAWLoader.loadCIImage(from: url, rawSettings: item.recipe.raw, maxDimension: nil),
                      let srcTex = pipe.makeTexture(from: fullCI) else {
                    continue
                }
                let healTex = item.recipe.healStrokes.isEmpty
                    ? nil
                    : AIEngine.rasterizeHealMask(
                        strokes: item.recipe.healStrokes,
                        width: srcTex.width,
                        height: srcTex.height,
                        pipeline: pipe
                    )
                guard let outTex = pipe.render(
                    sourceTexture: srcTex,
                    recipe: item.recipe,
                    inpaintMaskTexture: healTex,
                    lutsDirectory: lutsDir
                ),
                let rawCG = pipe.makeCGImage(from: outTex, crop: item.recipe.crop) else {
                    continue
                }
                let finalCG = FrameRenderer.apply(to: rawCG, frame: item.recipe.frame, metadata: item.metadata)
                if let outData = RAWLoader.exportImage(
                    cgImage: finalCG,
                    originalURL: url,
                    format: .jpeg,
                    quality: 0.94,
                    preserveEXIF: true
                ) {
                    try? await PHPhotoLibrary.shared().performChanges {
                        let req = PHAssetCreationRequest.forAsset()
                        req.addResource(with: .photo, data: outData, options: nil)
                    }
                    exportedCount += 1
                }
            }

            await MainActor.run {
                isBatchExporting = false
                selectedIDs.removeAll()
                isSelecting = false
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                showBatchToast("Đã xuất xong \(exportedCount)/\(urlMap.count) ảnh vào Photos!")
            }
        }
    }

    private func showBatchToast(_ text: String) {
        withAnimation(LiquidTheme.springSnappy) {
            batchProgressText = text
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            withAnimation(LiquidTheme.springSnappy) {
                if !isBatchExporting && batchProgressText == text {
                    batchProgressText = nil
                }
            }
        }
    }

    private func photoCell(_ item: PhotoItem) -> some View {
        let isPicked = selectedIDs.contains(item.id)
        return ZStack(alignment: .topLeading) {
            if let thumb = store.thumbnails[item.id] {
                Image(uiImage: thumb)
                    .resizable()
                    .scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 122, maxHeight: 122)
                    .clipped()
            } else {
                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 122)
                    .overlay(ProgressView().tint(.gray))
            }

            HStack(spacing: 4) {
                if item.isRAW {
                    Text("RAW")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.ultraThinMaterial)
                        .foregroundColor(LiquidTheme.crimsonSoft)
                        .clipShape(Capsule())
                }
                if let film = item.recipe.filmSimulationName {
                    Text(film)
                        .font(.system(size: 8.5, weight: .semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.ultraThinMaterial)
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                }
                Spacer()
                if isSelecting {
                    Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(isPicked ? LiquidTheme.crimson : .white.opacity(0.85))
                        .shadow(color: .black.opacity(0.6), radius: 4)
                }
            }
            .padding(6)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(
                    isPicked ? LiquidTheme.crimson : Color.white.opacity(0.16),
                    lineWidth: isPicked ? 2.4 : 0.7
                )
        )
        .scaleEffect(isPicked ? 0.96 : 1.0)
        .shadow(color: Color.black.opacity(0.42), radius: 8, x: 0, y: 4)
        .animation(LiquidTheme.springSnappy, value: isPicked)
    }

    private var emptyState: some View {
        VStack(spacing: 22) {
            ZStack {
                Circle()
                    .fill(LiquidTheme.crimson.opacity(0.32))
                    .frame(width: 136, height: 136)
                    .blur(radius: 26)
                    .scaleEffect(floatPhase ? 1.08 : 0.94)

                Image("BrandLogo")
                    .resizable()
                    .scaledToFill()
                    .frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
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
                    .shadow(color: Color.black.opacity(0.65), radius: 18, x: 0, y: 8)
                    .offset(y: floatPhase ? -4 : 4)
            }
            .onAppear {
                withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true)) {
                    floatPhase = true
                }
            }

            VStack(spacing: 6) {
                Text("ColorRoom")
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .tracking(0.8)
                    .foregroundColor(.white)

                Text("Phòng tối phim 35mm & RAW.")
                    .font(.system(size: 14, weight: .regular))
                    .tracking(0.3)
                    .foregroundColor(.white.opacity(0.62))
            }

            HStack(spacing: 12) {
                PhotosPicker(
                    selection: $pickerItems,
                    maxSelectionCount: 40,
                    matching: .images
                ) {
                    Label("Chọn từ Photos", systemImage: "photo.on.rectangle")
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
                    Label("Mở ảnh RAW", systemImage: "folder")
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
        .padding(.horizontal, 28)
    }
}
