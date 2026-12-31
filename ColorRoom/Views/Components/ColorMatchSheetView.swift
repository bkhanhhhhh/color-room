import SwiftUI
import CoreImage
import PhotosUI
import UIKit

/// On-device AI Color Match Sheet: pick any gorgeous reference photo and clone its exact color style
/// onto the user's photo as a fully editable EditRecipe (with live intensity & Save Preset).
public struct ColorMatchSheetView: View {
    public let sourceImage: UIImage
    public let pipeline: ColorPipeline?
    public let lutsDir: URL
    public let onApply: (EditRecipe, String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var pickerItem: PhotosPickerItem? = nil
    @State private var referenceImage: UIImage? = nil
    @State private var matchedBaseRecipe: EditRecipe? = nil
    @State private var intensity: Float = 0.85
    @State private var previewImage: UIImage? = nil
    @State private var isAnalyzing: Bool = false
    @State private var saveAsPreset: Bool = false
    @State private var presetName: String = ""

    public var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let contentW = max(240, geo.size.width - 32)
                let cardW = max(100, (contentW - 10) / 2)

                ZStack {
                    LiquidTheme.oledBlack.ignoresSafeArea()

                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 16) {
                            // Side-by-side Source Preview & Reference Photo (strictly bounded width)
                            HStack(spacing: 10) {
                                VStack(spacing: 6) {
                                    Image(uiImage: previewImage ?? sourceImage)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: cardW, height: 220)
                                        .clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                .stroke(LiquidTheme.crimsonSoft.opacity(0.65), lineWidth: 1.0)
                                        )
                                    Text("Ảnh của bạn (Kết quả)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.white.opacity(0.85))
                                        .lineLimit(1)
                                }
                                .frame(width: cardW)

                                VStack(spacing: 6) {
                                    PhotosPicker(selection: $pickerItem, matching: .images) {
                                        ZStack {
                                            if let ref = referenceImage {
                                                Image(uiImage: ref)
                                                    .resizable()
                                                    .scaledToFill()
                                                    .frame(width: cardW, height: 220)
                                                    .clipped()
                                            } else {
                                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                    .fill(Color.white.opacity(0.06))
                                                    .frame(width: cardW, height: 220)
                                                    .overlay(
                                                        VStack(spacing: 10) {
                                                            Image(systemName: "photo.badge.plus")
                                                                .font(.system(size: 30))
                                                                .foregroundColor(LiquidTheme.crimsonSoft)
                                                            Text("Chọn ảnh mẫu\nđể học màu")
                                                                .font(.caption.weight(.medium))
                                                                .foregroundColor(.white.opacity(0.75))
                                                                .multilineTextAlignment(.center)
                                                        }
                                                    )
                                            }
                                        }
                                        .frame(width: cardW, height: 220)
                                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                .stroke(Color.white.opacity(0.22), lineWidth: 0.9)
                                        )
                                    }
                                    Text(referenceImage == nil ? "Ảnh mẫu (Chạm chọn)" : "Ảnh mẫu (Chạm đổi)")
                                        .font(.caption)
                                        .foregroundColor(.white.opacity(0.6))
                                        .lineLimit(1)
                                }
                                .frame(width: cardW)
                            }

                            if isAnalyzing {
                                HStack(spacing: 10) {
                                    ProgressView().tint(LiquidTheme.crimsonSoft)
                                    Text("AI đang phân tích DNA màu sắc...")
                                        .font(.caption.weight(.medium))
                                        .foregroundColor(.white.opacity(0.82))
                                }
                                .padding(.vertical, 10)
                            }

                            if matchedBaseRecipe != nil {
                                VStack(spacing: 12) {
                                    SliderRow(
                                        title: "Cường độ khớp màu",
                                        value: $intensity,
                                        range: 0...1,
                                        defaultValue: 0.85,
                                        format: "%.0f%%",
                                        displayMultiplier: 100,
                                        trackStyle: .intensity
                                    )

                                    Toggle(isOn: $saveAsPreset) {
                                        Text("Lưu thành Preset riêng (Ảnh & Video)")
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundColor(.white.opacity(0.9))
                                    }
                                    .tint(LiquidTheme.crimson)

                                    if saveAsPreset {
                                        TextField("Tên Preset (vd: Seoul Pastel)", text: $presetName)
                                            .textFieldStyle(.roundedBorder)
                                    }
                                }
                                .padding(14)
                                .liquidGlassCard(cornerRadius: 20, fillOpacity: 0.08)

                                Button {
                                    guard let base = matchedBaseRecipe else { return }
                                    let blended = ColorPreset.blend(base: EditRecipe(), film: base, intensity: intensity)
                                    let trimmedName = presetName.trimmingCharacters(in: .whitespacesAndNewlines)
                                    let finalName = (saveAsPreset && !trimmedName.isEmpty) ? trimmedName : nil
                                    onApply(blended, finalName)
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                    dismiss()
                                } label: {
                                    Label("Áp dụng màu này", systemImage: "sparkles")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 13)
                                        .liquidGlassCapsule(highlighted: true)
                                }
                                .buttonStyle(LiquidPressButtonStyle())
                            } else {
                                PhotosPicker(selection: $pickerItem, matching: .images) {
                                    Label("Chọn ảnh mẫu từ Photos", systemImage: "wand.and.stars")
                                        .font(.system(size: 14.5, weight: .semibold))
                                        .foregroundColor(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 13)
                                        .liquidGlassCapsule(highlighted: true)
                                }
                                .buttonStyle(LiquidPressButtonStyle())
                            }
                        }
                        .frame(width: contentW)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 16)
                    }
                }
            }
            .navigationTitle("AI Color Match")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
            .onChange(of: pickerItem) { newItem in
                guard let newItem else { return }
                isAnalyzing = true
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let refUI = UIImage(data: data),
                       let refCG = refUI.cgImage,
                       let srcCG = sourceImage.cgImage {
                        let computed = await Task.detached(priority: .userInitiated) {
                            ColorMatchEngine.match(source: srcCG, reference: refCG)
                        }.value
                        await MainActor.run {
                            referenceImage = refUI
                            matchedBaseRecipe = computed
                            isAnalyzing = false
                            renderLiveMatch()
                        }
                    } else {
                        await MainActor.run {
                            isAnalyzing = false
                        }
                    }
                    await MainActor.run { pickerItem = nil }
                }
            }
            .onChange(of: intensity) { _ in
                renderLiveMatch()
            }
        }
        .preferredColorScheme(.dark)
    }

    private func renderLiveMatch() {
        guard let base = matchedBaseRecipe,
              let pipe = pipeline,
              let srcCG = sourceImage.cgImage else { return }
        let blended = ColorPreset.blend(base: EditRecipe(), film: base, intensity: intensity)
        let luts = lutsDir
        DispatchQueue.global(qos: .userInteractive).async {
            let ci = CIImage(cgImage: srcCG)
            guard let srcTex = pipe.makeTexture(from: ci),
                  let outTex = pipe.render(sourceTexture: srcTex, recipe: blended, lutsDirectory: luts),
                  let outCG = pipe.makeCGImage(from: outTex, crop: CropSettings()) else {
                return
            }
            let ui = UIImage(cgImage: outCG)
            DispatchQueue.main.async {
                previewImage = ui
            }
        }
    }
}
