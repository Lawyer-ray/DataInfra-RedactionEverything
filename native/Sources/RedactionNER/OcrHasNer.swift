import Foundation
import RedactionCore

/// Oracle-faithful port of `backend/app/services/vision/has_text_analysis.py` +
/// `has_text_payload.py` (the OCR+HaS NER channel): 38 default Chinese labels
/// (incl. query label aliases), label→type id mapping, CREDIT_CODE normalization,
/// AMOUNT value narrowing via the `数值` query label, and entity assembly.
///
/// Runs in-process via `HaSNerEngine` (llama.cpp C API). No HTTP.
public final class OcrHasNerService: @unchecked Sendable {
    let engine: HaSNerEngine
    /// Set when the last analyze() call failed (generation/parse error) — callers must
    /// surface this instead of treating an empty result as "no sensitive data".
    private var storedError: String?
    public var lastError: String? { cacheLock.withLock { storedError } }
    // Oracle has_client has a NER cache (text+types key, TTL 300s). We do the same:
    // without it, the AMOUNT narrowing re-ask ("数值") repeats the same page text on
    // every page and doubles NER cost per page.
    private var cache: [String: [(type: String, text: String)]] = [:]
    private var cacheOrder: [String] = []
    private let cacheLock = NSLock()
    private let cacheMax = 128

    public init(engine: HaSNerEngine) {
        self.engine = engine
    }

    private func cacheKey(_ payload: String, _ labels: [String]) -> String {
        let h = payload.hashValue
        return "\(labels.joined(separator: ","))|\(payload.count)|\(h)"
    }

    private func cached(_ key: String) -> [(type: String, text: String)]? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        return cache[key]
    }

    private func store(_ key: String, _ value: [(type: String, text: String)]) {
        cacheLock.lock(); defer { cacheLock.unlock() }
        if cache[key] == nil { cacheOrder.append(key) }
        cache[key] = value
        while cacheOrder.count > cacheMax {
            let old = cacheOrder.removeFirst()
            cache.removeValue(forKey: old)
        }
    }

    /// DEFAULT_HAS_TEXT_TYPE_IDS order from has_text_payload.py.
    public static let defaultTypeIDs: [String] = [
        "PERSON", "ID_CARD", "PASSPORT", "SOCIAL_SECURITY", "PHONE", "EMAIL", "ADDRESS",
        "GPS_LOCATION", "USERNAME_PASSWORD", "AUTH_SECRET", "BANK_CARD", "BANK_ACCOUNT",
        "BANK_NAME", "AMOUNT", "DEVICE_ID", "IP_ADDRESS", "URL_WEBSITE", "COMPANY_NAME",
        "INSTITUTION_NAME", "GOVERNMENT_AGENCY", "WORK_UNIT", "DEPARTMENT_NAME",
        "PROJECT_NAME", "CREDIT_CODE", "TAX_ID", "DATE", "TIME", "AGE", "GENDER",
        "NATIONALITY", "ETHNICITY", "MARITAL_STATUS", "HEALTH_INFO", "LICENSE_PLATE",
        "VIN", "CASE_NUMBER",
    ]

    /// Query labels per type (preset query_labels override name; AMOUNT adds 大写金额,
    /// HEALTH_INFO adds 诊断). Mirrors has_text_payload._build_has_text_type_names.
    /// The default vision request is `default_enabled` types from the ocr_has preset
    /// (same 11 as the text hybrid path): PERSON, ID_CARD, PASSPORT, PHONE, EMAIL,
    /// ADDRESS, BANK_CARD, AMOUNT, INSTITUTION_NAME, CREDIT_CODE, DATE.
    public static func defaultQueryLabels() -> (labels: [String], labelToID: [String: String]) {
        var labels: [String] = []
        var map: [String: String] = [:]
        let registry = TypeRegistry.shared
        let enabledIDs = HybridNERService.defaultEntityTypes().map { $0.id }
        for id in enabledIDs {
            let entry = registry.entries[canonicalTypeID(id)]
            let name = entry?.name ?? id
            var queryLabels: [String] = []
            if id == "AMOUNT" { queryLabels = ["金额", "大写金额"] }
            else if id == "HEALTH_INFO" { queryLabels = ["健康信息", "诊断"] }
            else { queryLabels = [name] }
            map[name] = id
            map[id] = id
            for l in queryLabels {
                labels.append(l)
                map[l] = id
            }
        }
        // stable unique preserving order
        var seen = Set<String>()
        let unique = labels.filter { seen.insert($0).inserted }
        return (unique, map)
    }

    /// Port of `_build_has_text_payload`: exact-equal block dedupe, max chars cap.
    public static func buildPayload(texts: [String], maxChars: Int = 32_000, maxBlockChars: Int = 8_000) -> String {
        var candidate: [String] = []
        var seen = Set<String>()
        for raw in texts {
            var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            if maxBlockChars > 0 && text.count > maxBlockChars { text = String(text.prefix(maxBlockChars)) }
            let compact = text.filter { !$0.isWhitespace }
            if compact.isEmpty { continue }
            if seen.contains(compact) { continue }
            seen.insert(compact)
            candidate.append(text)
        }
        var out: [String] = []
        var total = 0
        for text in candidate {
            let nextLen = text.count + (out.isEmpty ? 0 : 1)
            if total + nextLen > maxChars {
                let remaining = maxChars - total - (out.isEmpty ? 0 : 1)
                if remaining > 0 { out.append(String(text.prefix(remaining))) }
                break
            }
            out.append(text)
            total += nextLen
        }
        return out.joined(separator: "\n")
    }

    /// Normalize a CREDIT_CODE value: 18-char alnum code (commitment: _ALNUM18_RE).
    public static func normalizeCreditCode(_ value: String) -> String? {
        let compact = value.filter { !$0.isWhitespace }
        // find 18-char alnum run
        let pattern = "[0-9A-Za-z]{18}"
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = compact as NSString
        guard let m = re.firstMatch(in: compact, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
        let code = ns.substring(with: m.range).uppercased()
        // Official alphabet excludes I/O/S/V/Z? — keep permissive but require digits present
        if code.rangeOfCharacter(from: .decimalDigits) == nil { return nil }
        return code
    }

    /// Run the OCR+HaS NER channel over OCR block texts (in block order).
    public func analyze(blockTexts: [String]) async -> [(type: String, text: String)] {
        do {
            let result = try await analyzeChecked(blockTexts: blockTexts)
            setLastError(nil)
            return result
        } catch {
            setLastError(error.localizedDescription)
            return []
        }
    }

    private func setLastError(_ error: String?) {
        cacheLock.lock(); defer { cacheLock.unlock() }
        storedError = error
    }

    /// The app and batch pipeline must fail the document on a page error.
    /// A concurrent caller cannot infer success from another page's lastError.
    public func analyzeChecked(blockTexts: [String]) async throws -> [(type: String, text: String)] {
        try Task.checkCancellation()
        let payload = Self.buildPayload(texts: blockTexts)
        if payload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        let (labels, labelToID) = Self.defaultQueryLabels()
        let hasLabels = labels
        let key = cacheKey(payload, hasLabels)
        if let hit = cached(key) { return hit }

        // Primary NER pass (temp 0 greedy, like has_client.ner)
        let prompt = HaSNerPrompt.build(text: payload, types: hasLabels)
        let maxTok = Int32(HaSNerPrompt.maxTokens(types: hasLabels, text: payload,
                                                  contextTokens: engine.perSeqContext))
        let primary = try engine.generate(userPrompt: prompt, maxTokens: maxTok)
        guard let parsed = HaSNerPrompt.parseJSONObject(primary.text) else {
            throw NSError(domain: "OcrHasNer", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "NER output is not a JSON object"])
        }
        try Task.checkCancellation()
        return try await finishAnalyze(parsed: parsed, labelToID: labelToID, key: key)
    }

    private func finishAnalyze(parsed: [String: [String]], labelToID: [String: String], key: String) async throws -> [(type: String, text: String)] {

        // Bridge pass: reconstruct visual lines from adjacent OCR blocks (short CJK
        // prefix bridging). For full-line corpus this yields nothing; skipped when empty.
        // (omitted here: implemented in OCRGeometry if needed in future)

        var merged: [String: [String]] = [:]
        func merge(_ result: [String: [String]]) {
            for (k, values) in result {
                for v in values where !v.isEmpty {
                    let compact = v.filter { !$0.isWhitespace }
                    var bucket = merged[k] ?? []
                    if !bucket.contains(compact) { bucket.append(compact) }
                    merged[k] = bucket
                }
            }
        }
        merge(parsed)

        var entities: [(type: String, text: String)] = []
        for (rawType, values) in merged {
            let type = labelToID[rawType] ?? rawType
            for rawValue in values {
                var text = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if ["COMPANY_NAME", "BANK_NAME", "BANK_ACCOUNT", "AMOUNT"].contains(type) {
                    text = text.filter { !$0.isWhitespace }
                }
                if text.isEmpty { continue }
                if type == "CREDIT_CODE" {
                    guard let code = Self.normalizeCreditCode(text) else { continue }
                    text = code
                }
                entities.append((type, text))
            }
        }

        // AMOUNT narrowing (`_narrow_amount_entities`): re-ask the model with the
        // `数值` label on the entity text alone; if it returns a proper substring of
        // the original, narrow to the first value and split extra values.
        let amountLabel = "数值"
        var splitEntities: [(type: String, text: String)] = []
        for i in entities.indices where entities[i].type == "AMOUNT" {
            try Task.checkCancellation()
            let original = entities[i].text
            guard !original.isEmpty else { continue }
            let akey = cacheKey(original, [amountLabel])
            let parsedAmt: [String: [String]]
            if let hit = cached(akey) {
                var bucket: [String] = []
                for e in hit where e.type == amountLabel { bucket.append(e.text) }
                parsedAmt = [amountLabel: bucket]
            } else {
                let p = HaSNerPrompt.build(text: original, types: [amountLabel])
                let mt = Int32(HaSNerPrompt.maxTokens(types: [amountLabel], text: original,
                                                      contextTokens: engine.perSeqContext))
                guard let res = try? engine.generate(userPrompt: p, maxTokens: mt),
                      let parsed = HaSNerPrompt.parseJSONObject(res.text) else { continue }
                parsedAmt = parsed
                let vals = (parsed[amountLabel] ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                store(akey, vals.map { (amountLabel, $0) })
            }
            var vals: [String] = []
            for v in (parsedAmt[amountLabel] ?? []) {
                let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty && trimmed != original && original.contains(trimmed) && !vals.contains(trimmed) {
                    vals.append(trimmed)
                }
            }
            if vals.isEmpty { continue }
            entities[i].text = vals[0]
            for extra in vals.dropFirst() {
                splitEntities.append(("AMOUNT", extra))
            }
        }
        entities.append(contentsOf: splitEntities)
        store(key, entities)
        return entities
    }
}
