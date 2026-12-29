import Foundation

/// 投标模式（port of backend/app/services/bid_mode.py core rules）:
/// 1. PDF page 1 (cover) is deleted;
/// 2. last page is deleted when its text looks like a supervision evaluation card;
/// 3. on remaining pages, entities matching the bid law-firm keep names are exempted.
public enum BidMode {
    public static let supervisionKeywords = ["监督评价卡", "监督评价表", "监督评价单", "监督评价记录"]
    public static let supervisionTitlePrefix = "监督评价"
    public static let nameMinPartialLen = 4
    public static let subsequenceRatioBar = 0.9

    public static func isSupervisionCard(_ text: String) -> Bool {
        let compact = text.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
        if compact.isEmpty { return false }
        if supervisionKeywords.contains(where: { compact.contains($0) }) { return true }
        return String(compact.prefix(60)).hasPrefix(supervisionTitlePrefix)
    }

    /// 1-based page numbers to delete: cover (1) + supervision-card last page.
    public static func deletedPages(pageTexts: [Int: String], pageCount: Int) -> [Int] {
        if pageCount <= 1 { return [] }
        var deleted: Set<Int> = [1]
        if let last = pageTexts[pageCount], isSupervisionCard(last) { deleted.insert(pageCount) }
        if pageCount - deleted.count < 1 { return [] }
        return deleted.sorted()
    }

    static func normalizeName(_ s: String) -> String {
        let compact = s.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
        return compact.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "，。；;、（）()[]【】《》“”\"'·.,:："))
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

    /// Whether `value` matches one of the keep names (full or alias, partial allowed for >=4 chars).
    public static func matchesKeepName(_ value: String, keepNames: [String]) -> Bool {
        let v = normalizeName(value)
        if v.isEmpty { return false }
        for raw in keepNames {
            let k = normalizeName(raw)
            if k.isEmpty { continue }
            if v == k { return true }
            if k.count >= nameMinPartialLen && (k.contains(v) || v.contains(k)) { return true }
            if v.count >= nameMinPartialLen && subsequenceRatio(v, k) >= subsequenceRatioBar { return true }
            if k.count >= nameMinPartialLen && subsequenceRatio(k, v) >= subsequenceRatioBar { return true }
        }
        return false
    }

    /// Mark entities whose text matches a keep name as unselected (exempt from redaction).
    @discardableResult
    public static func exemptEntities(_ entities: inout [Entity], keepNames: [String]) -> Int {
        let names = keepNames.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if names.isEmpty { return 0 }
        var exempted = 0
        for i in entities.indices where entities[i].selected && entities[i].type != "manual_region" &&
                matchesKeepName(entities[i].text, keepNames: names) {
            entities[i].selected = false
            exempted += 1
        }
        return exempted
    }
}
