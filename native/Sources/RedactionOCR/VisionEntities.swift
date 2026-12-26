import CoreGraphics
import Foundation
import RedactionCore

/// OCR → text entities (port of `ocr_has_vision_service` matching semantics, M2).
/// Given OCR boxes and an entity list (e.g. from HaS NER over the concatenated
/// OCR text, or RuleEngine), find boxes containing the entity text and produce
/// entity-box associations. For now: produce the normalized OCR text content
/// (lines joined) and rule-scan it; LLM NER over OCR text arrives in M2/M4
/// integration.
public enum OCRTextAssembly {
    /// Concatenate OCR boxes in reading order into a single text (lines separated by \n).
    public static func assembleText(_ boxes: [OCRBox]) -> String {
        // Boxes are already sorted in reading-line buckets. Group by line bucket (y/0.012 rounded),
        // join same-line box texts with a space (or nothing for CJK), then newline between lines.
        var lines: [(bucket: Int, parts: [(x: Double, text: String)])] = []
        for b in boxes {
            let bucket = Int((b.y / 0.012).rounded())
            if let idx = lines.lastIndex(where: { $0.bucket == bucket }) {
                lines[idx].parts.append((b.x, b.text))
            } else {
                lines.append((bucket, [(b.x, b.text)]))
            }
        }
        var out: [String] = []
        for line in lines {
            let sorted = line.parts.sorted { $0.x < $1.x }
            out.append(sorted.map { $0.text }.joined(separator: " "))
        }
        return out.joined(separator: "\n")
    }
}
