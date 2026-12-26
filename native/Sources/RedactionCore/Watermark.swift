import CoreGraphics
import CoreText
import Foundation
import AppKit

/// Output watermark (port of backend/app/services/redaction/watermark.py):
/// tiled, rotated (30°), grey, 14–16% alpha overlay text on raster images and
/// on the raster pages of a redacted PDF (the native PDF pipeline is raster
/// rebuild, so watermarking = overlay on pixels before encoding).
public enum Watermark {
    public static let angleDegrees = 30.0
    public static let pdfOpacity = 0.14
    public static let imageAlpha = 0.16
    public static let gray: (CGFloat, CGFloat, CGFloat) = (0.45, 0.45, 0.45)

    /// Overlay the tiled watermark text on an RGBA8888 buffer (in place).
    public static func apply(to pixels: inout [UInt8], width: Int, height: Int, text: String, alpha: Double = imageAlpha) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return }
        guard let cg = makeOverlay(width: width, height: height, text: cleaned, alpha: alpha) else { return }
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
        var overlay = [UInt8](repeating: 0, count: width * height * 4)
        overlay.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: cs, bitmapInfo: info)!
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        // composite overlay over pixels (source-over)
        for i in 0..<(width * height) {
            let oa = Double(overlay[i * 4 + 3]) / 255.0
            if oa <= 0 { continue }
            for c in 0..<3 {
                let dst = Double(pixels[i * 4 + c])
                let src = Double(overlay[i * 4 + c])
                pixels[i * 4 + c] = UInt8(max(0, min(255, src * oa + dst * (1 - oa))))
            }
        }
    }

    static func makeOverlay(width: Int, height: Int, text: String, alpha: Double) -> CGImage? {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: cs, bitmapInfo: info) else { return nil }
        let font = CTFontCreateWithName("PingFang SC" as CFString, max(18, CGFloat(min(width, height)) / 16.0), nil)
        let color = CGColor(red: gray.0, green: gray.1, blue: gray.2, alpha: CGFloat(alpha))
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        let attr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attr)
        let bounds = CTLineGetBoundsWithOptions(line, [])
        let textW = max(40, bounds.width + 16), textH = bounds.height + 10
        let stepX = textW + max(60, textW / 2)
        let stepY = textH + max(50, textH / 2)
        let angle = CGFloat(angleDegrees * .pi / 180.0)
        var row = 0
        var y = -textH
        while y < CGFloat(height) + textH {
            var x = -textW + CGFloat(row % 2) * (stepX / 2)
            while x < CGFloat(width) + textW {
                ctx.saveGState()
                ctx.translateBy(x: x, y: CGFloat(height) - y)
                ctx.rotate(by: -angle)
                ctx.textPosition = .zero
                CTLineDraw(line, ctx)
                ctx.restoreGState()
                x += stepX
            }
            y += stepY
            row += 1
        }
        return ctx.makeImage()
    }
}
