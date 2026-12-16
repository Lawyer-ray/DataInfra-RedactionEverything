import CoreGraphics
import Foundation
import CORT
import RedactionCore

/// PP-DocLayoutV3 ONNX seal detector via ONNX Runtime C API (spike 2: Core ML NO-GO).
/// Faithful port of backend/scripts/mac_doclayout_detector.py:
///  - preprocess: RGB → resize 800×800 (bicubic) → float32 /255 → NCHW
///  - run ["logits", "pred_boxes"]
///  - postprocess: sigmoid(logits[:, seal_label_id]) >= 0.5 → cx,cy,w,h normalized → top-left x,y,w,h
public final class DocLayoutSealDetector {
    public struct Detection: Sendable {
        public let x: Double, y: Double, width: Double, height: Double
        public let confidence: Double
    }

    let session: OpaquePointer
    let sealLabelID: Int
    let threshold: Double
    static let inputSize = 800

    public init(modelPath: String, threshold: Double = 0.5, threads: Int32 = 4,
                sealLabelID: Int = 20) throws {
        var err = [CChar](repeating: 0, count: 512)
        guard let s = ort_session_create(modelPath, threads, 2, &err, Int32(err.count)) else {
            throw NSError(domain: "DocLayoutSealDetector", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(cString: err)])
        }
        self.session = s
        self.sealLabelID = sealLabelID
        self.threshold = threshold
    }

    deinit { ort_session_destroy(session) }

    /// RGBA8888 top-left origin pixels (width×height×4, R,G,B,A) → resize 800×800 bicubic.
    static func preprocess(pixels: [UInt8], width: Int, height: Int) -> [Float] {
        let size = inputSize
        // Resize via CoreGraphics with high interpolation (bicubic).
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let srcBitmap = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let srcImage = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                               bytesPerRow: width * 4, space: cs, bitmapInfo: CGBitmapInfo(rawValue: srcBitmap),
                               provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        var dst = [UInt8](repeating: 0, count: size * size * 4)
        dst.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: size, height: size, bitsPerComponent: 8,
                                bytesPerRow: size * 4, space: cs,
                                bitmapInfo: CGBitmapInfo(rawValue: srcBitmap))!
            ctx.interpolationQuality = .high
            ctx.draw(srcImage, in: CGRect(x: 0, y: 0, width: size, height: size))
        }
        // NCHW float32 /255
        var out = [Float](repeating: 0, count: 3 * size * size)
        let plane = size * size
        for i in 0..<plane {
            let r = Float(dst[i * 4]) / 255.0
            let g = Float(dst[i * 4 + 1]) / 255.0
            let b = Float(dst[i * 4 + 2]) / 255.0
            out[i] = r
            out[plane + i] = g
            out[2 * plane + i] = b
        }
        return out
    }

    public func detectSeals(pixels: [UInt8], width: Int, height: Int) throws -> [Detection] {
        let input = Self.preprocess(pixels: pixels, width: width, height: height)
        let shape: [Int64] = [1, 3, Int64(Self.inputSize), Int64(Self.inputSize)]
        let logitsCap = 300 * 25, boxesCap = 300 * 4
        var logits = [Float](repeating: 0, count: logitsCap)
        var boxes = [Float](repeating: 0, count: boxesCap)
        var len0 = 0, len1 = 0
        var err = [CChar](repeating: 0, count: 512)
        let rc: Int32 = input.withUnsafeBufferPointer { inbuf in
            shape.withUnsafeBufferPointer { shp in
                logits.withUnsafeMutableBufferPointer { lbuf in
                    boxes.withUnsafeMutableBufferPointer { bbuf in
                        ort_session_run2_f32(session, "pixel_values", shp.baseAddress, Int32(shp.count),
                                             inbuf.baseAddress, size_t(inbuf.count),
                                             "logits", lbuf.baseAddress, size_t(logitsCap), &len0,
                                             "pred_boxes", bbuf.baseAddress, size_t(boxesCap), &len1,
                                             &err, Int32(err.count))
                    }
                }
            }
        }
        if rc != 0 {
            throw NSError(domain: "DocLayoutSealDetector", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: String(cString: err)])
        }
        let numQueries = len0 / 25
        var results: [Detection] = []
        for q in 0..<max(0, numQueries) {
            let raw = Double(logits[q * 25 + sealLabelID])
            let score = 1.0 / (1.0 + exp(-max(-60, min(60, raw))))
            if score < threshold { continue }
            let cx = Double(boxes[q * 4]), cy = Double(boxes[q * 4 + 1])
            let bw = abs(Double(boxes[q * 4 + 2])) * 0.5, bh = abs(Double(boxes[q * 4 + 3])) * 0.5
            let x1 = max(0, min(1, cx - bw)), y1 = max(0, min(1, cy - bh))
            let x2 = max(0, min(1, cx + bw)), y2 = max(0, min(1, cy + bh))
            let w = x2 - x1, h = y2 - y1
            if w <= 0.002 || h <= 0.002 { continue }
            results.append(Detection(x: (x1 * 1e6).rounded() / 1e6, y: (y1 * 1e6).rounded() / 1e6,
                                     width: (w * 1e6).rounded() / 1e6, height: (h * 1e6).rounded() / 1e6,
                                     confidence: (max(0, min(1, score)) * 1e4).rounded() / 1e4))
        }
        return results.sorted { $0.confidence > $1.confidence }
    }
}
