import Foundation

/// Deterministic identity rules (native superset recall, DECISIONS D-010).
/// The Python oracle relies on HaS NER for PHONE/ID_CARD/BANK_CARD/EMAIL; the
/// native build adds validated rule hits (`source = .rule`) so identity misses
/// are impossible even if the LLM output varies.
public struct RuleEntity: Equatable, Sendable {
    public let text: String
    public let type: String
    public let start: Int   // UTF-16 offsets
    public let end: Int
}

public enum RuleEngine {
    public struct Options: Sendable {
        public var email: Bool = true
        public var phone: Bool = true
        public var idCard: Bool = true
        public var bankCard: Bool = true
        public var creditCode: Bool = true
        public var passport: Bool = true
        public init() {}
    }

    public static func extract(_ text: String, options: Options = Options()) -> [RuleEntity] {
        var out: [RuleEntity] = []
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)

        func add(_ regex: String, _ type: String, _ validate: ((String) -> Bool)? = nil) {
            guard let re = try? NSRegularExpression(pattern: regex, options: []) else { return }
            re.enumerateMatches(in: text, options: [], range: full) { match, _, _ in
                guard let m = match else { return }
                let s = ns.substring(with: m.range)
                if let validate, !validate(s) { return }
                out.append(RuleEntity(text: s, type: type, start: m.range.location, end: m.range.location + m.range.length))
            }
        }

        if options.email {
            add(#"(?<![A-Za-z0-9._%+-])[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}(?![A-Za-z0-9-])"#, "EMAIL")
        }
        if options.idCard {
            // 18-digit mainland ID with GB 11643 checksum; final char may be X.
            add(#"(?<![0-9A-Za-z])[1-9]\d{5}(?:19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])\d{3}[\dXx](?![0-9A-Za-z])"#, "ID_CARD") { isValidChineseIDCard($0) }
            // 15-digit legacy ID (rare) — no checksum digit
            add(#"(?<![0-9A-Za-z])[1-9]\d{5}\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])\d{3}(?![0-9A-Za-z])"#, "ID_CARD")
        }
        if options.bankCard {
            // 16–19 digits with Luhn; also 15-digit Amex. Avoid overlapping the 18-digit ID_CARD
            // by requiring Luhn to pass and not looking like an ID (handled by dedupe overlap later).
            add(#"(?<![0-9])(?:\d[ -]?){15,18}\d(?![0-9])"#, "BANK_CARD") { raw in
                let digits = raw.filter { $0.isNumber }
                guard digits.count >= 15 && digits.count <= 19 else { return false }
                // Never treat an 18-digit valid ID card number as a bank card.
                if digits.count == 18 && isValidChineseIDCard(digits) { return false }
                // Credit code check: 18 chars starting with 91/92/93/... handled in creditCode.
                return luhnValid(digits)
            }
        }
        if options.phone {
            // Mainland mobile: 1[3-9]\d{9} with boundaries that avoid longer digit runs.
            add(#"(?<![0-9])(?:\+?86[- ]?)?1[3-9]\d{9}(?![0-9])"#, "PHONE") { raw in
                let digits = raw.filter { $0.isNumber }
                return digits.count == 11 || (digits.count == 13 && digits.hasPrefix("86"))
            }
        }
        if options.creditCode {
            add(#"(?<![0-9A-Za-z])[0-9A-HJ-NPQRTUWXY]{2}\d{6}[0-9A-HJ-NPQRTUWXY]{10}(?![0-9A-Za-z])"#, "CREDIT_CODE") { _ in true }
        }
        if options.passport {
            add(#"(?<![0-9A-Za-z])[EGP]\d{8}(?![0-9A-Za-z])"#, "PASSPORT")
        }

        return dedupeOverlaps(out)
    }

    // MARK: - Validation helpers

    public static func luhnValid(_ digits: String) -> Bool {
        var sum = 0
        let rev = Array(digits.reversed())
        for (i, ch) in rev.enumerated() {
            guard let d = ch.wholeNumberValue else { return false }
            if i % 2 == 1 {
                let t = d * 2
                sum += t > 9 ? t - 9 : t
            } else {
                sum += d
            }
        }
        return !digits.isEmpty && sum % 10 == 0
    }

    public static func isValidChineseIDCard(_ input: String) -> Bool {
        let s = input.uppercased()
        guard s.count == 18 else { return false }
        let chars = Array(s)
        let weights = [7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2]
        let checkChars = Array("10X98765432")
        guard let last = chars.last, "0123456789X".contains(last) else { return false }
        var sum = 0
        for i in 0..<17 {
            guard let d = chars[i].wholeNumberValue else { return false }
            sum += d * weights[i]
        }
        return checkChars[sum % 11] == last
    }

    /// Resolve overlapping rule hits: longer/stronger type wins, then earlier start.
    static func dedupeOverlaps(_ items: [RuleEntity]) -> [RuleEntity] {
        let priority: [String: Int] = [
            "ID_CARD": 5, "CREDIT_CODE": 5, "PASSPORT": 4,
            "BANK_CARD": 3, "EMAIL": 3, "PHONE": 2,
        ]
        let sorted = items.sorted { a, b in
            let la = a.end - a.start, lb = b.end - b.start
            if la != lb { return la > lb }
            if a.start != b.start { return a.start < b.start }
            return (priority[a.type] ?? 0) > (priority[b.type] ?? 0)
        }
        var kept: [RuleEntity] = []
        for item in sorted {
            let overlaps = kept.contains { k in item.start < k.end && k.start < item.end }
            if !overlaps { kept.append(item) }
        }
        return kept.sorted { $0.start < $1.start }
    }
}
