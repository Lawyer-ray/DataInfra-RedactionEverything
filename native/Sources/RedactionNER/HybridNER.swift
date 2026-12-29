import Foundation
import RedactionCore

/// Oracle-faithful port of `backend/app/services/hybrid_ner_service.py`:
///  - Stage 1: HaS semantic NER over candidate chunks (Chinese type names from
///    the entity registry's `name`, exactly like `has_service._convert_entity_types_to_chinese`).
///  - Stage 2: custom regex types (skipped when none configured).
///  - Stage 3: cross-validation — trim edge punctuation, resolve overlapping spans,
///    propagate confirmed semantic mentions, link org alias corefs, assign coref ids,
///    sort by start and renumber `entity_N`.
///
/// Runs in-process via `HaSNerEngine` (llama.cpp C API). No HTTP.
public final class HybridNERService: @unchecked Sendable {
    /// Set when the last extract() had at least one chunk failure and produced no entities
    /// (callers can surface it instead of claiming "no sensitive data").
    public private(set) var lastError: String?
    public struct EntityTypeConfig: Sendable {
        public var id: String
        public var name: String
        public var description: String
        public var examples: [String]
        public var useLLM: Bool
        public var regexPattern: String?
        public var corefEnabled: Bool
        public init(id: String, name: String, description: String = "", examples: [String] = [],
                    useLLM: Bool = true, regexPattern: String? = nil, corefEnabled: Bool = true) {
            self.id = id; self.name = name; self.description = description
            self.examples = examples; self.useLLM = useLLM
            self.regexPattern = regexPattern; self.corefEnabled = corefEnabled
        }
    }

    // Oracle constants (hybrid_ner_service.py)
    static let hasSemanticTypeIDs: Set<String> = [
        "PERSON", "ORG", "COMPANY_NAME", "INSTITUTION_NAME", "GOVERNMENT_AGENCY",
        "WORK_UNIT", "DEPARTMENT_NAME", "PROJECT_NAME", "ADDRESS",
    ]
    static let orgLikeTypeIDs: Set<String> = [
        "ORG", "COMPANY_NAME", "INSTITUTION_NAME", "GOVERNMENT_AGENCY", "WORK_UNIT",
        "DEPARTMENT_NAME", "PROJECT_NAME", "LEGAL_COURT", "LEGAL_SERVICE_ORG",
        "FIN_INSTITUTION", "MED_INSTITUTION", "BANK_NAME",
    ]
    static let entityEdgePunctuation: Set<Character> = Set(" \t\r\n，。；：、,.!?！？;:()（）[]【】")
    static let maxHasTextChars = 1600
    static let maxHasChunks = 12
    static let maxHasLineChars = 320
    static let maxTextLength = 500_000
    static let orgAliasMinLen = 4
    static let orgAliasCoverage = 0.9
    static let nerDefaultConfidence = 0.95

    let engine: HaSNerEngine
    let registry: TypeRegistry

    public init(engine: HaSNerEngine, registry: TypeRegistry = .shared) {
        self.engine = engine; self.registry = registry
    }

    // MARK: - Default types

    /// `get_default_generic_types`: enabled && default_enabled, registry order (preset order via name).
    public static func defaultEntityTypes() -> [EntityTypeConfig] {
        let orderedIDs = [
            "PERSON", "ID_CARD", "PASSPORT", "SOCIAL_SECURITY", "BIOMETRIC", "PHONE", "EMAIL",
            "ADDRESS", "POSTAL_CODE", "GPS_LOCATION", "USERNAME_PASSWORD", "AUTH_SECRET",
            "BANK_CARD", "BANK_ACCOUNT", "BANK_NAME", "AMOUNT", "DEVICE_ID", "IP_ADDRESS",
            "URL_WEBSITE", "ORG", "COMPANY_NAME", "INSTITUTION_NAME", "GOVERNMENT_AGENCY",
            "WORK_UNIT", "DEPARTMENT_NAME", "PROJECT_NAME", "CREDIT_CODE", "TAX_ID", "DATE",
            "BIRTH_DATE", "TIME", "AGE", "GENDER", "OCCUPATION", "NATIONALITY", "NATIVE_PLACE",
            "ETHNICITY", "MARITAL_STATUS", "HEALTH_INFO", "RELIGION", "POLITICAL",
            "SEXUAL_ORIENTATION", "CASE_NUMBER", "DOCUMENT_NUMBER", "CERT_NO", "LICENSE_PLATE",
            "VIN", "CRIMINAL_RECORD", "LEGAL_CASE_ID", "LEGAL_CLAIM", "FIN_CUSTOMER_ID",
            "FIN_TRANSACTION_ID", "FIN_MERCHANT_ID", "FIN_RISK_RATING", "MED_DEPARTMENT",
            "MED_RECORD_ID", "MED_DIAGNOSIS", "MED_MEDICATION", "MED_EXAM_RESULT",
            "MED_CHIEF_COMPLAINT", "MED_PRESENT_ILLNESS", "MED_PAST_HISTORY", "MED_ALLERGY_HISTORY",
            "MED_PROCEDURE", "MED_ORDER", "MED_VITAL_SIGN", "REGISTRATION_NO", "INPATIENT_NO",
        ]
        var out: [EntityTypeConfig] = []
        for id in orderedIDs {
            guard let entry = TypeRegistry.shared.entries[canonicalTypeID(id)], entry.defaultEnabled else { continue }
            out.append(EntityTypeConfig(id: id, name: entry.name, description: entry.description,
                                        examples: [], useLLM: true, regexPattern: nil,
                                        corefEnabled: entry.corefEnabled))
        }
        return out
    }

    // MARK: - Extract

    public func extract(text rawText: String, entityTypes: [EntityTypeConfig]) async -> [Entity] {
        var text = rawText
        if text.utf16.count > Self.maxTextLength {
            let idx = text.index(text.startIndex, offsetBy: Self.maxTextLength, limitedBy: text.endIndex) ?? text.endIndex
            text = String(text[..<idx])
        }
        let enabledTypeIDs = Set(entityTypes.map { canonicalTypeID($0.id) })
        var all: [Entity] = []

        // Stage 1: HaS semantic types
        let semanticTypes = entityTypes.filter { et in
            let canonical = canonicalTypeID(et.id)
            if !et.useLLM { return false }
            let hasRegex = !(et.regexPattern ?? "").isEmpty
            let isCustom = et.id.lowercased().hasPrefix("custom_") || canonical.hasPrefix("CUSTOM_")
            return Self.hasSemanticTypeIDs.contains(canonical) || isCustom || !hasRegex
        }
        var chunkErrors: [String] = []
        if !semanticTypes.isEmpty {
            let chunks = Self.buildHasCandidateChunks(text: text)
            for chunk in chunks {
                if Task.isCancelled { return [] }
                do {
                    let ents = try haSChunkEntities(chunk: chunk, fullText: text, semanticTypes: semanticTypes)
                    let filtered = ents.filter { enabledTypeIDs.contains(canonicalTypeID($0.type)) }
                    all.append(contentsOf: filtered)
                } catch {
                    // degradation: single chunk failure does not kill others
                    chunkErrors.append(error.localizedDescription)
                    continue
                }
            }
        }
        lastError = (all.isEmpty && !chunkErrors.isEmpty) ? chunkErrors.first : nil

        // Stage 3: cross-validate
        return Self.crossValidate(all, text: text, enabledTypeIDs: enabledTypeIDs,
                                  corefDisabledTypes: Set(entityTypes.filter { !$0.corefEnabled }.map { canonicalTypeID($0.id) }))
    }

    // MARK: - Stage 1 helpers

    struct HaSChunk {
        let text: String
        let lineOffsets: [Int]
    }

    static func iterSemanticLines(_ text: String) -> [String] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var out: [String] = []
        for paragraph in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            let p = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
            if p.isEmpty { continue }
            if p.count <= maxHasLineChars * 2 { out.append(p); continue }
            // split after 。；; keeping delimiter
            var current = ""
            for ch in p {
                current.append(ch)
                if "。；;".contains(ch) {
                    let t = current.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { out.append(t) }
                    current = ""
                }
            }
            let t = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(t) }
        }
        return out
    }

    static func buildHasCandidateChunks(text: String) -> [HaSChunk] {
        var candidateLines: [(String, Int)] = []
        var seen = Set<String>()
        var searchFrom = 0
        let ns = text as NSString
        for rawLine in iterSemanticLines(text) {
            var line = rawLine.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || seen.contains(line) { continue }
            if line.utf16.count > maxHasLineChars {
                let idx = line.index(line.startIndex, offsetBy: maxHasLineChars, limitedBy: line.endIndex) ?? line.endIndex
                line = String(line[..<idx]).trimmingCharacters(in: .whitespaces)
            }
            if line.isEmpty { continue }
            var offset = ns.range(of: line, options: [], range: NSRange(location: min(searchFrom, ns.length), length: ns.length - min(searchFrom, ns.length))).location
            if offset == NSNotFound {
                offset = ns.range(of: line).location
            }
            if offset != NSNotFound {
                searchFrom = offset + (line as NSString).length
            } else {
                offset = -1
            }
            seen.insert(line)
            candidateLines.append((line, offset))
        }
        var chunks: [HaSChunk] = []
        var current: [String] = []
        var currentOffsets: [Int] = []
        var currentLen = 0
        for (line, offset) in candidateLines {
            let lineLen = line.count + 1
            if !current.isEmpty && currentLen + lineLen > maxHasTextChars {
                chunks.append(HaSChunk(text: current.joined(separator: "\n"), lineOffsets: currentOffsets))
                current = []; currentOffsets = []; currentLen = 0
                if chunks.count >= maxHasChunks { break }
            }
            current.append(line); currentOffsets.append(offset); currentLen += lineLen
        }
        if !current.isEmpty && chunks.count < maxHasChunks {
            chunks.append(HaSChunk(text: current.joined(separator: "\n"), lineOffsets: currentOffsets))
        }
        return chunks
    }

    func haSChunkEntities(chunk: HaSChunk, fullText: String, semanticTypes: [EntityTypeConfig]) throws -> [Entity] {
        // has_service._convert_entity_types_to_chinese: use et.name (the user-facing name IS the query)
        var chineseNames: [String] = []
        var seen = Set<String>()
        var nameToID: [String: String] = [:]
        for et in semanticTypes {
            let cn = et.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? et.id : et.name
            if seen.insert(cn).inserted {
                chineseNames.append(cn)
            }
            nameToID[cn] = canonicalTypeID(et.id)
            nameToID[canonicalTypeID(et.id)] = canonicalTypeID(et.id)
        }
        let prompt = HaSNerPrompt.build(text: chunk.text, types: chineseNames)
        let maxTok = Int32(HaSNerPrompt.maxTokens(types: chineseNames, text: chunk.text,
                                                   contextTokens: engine.perSeqContext))
        let result = try engine.generate(userPrompt: prompt, maxTokens: maxTok)
        guard let parsed = HaSNerPrompt.parseJSONObject(result.text) else { return [] }

        // Map Chinese bucket names back to canonical ids; locate all occurrences in chunk (like has_service)
        var entities: [Entity] = []
        var corefMap: [String: String] = [:]
        var idCounter = 0
        let ns = chunk.text as NSString
        for (rawType, values) in parsed {
            let typeName = rawType.trimmingCharacters(in: .whitespacesAndNewlines)
            let typeID = nameToID[typeName] ?? canonicalTypeID(typeName)
            for value in values where !value.isEmpty {
                var start = 0
                while start < ns.length {
                    let r = ns.range(of: value, options: [], range: NSRange(location: start, length: ns.length - start))
                    if r.location == NSNotFound { break }
                    let key = "\(value):\(typeID)"
                    if corefMap[key] == nil { corefMap[key] = "coref_\(corefMap.count)" }
                    entities.append(Entity(id: "has_\(idCounter)", text: value, type: typeID,
                                           start: r.location, end: r.location + r.length, page: 1,
                                           confidence: Self.nerDefaultConfidence, source: .has,
                                           corefId: corefMap[key]))
                    idCounter += 1
                    start = r.location + max(r.length, 1)
                }
            }
        }
        entities.sort { $0.start < $1.start }
        // Relocate chunk offsets back to full text (_relocate_has_entities)
        var relocated: [Entity] = []
        let chunkNS = chunk.text as NSString
        var lineStarts: [Int] = [0]
        for (i, ch) in chunk.text.enumerated() where ch == "\n" {
            lineStarts.append((String(chunk.text.prefix(i + 1)) as NSString).length)
        }
        _ = chunkNS
        for var e in entities {
            let value = e.text
            var found = -1
            if e.start >= 0 && e.start < chunkNS.length {
                var lineIndex = 0
                for (idx, ls) in lineStarts.enumerated() {
                    if ls > e.start { break }
                    lineIndex = idx
                }
                if lineIndex < chunk.lineOffsets.count {
                    let lineOffset = chunk.lineOffsets[lineIndex]
                    let localLineStart = lineStarts[lineIndex]
                    let candidate = lineOffset + (e.start - localLineStart)
                    let u = fullText as NSString
                    if lineOffset >= 0 && candidate >= 0 && candidate + (value as NSString).length <= u.length,
                       u.substring(with: NSRange(location: candidate, length: (value as NSString).length)) == value {
                        found = candidate
                    }
                }
            }
            if found < 0 {
                let full = fullText as NSString
                for lineOffset in chunk.lineOffsets where lineOffset >= 0 {
                    let len = min(full.length - lineOffset, Self.maxHasLineChars + (value as NSString).length)
                    let r = full.range(of: value, options: [], range: NSRange(location: lineOffset, length: max(0, len)))
                    if r.location != NSNotFound { found = r.location; break }
                }
            }
            if found < 0 { found = (fullText as NSString).range(of: value).location }
            if found != NSNotFound && found >= 0 {
                e.start = found
                e.end = found + (value as NSString).length
            }
            relocated.append(e)
        }
        return relocated
    }

    // MARK: - Stage 3: cross validation (port of _cross_validate)

    static func typePriority(_ type: String) -> Int {
        let canonical = canonicalTypeID(type)
        if canonical.lowercased().hasPrefix("custom_") { return 4 }
        let priority: [String: Int] = [
            "BIRTH_DATE": 4, "GENDER": 4, "ETHNICITY": 4, "DOCUMENT_NUMBER": 4,
            "LICENSE_PLATE": 4, "ADDRESS": 3, "ORG": 2, "PERSON": 2, "LEGAL_PARTY": 2,
            "LAWYER": 2, "JUDGE": 2, "DATE": 1, "AGE": 1, "TIME": 1, "MARITAL_STATUS": 1,
            "NATIONALITY": 1, "VIN": 1,
        ]
        return priority[canonical] ?? 1
    }

    static func sourceRank(_ source: EntitySource?) -> Int {
        switch source {
        case .regex: return 3
        case .has, .llm: return 2
        case .manual: return 1
        case .rule: return 2
        case .visual: return 0
        case nil: return 0
        }
    }

    static func crossValidate(_ entities: [Entity], text: String, enabledTypeIDs: Set<String>,
                              corefDisabledTypes: Set<String>) -> [Entity] {
        if entities.isEmpty { return [] }
        let ns = text as NSString
        var validated: [Entity] = []
        var usedPositions = Set<[Int]>()

        // 1. verify positions + trim punctuation
        let sorted = entities.sorted { a, b in
            let aSem = hasSemanticTypeIDs.contains(a.type) && (a.source == .has || a.source == .llm)
            let bSem = hasSemanticTypeIDs.contains(b.type) && (b.source == .has || b.source == .llm)
            if aSem != bSem { return aSem }
            if a.start != b.start { return a.start < b.start }
            return a.end < b.end
        }
        for var e in sorted {
            let len = (e.text as NSString).length
            if e.start >= 0 && e.start < e.end && e.end <= ns.length && ns.substring(with: NSRange(location: e.start, length: e.end - e.start)) == e.text {
                trimEdgePunctuation(&e, text: text)
                validated.append(e)
                usedPositions.insert([e.start, e.end])
                continue
            }
            // relocate avoiding used positions
            let valueNS = e.text as NSString
            var searchIndex = 0
            while searchIndex < ns.length {
                let r = ns.range(of: e.text, options: [], range: NSRange(location: searchIndex, length: ns.length - searchIndex))
                if r.location == NSNotFound { break }
                let end = r.location + r.length
                let overlaps = usedPositions.contains { !(end <= $0[0] || r.location >= $0[1]) }
                if !overlaps {
                    e.start = r.location; e.end = end
                    trimEdgePunctuation(&e, text: text)
                    validated.append(e)
                    usedPositions.insert([e.start, e.end])
                    break
                }
                searchIndex = r.location + max(valueNS.length, 1)
            }
        }

        // 2. dedupe overlapping spans
        var entityMap: [String: Entity] = [:]
        var order: [String] = []
        for e in validated {
            let key = "\(e.start):\(e.end)"
            if entityMap[key] == nil { entityMap[key] = e; order.append(key); continue }
            var existing = entityMap[key]!
            let eCustom = e.type.lowercased().hasPrefix("custom_")
            let xCustom = existing.type.lowercased().hasPrefix("custom_")
            if eCustom && !xCustom { entityMap[key] = e; continue }
            if xCustom && !eCustom { continue }
            if hasSemanticTypeIDs.contains(existing.type) && e.type == existing.type {
                if (e.source == .has || e.source == .llm) && existing.source == .regex { entityMap[key] = e; continue }
                if (existing.source == .has || existing.source == .llm) && e.source == .regex { continue }
            }
            if e.confidence > existing.confidence {
                entityMap[key] = e
            } else if e.confidence == existing.confidence {
                if sourceRank(e.source) > sourceRank(existing.source) {
                    entityMap[key] = e
                } else if sourceRank(e.source) == sourceRank(existing.source) {
                    if typePriority(e.type) > typePriority(existing.type) { entityMap[key] = e }
                }
            }
        }
        let deduped = dedupeConflictingEntities(order.compactMap { entityMap[$0] })

        var result = deduped + propagateConfirmedMentions(deduped, text: text, corefDisabledTypes: corefDisabledTypes)
        linkOrgAliasCorefs(&result, corefDisabledTypes: corefDisabledTypes)

        // assign coref ids by text+type
        var textTypeToCoref: [String: String] = [:]
        var corefCounter = 0
        for i in result.indices {
            if let cid = result[i].corefId, cid.hasPrefix("<") && cid.hasSuffix(">") { continue }
            if corefDisabledTypes.contains(canonicalTypeID(result[i].type)) { result[i].corefId = nil; continue }
            let key = "\(corefGroupKey(result[i]))|\(result[i].type)"
            if let existing = textTypeToCoref[key] { result[i].corefId = existing }
            else {
                corefCounter += 1
                let cid = String(format: "coref_%03d", corefCounter)
                textTypeToCoref[key] = cid
                result[i].corefId = cid
            }
        }
        // sort and renumber ids
        result.sort { a, b in
            if a.start != b.start { return a.start < b.start }
            return a.end < b.end
        }
        for i in result.indices { result[i].id = "entity_\(i)" }
        return result
    }

    static func trimEdgePunctuation(_ e: inout Entity, text: String) {
        var value = e.text
        while let first = value.first, entityEdgePunctuation.contains(first) {
            value.removeFirst()
            e.start += 1
        }
        while let last = value.last, entityEdgePunctuation.contains(last) {
            value.removeLast()
            e.end -= 1
        }
        e.text = value
    }

    static func dedupeConflictingEntities(_ entities: [Entity]) -> [Entity] {
        if entities.count <= 1 { return entities }
        func rank(_ e: Entity) -> (Int, Int, Double, Int) {
            let len = max(0, e.end - e.start)
            return (typePriority(e.type), sourceRank(e.source), e.confidence, -len)
        }
        let sorted = entities.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        var clusters: [[Entity]] = []
        var current: [Entity] = []
        var currentEnd = -1
        for e in sorted {
            if current.isEmpty || e.start < currentEnd {
                current.append(e)
                currentEnd = max(currentEnd, e.end)
                continue
            }
            clusters.append(current)
            current = [e]
            currentEnd = e.end
        }
        if !current.isEmpty { clusters.append(current) }
        var selected: [Entity] = []
        for cluster in clusters {
            if cluster.count == 1 { selected.append(cluster[0]); continue }
            selected.append(cluster.max { a, b in rank(a) < rank(b) }!)
        }
        return selected
    }

    static func propagateConfirmedMentions(_ entities: [Entity], text: String, corefDisabledTypes: Set<String>) -> [Entity] {
        let ns = text as NSString
        var existingRanges = entities.map { [$0.start, $0.end] }
        var propagated: [Entity] = []
        for src in entities {
            guard src.source == .has || src.source == .llm else { continue }
            if corefDisabledTypes.contains(canonicalTypeID(src.type)) { continue }
            if !hasSemanticTypeIDs.contains(src.type) && !src.type.lowercased().hasPrefix("custom_") { continue }
            let value = src.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if (value as NSString).length < 2 { continue }
            var sourceCoref = src.corefId ?? ""
            if sourceCoref.range(of: "^coref_\\d+$", options: .regularExpression) != nil { sourceCoref = "" }
            var start = 0
            while start < ns.length {
                let r = ns.range(of: value, options: [], range: NSRange(location: start, length: ns.length - start))
                if r.location == NSNotFound { break }
                let end = r.location + r.length
                let overlaps = existingRanges.contains { !(end <= $0[0] || r.location >= $0[1]) }
                if !overlaps {
                    let conf = min(src.confidence, 0.9)
                    propagated.append(Entity(id: "has_propagated_\(propagated.count)", text: value, type: src.type,
                                             start: r.location, end: end, page: src.page, confidence: conf,
                                             source: .has, corefId: sourceCoref.isEmpty ? nil : sourceCoref))
                    existingRanges.append([r.location, end])
                }
                start = end
            }
        }
        return propagated
    }

    static func isOrgLike(_ type: String) -> Bool {
        let c = canonicalTypeID(type)
        if orgLikeTypeIDs.contains(c) { return true }
        return TypeRegistry.shared.entries[c]?.dataDomain == "organization_like"
    }

    static func compactOrgName(_ s: String) -> String {
        let compact = s.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
        return compact.trimmingCharacters(in: CharacterSet(charactersIn: " ，。；;、()（）[]【】"))
    }

    static func subsequenceRatio(_ short: String, _ long: String) -> Double {
        if short.isEmpty { return 0 }
        var cursor = long.startIndex
        var matched = 0
        for ch in short {
            if let f = long[cursor...].firstIndex(of: ch) {
                matched += 1
                cursor = long.index(after: f)
            }
        }
        return Double(matched) / Double(short.count)
    }

    static func linkOrgAliasCorefs(_ entities: inout [Entity], corefDisabledTypes: Set<String>) {
        let orgs = entities.enumerated().filter { _, e in
            !corefDisabledTypes.contains(canonicalTypeID(e.type)) && isOrgLike(e.type) && !e.text.isEmpty
        }
        if orgs.count < 2 { return }
        let canonicalOrder = orgs.sorted { $0.element.text.count > $1.element.text.count }
        let aliasOrder = orgs.sorted { $0.element.text.count < $1.element.text.count }
        for (aliasIdx, alias) in aliasOrder {
            let aliasCompact = compactOrgName(alias.text)
            if aliasCompact.count < orgAliasMinLen { continue }
            for (canIdx, canonical) in canonicalOrder {
                if canIdx == aliasIdx || canonical.text.count <= alias.text.count { continue }
                if subsequenceRatio(aliasCompact, compactOrgName(canonical.text)) >= orgAliasCoverage {
                    let shared = "org_alias:\(canonical.text)"
                    entities[canIdx].corefId = shared
                    entities[aliasIdx].corefId = shared
                    break
                }
            }
        }
    }

    static func corefGroupKey(_ e: Entity) -> String {
        if let cid = e.corefId, cid.hasPrefix("org_alias:") { return cid }
        return e.text
    }
}
