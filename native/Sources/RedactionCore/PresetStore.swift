import Foundation

/// Preset / entity-type / bid-config stores (M6c-lite): JSON files under
/// Application Support so the native app has the same editable configuration
/// surface as the Python oracle (preset_service / entity_type_service / bid_mode).
public struct EntityTypeEntry: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var description: String
    public var examples: [String]
    public var color: String
    public var useLLM: Bool
    public var tagTemplate: String?
    public var dataDomain: String?
    public var genericTarget: String?
    public var corefEnabled: Bool
    public var defaultEnabled: Bool
    public var enabled: Bool
    public var regexPattern: String?

    public init(id: String, name: String, description: String = "", examples: [String] = [],
                color: String = "#6B7280", useLLM: Bool = true, tagTemplate: String? = nil,
                dataDomain: String? = nil, genericTarget: String? = nil,
                corefEnabled: Bool = true, defaultEnabled: Bool = false, enabled: Bool = true,
                regexPattern: String? = nil) {
        self.id = id; self.name = name; self.description = description; self.examples = examples
        self.color = color; self.useLLM = useLLM; self.tagTemplate = tagTemplate
        self.dataDomain = dataDomain; self.genericTarget = genericTarget
        self.corefEnabled = corefEnabled; self.defaultEnabled = defaultEnabled
        self.enabled = enabled; self.regexPattern = regexPattern
    }

    enum CodingKeys: String, CodingKey {
        case id, name, description, examples, color, useLLM, tagTemplate
        case dataDomain, genericTarget, corefEnabled, defaultEnabled, enabled, regexPattern
    }
}

public struct RedactionPreset: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var kind: String             // "text" | "vision"
    public var entityTypeIDs: [String]
    public var visualTypeIDs: [String]
    public var replacementMode: String
    public var builtIn: Bool

    public init(id: String, name: String, kind: String, entityTypeIDs: [String],
                visualTypeIDs: [String] = [], replacementMode: String = "structured",
                builtIn: Bool = false) {
        self.id = id; self.name = name; self.kind = kind
        self.entityTypeIDs = entityTypeIDs; self.visualTypeIDs = visualTypeIDs
        self.replacementMode = replacementMode; self.builtIn = builtIn
    }
}

public struct BidConfig: Codable, Equatable, Sendable {
    public var lawFirmNames: [String]
    public init(lawFirmNames: [String] = []) { self.lawFirmNames = lawFirmNames }
}

public final class ConfigStore: @unchecked Sendable {
    public static let shared = ConfigStore()
    private let dir: URL
    private let lock = NSLock()
    private var entityTypesCache: [EntityTypeEntry]?
    private var presetsCache: [RedactionPreset]?
    private var bidCache: BidConfig?

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        dir = base.appendingPathComponent("RedactionEverything", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func url(_ name: String) -> URL { dir.appendingPathComponent(name) }

    // MARK: - Entity types

    /// Default entity types from the bundled `type_registry.json` (106 types).
    public static func defaultEntityTypes() -> [EntityTypeEntry] {
        var out: [EntityTypeEntry] = []
        let presetOrder = TypeRegistry.shared.entries.keys.sorted()
        for id in presetOrder {
            guard let e = TypeRegistry.shared.entries[id] else { continue }
            out.append(EntityTypeEntry(id: id, name: e.name, description: e.description,
                                       examples: [], color: e.color, useLLM: true,
                                       tagTemplate: e.tagTemplate, dataDomain: e.dataDomain,
                                       genericTarget: nil, corefEnabled: e.corefEnabled,
                                       defaultEnabled: e.defaultEnabled, enabled: true,
                                       regexPattern: nil))
        }
        // Built-in order for the 11 default types first (matches preset_pipeline_types order).
        let order = ["PERSON", "ID_CARD", "PASSPORT", "SOCIAL_SECURITY", "BIOMETRIC", "PHONE",
                     "EMAIL", "ADDRESS", "POSTAL_CODE", "GPS_LOCATION", "USERNAME_PASSWORD",
                     "AUTH_SECRET", "BANK_CARD", "BANK_ACCOUNT", "BANK_NAME", "AMOUNT",
                     "DEVICE_ID", "IP_ADDRESS", "URL_WEBSITE", "ORG", "COMPANY_NAME",
                     "INSTITUTION_NAME", "GOVERNMENT_AGENCY", "WORK_UNIT", "DEPARTMENT_NAME",
                     "PROJECT_NAME", "CREDIT_CODE", "TAX_ID", "DATE", "BIRTH_DATE", "TIME", "AGE",
                     "GENDER", "OCCUPATION", "NATIONALITY", "NATIVE_PLACE", "ETHNICITY",
                     "MARITAL_STATUS", "HEALTH_INFO", "RELIGION", "POLITICAL", "SEXUAL_ORIENTATION",
                     "CASE_NUMBER", "DOCUMENT_NUMBER", "CERT_NO", "LICENSE_PLATE", "VIN",
                     "CRIMINAL_RECORD", "LEGAL_CASE_ID", "LEGAL_CLAIM", "FIN_CUSTOMER_ID",
                     "FIN_TRANSACTION_ID", "FIN_MERCHANT_ID", "FIN_RISK_RATING", "MED_DEPARTMENT",
                     "MED_RECORD_ID", "MED_DIAGNOSIS", "MED_MEDICATION", "MED_EXAM_RESULT",
                     "MED_CHIEF_COMPLAINT", "MED_PRESENT_ILLNESS", "MED_PAST_HISTORY",
                     "MED_ALLERGY_HISTORY", "MED_PROCEDURE", "MED_ORDER", "MED_VITAL_SIGN",
                     "REGISTRATION_NO", "INPATIENT_NO"]
        let index = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        out.sort { (index[$0.id] ?? 9999) < (index[$1.id] ?? 9999) }
        return out
    }

    public func entityTypes() -> [EntityTypeEntry] {
        lock.lock(); defer { lock.unlock() }
        if let c = entityTypesCache { return c }
        if let data = try? Data(contentsOf: url("entity_types.json")),
           let decoded = try? JSONDecoder().decode([EntityTypeEntry].self, from: data) {
            entityTypesCache = decoded
            return decoded
        }
        let defaults = Self.defaultEntityTypes()
        entityTypesCache = defaults
        return defaults
    }

    public func saveEntityTypes(_ types: [EntityTypeEntry]) {
        lock.lock(); defer { lock.unlock() }
        entityTypesCache = types
        if let data = try? JSONEncoder().encode(types) { try? data.write(to: url("entity_types.json"), options: .atomic) }
    }

    public func resetEntityTypes() {
        saveEntityTypes(Self.defaultEntityTypes())
    }

    public func upsertEntityType(_ entry: EntityTypeEntry) {
        var all = entityTypes()
        if let i = all.firstIndex(where: { $0.id == entry.id }) { all[i] = entry } else { all.append(entry) }
        saveEntityTypes(all)
    }

    public func deleteEntityType(_ id: String) {
        var all = entityTypes().filter { $0.id != id }
        saveEntityTypes(all)
    }

    // MARK: - Presets (recognition lists: text / vision)

    /// The 11 factory default text types (mirrors preset_pipeline_types ocr_has default_enabled).
    public static let defaultTextTypeIDs: [String] = [
        "PERSON", "ID_CARD", "PASSPORT", "PHONE", "EMAIL", "ADDRESS",
        "BANK_CARD", "AMOUNT", "INSTITUTION_NAME", "CREDIT_CODE", "DATE",
    ]
    public static let defaultVisionTypeIDs: [String] = ["official_seal", "signature"]

    public static func defaultPresets() -> [RedactionPreset] {
        let defaultText = defaultTextTypeIDs
        let defaultVision = defaultVisionTypeIDs
        let industry: [(String, String, [String], [String])] = [
            ("industry_finance", "金融行业",
             ["PERSON", "ID_CARD", "PASSPORT", "PHONE", "EMAIL", "ADDRESS", "BANK_CARD", "BANK_ACCOUNT", "BANK_NAME", "AMOUNT", "INSTITUTION_NAME", "DATE", "FIN_CUSTOMER_ID", "FIN_TRANSACTION_ID", "FIN_MERCHANT_ID", "FIN_RISK_RATING"],
             ["face", "id_card", "bank_card", "official_seal", "signature", "qr_code"]),
            ("industry_legal", "法律行业",
             ["PERSON", "ID_CARD", "PHONE", "EMAIL", "ADDRESS", "ORG", "LEGAL_CASE_ID", "LEGAL_CLAIM", "CASE_NUMBER", "DATE", "AMOUNT", "INSTITUTION_NAME"],
             ["face", "id_card", "official_seal", "signature"]),
            ("industry_medical", "医疗行业",
             ["PERSON", "ID_CARD", "PHONE", "ADDRESS", "MED_RECORD_ID", "MED_DIAGNOSIS", "MED_MEDICATION", "MED_EXAM_RESULT", "MED_CHIEF_COMPLAINT", "MED_PRESENT_ILLNESS", "MED_PAST_HISTORY", "MED_ALLERGY_HISTORY", "MED_PROCEDURE", "MED_ORDER", "MED_VITAL_SIGN", "INPATIENT_NO", "DATE", "MED_DEPARTMENT"],
             ["face", "id_card", "official_seal", "signature"]),
            ("industry_gov", "政务行业",
             ["PERSON", "ID_CARD", "PHONE", "EMAIL", "ADDRESS", "GOVERNMENT_AGENCY", "WORK_UNIT", "DATE", "CREDIT_CODE"],
             ["face", "id_card", "official_seal", "signature"]),
        ]
        var out: [RedactionPreset] = [
            RedactionPreset(id: "default_text", name: "系统默认清单", kind: "text",
                            entityTypeIDs: defaultText, visualTypeIDs: [], replacementMode: "structured", builtIn: true),
            RedactionPreset(id: "default_vision", name: "系统默认清单", kind: "vision",
                            entityTypeIDs: defaultText, visualTypeIDs: defaultVision, replacementMode: "structured", builtIn: true),
        ]
        for (id, name, text, vision) in industry {
            out.append(RedactionPreset(id: id, name: name, kind: "text", entityTypeIDs: text,
                                       visualTypeIDs: [], replacementMode: "structured", builtIn: true))
            out.append(RedactionPreset(id: id + "_vision", name: name, kind: "vision",
                                       entityTypeIDs: text, visualTypeIDs: vision,
                                       replacementMode: "structured", builtIn: true))
        }
        return out
    }

    public func presets() -> [RedactionPreset] {
        lock.lock(); defer { lock.unlock() }
        if let c = presetsCache { return c }
        if let data = try? Data(contentsOf: url("presets.json")),
           let decoded = try? JSONDecoder().decode([RedactionPreset].self, from: data) {
            presetsCache = decoded
            return decoded
        }
        let defaults = Self.defaultPresets()
        presetsCache = defaults
        return defaults
    }

    public func savePresets(_ presets: [RedactionPreset]) {
        lock.lock(); defer { lock.unlock() }
        presetsCache = presets
        if let data = try? JSONEncoder().encode(presets) { try? data.write(to: url("presets.json"), options: .atomic) }
    }

    public func resetPresets() { savePresets(Self.defaultPresets()) }

    // MARK: - Bid config

    public func bidConfig() -> BidConfig {
        lock.lock(); defer { lock.unlock() }
        if let c = bidCache { return c }
        if let data = try? Data(contentsOf: url("bid_config.json")),
           let decoded = try? JSONDecoder().decode(BidConfig.self, from: data) {
            bidCache = decoded
            return decoded
        }
        let d = BidConfig()
        bidCache = d
        return d
    }

    public func saveBidConfig(_ cfg: BidConfig) {
        lock.lock(); defer { lock.unlock() }
        bidCache = cfg
        if let data = try? JSONEncoder().encode(cfg) { try? data.write(to: url("bid_config.json"), options: .atomic) }
    }

    // MARK: - Export/import presets JSON

    public func exportPresetsJSON() -> Data? {
        let payload: [String: Any] = [
            "presets": presets().map { p -> [String: Any] in
                ["id": p.id, "name": p.name, "kind": p.kind, "entity_type_ids": p.entityTypeIDs,
                 "visual_type_ids": p.visualTypeIDs, "replacement_mode": p.replacementMode, "built_in": p.builtIn]
            },
            "entity_types": entityTypes().map { t -> [String: Any] in
                ["id": t.id, "name": t.name, "description": t.description, "enabled": t.enabled,
                 "coref_enabled": t.corefEnabled, "default_enabled": t.defaultEnabled,
                 "regex_pattern": t.regexPattern ?? "", "tag_template": t.tagTemplate ?? "",
                 "data_domain": t.dataDomain ?? ""]
            },
        ]
        return try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
    }
}
