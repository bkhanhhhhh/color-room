import SwiftUI
import UIKit

public struct SliderRow: View {
    public let title: String
    @Binding public var value: Float
    public let range: ClosedRange<Float>
    public var defaultValue: Float = 0
    public var format: String = "%.2f"
    public var onEditingChanged: ((Bool) -> Void)? = nil

    public init(
        title: String,
        value: Binding<Float>,
        range: ClosedRange<Float>,
        defaultValue: Float = 0,
        format: String = "%.2f",
        onEditingChanged: ((Bool) -> Void)? = nil
    ) {
        self.title = title
        self._value = value
        self.range = range
        self.defaultValue = defaultValue
        self.format = format
        self.onEditingChanged = onEditingChanged
    }

    public var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundColor(.white.opacity(0.88))
                Spacer()
                Text(String(format: format, value))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(abs(value - defaultValue) > 0.005 ? Color.accentColor : .gray)
                    .onTapGesture(count: 2) {
                        value = defaultValue
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onEditingChanged?(false)
                    }
            }
            Slider(
                value: Binding(
                    get: { Double(value) },
                    set: { value = Float($0) }
                ),
                in: Double(range.lowerBound)...Double(range.upperBound),
                onEditingChanged: { editing in
                    onEditingChanged?(editing)
                }
            )
            .tint(Color.accentColor)
        }
        .padding(.vertical, 2)
    }
}
