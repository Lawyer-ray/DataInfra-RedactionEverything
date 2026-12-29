import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Port of the image-effect core of `backend/app/services/vision_service.py`
/// (`_apply_region_effect`, `_apply_box_effect`) and
/// `backend/app/services/redaction/image_redactor.py` (`prepare_image_redaction`).
public enum ImageRedactionMethod: String, Sendable {
    case mosaic, blur, fill, blackout
}

public struct ImageRedactionOptions: Sendable {
    public var method: ImageRedactionMethod
    public var strength: Int
    public var fillColor: String
    public init(method: ImageRedactionMethod = .mosaic, strength: Int = 75, fillColor: String = "#000000") {
        self.method = method; self.strength = strength; self.fillColor = fillColor
    }
}

public struct ImageBox: Sendable {
    public let left: Int
    public let top: Int
    public let right: Int
    public let bottom: Int
    public init(left: Int, top: Int, right: Int, bottom: Int) {
        self.left = left; self.top = top; self.right = right; self.bottom = bottom
    }
}

public enum ImageRedaction {
    // Oracle constants (vision_service.py)
    static let strengthMax = 100
    static let mosaicBlockMin = 8
    static let mosaicBlockBase = 4
    static let mosaicBlockEdgeRatio = 0.6
    static let blurRadiusBase = 1
    static let blurRadiusMaxSpan = 24

    /// oracle `_apply_region_effect` for one integer-pixel rect on a mutable RGB/RGBA buffer.
    public static func applyRegion(pixels: inout [UInt8], width: Int, height: Int,
                                   channels: Int, // 4 = RGBA/BGRA order given by `bgra`
                                   x1 rawX1: Int, y1 rawY1: Int, x2 rawX2: Int, y2 rawY2: Int,
                                   options: ImageRedactionOptions,
                                   bgra: Bool) {
        let x1 = max(0, min(width, rawX1)), y1 = max(0, min(height, rawY1))
        let x2 = max(0, min(width, rawX2)), y2 = max(0, min(height, rawY2))
        if x2 <= x1 || y2 <= y1 { return }
        let w = x2 - x1, h = y2 - y1
        let s = max(1, min(strengthMax, options.strength))
        let offR = bgra ? 2 : 0, offB = bgra ? 0 : 2

        switch options.method {
        case .fill, .blackout:
            let rgb = options.method == .blackout ? (0, 0, 0) : hexToRGB(options.fillColor) ?? (0, 0, 0)
            for y in y1..<y2 {
                let row = y * width * channels
                for x in x1..<x2 {
                    let p = row + x * channels
                    pixels[p + offR] = UInt8(rgb.0)
                    pixels[p + 1] = UInt8(rgb.1)
                    pixels[p + offB] = UInt8(rgb.2)
                    if channels == 4 { pixels[p + 3] = 255 }
                }
            }
        case .mosaic:
            let minEdge = min(w, h)
            var block = max(mosaicBlockMin, Int(Double(mosaicBlockBase) + (Double(s) / Double(strengthMax)) * Double(minEdge) * mosaicBlockEdgeRatio))
            block = min(block, max(1, minEdge))
            let smallW = max(1, w / block), smallH = max(1, h / block)
            // BOX downsample → NEAREST upsample (area averaging per block)
            var small = [Double](repeating: 0, count: smallW * smallH * channels)
            var counts = [Int](repeating: 0, count: smallW * smallH)
            for y in 0..<h {
                let sy = min(smallH - 1, y * smallH / h)
                for x in 0..<w {
                    let sx = min(smallW - 1, x * smallW / w)
                    let src = ((y1 + y) * width + (x1 + x)) * channels
                    let dst = (sy * smallW + sx) * channels
                    for c in 0..<channels { small[dst + c] += Double(pixels[src + c]) }
                    counts[sy * smallW + sx] += 1
                }
            }
            for i in 0..<(smallW * smallH) {
                let cnt = max(1, counts[i])
                for c in 0..<channels { small[i * channels + c] /= Double(cnt) }
            }
            for y in 0..<h {
                let sy = min(smallH - 1, y * smallH / h)
                for x in 0..<w {
                    let sx = min(smallW - 1, x * smallW / w)
                    let dst = ((y1 + y) * width + (x1 + x)) * channels
                    let src = (sy * smallW + sx) * channels
                    for c in 0..<channels { pixels[dst + c] = UInt8(max(0, min(255, small[src + c].rounded()))) }
                }
            }
        case .blur:
            // Optional: box blur approximating Gaussian radius (only used when explicitly requested).
            let radius = max(1, Int(Double(blurRadiusBase) + (Double(s) / Double(strengthMax)) * Double(blurRadiusMaxSpan)))
            // Sliding box filter with edge replication. Snapshot only the ROI
            // and round once after both passes to preserve the original pixels.
            let rowSize = w * channels
            var source = [UInt8]()
            source.reserveCapacity(h * rowSize)
            for y in y1..<y2 {
                let start = (y * width + x1) * channels
                source.append(contentsOf: pixels[start..<(start + rowSize)])
            }
            let area = (2 * radius + 1) * (2 * radius + 1)
            var columns = [Int](repeating: 0, count: rowSize)
            for dy in -radius...radius {
                let row = min(h - 1, max(0, dy)) * rowSize
                for i in 0..<rowSize { columns[i] += Int(source[row + i]) }
            }
            for y in 0..<h {
                let start = ((y + y1) * width + x1) * channels
                for c in 0..<channels {
                    var sum = 0
                    for dx in -radius...radius {
                        sum += columns[min(w - 1, max(0, dx)) * channels + c]
                    }
                    for x in 0..<w {
                        pixels[start + x * channels + c] = UInt8(sum / area)
                        sum += columns[min(w - 1, x + radius + 1) * channels + c]
                             - columns[max(0, x - radius) * channels + c]
                    }
                }
                let add = min(h - 1, y + radius + 1) * rowSize
                let drop = max(0, y - radius) * rowSize
                for i in 0..<rowSize {
                    columns[i] += Int(source[add + i]) - Int(source[drop + i])
                }
            }
        }
    }

    public static func hexToRGB(_ s: String) -> (Int, Int, Int)? {
        var v = s.trimmingCharacters(in: .whitespaces)
        if v.hasPrefix("#") { v.removeFirst() }
        guard v.count == 6, let n = Int(v, radix: 16) else { return nil }
        return ((n >> 16) & 0xFF, (n >> 8) & 0xFF, n & 0xFF)
    }

    // MARK: - Image file IO (RGBA byte access via CoreGraphics)

    public static func decodeRGBA(data: Data) -> (pixels: [UInt8], width: Int, height: Int)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(src) > 0 else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let orientation = (props?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let cg: CGImage
        if (2...8).contains(orientation) {
            // Vision returns upright coordinates. Bake EXIF rotation/mirroring
            // into the full-resolution pixels used by both review and export.
            guard let width = props?[kCGImagePropertyPixelWidth] as? Int,
                  let height = props?[kCGImagePropertyPixelHeight] as? Int else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(width, height),
            ]
            guard let upright = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
            cg = upright
        } else {
            guard let original = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
            cg = original
        }
        let w = cg.width, h = cg.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        buf.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w * 4, space: cs, bitmapInfo: CGBitmapInfo(rawValue: info))!
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return (buf, w, h)
    }

    public static func encodeRGBA(_ pixels: [UInt8], width: Int, height: Int, type: UTType) -> Data? {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        guard let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                               bytesPerRow: width * 4, space: cs, bitmapInfo: CGBitmapInfo(rawValue: info),
                               provider: provider, decode: nil, shouldInterpolate: false,
                               intent: .defaultIntent) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.88]
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    /// Apply normalized boxes (x,y,width,height in 0..1, top-left) to RGBA pixels in place.
    public static func applyBoxes(pixels: inout [UInt8], width: Int, height: Int,
                                  boxes: [(x: Double, y: Double, width: Double, height: Double)],
                                  options: ImageRedactionOptions) {
        for b in boxes {
            let x1 = Int(b.x * Double(width)), y1 = Int(b.y * Double(height))
            let x2 = Int((b.x + b.width) * Double(width)), y2 = Int((b.y + b.height) * Double(height))
            applyRegion(pixels: &pixels, width: width, height: height, channels: 4,
                        x1: x1, y1: y1, x2: x2, y2: y2, options: options, bgra: false)
        }
    }
}
