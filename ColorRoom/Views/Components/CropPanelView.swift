import SwiftUI

public struct CropPanelView: View {
    @Binding public var crop: CropSettings
    public let imageAspect: CGFloat

    public var body: some View {
        VStack(spacing: 10) {
            SliderRow(
                title: "Xoay thẳng (Straighten)",
                value: $crop.straightenDegrees,
                range: -45...45,
                defaultValue: 0,
                format: "%.1f°",
                displayMultiplier: 1
            )

            HStack(spacing: 12) {
                Button {
                    crop.quarterTurns = (crop.quarterTurns + 1) % 4
                } label: {
                    Label("Xoay 90°", systemImage: "rotate.right")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)

                Button {
                    crop.flipHorizontal.toggle()
                } label: {
                    Label("Lật ngang", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)

                Button {
                    crop.flipVertical.toggle()
                } label: {
                    Label("Lật dọc", systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)

                Spacer()

                Button("Reset") {
                    crop = CropSettings()
                }
                .font(.caption.weight(.semibold))
                .foregroundColor(Color.accentColor)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(AspectRatioPreset.allCases) { preset in
                        let selected = crop.aspectPreset == preset
                        Button {
                            applyAspectRatio(preset)
                        } label: {
                            Text(preset.rawValue)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(selected ? Color.accentColor : Color.white.opacity(0.1))
                                .foregroundColor(selected ? .black : .white)
                                .clipShape(Capsule())
                        }
                    }
                }
            }
        }
    }

    private func applyAspectRatio(_ preset: AspectRatioPreset) {
        crop.aspectPreset = preset
        guard let targetRatio = preset.ratio else {
            crop.cropX = 0; crop.cropY = 0; crop.cropWidth = 1; crop.cropHeight = 1
            return
        }
        let currentRatio = max(0.1, imageAspect)
        if targetRatio > currentRatio {
            // Crop height
            let newH = Float(currentRatio / targetRatio)
            crop.cropWidth = 1.0
            crop.cropHeight = newH
            crop.cropX = 0
            crop.cropY = (1.0 - newH) / 2.0
        } else {
            // Crop width
            let newW = Float(targetRatio / currentRatio)
            crop.cropWidth = newW
            crop.cropHeight = 1.0
            crop.cropX = (1.0 - newW) / 2.0
            crop.cropY = 0
        }
    }
}
