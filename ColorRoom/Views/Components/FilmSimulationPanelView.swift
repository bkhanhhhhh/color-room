import SwiftUI
import UIKit

public struct FilmSimulationPanelView: View {
    @Binding public var recipe: EditRecipe
    public let customPresets: [ColorPreset]
    public let availableLUTs: [String]
    public let filmThumbnails: [String: UIImage]
    public let originalThumb: UIImage?
    public let onSaveCustomPreset: () -> Void
    public let onImportLUT: () -> Void
    public let onSelectCustomPreset: (ColorPreset) -> Void

    @State private var selectedBrand: FilmBrand = .artistic
    @Namespace private var brandNS

    public var body: some View {
        VStack(spacing: 10) {
            // Brand Pill Strip (Fujifilm | Sony | Canon | Ricoh | Sigma | Của tôi)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(FilmBrand.allCases) { brand in
                        let active = selectedBrand == brand
                        Button {
                            withAnimation(LiquidTheme.springSnappy) {
                                selectedBrand = brand
                            }
                            UISelectionFeedbackGenerator().selectionChanged()
                        } label: {
                            Text(brand.rawValue)
                                .font(.system(size: 12, weight: active ? .semibold : .medium))
                                .foregroundColor(active ? .white : .white.opacity(0.60))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background {
                                    if active {
                                        Capsule()
                                            .fill(Color.white.opacity(0.16))
                                            .overlay(Capsule().stroke(Color.white.opacity(0.32), lineWidth: 0.7))
                                            .matchedGeometryEffect(id: "brandPill", in: brandNS)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 2)
            }

            // Intensity Slider (0% - 100%)
            if recipe.filmSimulationName != nil {
                SliderRow(
                    title: "Cường độ (\(recipe.filmSimulationName ?? ""))",
                    value: $recipe.filmIntensity,
                    range: 0...1,
                    defaultValue: 1.0,
                    format: "%.0f%%",
                    displayMultiplier: 100,
                    trackStyle: .intensity
                )
            }

            if selectedBrand == .mine {
                customAndLUTSection
            } else {
                filmThumbnailsRow
            }
        }
    }

    private var filmThumbnailsRow: some View {
        let presets = ColorPreset.presets(for: selectedBrand, custom: customPresets)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                // "Gốc" (Original / None) card
                filmCard(
                    title: "Gốc",
                    image: originalThumb,
                    isSelected: recipe.filmSimulationName == nil
                ) {
                    withAnimation(LiquidTheme.springSnappy) {
                        recipe.filmSimulationName = nil
                    }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }

                ForEach(presets) { preset in
                    let active = recipe.filmSimulationName == preset.name
                    filmCard(
                        title: preset.name,
                        image: filmThumbnails[preset.name] ?? originalThumb,
                        isSelected: active
                    ) {
                        withAnimation(LiquidTheme.springSnappy) {
                            recipe.filmSimulationName = preset.name
                            if recipe.filmIntensity < 0.05 { recipe.filmIntensity = 1.0 }
                        }
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func filmCard(title: String, image: UIImage?, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    if let img = image {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 68, height: 68)
                            .clipped()
                    } else {
                        Rectangle()
                            .fill(Color.white.opacity(0.08))
                            .frame(width: 68, height: 68)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(
                            isSelected ? LiquidTheme.crimson : Color.white.opacity(0.16),
                            lineWidth: isSelected ? 2.2 : 0.7
                        )
                )
                .shadow(color: isSelected ? LiquidTheme.crimson.opacity(0.45) : .clear, radius: 8)
                .scaleEffect(isSelected ? 1.04 : 1.0)

                Text(title)
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                    .foregroundColor(isSelected ? .white : .white.opacity(0.76))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .frame(width: 80)
            }
        }
        .buttonStyle(LiquidPressButtonStyle())
    }

    private var customAndLUTSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button(action: onSaveCustomPreset) {
                    Label("Lưu Preset hiện tại", systemImage: "plus.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .liquidGlassCapsule(highlighted: true)
                }
                .buttonStyle(LiquidPressButtonStyle())

                Button(action: onImportLUT) {
                    Label("Nhập .cube LUT", systemImage: "cube.transparent")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .liquidGlassCapsule()
                }
                .buttonStyle(LiquidPressButtonStyle())
            }

            if !customPresets.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(customPresets) { preset in
                            Button {
                                onSelectCustomPreset(preset)
                            } label: {
                                Text(preset.name)
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .liquidGlassCapsule()
                            }
                            .buttonStyle(LiquidPressButtonStyle())
                        }
                    }
                }
            }

            if !availableLUTs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button {
                            recipe.lutFileName = nil
                        } label: {
                            Text("Tắt LUT")
                                .font(.caption)
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .liquidGlassCapsule(highlighted: recipe.lutFileName == nil)
                        }
                        ForEach(availableLUTs, id: \.self) { lut in
                            let active = recipe.lutFileName == lut
                            Button {
                                recipe.lutFileName = lut
                            } label: {
                                Text(lut.replacingOccurrences(of: ".cube", with: ""))
                                    .font(.caption)
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .liquidGlassCapsule(highlighted: active)
                            }
                        }
                    }
                }

                if recipe.lutFileName != nil {
                    SliderRow(
                        title: "Cường độ 3D LUT",
                        value: $recipe.lutIntensity,
                        range: 0...1,
                        defaultValue: 1.0,
                        format: "%.0f%%",
                        displayMultiplier: 100,
                        trackStyle: .intensity
                    )
                }
            }
        }
    }
}
