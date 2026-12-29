import SwiftUI

public struct ToneCurveEditor: View {
    @Binding public var curve: ToneCurveSettings
    @State private var selectedChannel: CurveChannel = .rgb
    @State private var draggingPointID: UUID? = nil

    public var body: some View {
        VStack(spacing: 10) {
            HStack {
                Picker("Kênh", selection: $selectedChannel) {
                    ForEach(CurveChannel.allCases) { ch in
                        Text(ch.rawValue).tag(ch)
                    }
                }
                .pickerStyle(.segmented)

                Button("Reset") {
                    curve.setPoints([CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)], for: selectedChannel)
                }
                .font(.caption.weight(.semibold))
                .foregroundColor(Color.accentColor)
                .padding(.leading, 8)
            }

            GeometryReader { geo in
                let size = geo.size
                let pts = curve.points(for: selectedChannel)
                let lut = ToneCurveSettings.sampleLUT(points: pts)

                ZStack {
                    // Grid
                    Path { p in
                        for i in 1...3 {
                            let x = size.width * CGFloat(i) / 4.0
                            let y = size.height * CGFloat(i) / 4.0
                            p.move(to: CGPoint(x: x, y: 0))
                            p.addLine(to: CGPoint(x: x, y: size.height))
                            p.move(to: CGPoint(x: 0, y: y))
                            p.addLine(to: CGPoint(x: size.width, y: y))
                        }
                        // Diagonal reference
                        p.move(to: CGPoint(x: 0, y: size.height))
                        p.addLine(to: CGPoint(x: size.width, y: 0))
                    }
                    .stroke(Color.white.opacity(0.14), lineWidth: 0.75)

                    // Curve spline path
                    Path { p in
                        for i in 0..<lut.count {
                            let x = size.width * CGFloat(i) / CGFloat(lut.count - 1)
                            let y = size.height * (1.0 - CGFloat(lut[i]))
                            if i == 0 { p.move(to: CGPoint(x: x, y: y)) }
                            else { p.addLine(to: CGPoint(x: x, y: y)) }
                        }
                    }
                    .stroke(channelColor(selectedChannel), lineWidth: 2.2)

                    // Draggable control points
                    ForEach(pts) { pt in
                        Circle()
                            .fill(Color.white)
                            .frame(width: 14, height: 14)
                            .overlay(Circle().stroke(channelColor(selectedChannel), lineWidth: 2.5))
                            .position(
                                x: CGFloat(pt.x) * size.width,
                                y: (1.0 - CGFloat(pt.y)) * size.height
                            )
                    }
                }
                .background(Color.black.opacity(0.5))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.18), lineWidth: 1))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            let nx = Float(max(0, min(1, val.location.x / max(1, size.width))))
                            let ny = Float(max(0, min(1, 1.0 - val.location.y / max(1, size.height))))
                            var current = curve.points(for: selectedChannel)

                            if draggingPointID == nil {
                                // Find closest existing point within threshold
                                if let closest = current.min(by: { hypot($0.x - nx, $0.y - ny) < hypot($1.x - nx, $1.y - ny) }),
                                   hypot(closest.x - nx, closest.y - ny) < 0.12 {
                                    draggingPointID = closest.id
                                } else if current.count < 8 {
                                    let newPt = CurvePoint(x: nx, y: ny)
                                    current.append(newPt)
                                    draggingPointID = newPt.id
                                }
                            }

                            if let id = draggingPointID, let idx = current.firstIndex(where: { $0.id == id }) {
                                current[idx].x = nx
                                current[idx].y = ny
                                curve.setPoints(current, for: selectedChannel)
                            }
                        }
                        .onEnded { _ in
                            draggingPointID = nil
                        }
                )
            }
            .frame(height: 155)
        }
    }

    private func channelColor(_ ch: CurveChannel) -> Color {
        switch ch {
        case .rgb: return .white
        case .red: return .red
        case .green: return .green
        case .blue: return .blue
        }
    }
}
