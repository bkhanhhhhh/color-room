import Foundation
import CoreGraphics
import UIKit

public enum FrameRenderer {
    /// Applies slender analog film border, Polaroid EXIF, 35mm sprocket frame, and/or glowing analog date stamp
    public static func apply(
        to cgImage: CGImage,
        frame: FrameSettings,
        metadata: EXIFMetadata
    ) -> CGImage {
        guard frame.style != .none || frame.showDateStamp else { return cgImage }

        let imgW = CGFloat(cgImage.width)
        let imgH = CGFloat(cgImage.height)
        let baseSide = min(imgW, imgH)
        let pad = max(6, baseSide * CGFloat(frame.borderThickness))

        let topPad: CGFloat
        let sidePad: CGFloat
        let bottomPad: CGFloat
        let bgColor: UIColor
        let textColor: UIColor
        let subTextColor: UIColor
        var drawInnerKeyline = false
        var draw35mmSprockets = false
        var drawLeicaDot = false

        switch frame.style {
        case .none:
            topPad = 0; sidePad = 0; bottomPad = 0
            bgColor = .clear
            textColor = .white; subTextColor = .lightGray

        case .thinWhite:
            // Delicate, crisp fine-art film white border
            let slim = max(5, pad * 0.72)
            topPad = slim; sidePad = slim; bottomPad = slim
            bgColor = UIColor(white: 0.985, alpha: 1)
            textColor = UIColor(white: 0.15, alpha: 1)
            subTextColor = UIColor(white: 0.45, alpha: 1)
            drawInnerKeyline = true

        case .creamPaper:
            // Warm archival darkroom fiber paper border
            let slim = max(6, pad * 0.85)
            topPad = slim; sidePad = slim; bottomPad = slim
            bgColor = UIColor(red: 0.972, green: 0.960, blue: 0.938, alpha: 1)
            textColor = UIColor(white: 0.16, alpha: 1)
            subTextColor = UIColor(white: 0.44, alpha: 1)
            drawInnerKeyline = true

        case .minimalEXIF:
            // Slender gallery white border + ultra-clean minimal bottom EXIF strip
            let slim = max(6, pad * 0.78)
            topPad = slim; sidePad = slim
            bottomPad = frame.showEXIFCaption ? max(slim * 2.4, baseSide * 0.068) : slim
            bgColor = UIColor(white: 0.985, alpha: 1)
            textColor = UIColor(white: 0.12, alpha: 1)
            subTextColor = UIColor(white: 0.46, alpha: 1)
            drawInnerKeyline = true
            drawLeicaDot = true

        case .polaroidEXIF:
            topPad = pad * 0.95; sidePad = pad * 0.95
            bottomPad = max(pad * 3.4, baseSide * 0.165)
            bgColor = UIColor(red: 0.98, green: 0.975, blue: 0.96, alpha: 1)
            textColor = UIColor(white: 0.10, alpha: 1)
            subTextColor = UIColor(white: 0.42, alpha: 1)
            drawInnerKeyline = true

        case .film35mm:
            // Authentic 35mm black negative border with sprocket holes & amber edge code
            let strip = max(24, baseSide * 0.088)
            topPad = strip; bottomPad = strip
            sidePad = max(8, baseSide * 0.022)
            bgColor = UIColor(red: 0.06, green: 0.055, blue: 0.055, alpha: 1)
            textColor = UIColor(red: 0.95, green: 0.64, blue: 0.24, alpha: 0.92)
            subTextColor = UIColor(red: 0.95, green: 0.64, blue: 0.24, alpha: 0.72)
            draw35mmSprockets = true

        case .blackBorder:
            let slim = max(6, pad * 0.80)
            topPad = slim; sidePad = slim
            bottomPad = frame.showEXIFCaption ? max(slim * 2.2, baseSide * 0.068) : slim
            bgColor = UIColor(white: 0.05, alpha: 1)
            textColor = UIColor(white: 0.92, alpha: 1)
            subTextColor = UIColor(white: 0.56, alpha: 1)

        case .cinemaLetterbox:
            topPad = max(pad * 2.0, imgH * 0.10)
            bottomPad = max(pad * 2.0, imgH * 0.10)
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
            if frame.style != .none {
                bgColor.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: totalW, height: totalH))
            }

            let photoRect = CGRect(x: sidePad, y: topPad, width: imgW, height: imgH)
            UIImage(cgImage: cgImage).draw(in: photoRect)

            // Ultra-subtle darkroom print keyline around photo edge
            if drawInnerKeyline {
                let keyline = UIColor.black.withAlphaComponent(0.08)
                keyline.setStroke()
                let path = UIBezierPath(rect: photoRect)
                path.lineWidth = max(1.0, baseSide * 0.0012)
                path.stroke()
            }

            // Analog Quartz Date Stamp ('26 12 30) in bottom-right of photo
            if frame.showDateStamp {
                drawAnalogDateStamp(in: photoRect, metadata: metadata, cgCtx: ctx.cgContext)
            }

            // Authentic 35mm film sprocket holes & Kodak/ColorRoom edge markings
            if draw35mmSprockets {
                drawSprockets(totalW: CGFloat(totalW), totalH: CGFloat(totalH), stripH: topPad, cgCtx: ctx.cgContext, amber: textColor)
            }

            // Editorial EXIF caption on bottom border
            if frame.showEXIFCaption && !draw35mmSprockets && frame.style != .none && frame.style != .thinWhite && frame.style != .creamPaper && bottomPad >= 22 {
                let titleFontSize = max(10, min(bottomPad * 0.27, baseSide * 0.022))
                let subFontSize = max(8.5, titleFontSize * 0.80)

                let cameraTitle = metadata.cameraDisplay == "Camera không rõ" ? "COLORROOM 35MM" : metadata.cameraDisplay.uppercased()
                let specs = metadata.summaryLine

                let titleAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: titleFontSize, weight: .semibold),
                    .foregroundColor: textColor,
                    .kern: titleFontSize * 0.14
                ]
                let subAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: subFontSize, weight: .regular),
                    .foregroundColor: subTextColor
                ]

                let titleSize = (cameraTitle as NSString).size(withAttributes: titleAttrs)
                let subSize = (specs as NSString).size(withAttributes: subAttrs)
                let gap = max(2, titleFontSize * 0.2)
                let totalTextH = titleSize.height + subSize.height + gap
                let startY = topPad + imgH + (bottomPad - totalTextH) / 2.0

                let titleX = (CGFloat(totalW) - titleSize.width) / 2.0
                if drawLeicaDot {
                    let dotR = max(3.5, titleFontSize * 0.30)
                    let dotRect = CGRect(x: titleX - dotR * 2.6, y: startY + (titleSize.height - dotR * 2) / 2.0, width: dotR * 2, height: dotR * 2)
                    UIColor(red: 0.90, green: 0.22, blue: 0.22, alpha: 1).setFill()
                    UIBezierPath(ovalIn: dotRect).fill()
                }

                (cameraTitle as NSString).draw(at: CGPoint(x: titleX, y: startY), withAttributes: titleAttrs)
                (specs as NSString).draw(
                    at: CGPoint(x: (CGFloat(totalW) - subSize.width) / 2.0, y: startY + titleSize.height + gap),
                    withAttributes: subAttrs
                )
            }
        }
        return uiImage.cgImage ?? cgImage
    }

    private static func drawAnalogDateStamp(in rect: CGRect, metadata: EXIFMetadata, cgCtx: CGContext) {
        let stampText: String
        if let raw = metadata.dateTaken, raw.count >= 10 {
            // EXIF format "YYYY:MM:DD HH:MM:SS" -> "'YY MM DD"
            let yy = raw.dropFirst(2).prefix(2)
            let mm = raw.dropFirst(5).prefix(2)
            let dd = raw.dropFirst(8).prefix(2)
            stampText = "'\(yy) \(mm) \(dd)"
        } else {
            let df = DateFormatter()
            df.dateFormat = "'yy MM dd"
            stampText = df.string(from: Date())
        }

        let fontSize = max(14, min(rect.width, rect.height) * 0.036)
        let font = UIFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold)
        let color = UIColor(red: 1.0, green: 0.42, blue: 0.14, alpha: 0.92)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .kern: fontSize * 0.08
        ]
        let size = (stampText as NSString).size(withAttributes: attrs)
        let marginX = rect.width * 0.045
        let marginY = rect.height * 0.042
        let pt = CGPoint(x: rect.maxX - size.width - marginX, y: rect.maxY - size.height - marginY)

        cgCtx.saveGState()
        cgCtx.setShadow(offset: .zero, blur: fontSize * 0.35, color: UIColor(red: 1.0, green: 0.28, blue: 0.05, alpha: 0.85).cgColor)
        (stampText as NSString).draw(at: pt, withAttributes: attrs)
        cgCtx.restoreGState()
    }

    private static func drawSprockets(totalW: CGFloat, totalH: CGFloat, stripH: CGFloat, cgCtx: CGContext, amber: UIColor) {
        let holeW = stripH * 0.42
        let holeH = stripH * 0.44
        let spacing = stripH * 0.95
        let count = max(4, Int(totalW / spacing))
        let startX = (totalW - CGFloat(count - 1) * spacing - holeW) / 2.0

        UIColor(white: 0.92, alpha: 0.92).setFill()
        for i in 0..<count {
            let x = startX + CGFloat(i) * spacing
            let topRect = CGRect(x: x, y: stripH * 0.20, width: holeW, height: holeH)
            let botRect = CGRect(x: x, y: totalH - stripH * 0.64, width: holeW, height: holeH)
            UIBezierPath(roundedRect: topRect, cornerRadius: holeH * 0.20).fill()
            UIBezierPath(roundedRect: botRect, cornerRadius: holeH * 0.20).fill()
        }

        let fontSize = max(9, stripH * 0.22)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedSystemFont(ofSize: fontSize, weight: .bold),
            .foregroundColor: amber,
            .kern: fontSize * 0.16
        ]
        ("COLORROOM 400 · 36A" as NSString).draw(at: CGPoint(x: totalW * 0.06, y: totalH - stripH * 0.94), withAttributes: attrs)
        ("DX 400" as NSString).draw(at: CGPoint(x: totalW * 0.82, y: stripH * 0.72), withAttributes: attrs)
    }
}
