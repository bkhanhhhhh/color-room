import SwiftUI

public enum AIToolTab: String, CaseIterable, Identifiable {
    case masks = "Chủ thể AI"
    case skyGradient = "Dải bầu trời"
    case radial = "Vùng tròn"
    case portrait = "Chân dung"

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
            Picker("Vùng chọn", selection: $selectedTab) {
                ForEach(AIToolTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)

            switch selectedTab {
            case .masks:
                masksSection
            case .skyGradient:
                linearGradientSection
            case .radial:
                radialSpotlightSection
            case .portrait:
                portraitSection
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
                        isComputingAI ? "Đang tách AI..." : (hasSubjectMask ? "Cập nhật Mask AI" : "Tách Chủ Thể AI"),
                        systemImage: "sparkles"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .liquidGlassCapsule(highlighted: true)
                }
                .disabled(isComputingAI)

                Spacer()

                Picker("Vùng", selection: $editBackgroundMask) {
                    Text("Chủ thể").tag(false)
                    Text("Hậu cảnh").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 152)
            }

            if hasSubjectMask {
                let maskBinding = editBackgroundMask ? $recipe.backgroundMask : $recipe.subjectMask
                Toggle("Bật chỉnh vùng \(editBackgroundMask ? "Hậu cảnh" : "Chủ thể")", isOn: maskBinding.enabled)
                    .font(.caption.weight(.medium))
                    .tint(LiquidTheme.crimson)

                if maskBinding.wrappedValue.enabled {
                    SliderRow(title: "Độ sáng (EV)", value: maskBinding.exposure, range: -2...2, format: "%.2f", displayMultiplier: 1)
                    SliderRow(title: "Tương phản", value: maskBinding.contrast, range: -1...1)
                    SliderRow(title: "Nhiệt độ màu", value: maskBinding.temperature, range: -1...1, trackStyle: .temperature)
                    SliderRow(title: "Bão hòa", value: maskBinding.saturation, range: -1...1, trackStyle: .saturation)
                }
            } else {
                Text("Bấm \"Tách Chủ Thể AI\" để dùng Apple Neural Engine tạo mặt nạ chủ thể & hậu cảnh ngay trên máy.")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.60))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var linearGradientSection: some View {
        VStack(spacing: 8) {
            HStack {
                Toggle("Bật Dải bầu trời (Linear Gradient)", isOn: $recipe.linearMask.enabled)
                    .font(.caption.weight(.semibold))
                    .tint(LiquidTheme.crimson)
            }

            if recipe.linearMask.enabled {
                Toggle("Đảo vùng (từ dưới lên)", isOn: $recipe.linearMask.invert)
                    .font(.caption)
                    .tint(LiquidTheme.crimson)
                SliderRow(title: "Độ phủ dải xuống", value: $recipe.linearMask.endY, range: 0.15...0.95, defaultValue: 0.48, format: "%.0f%%", displayMultiplier: 100, trackStyle: .intensity)
                SliderRow(title: "Độ sáng vùng dải (EV)", value: $recipe.linearMask.exposure, range: -2.5...2.5, defaultValue: -0.55, format: "%.2f", displayMultiplier: 1)
                SliderRow(title: "Tương phản", value: $recipe.linearMask.contrast, range: -1...1, defaultValue: 0.12)
                SliderRow(title: "Nhiệt độ màu", value: $recipe.linearMask.temperature, range: -1...1, defaultValue: -0.10, trackStyle: .temperature)
                SliderRow(title: "Bão hòa", value: $recipe.linearMask.saturation, range: -1...1, defaultValue: 0.15, trackStyle: .saturation)
            } else {
                Text("Kéo dải tối bầu trời mượt mà hoặc làm ấm/xanh chân trời như bộ lọc ND Gradient của Lightroom.")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.60))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var radialSpotlightSection: some View {
        VStack(spacing: 8) {
            Toggle("Bật Vùng tròn (Radial Mask)", isOn: $recipe.radialMask.enabled)
                .font(.caption.weight(.semibold))
                .tint(LiquidTheme.crimson)

            if recipe.radialMask.enabled {
                Toggle("Đảo vùng (chỉnh bên ngoài vòng)", isOn: $recipe.radialMask.invert)
                    .font(.caption)
                    .tint(LiquidTheme.crimson)
                SliderRow(title: "Vị trí ngang (X)", value: $recipe.radialMask.centerX, range: 0.05...0.95, defaultValue: 0.5, format: "%.0f%%", displayMultiplier: 100)
                SliderRow(title: "Vị trí dọc (Y)", value: $recipe.radialMask.centerY, range: 0.05...0.95, defaultValue: 0.45, format: "%.0f%%", displayMultiplier: 100)
                SliderRow(title: "Bán kính", value: $recipe.radialMask.radius, range: 0.08...0.85, defaultValue: 0.36, format: "%.0f%%", displayMultiplier: 100, trackStyle: .intensity)
                SliderRow(title: "Độ sáng vùng (EV)", value: $recipe.radialMask.exposure, range: -2.5...2.5, defaultValue: 0.35, format: "%.2f", displayMultiplier: 1)
                SliderRow(title: "Nhiệt độ màu", value: $recipe.radialMask.temperature, range: -1...1, defaultValue: 0.05, trackStyle: .temperature)
            } else {
                Text("Tạo điểm sáng (Spotlight) làm nổi bật chủ thể hoặc tối nhẹ vùng xung quanh theo tọa độ tùy chọn.")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.60))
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
                        isComputingAI ? "Đang nhận diện..." : (hasPortraitMask ? "Quét lại khuôn mặt" : "Nhận diện khuôn mặt AI"),
                        systemImage: "face.smiling"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .liquidGlassCapsule(highlighted: true)
                }
                .disabled(isComputingAI)

                Spacer()
                if hasPortraitMask {
                    Toggle("Bật", isOn: $recipe.portraitRetouch.enabled)
                        .labelsHidden()
                        .tint(LiquidTheme.crimson)
                }
            }

            if hasPortraitMask && recipe.portraitRetouch.enabled {
                SliderRow(title: "Làm mịn da", value: $recipe.portraitRetouch.skinSmooth, range: 0...1, trackStyle: .intensity)
                SliderRow(title: "Sáng khuôn mặt", value: $recipe.portraitRetouch.faceRelight, range: -1...1)
                SliderRow(title: "Sáng mắt", value: $recipe.portraitRetouch.eyeBrighten, range: 0...1, trackStyle: .intensity)
                SliderRow(title: "Trắng răng", value: $recipe.portraitRetouch.teethWhiten, range: 0...1, trackStyle: .intensity)
            } else if !hasPortraitMask {
                Text("Nhận diện vùng da, mắt và răng trên thiết bị bằng Vision Face Landmarks.")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.60))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
