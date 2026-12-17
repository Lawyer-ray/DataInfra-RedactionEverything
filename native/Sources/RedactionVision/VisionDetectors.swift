import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Vision
import RedactionCore

/// Apple Vision native detectors (backend/scripts/mac_visual_server.py):
/// - VNDetectFaceRectanglesRequest → "face"
/// - VNDetectBarcodesRequest → "qr_code" / "barcode" (symbology split)
/// - VNDetectRectanglesRequest (card proposals, min conf .5, aspect 0.2–5, tolerance 20°)
/// - VNDetectDocumentSegmentationRequest (doc quadrilaterals) if available
public enum AppleVisionDetectors {
    static func rectToTopLeft(_ r: CGRect) -> (Double, Double, Double, Double) {
        let ox = Double(r.origin.x), oy = Double(r.origin.y)
        let w = Double(r.size.width), h = Double(r.size.height)
        let x1 = max(0, min(1, ox)), x2 = max(0, min(1, ox + w))
        let y1 = max(0, min(1, 1 - (oy + h))), y2 = max(0, min(1, 1 - oy))
        return (x1, y1, max(0, x2 - x1), max(0, y2 - y1))
    }

    public static func faces(cgImage: CGImage) -> [VisionBox] {
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil else { return [] }
        var out: [VisionBox] = []
        for obs in request.results ?? [] {
            let (x, y, w, h) = rectToTopLeft(obs.boundingBox)
            if w <= 1e-4 || h <= 1e-4 { continue }
            let conf = Double(obs.confidence)
            out.append(VisionBox(x: (x * 1e6).rounded() / 1e6, y: (y * 1e6).rounded() / 1e6,
                                 width: (w * 1e6).rounded() / 1e6, height: (h * 1e6).rounded() / 1e6,
                                 confidence: ((conf.isFinite ? max(0, min(1, conf)) : 0.9) * 1e4).rounded() / 1e4,
                                 category: "face"))
        }
        return out
    }

    public static func barcodes(cgImage: CGImage) -> [VisionBox] {
        let request = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil else { return [] }
        var out: [VisionBox] = []
        for obs in request.results ?? [] {
            let (x, y, w, h) = rectToTopLeft(obs.boundingBox)
            if w <= 1e-4 || h <= 1e-4 { continue }
            let sym = String(describing: obs.symbology).uppercased()
            let kind: String
            if sym.contains("QR") || sym.contains("AZTEC") || sym.contains("DATAMATRIX") || sym.contains("PDF417") {
                kind = "qr_code"
            } else {
                kind = "barcode"
            }
            let conf = Double(obs.confidence)
            out.append(VisionBox(x: (x * 1e6).rounded() / 1e6, y: (y * 1e6).rounded() / 1e6,
                                 width: (w * 1e6).rounded() / 1e6, height: (h * 1e6).rounded() / 1e6,
                                 confidence: ((conf.isFinite ? max(0, min(1, conf)) : 0.92) * 1e4).rounded() / 1e4,
                                 category: kind))
        }
        return out
    }

    public static func cardProposals(cgImage: CGImage) -> [VisionBox] {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 8
        request.minimumConfidence = 0.5
        request.minimumAspectRatio = 0.2
        request.maximumAspectRatio = 5.0
        request.quadratureTolerance = 20.0
        request.minimumSize = 0.08
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil else { return [] }
        var out: [VisionBox] = []
        for obs in request.results ?? [] {
            let (x, y, w, h) = rectToTopLeft(obs.boundingBox)
            if w <= 1e-4 || h <= 1e-4 { continue }
            let conf = Double(obs.confidence)
            out.append(VisionBox(x: (x * 1e6).rounded() / 1e6, y: (y * 1e6).rounded() / 1e6,
                                 width: (w * 1e6).rounded() / 1e6, height: (h * 1e6).rounded() / 1e6,
                                 confidence: ((conf.isFinite ? max(0, min(1, conf)) : 0.9) * 1e4).rounded() / 1e4,
                                 category: "_card"))
        }
        return out
    }

    public static func documentSegmentation(cgImage: CGImage) -> [VisionBox] {
        guard let cls = NSClassFromString("VNDetectDocumentSegmentationRequest") as? VNImageBasedRequest.Type else {
            // Fallback: no document segmentation class — use rectangle proposals as card candidates.
            return []
        }
        let request = cls.init()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil else { return [] }
        var out: [VisionBox] = []
        // results conform to VNRectangleObservation
        if let results = request.results as? [VNRectangleObservation] {
            for obs in results {
                let (x, y, w, h) = rectToTopLeft(obs.boundingBox)
                if w <= 1e-4 || h <= 1e-4 { continue }
                let conf = Double(obs.confidence)
                out.append(VisionBox(x: (x * 1e6).rounded() / 1e6, y: (y * 1e6).rounded() / 1e6,
                                     width: (w * 1e6).rounded() / 1e6, height: (h * 1e6).rounded() / 1e6,
                                     confidence: ((conf.isFinite ? max(0, min(1, conf)) : 0.85) * 1e4).rounded() / 1e4,
                                     category: "_card"))
            }
        }
        return out
    }
}
