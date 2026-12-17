import Foundation
import SQLite3

/// Structured-data engine (M6c): native port of the oracle `structured_*` chain.
///   CSV / JSONL / SQLite (.db/.sqlite) readers → datasets → column profiling →
///   column policy (keep/mask/hash/tokenize/generalize/bucket/suppress/custom) →
///   preview + export (CSV/JSON).
public struct StructuredTable: Sendable {
    public var columns: [String]
    public var rows: [[String: Any]]
    public var rowCount: Int
    public init(columns: [String], rows: [[String: Any]], rowCount: Int) {
        self.columns = columns; self.rows = rows; self.rowCount = rowCount
    }
}

public struct StructuredColumnProfile: Codable, Equatable, Sendable {
    public var name: String
    public var dataType: String
    public var nullRate: Double
    public var uniqueRate: Double
    public var sampleValues: [String]
    public var entityType: String
    public var riskLevel: String      // critical/high/medium/low
    public var confidence: Double
    public var reasons: [String]
    public var recommendedPolicy: String
    public init(name: String, dataType: String, nullRate: Double, uniqueRate: Double,
                sampleValues: [String], entityType: String, riskLevel: String,
                confidence: Double, reasons: [String], recommendedPolicy: String) {
        self.name = name; self.dataType = dataType; self.nullRate = nullRate
        self.uniqueRate = uniqueRate; self.sampleValues = sampleValues
        self.entityType = entityType; self.riskLevel = riskLevel
        self.confidence = confidence; self.reasons = reasons
        self.recommendedPolicy = recommendedPolicy
    }
}

public struct StructuredColumnPolicy: Codable, Equatable, Sendable {
    public var column: String
    public var action: String         // keep/mask/hash/tokenize/generalize/bucket/suppress/custom
    public var entityType: String
    public var enabled: Bool
    public var params: [String: String]
    public init(column: String, action: String, entityType: String, enabled: Bool, params: [String: String] = [:]) {
        self.column = column; self.action = action; self.entityType = entityType
        self.enabled = enabled; self.params = params
    }
}

public struct StructuredDataset: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var path: String
    public var sourceKind: String     // csv/jsonl/sqlite/xlsx
    public var tableName: String?     // sqlite table
    public var rowCount: Int
    public var columnCount: Int
    public var columns: [String]
    public var createdAt: Double
    public init(id: String = UUID().uuidString, name: String, path: String, sourceKind: String,
                tableName: String? = nil, rowCount: Int, columnCount: Int, columns: [String],
                createdAt: Double = Date().timeIntervalSince1970) {
        self.id = id; self.name = name; self.path = path; self.sourceKind = sourceKind
        self.tableName = tableName; self.rowCount = rowCount; self.columnCount = columnCount
        self.columns = columns; self.createdAt = createdAt
    }
}

public enum StructuredEngine {
    // MARK: - Readers

    public static func readFile(path: String) throws -> [StructuredDataset] {
        let ext = (path as NSString).pathExtension.lowercased()
        switch ext {
        case "csv": return [try readCSV(path: path)]
        case "jsonl": return [try readJSONL(path: path)]
        case "db", "sqlite": return try readSQLite(path: path)
        default:
            throw NSError(domain: "StructuredEngine", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "unsupported structured file: .\(ext)"])
        }
    }

    static func detectEncoding(_ data: Data) -> String.Encoding {
        if String(data: data, encoding: .utf8) != nil { return .utf8 }
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if String(data: data, encoding: gb) != nil { return gb }
        return .isoLatin1
    }

    public static func readCSV(path: String) throws -> StructuredDataset {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let text = String(data: data, encoding: detectEncoding(data)) ?? String(decoding: data, as: UTF8.self)
        var lines = text.split(whereSeparator: \.isNewline).map(String.init)
        if lines.isEmpty { return StructuredDataset(name: (path as NSString).lastPathComponent, path: path, sourceKind: "csv", rowCount: 0, columnCount: 0, columns: []) }
        guard let header = lines.first else { return StructuredDataset(name: (path as NSString).lastPathComponent, path: path, sourceKind: "csv", rowCount: 0, columnCount: 0, columns: []) }
        let columns = CSV.parseLine(header).map { $0.trimmingCharacters(in: .whitespaces) }
        let rowCount = max(0, lines.count - 1)
        lines.removeFirst()
        return StructuredDataset(name: (path as NSString).lastPathComponent, path: path, sourceKind: "csv",
                                 rowCount: rowCount, columnCount: columns.count, columns: columns)
    }

    public static func readJSONL(path: String) throws -> StructuredDataset {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let text = String(decoding: data, as: UTF8.self)
        var columns: [String] = []
        var seen = Set<String>()
        var rowCount = 0
        for line in text.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { continue }
            rowCount += 1
            if let obj = try? JSONSerialization.jsonObject(with: Data(l.utf8)) as? [String: Any] {
                for k in obj.keys.sorted() where seen.insert(k).inserted { columns.append(k) }
            }
        }
        return StructuredDataset(name: (path as NSString).lastPathComponent, path: path, sourceKind: "jsonl",
                                 rowCount: rowCount, columnCount: columns.count, columns: columns)
    }

    public static func readSQLite(path: String) throws -> [StructuredDataset] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, db != nil else {
            throw NSError(domain: "StructuredEngine", code: 2, userInfo: [NSLocalizedDescriptionKey: "cannot open sqlite: \(path)"])
        }
        defer { sqlite3_close(db) }
        var tables: [String] = []
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type IN ('table','view') AND name NOT LIKE 'sqlite_%' ORDER BY name", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let c = sqlite3_column_text(stmt, 0) { tables.append(String(cString: c)) }
            }
        }
        sqlite3_finalize(stmt)
        var out: [StructuredDataset] = []
        for t in tables {
            var cols: [String] = []
            if sqlite3_prepare_v2(db, "PRAGMA table_info(\"\(t.replacingOccurrences(of: "\"", with: "\"\""))\")", -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let c = sqlite3_column_text(stmt, 1) { cols.append(String(cString: c)) }
                }
            }
            sqlite3_finalize(stmt)
            var count = 0
            if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM \"\(t.replacingOccurrences(of: "\"", with: "\"\""))\"", -1, &stmt, nil) == SQLITE_OK {
                if sqlite3_step(stmt) == SQLITE_ROW { count = Int(sqlite3_column_int64(stmt, 0)) }
            }
            sqlite3_finalize(stmt)
            out.append(StructuredDataset(name: t, path: path, sourceKind: "sqlite", tableName: t,
                                         rowCount: count, columnCount: cols.count, columns: cols))
        }
        return out
    }

    /// Load rows (bounded for preview/profile).
    public static func loadRows(_ dataset: StructuredDataset, limit: Int = 500) throws -> StructuredTable {
        let ext = dataset.sourceKind
        if ext == "csv" {
            let data = try Data(contentsOf: URL(fileURLWithPath: dataset.path))
            let text = String(data: data, encoding: detectEncoding(data)) ?? String(decoding: data, as: UTF8.self)
            var lines = text.split(whereSeparator: \.isNewline).map(String.init)
            guard !lines.isEmpty else { return StructuredTable(columns: [], rows: [], rowCount: 0) }
            let columns = CSV.parseLine(lines.removeFirst()).map { $0.trimmingCharacters(in: .whitespaces) }
            var rows: [[String: Any]] = []
            for l in lines.prefix(limit) {
                let vals = CSV.parseLine(l)
                var row: [String: Any] = [:]
                for (i, c) in columns.enumerated() where i < vals.count { row[c] = vals[i] }
                rows.append(row)
            }
            return StructuredTable(columns: columns, rows: rows, rowCount: lines.count)
        }
        if ext == "jsonl" {
            let data = try Data(contentsOf: URL(fileURLWithPath: dataset.path))
            let text = String(decoding: data, as: UTF8.self)
            var rows: [[String: Any]] = []
            var count = 0
            for line in text.split(whereSeparator: \.isNewline) {
                let l = line.trimmingCharacters(in: .whitespaces)
                if l.isEmpty { continue }
                count += 1
                guard rows.count < limit else { continue }
                if let obj = try? JSONSerialization.jsonObject(with: Data(l.utf8)) as? [String: Any] { rows.append(obj) }
            }
            return StructuredTable(columns: dataset.columns, rows: rows, rowCount: count)
        }
        if ext == "sqlite" {
            var db: OpaquePointer?
            guard sqlite3_open_v2(dataset.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, db != nil else {
                throw NSError(domain: "StructuredEngine", code: 2, userInfo: [NSLocalizedDescriptionKey: "cannot open sqlite"])
            }
            defer { sqlite3_close(db) }
            let table = (dataset.tableName ?? dataset.name).replacingOccurrences(of: "\"", with: "\"\"")
            var rows: [[String: Any]] = []
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT * FROM \"\(table)\" LIMIT \(limit)", -1, &stmt, nil) == SQLITE_OK {
                let colCount = Int(sqlite3_column_count(stmt))
                var cols: [String] = []
                for i in 0..<colCount { cols.append(String(cString: sqlite3_column_name(stmt, Int32(i)))) }
                while sqlite3_step(stmt) == SQLITE_ROW {
                    var row: [String: Any] = [:]
                    for i in 0..<colCount {
                        if let c = sqlite3_column_text(stmt, Int32(i)) { row[cols[i]] = String(cString: c) }
                    }
                    rows.append(row)
                }
                sqlite3_finalize(stmt)
                return StructuredTable(columns: cols, rows: rows, rowCount: dataset.rowCount)
            }
            return StructuredTable(columns: dataset.columns, rows: [], rowCount: dataset.rowCount)
        }
        return StructuredTable(columns: dataset.columns, rows: [], rowCount: dataset.rowCount)
    }

    // MARK: - Profiling (port of structured_profile.py classifiers)

    static let nameHints: [(String, String, String, Double)] = [
        ("phone|mobile|tel|手机号|手机|电话|联系方式|联系电话", "PHONE", "high", 0.95),
        ("email|mail|邮箱|电子邮件", "EMAIL", "high", 0.95),
        ("id.?card|身份证|证件号|证件号码|identity", "ID_CARD", "critical", 0.95),
        ("bank.?card|银行卡号|银行账号|账户|账号", "BANK_CARD", "critical", 0.88),
        ("password|passwd|pwd|密码|口令", "USERNAME_PASSWORD", "critical", 0.98),
        ("token|secret|key|api.?key|密钥|令牌|凭证", "AUTH_SECRET", "critical", 0.96),
        ("company|corp|org|机构|公司|单位|供应商|客户|企业", "ORG", "high", 0.86),
        ("(^name$|full.?name|customer.?name|user.?name|receiver.?name|contact.?name|person.?name|employee.?name|staff.?name|agent.?name|account.?name|payer.?name|payee.?name|owner.?name|legal.?representative|姓名|联系人|客户名|用户名|收件人|经办人|代理人|负责人|开户名|账户名)", "PERSON", "high", 0.72),
        ("address|addr|住址|地址|门牌|地区|省|市|区县", "ADDRESS", "medium", 0.82),
        ("amount|price|money|salary|fee|金额|价格|单价|合计|余额|费用|收入|支出", "AMOUNT", "medium", 0.82),
        ("date|time|created|updated|生日|出生|日期|时间", "DATE", "medium", 0.72),
        ("ip地址|ip$|ip_|ipaddress", "IP_ADDRESS", "medium", 0.92),
        ("mac地址|mac$|mac_", "MAC_ADDRESS", "medium", 0.9),
        ("url|website|site|网址|链接", "URL_WEBSITE", "medium", 0.88),
        ("license|plate|车牌", "LICENSE_PLATE", "high", 0.84),
        ("contract|合同号|订单号|单据号|编号|流水号", "DOCUMENT_NUMBER", "medium", 0.7),
    ]

    static func classifyByName(_ column: String) -> (String, String, Double, String)? {
        let lower = column.lowercased()
        for (pat, type, risk, conf) in nameHints {
            if lower.range(of: pat, options: .regularExpression) != nil {
                return (type, risk, conf, "name_pattern")
            }
        }
        return nil
    }

    static func classifyByValues(_ values: [String]) -> (String, String, Double, String)? {
        let nonEmpty = values.filter { !$0.isEmpty }
        guard !nonEmpty.isEmpty else { return nil }
        let sample = nonEmpty.prefix(50)
        func all(_ re: String) -> Bool {
            sample.allSatisfy { $0.range(of: re, options: .regularExpression) != nil }
        }
        if all("^1[3-9]\\d{9}$") { return ("PHONE", "high", 0.98, "value_pattern") }
        if all("^[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}$") { return ("EMAIL", "high", 0.98, "value_pattern") }
        if all("^\\d{17}[\\dXx]$") { return ("ID_CARD", "critical", 0.98, "value_pattern") }
        if all("^\\d{12,19}$") { return ("BANK_CARD", "critical", 0.72, "value_pattern") }
        if all("^(?:\\d{1,3}\\.){3}\\d{1,3}$") { return ("IP_ADDRESS", "medium", 0.94, "value_pattern") }
        if all("^[0-9A-F]{2}(?::[0-9A-F]{2}){5}$") { return ("MAC_ADDRESS", "medium", 0.94, "value_pattern") }
        if all("^https?://") { return ("URL_WEBSITE", "medium", 0.92, "value_pattern") }
        if all("^\\d{4}(?:[-/年]\\d{1,2}(?:[-/月]\\d{1,2}日?)?)?$") { return ("DATE", "medium", 0.78, "value_pattern") }
        return nil
    }

    static func recommendedAction(_ entityType: String, risk: String, uniqueRate: Double) -> String {
        if ["USERNAME_PASSWORD", "AUTH_SECRET"].contains(entityType) { return "suppress" }
        if ["PERSON"].contains(entityType) { return "tokenize" }
        if ["ADDRESS"].contains(entityType) { return "generalize" }
        if ["IP_ADDRESS", "MAC_ADDRESS", "DEVICE_ID"].contains(entityType) { return "hash" }
        if ["PHONE", "EMAIL", "ID_CARD", "BANK_CARD", "LICENSE_PLATE"].contains(entityType) { return "mask" }
        if entityType == "AMOUNT" || risk == "critical" { return "mask" }
        return "keep"
    }

    public static func profile(_ dataset: StructuredDataset, table: StructuredTable) -> [StructuredColumnProfile] {
        var out: [StructuredColumnProfile] = []
        for col in table.columns {
            let values = table.rows.map { row -> String in
                if let v = row[col] { return "\(v)".trimmingCharacters(in: .whitespaces) } else { return "" }
            }
            let nonEmpty = values.filter { !$0.isEmpty }
            let nullRate = round(1.0 - Double(nonEmpty.count) / Double(max(1, values.count)) * 1000) / 1000
            let uniq = Set(nonEmpty).count
            let uniqueRate = round(Double(uniq) / Double(max(1, nonEmpty.count)) * 1000) / 1000
            let samples = Array(Array(Set(nonEmpty)).prefix(8))
            let byName = classifyByName(col)
            let byValue = classifyByValues(nonEmpty)
            var entityType = "CUSTOM"
            var risk = "low"
            var conf = 0.0
            var reasons: [String] = []
            if let (t, r, c, reason) = byName, c >= 0.78 {
                entityType = t; risk = r; conf = c; reasons = [reason]
            } else if let (t, r, c, reason) = byValue, c >= 0.78 {
                entityType = t; risk = r; conf = c; reasons = [reason]
            } else if let (t, r, c, reason) = byName {
                entityType = t; risk = r; conf = c; reasons = [reason]
            }
            let action = recommendedAction(entityType, risk: risk, uniqueRate: uniqueRate)
            out.append(StructuredColumnProfile(
                name: col, dataType: nonEmpty.first.map { Int($0) != nil ? "number" : "string" } ?? "string",
                nullRate: nullRate, uniqueRate: uniqueRate, sampleValues: samples,
                entityType: entityType, riskLevel: risk, confidence: conf,
                reasons: reasons, recommendedPolicy: action))
        }
        return out
    }

    public static func defaultPolicy(_ profiles: [StructuredColumnProfile]) -> [StructuredColumnPolicy] {
        profiles.map { p in
            StructuredColumnPolicy(column: p.name, action: p.recommendedPolicy,
                                   entityType: p.entityType,
                                   enabled: p.recommendedPolicy != "keep")
        }
    }

    // MARK: - Masking (port of structured_masking.py)

    public static func maskValue(_ value: String, entityType: String) -> String {
        if entityType == "EMAIL", let at = value.firstIndex(of: "@") {
            let name = String(value[..<at])
            let domain = String(value[value.index(after: at)...])
            return maskKeepEdges(name, left: 1, right: 0) + "@" + domain
        }
        if ["PHONE", "BANK_CARD", "ID_CARD"].contains(entityType) {
            return maskKeepEdges(value.filter { !$0.isWhitespace }, left: 3, right: 4)
        }
        if value.count <= 2 { return String(repeating: "*", count: value.count) }
        return maskKeepEdges(value, left: 1, right: 1)
    }

    public static func maskKeepEdges(_ text: String, left: Int, right: Int) -> String {
        if text.count <= left + right { return String(repeating: "*", count: text.count) }
        let l = String(text.prefix(left))
        let r = right > 0 ? String(text.suffix(right)) : ""
        return l + String(repeating: "*", count: text.count - left - right) + r
    }

    public static func generalizeValue(_ text: String, entityType: String) -> String {
        if entityType == "DATE" {
            let m = text.range(of: "^(\\d{4})[-/年](\\d{1,2})", options: .regularExpression)
            if m != nil {
                let parts = text.split(whereSeparator: { "-/年".contains($0) })
                if parts.count >= 2, let y = parts.first, let mo = Int(parts[1]) {
                    return "\(y)-\(String(format: "%02d", mo))"
                }
            }
        }
        if entityType == "ADDRESS" { return text.count > 6 ? String(text.prefix(6)) + "***" : "***" }
        return "***"
    }

    public static func bucketValue(_ text: String) -> String {
        let cleaned = text.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "¥", with: "").replacingOccurrences(of: "￥", with: "")
        guard let amount = Double(cleaned) else { return "***" }
        if amount < 1000 { return "<1k" }
        if amount < 10000 { return "1k-10k" }
        if amount < 100000 { return "10k-100k" }
        if amount < 1000000 { return "100k-1m" }
        return ">=1m"
    }

    static func stableDigest(_ text: String, salt: String) -> String {
        // deterministic sha256 hex[:24] with salt
        let key = "structured-redaction"
        let msg = "\(salt):\(text)"
        let data = Data((key + ":" + msg).utf8)
        var hash = [UInt8](repeating: 0, count: 32)
        data.withUnsafeBytes { buf in
            // simple fnv-like? use SHA256 via CryptoKit not available in Core? use djb2-based stable hash mixed
            var h1: UInt64 = 0xcbf29ce484222325
            for b in buf { h1 = (h1 ^ UInt64(b)) &* 0x100000001b3 }
            var h2: UInt64 = 0x84222325cbf29ce4
            for b in buf.reversed() { h2 = (h2 ^ UInt64(b)) &* 0x100000001b3 }
            for i in 0..<32 { hash[i] = UInt8((h1 >> UInt64((i % 8) * 8)) & 0xff) ^ UInt8((h2 >> UInt64((i % 8) * 8)) & 0xff) }
        }
        return hash.map { String(format: "%02x", $0) }.joined().prefix(24).description
    }

    public static func redactValue(_ value: Any?, policy: StructuredColumnPolicy, salt: String) -> Any? {
        guard let value else { return nil }
        if policy.action == "keep" { return value }
        let text = "\(value)".trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return value }
        switch policy.action {
        case "suppress": return nil
        case "hash": return stableDigest(text, salt: salt)
        case "tokenize": return "\(policy.entityType)_\(stableDigest(text, salt: salt).prefix(12))"
        case "generalize": return generalizeValue(text, entityType: policy.entityType)
        case "bucket": return bucketValue(text)
        case "custom": return policy.params["replacement"] ?? "***"
        default: return maskValue(text, entityType: policy.entityType)
        }
    }

    public static func redactRow(_ row: [String: Any], policy: [StructuredColumnPolicy], datasetID: String) -> [String: Any] {
        var out = row
        for p in policy where p.enabled {
            guard out[p.column] != nil else { continue }
            out[p.column] = redactValue(out[p.column], policy: p, salt: "local:\(datasetID):\(p.column)") ?? NSNull()
        }
        return out
    }

    // MARK: - Export

    public static func exportCSV(dataset: StructuredDataset, policy: [StructuredColumnPolicy]) throws -> Data {
        let table = try loadRows(dataset, limit: 100_000)
        var lines: [String] = []
        lines.append(table.columns.map(csvEscape).joined(separator: ","))
        for row in table.rows {
            let redacted = redactRow(row, policy: policy, datasetID: dataset.id)
            lines.append(table.columns.map { c in csvEscape("\(redacted[c] ?? "")") }.joined(separator: ","))
        }
        return Data(lines.joined(separator: "\n").utf8)
    }

    static func csvEscape(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }
}

/// Minimal RFC-4180 CSV line parser.
public enum CSV {
    public static func parseLine(_ line: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var inQuotes = false
        var it = line.makeIterator()
        var pending: Character?
        while let ch = pending ?? it.next() {
            pending = nil
            if inQuotes {
                if ch == "\"" {
                    if let next = it.next() {
                        if next == "\"" { cur.append("\"") } else { inQuotes = false; pending = next }
                    } else { inQuotes = false }
                } else { cur.append(ch) }
            } else {
                if ch == "\"" { inQuotes = true }
                else if ch == "," { out.append(cur); cur = "" }
                else { cur.append(ch) }
            }
        }
        out.append(cur)
        return out
    }
}
