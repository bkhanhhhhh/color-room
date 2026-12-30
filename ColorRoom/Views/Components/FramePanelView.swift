import SwiftUI
import UIKit

public struct FramePanelView: View {
    @Binding public var frame: FrameSettings

    public var body: some View {
        VStack(spacing: 12) {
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

            if frame.style != .none {
                SliderRow(
                    title: "Độ dày khung",
                    value: $frame.borderThickness,
                    range: 0.01...0.14,
                    defaultValue: 0.05,
                    format: "%.0f%%",
                    displayMultiplier: 100,
                    trackStyle: .intensity
                )

                Toggle(isOn: $frame.showEXIFCaption) {
                    Text("Hiện thông số Camera & EXIF dưới khung")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.88))
                }
                .tint(LiquidTheme.crimson)
            } else {
                Text("Thêm khung ảnh trắng, khung Polaroid kèm thông số máy ảnh (EXIF) hoặc tỷ lệ điện ảnh 2.39:1.")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
