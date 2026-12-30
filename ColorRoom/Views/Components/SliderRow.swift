import SwiftUI
import UIKit

public enum SliderTrackStyle {
    case neutral
    case temperature   // Cool blue -> Neutral -> Warm amber
    case tint          // Green -> Neutral -> Magenta
    case vibrance      // Desaturated -> Vibrant spectrum
    case saturation    // Gray -> Full rainbow
    case intensity     // Subtle -> Crimson
}

public struct SliderRow: View {
    public let title: String
    @Binding public var value: Float
    public let range: ClosedRange<Float>
    public var defaultValue: Float = 0
    public var format: String = "%.0f"
    public var displayMultiplier: Float = 100
    public var trackStyle: SliderTrackStyle = .neutral
    public var onEditingChanged: ((Bool) -> Void)? = nil

    @State private var isDragging: Bool = false
    @State private var dragStartValue: Float = 0
    @State private var crossedZero: Bool = false

    public init(
        title: String,
        value: Binding<Float>,
        range: ClosedRange<Float>,
        defaultValue: Float = 0,
        format: String = "%.0f",
        displayMultiplier: Float = 100,
        trackStyle: SliderTrackStyle = .neutral,
        onEditingChanged: ((Bool) -> Void)? = nil
    ) {
        self.title = title
        self._value = value
        self.range = range
        self.defaultValue = defaultValue
        self.format = format
        self.displayMultiplier = displayMultiplier
        self.trackStyle = trackStyle
        self.onEditingChanged = onEditingChanged
    }

    private var normalized: CGFloat {
        let span = max(0.0001, range.upperBound - range.lowerBound)
        return CGFloat(max(0, min(1, (value - range.lowerBound) / span)))
    }

    private var zeroNormalized: CGFloat? {
        guard range.lowerBound < 0 && range.upperBound > 0 else { return nil }
        let span = range.upperBound - range.lowerBound
        return CGFloat((0 - range.lowerBound) / span)
    }

    private var formattedValue: String {
        let shown = value * displayMultiplier
        if abs(shown) < 0.05 && format == "%.0f" { return "0" }
        return String(format: format, shown)
    }

    public var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.white.opacity(isDragging ? 1.0 : 0.86))
                Spacer()
                Text(formattedValue)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundColor(abs(value - defaultValue) > 0.005 ? LiquidTheme.crimsonSoft : .white.opacity(0.45))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(isDragging ? Color.white.opacity(0.12) : Color.clear)
                    )
            }

            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let thumbX = normalized * width

                ZStack(alignment: .leading) {
                    // Base sleek track
                    Capsule()
                        .fill(trackBackground)
                        .frame(height: 3.2)

                    // Active fill from zero (or left) to thumb
                    if trackStyle == .neutral || trackStyle == .intensity {
                        let startX = (zeroNormalized ?? 0) * width
                        let minX = min(startX, thumbX)
                        let segW = abs(thumbX - startX)
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [LiquidTheme.crimson, LiquidTheme.crimsonSoft],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(2, segW), height: 3.4)
                            .offset(x: minX)
                    }

                    // Center zero notch
                    if let z = zeroNormalized {
                        Rectangle()
                            .fill(Color.white.opacity(0.45))
                            .frame(width: 1.2, height: 8)
                            .offset(x: z * width - 0.6)
                    }

                    // Liquid Glass circular ring thumb (DarkRoom style)
                    ZStack {
                        Circle()
                            .fill(.ultraThinMaterial)
                            .frame(width: isDragging ? 22 : 17, height: isDragging ? 22 : 17)
                        Circle()
                            .fill(Color.black.opacity(0.55))
                            .frame(width: isDragging ? 13 : 10, height: isDragging ? 13 : 10)
                        Circle()
                            .stroke(
                                isDragging ? LiquidTheme.crimsonSoft : Color.white.opacity(0.95),
                                lineWidth: isDragging ? 2.4 : 2.0
                            )
                            .frame(width: isDragging ? 22 : 17, height: isDragging ? 22 : 17)
                    }
                    .shadow(color: Color.black.opacity(0.55), radius: 5, x: 0, y: 2)
                    .offset(x: max(0, min(width - (isDragging ? 22 : 17), thumbX - (isDragging ? 11 : 8.5))))
                    .animation(.spring(response: 0.20, dampingFraction: 0.72), value: isDragging)

                    // ScrollView-safe directional horizontal pan overlay (never hijacks vertical scroll)
                    HorizontalSliderPanOverlay(
                        onBegan: {
                            isDragging = true
                            dragStartValue = value
                            onEditingChanged?(true)
                        },
                        onChanged: { translationX in
                            let span = range.upperBound - range.lowerBound
                            let delta = Float(translationX / width) * span
                            var newVal = max(range.lowerBound, min(range.upperBound, dragStartValue + delta))

                            // Gentle magnetic snap to 0 for bipolar sliders
                            if range.lowerBound < 0 && range.upperBound > 0 {
                                let snapThreshold = span * 0.018
                                if abs(newVal) < snapThreshold {
                                    newVal = 0
                                    if !crossedZero {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        crossedZero = true
                                    }
                                } else {
                                    crossedZero = false
                                }
                            }
                            value = newVal
                        },
                        onEnded: {
                            isDragging = false
                            onEditingChanged?(false)
                        },
                        onDoubleTap: {
                            withAnimation(LiquidTheme.springSnappy) {
                                value = defaultValue
                            }
                            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
                            onEditingChanged?(false)
                        }
                    )
                }
                .frame(height: 28)
            }
            .frame(height: 28)
        }
        .padding(.vertical, 2)
    }

    private var trackBackground: AnyShapeStyle {
        switch trackStyle {
        case .neutral:
            return AnyShapeStyle(Color.white.opacity(0.18))
        case .intensity:
            return AnyShapeStyle(Color.white.opacity(0.16))
        case .temperature:
            return AnyShapeStyle(
                LinearGradient(
                    colors: [Color(red: 0.22, green: 0.55, blue: 0.98), Color.white.opacity(0.35), Color(red: 0.98, green: 0.72, blue: 0.24)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
        case .tint:
            return AnyShapeStyle(
                LinearGradient(
                    colors: [Color(red: 0.24, green: 0.82, blue: 0.44), Color.white.opacity(0.35), Color(red: 0.90, green: 0.30, blue: 0.78)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
        case .vibrance:
            return AnyShapeStyle(
                LinearGradient(
                    colors: [Color.gray.opacity(0.55), Color.green.opacity(0.75), Color.cyan.opacity(0.85), Color.orange.opacity(0.9)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
        case .saturation:
            return AnyShapeStyle(
                LinearGradient(
                    colors: [Color.gray.opacity(0.5), .red.opacity(0.85), .yellow.opacity(0.85), .green.opacity(0.85), .blue.opacity(0.85), .purple.opacity(0.85)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
        }
    }
}

// MARK: - UIKit Directional Horizontal Pan Gesture (100% ScrollView-Safe)
private struct HorizontalSliderPanOverlay: UIViewRepresentable {
    let onBegan: () -> Void
    let onChanged: (CGFloat) -> Void
    let onEnded: () -> Void
    let onDoubleTap: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = true
        view.addGestureRecognizer(pan)

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap))
        doubleTap.numberOfTapsRequired = 2
        view.addGestureRecognizer(doubleTap)

        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: HorizontalSliderPanOverlay

        init(parent: HorizontalSliderPanOverlay) {
            self.parent = parent
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let view = pan.view else {
                return true
            }
            let velocity = pan.velocity(in: view)
            // Only engage slider scrubbing when the user intentionally drags horizontally.
            // Vertical or steep diagonal drags yield immediately to the parent ScrollView!
            return abs(velocity.x) > abs(velocity.y) * 1.35
        }

        @objc func handlePan(_ pan: UIPanGestureRecognizer) {
            guard let view = pan.view else { return }
            let translationX = pan.translation(in: view).x
            switch pan.state {
            case .began:
                parent.onBegan()
                parent.onChanged(translationX)
            case .changed:
                parent.onChanged(translationX)
            case .ended, .cancelled, .failed:
                parent.onEnded()
            default:
                break
            }
        }

        @objc func handleDoubleTap() {
            parent.onDoubleTap()
        }
    }
}
