import SwiftUI

public struct HSLPanelView: View {
    @Binding public var hsl: [HSLAdjustment]
    @State private var selectedBand: HSLColorBand = .red

    public var body: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(HSLColorBand.allCases) { band in
                        let isSelected = band == selectedBand
                        Button {
                            selectedBand = band
                        } label: {
                            VStack(spacing: 4) {
                                Circle()
                                    .fill(bandColor(band))
                                    .frame(width: 24, height: 24)
                                    .overlay(
                                        Circle().stroke(Color.white, lineWidth: isSelected ? 2.5 : 0)
                                    )
                                Text(band.displayName)
                                    .font(.caption2)
                                    .foregroundColor(isSelected ? .white : .gray)
                            }
                        }
                    }
                }
                .padding(.horizontal, 4)
            }

            if selectedBand.rawValue < hsl.count {
                SliderRow(title: "Hue (Sắc độ)", value: $hsl[selectedBand.rawValue].hue, range: -1...1)
                SliderRow(title: "Saturation (Bão hòa)", value: $hsl[selectedBand.rawValue].saturation, range: -1...1)
                SliderRow(title: "Luminance (Độ sáng)", value: $hsl[selectedBand.rawValue].luminance, range: -1...1)
            }
        }
    }

    private func bandColor(_ band: HSLColorBand) -> Color {
        switch band {
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .aqua: return .cyan
        case .blue: return .blue
        case .purple: return .purple
        case .magenta: return .pink
        }
    }
}
