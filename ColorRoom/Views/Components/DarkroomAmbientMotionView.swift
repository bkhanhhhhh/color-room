import SwiftUI

/// 60fps artistic animated darkroom safelight & analog light-leak motion canvas
public struct DarkroomAmbientMotionView: View {
    public var intensity: Double

    public init(intensity: Double = 1.0) {
        self.intensity = intensity
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                // 1. Deep OLED darkroom base
                ctx.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .color(Color(red: 0.035, green: 0.032, blue: 0.040))
                )

                // 2. Subtle architectural darkroom grid (matching ColorRoom logo aesthetic)
                let gridStep: CGFloat = 44
                var gridPath = Path()
                var x: CGFloat = 0
                while x <= size.width {
                    gridPath.move(to: CGPoint(x: x, y: 0))
                    gridPath.addLine(to: CGPoint(x: x, y: size.height))
                    x += gridStep
                }
                var y: CGFloat = 0
                while y <= size.height {
                    gridPath.move(to: CGPoint(x: 0, y: y))
                    gridPath.addLine(to: CGPoint(x: size.width, y: y))
                    y += gridStep
                }
                ctx.stroke(gridPath, with: .color(Color.white.opacity(0.028)), lineWidth: 0.6)

                // 3. Organic drifting analog safelight & Kodak prism orbs (Lissajous motion)
                let orbs: [(cx: CGFloat, cy: CGFloat, rx: CGFloat, ry: CGFloat, sx: Double, sy: Double, radius: CGFloat, color: Color)] = [
                    // Primary crimson darkroom safelight beam
                    (0.28, 0.34, 0.22, 0.16, 0.24, 0.19, size.width * 0.78, Color(red: 0.88, green: 0.14, blue: 0.22).opacity(0.30 * intensity)),
                    // Warm Kodak amber light-leak
                    (0.76, 0.26, 0.18, 0.20, 0.18, 0.27, size.width * 0.68, Color(red: 0.95, green: 0.42, blue: 0.16).opacity(0.22 * intensity)),
                    // Deep film-base magenta/ruby glow
                    (0.68, 0.72, 0.24, 0.15, 0.21, 0.16, size.width * 0.82, Color(red: 0.62, green: 0.10, blue: 0.28).opacity(0.26 * intensity)),
                    // Subtle cool cyan tungsten contrast (CineStill vibe)
                    (0.22, 0.78, 0.16, 0.18, 0.15, 0.22, size.width * 0.62, Color(red: 0.14, green: 0.36, blue: 0.56).opacity(0.18 * intensity))
                ]

                ctx.blendMode = .plusLighter
                for orb in orbs {
                    let px = size.width * (orb.cx + orb.rx * CGFloat(sin(t * orb.sx)))
                    let py = size.height * (orb.cy + orb.ry * CGFloat(cos(t * orb.sy)))
                    let center = CGPoint(x: px, y: py)
                    let gradient = Gradient(colors: [
                        orb.color,
                        orb.color.opacity(0.35),
                        Color.clear
                    ])
                    ctx.fill(
                        Path(ellipseIn: CGRect(
                            x: center.x - orb.radius,
                            y: center.y - orb.radius,
                            width: orb.radius * 2,
                            height: orb.radius * 2
                        )),
                        with: .radialGradient(
                            gradient,
                            center: center,
                            startRadius: 0,
                            endRadius: orb.radius
                        )
                    )
                }

                // 4. Slow diagonal ruby prism sweep across the canvas
                let sweepPhase = CGFloat(sin(t * 0.22))
                let sweepStart = CGPoint(x: size.width * (0.1 + 0.2 * sweepPhase), y: size.height * 0.9)
                let sweepEnd = CGPoint(x: size.width * (0.9 - 0.15 * sweepPhase), y: size.height * 0.1)
                var beamPath = Path()
                beamPath.move(to: sweepStart)
                beamPath.addLine(to: sweepEnd)
                ctx.stroke(
                    beamPath,
                    with: .color(Color(red: 0.95, green: 0.24, blue: 0.28).opacity(0.08 * intensity)),
                    style: StrokeStyle(lineWidth: size.width * 0.38, lineCap: .round)
                )
            }
            .blur(radius: 26)
        }
        .ignoresSafeArea()
    }
}

/// Cinematic 1.2s splash reveal when launching ColorRoom
public struct ColorRoomSplashOverlay: View {
    @Binding public var isPresented: Bool
    @State private var logoScale: CGFloat = 0.84
    @State private var logoOpacity: Double = 0.0
    @State private var glowRadius: CGFloat = 10

    public var body: some View {
        ZStack {
            DarkroomAmbientMotionView(intensity: 1.25)

            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(LiquidTheme.crimson.opacity(0.35))
                        .frame(width: 140, height: 140)
                        .blur(radius: glowRadius)

                    Image("BrandLogo")
                        .resizable()
                        .scaledToFill()
                        .frame(width: 108, height: 108)
                        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 26, style: .continuous)
                                .stroke(Color.white.opacity(0.35), lineWidth: 1.0)
                        )
                        .shadow(color: .black.opacity(0.65), radius: 22, x: 0, y: 10)
                }

                Text("COLORROOM")
                    .font(.system(size: 13, weight: .semibold))
                    .tracking(4.5)
                    .foregroundColor(.white.opacity(0.88))
            }
            .scaleEffect(logoScale)
            .opacity(logoOpacity)
        }
        .onAppear {
            withAnimation(.spring(response: 0.65, dampingFraction: 0.78)) {
                logoScale = 1.0
                logoOpacity = 1.0
                glowRadius = 32
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) {
                withAnimation(.easeInOut(duration: 0.42)) {
                    logoScale = 1.06
                    logoOpacity = 0.0
                    isPresented = false
                }
            }
        }
    }
}
