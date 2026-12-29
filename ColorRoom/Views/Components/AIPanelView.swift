import SwiftUI

public enum AIToolTab: String, CaseIterable, Identifiable {
    case masks = "Tách chủ thể"
    case portrait = "Chân dung AI"
    case denoise = "Khử nhiễu"
    case remove = "Xóa vật thể"

    public var id: String { rawValue }
}

public struct AIPanelView: View {
    @Binding public var recipe: EditRecipe
    @Binding public var isBrushRemovalActive: Bool
    @Binding public var brushRadius: Float
    public let isComputingAI: Bool
    public let hasSubjectMask: Bool
    public let hasPortraitMask: Bool
    public let onGenerateSubjectMask: () -> Void
    public let onGeneratePortraitMask: () -> Void
    public let onClearHealStrokes: () -> Void

    @State private var selectedTab: AIToolTab = .masks
    @State private var editBackgroundMask = false

    public var body: some View {
        VStack(spacing: 10) {
            Picker("AI Tool", selection: $selectedTab) {
                ForEach(AIToolTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: selectedTab) { newVal in
                isBrushRemovalActive = (newVal == .remove)
            }

            switch selectedTab {
            case .masks:
                masksSection
            case .portrait:
                portraitSection
            case .denoise:
                denoiseSection
            case .remove:
                objectRemovalSection
            }
        }
    }

    private var masksSection: some View {
        VStack(spacing: 8) {
            HStack {
                Button {
                    onGenerateSubjectMask()
                } label: {
                    Label(
                        isComputingAI ? "Đang phân tích Neural Engine..." : (hasSubjectMask ? "Cập nhật Mask AI" : "Tách Chủ Thể AI"),
                        systemImage: "sparkles"
                    )
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.accentColor)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
                }
                .disabled(isComputingAI)

                Spacer()

                Picker("Vùng", selection: $editBackgroundMask) {
                    Text("Chủ thể").tag(false)
                    Text("Hậu cảnh").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 160)
            }

            if hasSubjectMask {
                let maskBinding = editBackgroundMask ? $recipe.backgroundMask : $recipe.subjectMask
                Toggle("Bật chỉnh vùng \(editBackgroundMask ? "Hậu cảnh" : "Chủ thể")", isOn: maskBinding.enabled)
                    .font(.caption.weight(.medium))
                    .tint(Color.accentColor)

                if maskBinding.wrappedValue.enabled {
                    SliderRow(title: "Exposure", value: maskBinding.exposure, range: -2...2)
                    SliderRow(title: "Contrast", value: maskBinding.contrast, range: -1...1)
                    SliderRow(title: "Temperature", value: maskBinding.temperature, range: -1...1)
                    SliderRow(title: "Saturation", value: maskBinding.saturation, range: -1...1)
                }
            } else {
                Text("Bấm \"Tách Chủ Thể AI\" để dùng Apple Neural Engine tạo mặt nạ chủ thể & hậu cảnh ngay trên máy.")
                    .font(.caption)
                    .foregroundColor(.gray)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var portraitSection: some View {
        VStack(spacing: 8) {
            HStack {
                Button {
                    onGeneratePortraitMask()
                } label: {
                    Label(
                        isComputingAI ? "Đang nhận diện khuôn mặt..." : (hasPortraitMask ? "Quét lại khuôn mặt" : "Nhận diện khuôn mặt AI"),
                        systemImage: "face.smiling"
                    )
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.accentColor)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
                }
                .disabled(isComputingAI)

                Spacer()
                if hasPortraitMask {
                    Toggle("Bật", isOn: $recipe.portraitRetouch.enabled)
                        .labelsHidden()
                        .tint(Color.accentColor)
                }
            }

            if hasPortraitMask && recipe.portraitRetouch.enabled {
                SliderRow(title: "Làm mịn da", value: $recipe.portraitRetouch.skinSmooth, range: 0...1)
                SliderRow(title: "Sáng khuôn mặt", value: $recipe.portraitRetouch.faceRelight, range: -1...1)
                SliderRow(title: "Sáng mắt", value: $recipe.portraitRetouch.eyeBrighten, range: 0...1)
                SliderRow(title: "Trắng răng", value: $recipe.portraitRetouch.teethWhiten, range: 0...1)
            } else if !hasPortraitMask {
                Text("Nhận diện vùng da, mắt và răng trên thiết bị bằng Vision Face Landmarks.")
                    .font(.caption)
                    .foregroundColor(.gray)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var denoiseSection: some View {
        VStack(spacing: 8) {
            SliderRow(title: "AI Khử nhiễu (Edge-Preserving)", value: $recipe.aiDenoise, range: 0...1)
            SliderRow(title: "RAW Luminance Denoise", value: $recipe.raw.luminanceNoise, range: 0...1)
            SliderRow(title: "RAW Color Denoise", value: $recipe.raw.colorNoise, range: 0...1)
        }
    }

    private var objectRemovalSection: some View {
        VStack(spacing: 8) {
            Text("Tô trực tiếp lên vật thể cần xóa trên ảnh. GPU Metal sẽ tự động tái tạo vùng nền.")
                .font(.caption)
                .foregroundColor(.gray)
                .frame(maxWidth: .infinity, alignment: .leading)

            SliderRow(title: "Kích thước cọ xóa", value: $brushRadius, range: 0.01...0.12, defaultValue: 0.035)

            HStack {
                Text("Số nét xóa: \(recipe.healStrokes.count)")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.75))
                Spacer()
                Button("Hoàn tác nét cuối") {
                    if !recipe.healStrokes.isEmpty {
                        recipe.healStrokes.removeLast()
                    }
                }
                .font(.caption.weight(.medium))
                .disabled(recipe.healStrokes.isEmpty)

                Button("Xóa hết") {
                    onClearHealStrokes()
                }
                .font(.caption.weight(.semibold))
                .foregroundColor(.red)
                .disabled(recipe.healStrokes.isEmpty)
            }
        }
    }
}
