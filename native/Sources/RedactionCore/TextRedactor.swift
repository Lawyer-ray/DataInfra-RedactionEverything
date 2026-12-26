import Foundation

/// Port of the TXT redactor (backend/app/services/redaction/text_redactor.py `_redact_txt`):
/// single-pass union regex replacement with longest-key-first alternatives.
public enum TXTRedactor {
    public struct Result: Sendable {
        public let content: String
        public let redactedCount: Int
        public let entityMap: [String: String]
    }

    public static func redact(text: String, entities: [Entity], config: RedactionConfig) -> Result {
        let ctx = RedactionContext(mode: config.replacementMode)
        ctx.setCustomReplacements(config.customReplacements)
        var replacements: [String: String] = [:]
        for entity in entities where entity.selected {
            guard !entity.text.isEmpty, replacements[entity.text] == nil else { continue }
            replacements[entity.text] = ctx.getReplacement(entity)
        }
        guard !replacements.isEmpty else {
            return Result(content: text, redactedCount: 0, entityMap: ctx.entityMap)
        }
        let sortedKeys = replacements.keys.sorted { $0.utf16.count > $1.utf16.count }
        let pattern = sortedKeys.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return Result(content: text, redactedCount: 0, entityMap: ctx.entityMap)
        }
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var count = 0
        var output = ""
        var cursor = 0
        regex.enumerateMatches(in: text, options: [], range: full) { match, _, _ in
            guard let m = match else { return }
            output += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            let key = ns.substring(with: m.range)
            output += replacements[key] ?? key
            cursor = m.range.location + m.range.length
            count += 1
        }
        output += ns.substring(with: NSRange(location: cursor, length: ns.length - cursor))
        return Result(content: output, redactedCount: count, entityMap: ctx.entityMap)
    }

    /// Oracle encoding fallback order: utf-8, gbk, gb2312, latin-1.
    public static func decodeText(_ data: Data) -> String {
        if let s = String(data: data, encoding: .utf8) { return s }
        let gbEncodings: [String.Encoding] = [
            .init(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))),
            .init(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_2312_80.rawValue))),
            .isoLatin1,
        ]
        for enc in gbEncodings {
            if let s = String(data: data, encoding: enc) { return s }
        }
        return String(decoding: data, as: UTF8.self)
    }
}
