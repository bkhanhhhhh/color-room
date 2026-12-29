import SwiftUI

public struct ColorWheelView: View {
    @Binding public var grading: ColorGradingSettings
    @State private var selectedWheel: Int = 0 // 0=Shadows, 1=Midtones, 2=Highlights

    public var body: some View {
        VStack(spacing: 10) {
            Picker("Vùng", selection: $selectedWheel) {
                Text("Shadows").tag(0)
                Text("Midtones").tag(1)
                Text("Highlights").tag(2)
            }
            .pickerStyle(.segmented)

            HStack(spacing: 16) {
                SingleColorWheel(wheel: activeWheelBinding)
                    .frame(width: 120, height: 120)

                VStack(spacing: 6) {
                    SliderRow(title: "Luminance", value: activeWheelBinding.luminance, range: -1...1)
                    SliderRow(title: "Balance", value: $grading.balance, range: -1...1)
                    Button("Reset vùng này") {
                        activeWheelBinding.wrappedValue = ColorWheelValue()
                    }
                    .font(.caption.weight(.medium))
                    .foregroundColor(Color.accentColor)
                }
            }
        }
    }

    private var activeWheelBinding: Binding<ColorWheelValue> {
        switch selectedWheel {
        case 0: return $grading.shadows
        case 1: return $grading.midtones
        default: return $grading.highlights
        }
    }
}

private struct SingleColorWheel: View {
    @Binding var wheel: ColorWheelValue

    var body: some View {
        GeometryReader { geo in
            let radius = min(geo.size.width, geo.size.height) / 2.0
            let center = CGPoint(x: geo.size.width / 2.0, y: geo.size.height / 2.0)

            ZStack {
                Circle()
                    .fill(
                        AngularGradient(
                            gradient: Gradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red]),
                            center: .center
                        )
                    )
                    .overlay(
                        RadialGradient(
                            gradient: Gradient(colors: [.white.opacity(0.9), .clear]),
                            center: .center,
                            startRadius: 0,
                            endRadius: radius
                        )
                    )
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))

                // Center crosshair
                Circle()
                    .fill(Color.black.opacity(0.5))
                    .frame(width: 5, height: 5)

                // Handle
                let angle = CGFloat(wheel.hue) * 2.0 * .pi
                let dist = CGFloat(wheel.saturation) * (radius - 8)
                Circle()
                    .fill(Color.white)
                    .frame(width: 16, height: 16)
                    .shadow(radius: 3)
                    .position(
                        x: center.x + cos(angle) * dist,
                        y: center.y + sin(angle) * dist
                    )
            }
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        let dx = val.location.x - center.x
                        let dy = val.location.y - center.y
                        let dist = min(radius, hypot(dx, dy))
                        var angle = atan2(dy, dx)
                        if angle < 0 { angle += 2.0 * .pi }
                        wheel.hue = Float(angle / (2.0 * .pi))
                        wheel.saturation = Float(dist / max(1, radius))
                    }
            )
            .onTapGesture(count: 2) {
                wheel.hue = 0
                wheel.saturation = 0
            }
        }
    }
}
