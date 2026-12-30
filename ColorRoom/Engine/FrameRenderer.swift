import Foundation
import CoreGraphics
import UIKit

public enum FrameRenderer {
    /// Applies optional darkroom border / Polaroid EXIF frame onto a CGImage
    public static func apply(
        to cgImage: CGImage,
        frame: FrameSettings,
        metadata: EXIFMetadata
    ) -> CGImage {
        guard frame.style != .none else { return cgImage }

        let imgW = CGFloat(cgImage.width)
        let imgH = CGFloat(cgImage.height)
        let baseSide = min(imgW, imgH)
        let pad = max(8, baseSide * CGFloat(frame.borderThickness))

        let topPad: CGFloat
        let sidePad: CGFloat
        let bottomPad: CGFloat
        let bgColor: UIColor
        let textColor: UIColor
        let subTextColor: UIColor

        switch frame.style {
        case .none:
            return cgImage
        case .whiteBorder:
            topPad = pad; sidePad = pad
            bottomPad = frame.showEXIFCaption ? max(pad * 1.9, baseSide * 0.085) : pad
            bgColor = UIColor(white: 0.97, alpha: 1)
            textColor = UIColor(white: 0.12, alpha: 1)
            subTextColor = UIColor(white: 0.42, alpha: 1)
        case .blackBorder:
            topPad = pad; sidePad = pad
            bottomPad = frame.showEXIFCaption ? max(pad * 1.9, baseSide * 0.085) : pad
            bgColor = UIColor(white: 0.06, alpha: 1)
            textColor = UIColor(white: 0.92, alpha: 1)
            subTextColor = UIColor(white: 0.58, alpha: 1)
        case .polaroidEXIF:
            topPad = pad * 0.9; sidePad = pad * 0.9
            bottomPad = max(pad * 3.2, baseSide * 0.16)
            bgColor = UIColor(red: 0.98, green: 0.975, blue: 0.96, alpha: 1)
            textColor = UIColor(white: 0.10, alpha: 1)
            subTextColor = UIColor(white: 0.42, alpha: 1)
        case .cinemaLetterbox:
            topPad = max(pad * 1.8, imgH * 0.10)
            bottomPad = max(pad * 1.8, imgH * 0.10)
            sidePad = 0
            bgColor = .black
            textColor = UIColor(white: 0.88, alpha: 0.9)
            subTextColor = UIColor(white: 0.55, alpha: 0.85)
        }

        let totalW = Int(imgW + sidePad * 2)
        let totalH = Int(imgH + topPad + bottomPad)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: totalW, height: totalH), format: format)
        let uiImage = renderer.image { ctx in
            bgColor.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: totalW, height: totalH))

            // Draw photo upright
            let photoRect = CGRect(x: sidePad, y: topPad, width: imgW, height: imgH)
            UIImage(cgImage: cgImage).draw(in: photoRect)

            // Draw editorial EXIF watermark on bottom border
            if frame.showEXIFCaption && bottomPad >= 28 {
                let titleFontSize = max(12, min(bottomPad * 0.28, baseSide * 0.026))
                let subFontSize = max(10, titleFontSize * 0.78)

                let cameraTitle = metadata.cameraDisplay == "Camera không rõ" ? "COLORROOM FILM" : metadata.cameraDisplay.uppercased()
                let specs = metadata.summaryLine

                let titleAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: titleFontSize, weight: .semibold),
                    .foregroundColor: textColor,
                    .kern: titleFontSize * 0.12
                ]
                let subAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: subFontSize, weight: .regular),
                    .foregroundColor: subTextColor
                ]

                let titleSize = (cameraTitle as NSString).size(withAttributes: titleAttrs)
                let subSize = (specs as NSString).size(withAttributes: subAttrs)
                let totalTextH = titleSize.height + subSize.height + 4
                let startY = topPad + imgH + (bottomPad - totalTextH) / 2.0

                (cameraTitle as NSString).draw(
                    at: CGPoint(x: (CGFloat(totalW) - titleSize.width) / 2.0, y: startY),
                    withAttributes: titleAttrs
                )
                (specs as NSString).draw(
                    at: CGPoint(x: (CGFloat(totalW) - subSize.width) / 2.0, y: startY + titleSize.height + 4),
                    withAttributes: subAttrs
                )
            }
        }
        return uiImage.cgImage ?? cgImage
    }
}
