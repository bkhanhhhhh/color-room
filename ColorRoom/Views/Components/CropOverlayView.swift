import SwiftUI
import UIKit

/// Apple Photos / Lightroom-style interactive draggable & resizable Crop Frame overlay.
/// Maps SwiftUI top-left coordinates seamlessly to CoreImage bottom-left CropSettings.
public struct CropOverlayView: View {
    @Binding public var crop: CropSettings
    public let canvasSize: CGSize

    @State private var dragStartCrop: CropSettings? = nil

    private let minFraction: Float = 0.14

    public var body: some View {
        let w = max(1, canvasSize.width)
        let h = max(1, canvasSize.height)

        // Convert CoreImage bottom-left cropY to SwiftUI top-left uiTopY
        let uiTopY = max(0, min(1 - crop.cropHeight, 1.0 - crop.cropY - crop.cropHeight))
        let rect = CGRect(
            x: CGFloat(crop.cropX) * w,
            y: CGFloat(uiTopY) * h,
            width: max(24, CGFloat(crop.cropWidth) * w),
            height: max(24, CGFloat(crop.cropHeight) * h)
        )

        ZStack(alignment: .topLeading) {
            // 1. Dimmed scrim outside the crop box
            Path { p in
                p.addRect(CGRect(origin: .zero, size: canvasSize))
                p.addRect(rect)
            }
            .fill(Color.black.opacity(0.62), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)

            // 2. Draggable interior + Rule-of-Thirds grid + crisp white border
            ZStack {
                // Rule of thirds lines
                Path { p in
                    let rw = rect.width
                    let rh = rect.height
                    p.move(to: CGPoint(x: rw / 3, y: 0)); p.addLine(to: CGPoint(x: rw / 3, y: rh))
                    p.move(to: CGPoint(x: 2 * rw / 3, y: 0)); p.addLine(to: CGPoint(x: 2 * rw / 3, y: rh))
                    p.move(to: CGPoint(x: 0, y: rh / 3)); p.addLine(to: CGPoint(x: rw, y: rh / 3))
                    p.move(to: CGPoint(x: 0, y: 2 * rh / 3)); p.addLine(to: CGPoint(x: rw, y: 2 * rh / 3))
                }
                .stroke(Color.white.opacity(0.45), lineWidth: 0.7)

                Rectangle()
                    .stroke(Color.white.opacity(0.95), lineWidth: 1.4)
            }
            .frame(width: rect.width, height: rect.height)
            .contentShape(Rectangle())
            .offset(x: rect.minX, y: rect.minY)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        if dragStartCrop == nil { dragStartCrop = crop }
                        guard let start = dragStartCrop else { return }

                        let dx = Float(val.translation.width / w)
                        let dy = Float(val.translation.height / h)

                        let startTopY = 1.0 - start.cropY - start.cropHeight
                        let newX = max(0, min(1.0 - start.cropWidth, start.cropX + dx))
                        let newTopY = max(0, min(1.0 - start.cropHeight, startTopY + dy))

                        crop.cropX = newX
                        crop.cropY = max(0, min(1.0 - start.cropHeight, 1.0 - newTopY - start.cropHeight))
                    }
                    .onEnded { _ in
                        dragStartCrop = nil
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
            )

            // 3. Four interactive corner resize handles
            cornerHandle(corner: .topLeft, at: CGPoint(x: rect.minX, y: rect.minY), canvasW: w, canvasH: h)
            cornerHandle(corner: .topRight, at: CGPoint(x: rect.maxX, y: rect.minY), canvasW: w, canvasH: h)
            cornerHandle(corner: .bottomLeft, at: CGPoint(x: rect.minX, y: rect.maxY), canvasW: w, canvasH: h)
            cornerHandle(corner: .bottomRight, at: CGPoint(x: rect.maxX, y: rect.maxY), canvasW: w, canvasH: h)
        }
        .frame(width: w, height: h)
    }

    private enum CropCorner {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    private func cornerHandle(corner: CropCorner, at pt: CGPoint, canvasW: CGFloat, canvasH: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(Color.white)
                .frame(width: 14, height: 14)
                .shadow(color: .black.opacity(0.65), radius: 3)
            Circle()
                .stroke(LiquidTheme.crimson, lineWidth: 2.0)
                .frame(width: 14, height: 14)
        }
        .frame(width: 44, height: 44) // Generous touch target
        .contentShape(Rectangle())
        .position(pt)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { val in
                    if dragStartCrop == nil { dragStartCrop = crop }
                    guard let start = dragStartCrop else { return }

                    let dx = Float(val.translation.width / canvasW)
                    let dy = Float(val.translation.height / canvasH)

                    let startLeft = start.cropX
                    let startRight = start.cropX + start.cropWidth
                    let startTop = 1.0 - start.cropY - start.cropHeight
                    let startBottom = 1.0 - start.cropY

                    var newLeft = startLeft
                    var newRight = startRight
                    var newTop = startTop
                    var newBottom = startBottom

                    switch corner {
                    case .topLeft:
                        newLeft = max(0, min(startRight - minFraction, startLeft + dx))
                        newTop = max(0, min(startBottom - minFraction, startTop + dy))
                    case .topRight:
                        newRight = min(1, max(startLeft + minFraction, startRight + dx))
                        newTop = max(0, min(startBottom - minFraction, startTop + dy))
                    case .bottomLeft:
                        newLeft = max(0, min(startRight - minFraction, startLeft + dx))
                        newBottom = min(1, max(startTop + minFraction, startBottom + dy))
                    case .bottomRight:
                        newRight = min(1, max(startLeft + minFraction, startRight + dx))
                        newBottom = min(1, max(startTop + minFraction, startBottom + dy))
                    }

                    // Enforce locked aspect ratio if preset has a ratio
                    if let targetRatio = start.aspectPreset.ratio {
                        let canvasAspect = Float(canvasW / canvasH)
                        let reqNormRatio = Float(targetRatio) / max(0.05, canvasAspect) // cropW / cropH
                        let wSpan = newRight - newLeft
                        var hSpan = wSpan / max(0.05, reqNormRatio)

                        if hSpan < minFraction {
                            hSpan = minFraction
                        }
                        switch corner {
                        case .topLeft:
                            newTop = max(0, startBottom - hSpan)
                            let actualH = startBottom - newTop
                            newLeft = max(0, startRight - actualH * reqNormRatio)
                        case .topRight:
                            newTop = max(0, startBottom - hSpan)
                            let actualH = startBottom - newTop
                            newRight = min(1, startLeft + actualH * reqNormRatio)
                        case .bottomLeft:
                            newBottom = min(1, startTop + hSpan)
                            let actualH = newBottom - startTop
                            newLeft = max(0, startRight - actualH * reqNormRatio)
                        case .bottomRight:
                            newBottom = min(1, startTop + hSpan)
                            let actualH = newBottom - startTop
                            newRight = min(1, startLeft + actualH * reqNormRatio)
                        }
                    }

                    let finalW = max(minFraction, newRight - newLeft)
                    let finalH = max(minFraction, newBottom - newTop)
                    crop.cropX = max(0, min(1.0 - finalW, newLeft))
                    crop.cropWidth = finalW
                    crop.cropHeight = finalH
                    crop.cropY = max(0, min(1.0 - finalH, 1.0 - newTop - finalH))
                }
                .onEnded { _ in
                    dragStartCrop = nil
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
        )
    }
}
