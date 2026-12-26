import Foundation

/// Port of backend/app/services/redaction/replacement_strategy.py (RedactionContext).
/// Modes: SMART / MASK / STRUCTURED / CUSTOM. Same-entity consistency via entity_map/coref.
public final class RedactionContext {
    public let mode: ReplacementMode
    public var entityMap: [String: String] = [:]
    private var corefMap: [String: String] = [:]
    private var typeCounters: [String: Int] = [:]
    public var customReplacements: [String: String] = [:]

    // Oracle constants (replacement_strategy.py)
    static let maxChineseNumeral = 10
    static let structuredIndexWidth = 3
    static let maskMinLenPerson = 2
    static let maskMinLenPhone = 11
    static let maskMinLenIDCard = 18
    static let maskMinLenBankCard = 16
    static let maskKeepPrefixPhone = 3
    static let maskKeepSuffixPhone = 4
    static let maskKeepPrefixIDCard = 6
    static let maskKeepSuffixIDCard = 4
    static let maskKeepSuffixBankCard = 4
    static let chineseNums = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]

    static let structuredMap: [String: (String, String)] = [
        "PERSON": ("人物", "个人.姓名"),
        "ORG": ("组织", "企业.完整名称"),
        "ADDRESS": ("地点", "办公地址.完整地址"),
        "PHONE": ("电话", "固定电话.号码"),
        "ID_CARD": ("编号", "身份证.号码"),
        "BANK_CARD": ("编号", "银行卡.号码"),
        "CASE_NUMBER": ("编号", "案件编号.号码"),
        "DOCUMENT_NUMBER": ("编号", "文书编号.号码"),
        "BIRTH_DATE": ("日期/时间", "出生日期.年月日"),
        "DATE": ("日期/时间", "具体日期.年月日"),
        "AMOUNT": ("金额", "合同金额.数值"),
        "EMAIL": ("邮箱", "个人邮箱.地址"),
        "LICENSE_PLATE": ("编号", "车牌.号码"),
        "CONTRACT_NO": ("编号", "业务编号.代码"),
    ]

    static let compatibleHeads: [String: Set<String>] = [
        "PERSON": ["人名", "人物", "自然人"],
        "ORG": ["组织", "机构", "机构信息", "单位"],
        "ADDRESS": ["地址", "地点", "地理位置"],
        "ID_CARD": ["证件", "证件号码", "身份证", "编号"],
        "BANK_CARD": ["银行卡", "金融账户", "编号"],
        "BANK_ACCOUNT": ["金融账户", "银行账号", "账号", "编号"],
        "CASE_NUMBER": ["案件", "案件信息", "案号", "编号"],
        "DOCUMENT_NUMBER": ["文书编号", "法律文书号", "案号", "编号"],
        "BIRTH_DATE": ["出生日期", "生日", "日期", "日期/时间"],
        "DATE": ["时间", "时间信息", "日期", "日期/时间"],
        "AMOUNT": ["财务信息", "金额"],
        "LICENSE_PLATE": ["车辆信息", "车牌", "编号"],
        "PHONE": ["电话", "联系方式"],
        "EMAIL": ["邮箱", "邮件"],
    ]

    public init(mode: ReplacementMode) {
        self.mode = mode
    }

    public func setCustomReplacements(_ replacements: [String: String]) {
        customReplacements = replacements
    }

    private static func typeKey(for entity: Entity) -> String {
        let raw = entity.type.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.lowercased().hasPrefix("custom_") { return raw.lowercased() }
        return canonicalTypeID(raw)
    }

    private func corefKey(for entity: Entity, typeKey: String) -> String {
        guard let coref = entity.corefId, !coref.isEmpty else { return entity.text }
        if coref.hasPrefix("<") && coref.hasSuffix(">") {
            if Self.isStructuredTagCompatible(typeKey: typeKey, tag: coref) { return coref }
            return "\(typeKey):\(coref)"
        }
        return coref
    }

    static func isStructuredTagCompatible(typeKey: String, tag: String) -> Bool {
        // tag_head = tag[1:].split("[", 1)[0]
        let inner = String(tag.dropFirst())
        let head = String(inner.split(separator: "[", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        guard let compatible = compatibleHeads[typeKey] else { return false }
        return compatible.contains(head)
    }

    public func getReplacement(_ entity: Entity) -> String {
        let tk = Self.typeKey(for: entity)
        let key = corefKey(for: entity, typeKey: tk)
        if let existing = corefMap[key] {
            if entityMap[entity.text] == nil { entityMap[entity.text] = existing }
            return existing
        }
        let replacement: String
        switch mode {
        case .custom:
            if let custom = customReplacements[entity.text] {
                replacement = custom
            } else if let rep = entity.replacement {
                replacement = rep
            } else {
                replacement = generateSmartReplacement(entity, typeKey: tk)
            }
        case .mask:
            replacement = generateMaskReplacement(entity, typeKey: tk)
        case .structured:
            replacement = generateStructuredReplacement(entity, typeKey: tk)
        case .smart:
            replacement = generateSmartReplacement(entity, typeKey: tk)
        }
        corefMap[key] = replacement
        if entityMap[entity.text] == nil { entityMap[entity.text] = replacement }
        return replacement
    }

    private func nextCount(_ typeKey: String) -> Int {
        let c = (typeCounters[typeKey] ?? 0) + 1
        typeCounters[typeKey] = c
        return c
    }

    private func generateSmartReplacement(_ entity: Entity, typeKey: String) -> String {
        let count = nextCount(typeKey)
        let label = TypeRegistry.shared.name(for: typeKey) ?? TypeRegistry.shared.label(for: typeKey) ?? "敏感信息"
        let numStr = count <= Self.maxChineseNumeral ? Self.chineseNums[count] : String(count)
        return "[\(label)\(numStr)]"
    }

    private func generateMaskReplacement(_ entity: Entity, typeKey: String) -> String {
        let text = entity.text
        let length = text.count
        switch typeKey {
        case "PERSON":
            if length >= Self.maskMinLenPerson {
                return String(text.prefix(1)) + String(repeating: "*", count: length - 1)
            }
            return "*"
        case "PHONE":
            if length >= Self.maskMinLenPhone {
                return String(text.prefix(Self.maskKeepPrefixPhone)) + "****" + String(text.suffix(Self.maskKeepSuffixPhone))
            }
            return String(repeating: "*", count: length)
        case "ID_CARD":
            if length >= Self.maskMinLenIDCard {
                return String(text.prefix(Self.maskKeepPrefixIDCard)) + "********" + String(text.suffix(Self.maskKeepSuffixIDCard))
            }
            return String(repeating: "*", count: length)
        case "BANK_CARD":
            if length >= Self.maskMinLenBankCard {
                return String(repeating: "*", count: length - Self.maskKeepSuffixBankCard) + String(text.suffix(Self.maskKeepSuffixBankCard))
            }
            return String(repeating: "*", count: length)
        default:
            return String(repeating: "*", count: length)
        }
    }

    private func generateStructuredReplacement(_ entity: Entity, typeKey: String) -> String {
        if let template = TypeRegistry.shared.tagTemplate(for: typeKey) {
            let index = nextCount(typeKey)
            let idx = String(format: "%0\(Self.structuredIndexWidth)d", index)
            return template.replacingOccurrences(of: "{index}", with: idx)
        }
        let index = nextCount(typeKey)
        let idx = String(format: "%0\(Self.structuredIndexWidth)d", index)
        if typeKey.lowercased().hasPrefix("custom_") {
            let label = TypeRegistry.shared.name(for: typeKey) ?? typeKey
            return "<\(label)[\(idx)].完整值>"
        }
        if let (category, path) = Self.structuredMap[typeKey] {
            return "<\(category)[\(idx)].\(path)>"
        }
        let label = TypeRegistry.shared.name(for: typeKey) ?? typeKey
        return "<\(label)[\(idx)].完整名称>"
    }
}

/// Oracle: build_preview_entity_map — only selected entities participate.
public func buildPreviewEntityMap(entities: [Entity], config: RedactionConfig) -> [String: String] {
    let ctx = RedactionContext(mode: config.replacementMode)
    ctx.setCustomReplacements(config.customReplacements)
    for entity in entities where entity.selected {
        _ = ctx.getReplacement(entity)
    }
    return ctx.entityMap
}
