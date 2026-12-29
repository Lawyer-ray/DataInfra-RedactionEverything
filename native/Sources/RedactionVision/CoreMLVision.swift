import CoreGraphics
import CoreML
import Foundation
import ImageIO
import RedactionCore

/// Core ML vision models (spike 2 GO): PP-LCNet doc orientation, YOLO11n signature,
/// YOLOWorld v2 (40 baked prompts). Models are compiled `.mlmodelc` bundles under
/// `native/models/vision/compiled/` (script: native/scripts/compile-models.sh).
public struct VisionBox: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    public let confidence: Double
    public let category: String
    public init(x: Double, y: Double, width: Double, height: Double, confidence: Double, category: String) {
        self.x = x; self.y = y; self.width = width; self.height = height
        self.confidence = confidence; self.category = category
    }
}

public enum CoreMLVisionError: Error, CustomStringConvertible {
    case modelMissing(String)
    case featureMissing(String)
    case inference(String)
    public var description: String {
        switch self {
        case .modelMissing(let m): return "model missing: \(m)"
        case .featureMissing(let m): return "feature missing: \(m)"
        case .inference(let m): return "inference failed: \(m)"
        }
    }
}

// MARK: - Shared image helpers

public enum VisionImage {
    /// Decode data → CGImage.
    public static func cgImage(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// RGBA8888 (top-left origin) from CGImage.
    public static func rgba(_ cg: CGImage) -> (pixels: [UInt8], width: Int, height: Int) {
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

    /// Bilinear-ish resize RGBA via CoreGraphics.
    static func resizeRGBA(_ pixels: [UInt8], width: Int, height: Int, tw: Int, th: Int) -> [UInt8] {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue)
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let src = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                          bytesPerRow: width * 4, space: cs, bitmapInfo: info, provider: provider,
                          decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        var out = [UInt8](repeating: 0, count: tw * th * 4)
        out.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: tw, height: th, bitsPerComponent: 8,
                                bytesPerRow: tw * 4, space: cs, bitmapInfo: info)!
            ctx.interpolationQuality = .high
            ctx.draw(src, in: CGRect(x: 0, y: 0, width: tw, height: th))
        }
        return out
    }

    /// Letterbox RGBA into square `size` with pad value 114 (ultralytics LetterBox auto=False, scaleup=True, stride=32).
    static func letterbox(_ pixels: [UInt8], width: Int, height: Int, size: Int) -> (pixels: [UInt8], scale: Double, padX: Double, padY: Double, unpadW: Int, unpadH: Int) {
        // stride=32 padding computed like ultralytics: r = size / max(h, w); new_unpad = round
        let r = Double(size) / Double(max(width, height))
        let unpadW = Int((Double(height) * 0 + Double(width) * r).rounded())
        let unpadH = Int((Double(height) * r).rounded())
        let dw = Double(size - unpadW) / 2.0
        let dh = Double(size - unpadH) / 2.0
        let top = Int(dh.rounded(.down)), bottom = Int(dh.rounded(.down))
        let left = Int(dw.rounded(.down)), right = Int(dw.rounded(.down))
        let resized = resizeRGBA(pixels, width: width, height: height, tw: max(1, unpadW), th: max(1, unpadH))
        var out = [UInt8](repeating: 114, count: size * size * 4)
        // alpha = 255 for padded area
        for i in 0..<(size * size) { out[i * 4 + 3] = 255 }
        let copyW = min(unpadW, size - left - right), copyH = min(unpadH, size - top - bottom)
        if copyW > 0 && copyH > 0 {
            for y in 0..<copyH {
                let srcRow = y * unpadW * 4
                let dstRow = ((y + top) * size + left) * 4
                out[dstRow..<(dstRow + copyW * 4)] = resized[srcRow..<(srcRow + copyW * 4)]
            }
        }
        return (out, r, Double(left), Double(top), unpadW, unpadH)
    }

    /// Build MLMultiArray NCHW float32 from RGBA (RGB / 255.0).
    static func nchwFloat32(_ pixels: [UInt8], width: Int, height: Int) throws -> MLMultiArray {
        let arr = try MLMultiArray(shape: [1, 3, NSNumber(value: height), NSNumber(value: width)], dataType: .float32)
        let ptr = arr.dataPointer.bindMemory(to: Float.self, capacity: 3 * width * height)
        let plane = width * height
        for i in 0..<plane {
            ptr[i] = Float(pixels[i * 4]) / 255.0
            ptr[plane + i] = Float(pixels[i * 4 + 1]) / 255.0
            ptr[2 * plane + i] = Float(pixels[i * 4 + 2]) / 255.0
        }
        return arr
    }
}

// MARK: - Doc orientation (PP-LCNet)

public final class DocOrientationClassifier {
    public struct Result: Sendable { public let angle: Int; public let confidence: Double }
    let model: MLModel

    public init(modelPath: String) throws {
        guard FileManager.default.fileExists(atPath: modelPath) else {
            throw CoreMLVisionError.modelMissing(modelPath)
        }
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .all
        self.model = try MLModel(contentsOf: URL(fileURLWithPath: modelPath), configuration: cfg)
    }

    static let mean: [Double] = [0.485, 0.456, 0.406]
    static let std: [Double] = [0.229, 0.224, 0.225]
    static let angles = [0, 90, 180, 270]
    static let minConf = 0.35

    /// Resize short side to 256, center-crop 224, ImageNet-normalize, NCHW.
    static func preprocess(_ pixels: [UInt8], width: Int, height: Int) throws -> MLMultiArray {
        let size = 224
        let shortSide = min(width, height)
        let scale = 256.0 / Double(shortSide)
        let nw = max(1, Int((Double(width) * scale).rounded()))
        let nh = max(1, Int((Double(height) * scale).rounded()))
        let resized = VisionImage.resizeRGBA(pixels, width: width, height: height, tw: nw, th: nh)
        let left = max(0, (nw - size) / 2), top = max(0, (nh - size) / 2)
        let arr = try MLMultiArray(shape: [1, 3, NSNumber(value: size), NSNumber(value: size)], dataType: .float32)
        let ptr = arr.dataPointer.bindMemory(to: Float.self, capacity: 3 * size * size)
        let plane = size * size
        for y in 0..<size {
            for x in 0..<size {
                let sx = min(nw - 1, left + x), sy = min(nh - 1, top + y)
                let p = (sy * nw + sx) * 4
                let r = Double(resized[p]) / 255.0, g = Double(resized[p + 1]) / 255.0, b = Double(resized[p + 2]) / 255.0
                let idx = y * size + x
                ptr[idx] = Float((r - Self.mean[0]) / Self.std[0])
                ptr[plane + idx] = Float((g - Self.mean[1]) / Self.std[1])
                ptr[2 * plane + idx] = Float((b - Self.mean[2]) / Self.std[2])
            }
        }
        return arr
    }

    public func predict(pixels: [UInt8], width: Int, height: Int) throws -> Result {
        let input = try Self.preprocess(pixels, width: width, height: height)
        let provider = try MLDictionaryFeatureProvider(dictionary: ["x": MLFeatureValue(multiArray: input)])
        let out = try model.prediction(from: provider)
        guard let scores = out.featureValue(for: "scores")?.multiArrayValue else {
            throw CoreMLVisionError.featureMissing("scores")
        }
        var vals = [Double](repeating: 0, count: 4)
        for i in 0..<4 { vals[i] = scores[i].doubleValue }
        let mx = vals.max() ?? 0
        let exps = vals.map { exp($0 - mx) }
        let sum = exps.reduce(0, +)
        let probs = exps.map { $0 / max(sum, 1e-9) }
        guard let bestIdx = probs.enumerated().max(by: { $0.element < $1.element })?.offset else { return Result(angle: 0, confidence: 0) }
        let conf = probs[bestIdx]
        if conf < Self.minConf { return Result(angle: 0, confidence: conf) }
        return Result(angle: Self.angles[bestIdx], confidence: conf)
    }
}

// MARK: - YOLO NMS pipelines (signature + YOLOWorld)

public final class YOLOGate: @unchecked Sendable {
    let model: MLModel
    public let inputSize: Int
    let categoryForClass: (Int) -> String?

    init(modelPath: String, inputSize: Int, categoryForClass: @escaping (Int) -> String?) throws {
        guard FileManager.default.fileExists(atPath: modelPath) else {
            throw CoreMLVisionError.modelMissing(modelPath)
        }
        let cfg = MLModelConfiguration()
        // On macOS 26.5 the 1024px signature NMS pipeline can abort in the
        // MPSGraph MLIR pass on first prediction. Swift cannot catch that
        // assertion. Keep YOLO on the Neural Engine and CPU instead.
        cfg.computeUnits = .cpuAndNeuralEngine
        self.model = try MLModel(contentsOf: URL(fileURLWithPath: modelPath), configuration: cfg)
        self.inputSize = inputSize
        self.categoryForClass = categoryForClass
    }

    /// Run NMS pipeline; returns boxes in normalized top-left (x,y,w,h).
    public func detect(pixels: [UInt8], width: Int, height: Int,
                       conf: Double, iou: Double = 0.7) throws -> [VisionBox] {
        // letterbox (pipeline expects the already-letterboxed image); keep the unmap
        // parameters to convert canvas-normalized xywh back to original-image normalized.
        let (lb, _, padX, padY, unpadW, unpadH) = VisionImage.letterbox(pixels, width: width, height: height, size: inputSize)
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue)
        let provider = CGDataProvider(data: Data(lb) as CFData)!
        let cg = CGImage(width: inputSize, height: inputSize, bitsPerComponent: 8, bitsPerPixel: 32,
                         bytesPerRow: inputSize * 4, space: cs, bitmapInfo: info, provider: provider,
                         decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let input = try MLDictionaryFeatureProvider(dictionary: [
            "image": MLFeatureValue(cgImage: cg, pixelsWide: inputSize, pixelsHigh: inputSize, pixelFormatType: kCVPixelFormatType_32BGRA, options: nil),
            "iouThreshold": MLFeatureValue(double: iou),
            "confidenceThreshold": MLFeatureValue(double: conf),
        ])
        let out = try model.prediction(from: input)
        guard let confArr = out.featureValue(for: "confidence")?.multiArrayValue,
              let coordArr = out.featureValue(for: "coordinates")?.multiArrayValue else {
            throw CoreMLVisionError.featureMissing("confidence/coordinates")
        }
        // confidence shape [N, 80], coordinates [N, 4] normalized xywh in the LETTERBOXED
        // canvas (0..1). Unmap back to original-image normalized coordinates.
        let n = confArr.shape[0].intValue
        let canvas = Double(inputSize)
        let ow = Double(max(1, unpadW)), oh = Double(max(1, unpadH))
        var results: [VisionBox] = []
        for i in 0..<n {
            var bestCls = -1; var bestConf = 0.0
            let width80 = confArr.shape.count > 1 ? confArr.shape[1].intValue : 80
            for c in 0..<width80 {
                let v = confArr[i * width80 + c].doubleValue
                if v > bestConf { bestConf = v; bestCls = c }
            }
            guard bestConf > 0, let cat = categoryForClass(bestCls) else { continue }
            let cx = coordArr[i * 4].doubleValue, cy = coordArr[i * 4 + 1].doubleValue
            let w = coordArr[i * 4 + 2].doubleValue, h = coordArr[i * 4 + 3].doubleValue
            // canvas-normalized → canvas px → remove pad → divide by un-padded size
            let x1 = max(0.0, min(1.0, ((cx - w / 2) * canvas - padX) / ow))
            let y1 = max(0.0, min(1.0, ((cy - h / 2) * canvas - padY) / oh))
            let x2 = max(0.0, min(1.0, ((cx + w / 2) * canvas - padX) / ow))
            let y2 = max(0.0, min(1.0, ((cy + h / 2) * canvas - padY) / oh))
            let bx = x2 - x1, by = y2 - y1
            if bx <= 0.002 || by <= 0.002 { continue }
            results.append(VisionBox(x: x1, y: y1, width: bx, height: by,
                                     confidence: bestConf, category: cat))
        }
        return results
    }
}

/// Signature YOLO11n (single class "signature").
public func makeSignatureDetector(modelPath: String) throws -> YOLOGate {
    try YOLOGate(modelPath: modelPath, inputSize: 1024) { cls in cls == 0 ? "signature" : nil }
}

/// YOLOWorld v2 with the 40 baked prompts (native/models/vision/yoloworld_prompts.json).
public func makeYOLOWorldDetector(modelPath: String, promptsPath: String) throws -> YOLOGate {
    let data = try Data(contentsOf: URL(fileURLWithPath: promptsPath))
    let prompts = try JSONDecoder().decode([String].self, from: data)
    return try YOLOGate(modelPath: modelPath, inputSize: 640) { cls in
        cls >= 0 && cls < prompts.count ? prompts[cls] : nil
    }
}
