import SwiftUI

public struct HistogramView: View {
    public let data: HistogramData

    public init(data: HistogramData) {
        self.data = data
    }

    public var body: some View {
        Canvas { ctx, size in
            drawChannel(ctx: ctx, size: size, values: data.red, color: .red.opacity(0.45))
            drawChannel(ctx: ctx, size: size, values: data.green, color: .green.opacity(0.45))
            drawChannel(ctx: ctx, size: size, values: data.blue, color: .blue.opacity(0.45))
            drawChannel(ctx: ctx, size: size, values: data.luma, color: .white.opacity(0.35))
        }
        .frame(width: 148, height: 54)
        .padding(6)
        .background(.black.opacity(0.62))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.15), lineWidth: 0.5)
        )
    }

    private func drawChannel(ctx: GraphicsContext, size: CGSize, values: [Float], color: Color) {
        guard values.count > 1 else { return }
        var path = Path()
        path.move(to: CGPoint(x: 0, y: size.height))
        let stepX = size.width / CGFloat(values.count - 1)
        for (i, v) in values.enumerated() {
            let x = CGFloat(i) * stepX
            let y = size.height * (1.0 - CGFloat(min(1, max(0, v))))
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        ctx.fill(path, with: .color(color))
    }
}
