import SwiftUI

public enum LiquidTheme {
    /// Signature DarkRoom crimson-red accent
    public static let crimson = Color(red: 0.91, green: 0.25, blue: 0.25)
    public static let crimsonSoft = Color(red: 0.95, green: 0.34, blue: 0.32)
    public static let oledBlack = Color(red: 0.03, green: 0.03, blue: 0.04)

    public static let springSnappy = Animation.spring(response: 0.30, dampingFraction: 0.78)
    public static let springFluid = Animation.spring(response: 0.42, dampingFraction: 0.82)
}

public struct LiquidGlassSurface: ViewModifier {
    public var cornerRadius: CGFloat
    public var fillOpacity: Double

    public init(cornerRadius: CGFloat = 22, fillOpacity: Double = 0.08) {
        self.cornerRadius = cornerRadius
        self.fillOpacity = fillOpacity
    }

    public func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(fillOpacity * 1.4),
                                    Color.white.opacity(fillOpacity * 0.35),
                                    Color.black.opacity(0.28)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.32),
                                Color.white.opacity(0.10),
                                Color.white.opacity(0.04)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.8
                    )
            )
            .shadow(color: Color.black.opacity(0.45), radius: 18, x: 0, y: 8)
    }
}

public struct LiquidGlassCapsule: ViewModifier {
    public var isHighlighted: Bool

    public func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    Capsule()
                        .fill(.ultraThinMaterial)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: isHighlighted
                                    ? [LiquidTheme.crimson.opacity(0.85), LiquidTheme.crimsonSoft.opacity(0.65)]
                                    : [Color.white.opacity(0.12), Color.white.opacity(0.04)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            )
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isHighlighted ? 0.55 : 0.28),
                                Color.white.opacity(0.06)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.8
                    )
            )
    }
}

public struct LiquidPressButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .opacity(configuration.isPressed ? 0.86 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

public extension View {
    func liquidGlassCard(cornerRadius: CGFloat = 22, fillOpacity: Double = 0.08) -> some View {
        modifier(LiquidGlassSurface(cornerRadius: cornerRadius, fillOpacity: fillOpacity))
    }

    func liquidGlassCapsule(highlighted: Bool = false) -> some View {
        modifier(LiquidGlassCapsule(isHighlighted: highlighted))
    }
}
