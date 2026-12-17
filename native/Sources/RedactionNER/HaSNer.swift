import Foundation
import CNER
import RedactionCore

/// In-process HaS NER via llama.cpp (see docs/native/spikes/llm-inprocess.md).
/// No HTTP, no ports: model loaded once, greedy decode with the exact prompt
/// from backend/app/services/has_client.py (`HaSClient.ner`).
public final class HaSNerEngine: @unchecked Sendable {
    private var pool: OpaquePointer?
    private let lock = NSLock()
    public let perSeqContext: Int

    public static func makePoolContext(perSeq: Int, parallel: Int) -> Int32 {
        Int32(max(perSeq, 512) * max(parallel, 1))
    }

    public struct GenerateResult: Sendable {
        public let text: String
        public let prefillMs: Double
        public let decodeMs: Double
        public let promptTokens: Int32
        public let genTokens: Int32
    }

    /// nParallel: number of contexts sharing the model (4 mirrors llama-server -np 4).
    public init(modelPath: String, nCtx: Int32 = 8192, nThreads: Int32 = 6, nParallel: Int32 = 1) throws {
        var err = [CChar](repeating: 0, count: 256)
        guard let c = ner_pool_create(modelPath, nCtx, nThreads, nParallel, &err, Int32(err.count)) else {
            throw NSError(domain: "HaSNerEngine", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(cString: err)])
        }
        self.pool = c
        self.perSeqContext = Int(nCtx) / max(1, Int(nParallel))
    }

    deinit {
        if let pool { ner_pool_destroy(pool) }
    }

    /// Deterministic teardown before process exit.
    public func shutdown() {
        if let p = pool { ner_pool_destroy(p); pool = nil }
    }

    public func applyChatTemplate(userPrompt: String) throws -> String {
        var err = [CChar](repeating: 0, count: 256)
        guard let p = ner_pool_apply_chat_template(pool, userPrompt, &err, Int32(err.count)) else {
            throw NSError(domain: "HaSNerEngine", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: String(cString: err)])
        }
        let s = String(cString: p)
        ner_free_string(p)
        return s
    }

    public func generate(userPrompt: String, maxTokens: Int32) throws -> GenerateResult {
        var err = [CChar](repeating: 0, count: 256)
        var prefill = 0.0, decode = 0.0
        var pt: Int32 = 0, gt: Int32 = 0
        guard let p = ner_pool_generate(pool, userPrompt, maxTokens, &err, Int32(err.count),
                                        &prefill, &decode, &pt, &gt) else {
            throw NSError(domain: "HaSNerEngine", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: String(cString: err)])
        }
        let s = String(cString: p)
        ner_free_string(p)
        return GenerateResult(text: s, prefillMs: prefill, decodeMs: decode, promptTokens: pt, genTokens: gt)
    }
}

/// Port of `has_client.py` `HaSClient.ner` prompt + budget + JSON parsing.
public enum HaSNerPrompt {
    /// Default enabled ocr_has type ids in preset order (backend/config/preset_pipeline_types.json).
    public static let defaultTypes: [String] = [
        "PERSON", "ID_CARD", "PASSPORT", "PHONE", "EMAIL", "ADDRESS",
        "BANK_CARD", "AMOUNT", "INSTITUTION_NAME", "CREDIT_CODE", "DATE",
    ]

    /// Byte-for-byte port of the `ner()` prompt f-string (no type_guidance).
    public static func build(text: String, types: [String]) -> String {
        let typesStr = "[" + types.map { "\"\($0)\"" }.joined(separator: ",") + "]"
        var p = ""
        p += "Recognize the following entity types in the text.\n"
        p += "Specified types:\(typesStr)\n\n"
        p += "Return strict JSON only. Include only entity types that have matches in the text.\n"
        p += "Never output empty arrays. Do not return requested types with no matches. Do not explain.\n"
        p += "If nothing matches, return {}.\n"
        p += "<text>\(text)</text>"
        return p
    }

    /// has_client.py budget formula: max(640, min(HAS_NER_MAX_TOKENS=8192, len(types)*72 + len(text)//2)),
    /// clamped by context room: min(configured, desired, completion_cap, max(64, room)).
    public static func maxTokens(types: [String], text: String, contextTokens: Int = 8192) -> Int {
        let configured = 8192
        let desired = max(640, min(configured, types.count * 72 + text.count / 2))
        let est = estimatePromptTokens(build(text: text, types: types))
        let room = contextTokens - est - 160
        let completionCap = max(384, min(configured, Int(Double(contextTokens) * 0.65)))
        return min(configured, desired, completionCap, max(64, room))
    }

    public static func estimatePromptTokens(_ prompt: String) -> Int {
        var ascii = 0, nonAscii = 0
        for scalar in prompt.unicodeScalars {
            if scalar.value < 128 { ascii += 1 } else { nonAscii += 1 }
        }
        return max(1, ascii / 4 + nonAscii + 32)
    }

    /// Repair-and-parse JSON object (mirrors has_client._try_parse_json_object best-effort).
    public static func parseJSONObject(_ raw: String) -> [String: [String]]? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```") {
            s = s.replacingOccurrences(of: "^```(?:json)?\\s*", with: "", options: .regularExpression)
            s = s.replacingOccurrences(of: "\\s*```$", with: "", options: .regularExpression)
        }
        func tryParse(_ candidate: String) -> [String: [String]]? {
            guard let data = candidate.data(using: .utf8) else { return nil }
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            var out: [String: [String]] = [:]
            for (k, v) in obj {
                if let arr = v as? [String] { out[k] = arr }
                else if let arr = v as? [Any] { out[k] = arr.compactMap { $0 as? String } }
            }
            return out
        }
        if let r = tryParse(s) { return r }
        if let start = s.firstIndex(of: "{"), let end = s.lastIndex(of: "}"), start < end {
            if let r = tryParse(String(s[start...end])) { return r }
        }
        return nil
    }
}

/// Convert HaS JSON result into positioned Entities, mirroring has_service.extract_entities
/// (find all occurrences of each value; coref ids assigned; sorted by start).
public enum HaSEntityMapper {
    public static func entities(from nerResult: [String: [String]], text: String) -> [Entity] {
        var entities: [Entity] = []
        var corefMap: [String: String] = [:]
        var idCounter = 0
        let ns = text as NSString
        for (type, values) in nerResult {
            for value in values where !value.isEmpty {
                var start = 0
                while start < ns.length {
                    let r = ns.range(of: value, options: [], range: NSRange(location: start, length: ns.length - start))
                    if r.location == NSNotFound { break }
                    let key = "\(value):\(type)"
                    if corefMap[key] == nil { corefMap[key] = String(format: "coref_%03d", corefMap.count + 1) }
                    entities.append(Entity(id: "has_\(idCounter)", text: value, type: type,
                                           start: r.location, end: r.location + r.length, page: 1,
                                           confidence: 0.95, source: .has, corefId: corefMap[key]))
                    idCounter += 1
                    start = r.location + max(r.length, 1)
                }
            }
        }
        entities.sort { $0.start < $1.start }
        return entities
    }
}
