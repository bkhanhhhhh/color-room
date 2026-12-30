import SwiftUI
import UIKit

public struct FramePanelView: View {
    @Binding public var frame: FrameSettings

    public var body: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(FrameStyle.allCases) { style in
                        let active = frame.style == style
                        Button {
                            withAnimation(LiquidTheme.springSnappy) {
                                frame.style = style
                            }
                            UISelectionFeedbackGenerator().selectionChanged()
                        } label: {
                            Text(style.rawValue)
                                .font(.system(size: 12, weight: active ? .semibold : .medium))
                                .foregroundColor(.white)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 7)
                                .liquidGlassCapsule(highlighted: active)
                        }
                        .buttonStyle(LiquidPressButtonStyle())
                    }
                }
            }

            if frame.style != .none && frame.style != .film35mm {
                SliderRow(
                    title: "Độ dày viền",
                    value: $frame.borderThickness,
                    range: 0.008...0.12,
                    defaultValue: 0.032,
                    format: "%.1f%%",
                    displayMultiplier: 100,
                    trackStyle: .intensity
                )
            }

            if frame.style == .minimalEXIF || frame.style == .polaroidEXIF || frame.style == .blackBorder || frame.style == .cinemaLetterbox {
                Toggle(isOn: $frame.showEXIFCaption) {
                    Text("Hiện tên máy ảnh & EXIF dưới khung")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.88))
                }
                .tint(LiquidTheme.crimson)
            }

            Toggle(isOn: $frame.showDateStamp) {
                HStack(spacing: 6) {
                    Text("In ngày chụp Film")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.88))
                    Text("'26 12 30")
                        .font(.system(size: 10.5, weight: .bold).monospaced())
                        .foregroundColor(Color(red: 1.0, green: 0.48, blue: 0.20))
                }
            }
            .tint(LiquidTheme.crimson)
        }
    }
}
