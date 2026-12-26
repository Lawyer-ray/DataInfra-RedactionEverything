import CoreGraphics
import Foundation
import RedactionCore

/// Native visual-features pipeline: mirrors backend/scripts/mac_visual_server.py
/// `_detect_sync` + backend vision_service post-filters.
///   orientation auto-rotate (PP-LCNet, if model present)
///   → Apple Vision faces / barcodes / card proposals (+ doc segmentation)
///   → signature YOLO11n (ink gate)
///   → PP-DocLayoutV3 seal boxes (ORT) + OpenCV-style red seal contours
///   → YOLOWorld v2 40-prompt boxes (confidence capped 0.08–0.35 if needed)
///   → seal plausibility filter, signature-inside-seal absorb, per-type IoU dedupe
public final class VisualPipeline: @unchecked Sendable {
    public struct Config: Sendable {
        public var maxImageSide: Int = 1280
        public var defaultConf: Double = 0.18
        public var yoloworldConf: Double = 0.25
        public var signatureConf: Double = 0.2
        public var doclayoutThreshold: Double = 0.5
        public var enableOrientation = true
        public var enableFace = true
        public var enableBarcode = true
        public var enableDocSeg = true
        public var enableSignature = true
        public var enableDocLayout = true
        public var enableRedSeal = true
        public var enableYOLOWorld = true
        public init() {}
    }

    public let config: Config
    private let orientation: DocOrientationClassifier?
    private let signature: YOLOGate?
    private let yoloworld: YOLOGate?
    private let docLayout: DocLayoutSealDetector?
    private var promptToCategories: [String: [String]] = [:]
    private static let promptsPath: String? = nil

    public init(config: Config = Config(),
                orientationModel: String?,
                signatureModel: String?,
                yoloworldModel: String?,
                yoloworldPrompts: String?,
                docLayoutModel: String?) {
        self.config = config
        self.orientation = orientationModel.flatMap { try? DocOrientationClassifier(modelPath: $0) }
        self.signature = signatureModel.flatMap { try? makeSignatureDetector(modelPath: $0) }
        if let yoloPath = yoloworldModel, let promptsPath = yoloworldPrompts {
            self.yoloworld = try? makeYOLOWorldDetector(modelPath: yoloPath, promptsPath: promptsPath)
        } else {
            self.yoloworld = nil
        }
        self.docLayout = docLayoutModel.flatMap { try? DocLayoutSealDetector(modelPath: $0) }
        // prompt → category mapping (from _ZH_OR_SLUG_TO_PROMPTS in mac_visual_server.py)
        if let promptsPath = yoloworldPrompts,
           let data = try? Data(contentsOf: URL(fileURLWithPath: promptsPath)),
           let prompts = try? JSONDecoder().decode([String].self, from: data) {
            for p in prompts { promptToCategories[p] = [Self.categoryFromPrompt(p)] }
        }
    }

    static func categoryFromPrompt(_ p: String) -> String {
        switch p {
        case "human face", "portrait photo": return "face"
        case "red thumbprint", "fingerprint mark", "inked fingerprint": return "fingerprint"
        case "palmprint", "handprint": return "palmprint"
        case "id card", "identity card": return "id_card"
        case "travel permit card": return "hk_macau_permit"
        case "passport": return "passport"
        case "employee badge", "id badge": return "employee_badge"
        case "license plate", "number plate": return "license_plate"
        case "credit card", "bank card": return "bank_card"
        case "metal key": return "physical_key"
        case "receipt", "invoice slip": return "receipt"
        case "shipping label", "express waybill": return "shipping_label"
        case "red round stamp", "official seal", "rubber stamp": return "official_seal"
        case "whiteboard": return "whiteboard"
        case "sticky note", "post-it note": return "sticky_note"
        case "smartphone screen", "mobile phone": return "mobile_screen"
        case "computer monitor", "laptop screen": return "monitor_screen"
        case "hospital wristband", "medical wristband": return "medical_wristband"
        case "qr code": return "qr_code"
        case "barcode": return "barcode"
        case "paper document", "sheet of paper": return "paper"
        case "handwritten signature", "handwriting signature": return "signature"
        default: return p.replacingOccurrences(of: " ", with: "_").lowercased()
        }
    }

    /// Full detection over an RGBA image (top-left origin). Returns boxes with normalized
    /// top-left coords + category slugs, matching /detect output.
    public func detect(pixels: [UInt8], width: Int, height: Int,
                       categories requested: [String]? = nil,
                       conf: Double? = nil) -> [VisionBox] {
        var px = pixels, w = width, h = height
        // 1. orientation auto-rotate (PP-LCNet)
        if config.enableOrientation, let o = orientation,
           let r = try? o.predict(pixels: px, width: w, height: h), r.angle != 0 {
            let rotated = Self.rotateRGBA(px, width: w, height: h, ccwDegrees: r.angle)
            px = rotated.pixels; w = rotated.width; h = rotated.height
        }
        let cg = Self.cgImageFromRGBA(px, width: w, height: h)
        let requestedSet: Set<String>? = requested.map { Set($0.map { Self.normalizeSlug($0) }) }
        func wants(_ slug: String) -> Bool { requestedSet == nil || requestedSet!.contains(Self.normalizeSlug(slug)) }

        var out: [VisionBox] = []

        // 2. Apple Vision detectors
        if let cg {
            if config.enableFace && wants("face") { out += AppleVisionDetectors.faces(cgImage: cg) }
            if config.enableBarcode {
                let bars = AppleVisionDetectors.barcodes(cgImage: cg)
                for b in bars where wants(b.category) { out.append(b) }
            }
        }

        // 3. signature YOLO11n (+ ink gate)
        if config.enableSignature, wants("signature"), let s = signature {
            let sigConf = conf.map { max(0.05, min(0.95, $0)) } ?? config.signatureConf
            let boxes = (try? s.detect(pixels: px, width: w, height: h, conf: sigConf)) ?? []
            for b in boxes where signatureHasInk(px, w, h, b) { out.append(b) }
        }

        // 4. PP-DocLayoutV3 (seal) + red-seal contour heuristic
        if wants("official_seal") {
            if config.enableDocLayout, let dl = docLayout,
               let dets = try? dl.detectSeals(pixels: px, width: w, height: h) {
                for d in dets where plausibleSeal(d.x, d.y, d.width, d.height, w, h) {
                    out.append(VisionBox(x: d.x, y: d.y, width: d.width, height: d.height,
                                         confidence: d.confidence, category: "official_seal"))
                }
            }
            if config.enableRedSeal {
                // OpenCV-style red contours: only supplement edge-binding seals when DocLayout is active
                let reds = RedSealDetector.detect(pixels: px, width: w, height: h,
                                                  edgeStripsOnly: docLayout != nil)
                for r in reds {
                    if docLayout != nil {
                        if Self.isEdgeBindingSeal(r, w, h) { out.append(r) }
                    } else if plausibleSeal(r.x, r.y, r.width, r.height, w, h) {
                        out.append(r)
                    }
                }
            }
        }

        // 5. YOLOWorld v2 (40 baked prompts) — skip when every requested category is
        // already owned by a dedicated detector (seal→DocLayout/red-seal, signature→YOLO11n,
        // face/barcode→Apple Vision). Mirrors oracle: YOLOWorld only runs when the
        // detected prompts map to any requested category not covered above.
        let yoloOwned: Set<String> = ["official_seal", "signature", "face", "qr_code", "barcode"]
        let needsYolo: Bool = {
            guard let set = requestedSet else { return config.enableYOLOWorld }
            if set.isEmpty { return false }
            return !set.isSubset(of: yoloOwned)
        }()
        if config.enableYOLOWorld, needsYolo, let yolo = yoloworld {
            let effConf = max(0.08, min(0.35, conf ?? config.yoloworldConf))
            let boxes = (try? yolo.detect(pixels: px, width: w, height: h, conf: effConf)) ?? []
            for b in boxes {
                guard wants(b.category) else { continue }
                if b.category == "official_seal" && !plausibleSeal(b.x, b.y, b.width, b.height, w, h) { continue }
                out.append(b)
            }
        }

        // 6. Post-filters: signature/fingerprint inside seal absorbed; per-type IoU dedupe
        out = Self.absorbSignaturesInSeals(out)
        out = Self.dedupePerType(out)
        return out.sorted { ($0.category, $0.y, $0.x) < ($1.category, $1.y, $1.x) }
    }

    // MARK: - Helpers

    static func normalizeSlug(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "-", with: "_")
    }

    static func cgImageFromRGBA(_ pixels: [UInt8], width: Int, height: Int) -> CGImage? {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue)
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: cs, bitmapInfo: info, provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Rotate RGBA by `ccwDegrees` (90/180/270) — raw pixel rotation.
    static func rotateRGBA(_ pixels: [UInt8], width: Int, height: Int, ccwDegrees: Int) -> (pixels: [UInt8], width: Int, height: Int) {
        let deg = ((ccwDegrees % 360) + 360) % 360
        if deg == 0 { return (pixels, width, height) }
        if deg == 180 {
            var out = [UInt8](repeating: 0, count: pixels.count)
            for y in 0..<height { for x in 0..<width {
                let s = (y * width + x) * 4, d = ((height - 1 - y) * width + (width - 1 - x)) * 4
                out[d..<(d + 4)] = pixels[s..<(s + 4)]
            } }
            return (out, width, height)
        }
        let (nw, nh) = (height, width)
        var out = [UInt8](repeating: 0, count: pixels.count)
        for y in 0..<height { for x in 0..<width {
            let s = (y * width + x) * 4
            // CCW 90: (x, y) → (y, width-1-x) in new (height × width) canvas
            let nx: Int, ny: Int
            if deg == 90 { nx = y; ny = width - 1 - x }
            else { nx = height - 1 - y; ny = x }  // 270 CCW = 90 CW
            let d = (ny * nw + nx) * 4
            out[d..<(d + 4)] = pixels[s..<(s + 4)]
        } }
        return (out, nw, nh)
    }

    /// `_signature_box_has_ink`: reject blank boxes: gray median − 35 threshold, min ink ratio 2%.
    func signatureHasInk(_ pixels: [UInt8], _ w: Int, _ h: Int, _ b: VisionBox) -> Bool {
        let x1 = max(0, Int((b.x * Double(w)).rounded())), y1 = max(0, Int((b.y * Double(h)).rounded()))
        let x2 = min(w, Int(((b.x + b.width) * Double(w)).rounded())), y2 = min(h, Int(((b.y + b.height) * Double(h)).rounded()))
        if x2 <= x1 || y2 <= y1 { return false }
        var gray: [Double] = []
        gray.reserveCapacity((x2 - x1) * (y2 - y1))
        for y in y1..<y2 { for x in x1..<x2 {
            let p = (y * w + x) * 4
            let g = 0.299 * Double(pixels[p]) + 0.587 * Double(pixels[p + 1]) + 0.114 * Double(pixels[p + 2])
            gray.append(g)
        } }
        guard !gray.isEmpty else { return false }
        let sorted = gray.sorted()
        let median = sorted[sorted.count / 2]
        let threshold = min(200.0, max(80.0, median - 35.0))
        let ink = gray.filter { $0 < threshold }.count
        return Double(ink) / Double(gray.count) >= 0.02
    }

    static func boxAspect(_ b: VisionBox, _ w: Int, _ h: Int) -> Double {
        let pw = b.width * Double(w), ph = b.height * Double(h)
        if pw <= 0 || ph <= 0 { return 0 }
        return pw / ph
    }

    static func isEdgeBindingSeal(_ b: VisionBox, _ w: Int, _ h: Int) -> Bool {
        let aspect = boxAspect(b, w, h)
        if aspect <= 0 { return false }
        let nearEdge = b.x <= 0.03 || (b.x + b.width) >= 0.97
        return nearEdge && (aspect <= 0.30 || aspect >= 3.3)
    }

    static func plausibleSeal(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ w: Int, _ h: Int) -> Bool {
        if width <= 0 || height <= 0 { return false }
        let area = width * height
        if area < 0.0005 || area > 0.30 { return false }
        let b = VisionBox(x: x, y: y, width: width, height: height, confidence: 0, category: "official_seal")
        let aspect = boxAspect(b, w, h)
        if aspect >= 0.60 && aspect <= 1.50 { return true }
        return isEdgeBindingSeal(b, w, h)
    }
    func plausibleSeal(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ w: Int, _ h: Int) -> Bool {
        Self.plausibleSeal(x, y, width, height, w, h)
    }

    /// `_absorb_signatures_in_seals`: a signature/fingerprint centered inside a seal → expand seal, drop inner.
    static func absorbSignaturesInSeals(_ boxes: [VisionBox]) -> [VisionBox] {
        var out = boxes
        let sealIdx = out.indices.filter { out[$0].category == "official_seal" }
        if sealIdx.isEmpty { return out }
        var absorbed = Set<Int>()
        for j in out.indices where ["signature", "fingerprint"].contains(out[j].category) {
            let b = out[j]
            let cx = b.x + b.width / 2, cy = b.y + b.height / 2
            for i in sealIdx {
                let s = out[i]
                if cx >= s.x && cx <= s.x + s.width && cy >= s.y && cy <= s.y + s.height {
                    let x1 = min(s.x, b.x), y1 = min(s.y, b.y)
                    let x2 = max(s.x + s.width, b.x + b.width), y2 = max(s.y + s.height, b.y + b.height)
                    out[i] = VisionBox(x: x1, y: y1, width: x2 - x1, height: y2 - y1,
                                       confidence: s.confidence, category: "official_seal")
                    absorbed.insert(j)
                    break
                }
            }
        }
        return out.enumerated().filter { !absorbed.contains($0.offset) }.map { $0.element }
    }

    /// Per-type IoU ≥ 0.5 dedupe (`_deduplicate_boxes`, region_merger deduplicate_by_iou).
    static func dedupePerType(_ boxes: [VisionBox]) -> [VisionBox] {
        var groups: [String: [VisionBox]] = [:]
        for b in boxes { groups[b.category, default: []].append(b) }
        var kept: [VisionBox] = []
        for (_, items) in groups {
            let ordered = items.sorted { $0.width * $0.height > $1.width * $1.height }
            var groupKept: [VisionBox] = []
            for b in ordered {
                if groupKept.contains(where: { iou($0, b) >= 0.5 }) { continue }
                groupKept.append(b)
            }
            kept += groupKept
        }
        return kept
    }

    static func iou(_ a: VisionBox, _ b: VisionBox) -> Double {
        let ix1 = max(a.x, b.x), iy1 = max(a.y, b.y)
        let ix2 = min(a.x + a.width, b.x + b.width), iy2 = min(a.y + a.height, b.y + b.height)
        if ix2 <= ix1 || iy2 <= iy1 { return 0 }
        let inter = (ix2 - ix1) * (iy2 - iy1)
        let union = a.width * a.height + b.width * b.height - inter
        return union > 0 ? inter / union : 0
    }
}
