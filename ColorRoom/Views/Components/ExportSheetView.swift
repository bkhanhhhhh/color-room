import SwiftUI
import Photos
import Metal

public struct ExportSheetView: View {
    public let photo: PhotoItem
    public let originalURL: URL
    public let recipe: EditRecipe
    public let pipeline: ColorPipeline
    public let lutsDir: URL
    public let subjectMask: MTLTexture?
    public let portraitMask: MTLTexture?

    @Environment(\.dismiss) private var dismiss
    @State private var format: ExportFormat = .jpeg
    @State private var quality: Double = 0.92
    @State private var preserveEXIF: Bool = true
    @State private var isExporting: Bool = false
    @State private var statusMessage: String? = nil
    @State private var shareData: URL? = nil

    public var body: some View {
        NavigationStack {
            Form {
                Section("Định dạng xuất ảnh") {
                    Picker("Định dạng", selection: $format) {
                        ForEach(ExportFormat.allCases) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)

                    if format == .jpeg || format == .heic {
                        VStack(alignment: .leading) {
                            HStack {
                                Text("Chất lượng")
                                Spacer()
                                Text("\(Int(quality * 100))%").monospacedDigit().foregroundColor(.secondary)
                            }
                            Slider(value: $quality, in: 0.5...1.0)
                                .tint(Color.accentColor)
                        }
                    }

                    Toggle("Giữ nguyên thông số EXIF / GPS / Camera", isOn: $preserveEXIF)
                        .tint(Color.accentColor)
                }

                Section("Thông tin tệp gốc") {
                    LabeledContent("Tên tệp", value: photo.originalName)
                    LabeledContent("Camera", value: photo.metadata.cameraDisplay)
                    LabeledContent("Thông số", value: photo.metadata.summaryLine)
                    if photo.isRAW {
                        LabeledContent("Loại", value: "RAW (\(photo.metadata.fileExtension)) — xử lý 16-bit")
                    }
                }

                if let msg = statusMessage {
                    Section {
                        Text(msg)
                            .foregroundColor(.green)
                            .font(.subheadline)
                    }
                }

                Section {
                    Button {
                        exportFullRes(saveToPhotos: true)
                    } label: {
                        HStack {
                            Spacer()
                            if isExporting {
                                ProgressView().padding(.trailing, 8)
                            }
                            Text(isExporting ? "Đang xuất ảnh Full-Res..." : "Lưu vào Thư viện ảnh (Photos)")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(isExporting)

                    if let url = shareData {
                        ShareLink(item: url) {
                            HStack {
                                Spacer()
                                Label("Chia sẻ tệp đã xuất", systemImage: "square.and.arrow.up")
                                Spacer()
                            }
                        }
                    }
                }
            }
            .navigationTitle("Xuất ảnh")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func exportFullRes(saveToPhotos: Bool) {
        isExporting = true
        statusMessage = nil

        let srcURL = originalURL
        let currentRecipe = recipe
        let pipe = pipeline
        let lutsDirectory = lutsDir
        let sMask = subjectMask
        let pMask = portraitMask
        let origName = photo.originalName
        let photoMeta = photo.metadata
        let selectedFormat = format
        let selectedQuality = quality
        let keepEXIF = preserveEXIF

        Task.detached(priority: .userInitiated) {
            guard let fullCI = RAWLoader.loadCIImage(from: srcURL, rawSettings: currentRecipe.raw, maxDimension: nil),
                  let srcTex = pipe.makeTexture(from: fullCI) else {
                await MainActor.run {
                    isExporting = false
                    statusMessage = "Không thể đọc ảnh gốc."
                }
                return
            }

            let healTex = AIEngine.rasterizeHealMask(
                strokes: currentRecipe.healStrokes,
                width: srcTex.width,
                height: srcTex.height,
                pipeline: pipe
            )

            guard let renderedTex = pipe.render(
                sourceTexture: srcTex,
                recipe: currentRecipe,
                subjectMaskTexture: sMask,
                portraitMaskTexture: pMask,
                inpaintMaskTexture: healTex,
                lutsDirectory: lutsDirectory
            ),
            let rawCG = pipe.makeCGImage(from: renderedTex, crop: currentRecipe.crop) else {
                await MainActor.run {
                    isExporting = false
                    statusMessage = "Lỗi render ảnh xuất."
                }
                return
            }

            let cgImage = FrameRenderer.apply(to: rawCG, frame: currentRecipe.frame, metadata: photoMeta)
            guard let outData = RAWLoader.exportImage(
                cgImage: cgImage,
                originalURL: srcURL,
                format: selectedFormat,
                quality: selectedQuality,
                preserveEXIF: keepEXIF
            ) else {
                await MainActor.run {
                    isExporting = false
                    statusMessage = "Lỗi mã hóa tệp ảnh xuất."
                }
                return
            }

            let baseName = (origName as NSString).deletingPathExtension
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(baseName)_ColorRoom.\(selectedFormat.fileExtension)")
            try? outData.write(to: tempURL, options: .atomic)

            if saveToPhotos {
                let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                if status == .authorized || status == .limited {
                    try? await PHPhotoLibrary.shared().performChanges {
                        let req = PHAssetCreationRequest.forAsset()
                        req.addResource(with: .photo, data: outData, options: nil)
                    }
                }
            }

            await MainActor.run {
                isExporting = false
                shareData = tempURL
                statusMessage = "Đã xuất thành công (\(outData.count / 1024) KB) và lưu vào Photos!"
            }
        }
    }
}
