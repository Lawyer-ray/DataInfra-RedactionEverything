import Foundation

/// oracle-v1 golden artifact (docs/native/ORACLE_SCHEMA.md).
/// Swift native build writes `producer: "swift-native"`; diff_golden.py compares it
/// against the Python oracle's JSON.
public struct GoldenOCROne: Codable, Sendable {
    public var page: Int
    public var text: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var confidence: Double?
    public var chars: [[String: AnyCodableValue]]?

    public init(page: Int, text: String, x: Double, y: Double, width: Double, height: Double,
                confidence: Double? = nil, chars: [[String: AnyCodableValue]]? = nil) {
        self.page = page; self.text = text; self.x = x; self.y = y
        self.width = width; self.height = height; self.confidence = confidence; self.chars = chars
    }
}

public struct GoldenBox: Codable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
}

public struct GoldenEntity: Codable, Sendable {
    public var page: Int
    public var id: String?
    public var type: String
    public var text: String
    public var start: Int
    public var end: Int
    public var confidence: Double
    public var source: String
    public var corefId: String?
    public var box: GoldenBox?

    public init(page: Int, id: String?, type: String, text: String, start: Int, end: Int,
                confidence: Double, source: String, corefId: String?, box: GoldenBox?) {
        self.page = page; self.id = id; self.type = type; self.text = text
        self.start = start; self.end = end; self.confidence = confidence
        self.source = source; self.corefId = corefId; self.box = box
    }

    enum CodingKeys: String, CodingKey {
        case page, id, type, text, start, end, confidence, source, box
        case corefId = "coref_id"
    }
}

public struct GoldenRegion: Codable, Sendable {
    public var page: Int
    public var id: String?
    public var type: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var confidence: Double?
    public var source: String?
    public var sourceDetail: String?
    public var text: String?

    public init(page: Int, id: String?, type: String, x: Double, y: Double, width: Double,
                height: Double, confidence: Double?, source: String?, sourceDetail: String?, text: String?) {
        self.page = page; self.id = id; self.type = type
        self.x = x; self.y = y; self.width = width; self.height = height
        self.confidence = confidence; self.source = source
        self.sourceDetail = sourceDetail; self.text = text
    }

    enum CodingKeys: String, CodingKey {
        case page, id, type, x, y, width, height, confidence, source, text
        case sourceDetail = "source_detail"
    }
}

public struct GoldenRedaction: Codable, Sendable {
    public var replacementMode: String
    public var entityTypes: [String]
    public var entityMap: [String: String]
    public var redactedCount: Int
    public var deletedPages: [Int]
    public var outputPageCount: Int?

    public init(replacementMode: String, entityTypes: [String], entityMap: [String: String],
                redactedCount: Int, deletedPages: [Int], outputPageCount: Int?) {
        self.replacementMode = replacementMode; self.entityTypes = entityTypes
        self.entityMap = entityMap; self.redactedCount = redactedCount
        self.deletedPages = deletedPages; self.outputPageCount = outputPageCount
    }

    enum CodingKeys: String, CodingKey {
        case replacementMode = "replacement_mode"
        case entityTypes = "entity_types"
        case entityMap = "entity_map"
        case redactedCount = "redacted_count"
        case deletedPages = "deleted_pages"
        case outputPageCount = "output_page_count"
    }
}

public struct GoldenResidualCheck: Codable, Sendable {
    public var checkedStrings: [String]
    public var leaks: [String]
    public init(checkedStrings: [String], leaks: [String]) {
        self.checkedStrings = checkedStrings; self.leaks = leaks
    }
    enum CodingKeys: String, CodingKey {
        case checkedStrings = "checked_strings"
        case leaks
    }
}

public struct GoldenExport: Codable, Sendable {
    public var outputName: String
    public var sha256: String
    public var bytes: Int
    public var residualCheck: GoldenResidualCheck
    public init(outputName: String, sha256: String, bytes: Int, residualCheck: GoldenResidualCheck) {
        self.outputName = outputName; self.sha256 = sha256; self.bytes = bytes
        self.residualCheck = residualCheck
    }
    enum CodingKeys: String, CodingKey {
        case outputName = "output_name"
        case sha256, bytes
        case residualCheck = "residual_check"
    }
}

public struct GoldenArtifactMeta: Codable, Sendable {
    public var name: String
    public var kind: String
    public var sha256: String
    public var bytes: Int
    public var pages: Int
    public var pageSizePx: [Int]?
    public init(name: String, kind: String, sha256: String, bytes: Int, pages: Int, pageSizePx: [Int]?) {
        self.name = name; self.kind = kind; self.sha256 = sha256; self.bytes = bytes
        self.pages = pages; self.pageSizePx = pageSizePx
    }
    enum CodingKeys: String, CodingKey {
        case name, kind, sha256, bytes, pages
        case pageSizePx = "page_size_px"
    }
}

public struct GoldenParse: Codable, Sendable {
    public var fileType: String
    public var isScanned: Bool
    public var pageCount: Int
    public var pagesText: [String]?
    public init(fileType: String, isScanned: Bool, pageCount: Int, pagesText: [String]?) {
        self.fileType = fileType; self.isScanned = isScanned
        self.pageCount = pageCount; self.pagesText = pagesText
    }
    enum CodingKeys: String, CodingKey {
        case fileType = "file_type"
        case isScanned = "is_scanned"
        case pageCount = "page_count"
        case pagesText = "pages_text"
    }
}

public struct GoldenArtifact: Codable, Sendable {
    public var schemaVersion: String
    public var producer: String
    public var generatedAt: String
    public var artifact: GoldenArtifactMeta
    public var parse: GoldenParse
    public var ocrBoxes: [GoldenOCROne]
    public var entities: [GoldenEntity]
    public var regions: [GoldenRegion]
    public var redaction: GoldenRedaction?
    public var export: GoldenExport?

    public init(schemaVersion: String, producer: String, generatedAt: String,
                artifact: GoldenArtifactMeta, parse: GoldenParse, ocrBoxes: [GoldenOCROne],
                entities: [GoldenEntity], regions: [GoldenRegion],
                redaction: GoldenRedaction?, export: GoldenExport?) {
        self.schemaVersion = schemaVersion; self.producer = producer; self.generatedAt = generatedAt
        self.artifact = artifact; self.parse = parse; self.ocrBoxes = ocrBoxes
        self.entities = entities; self.regions = regions
        self.redaction = redaction; self.export = export
    }
    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case producer
        case generatedAt = "generated_at"
        case artifact, parse, entities, regions, redaction, export
        case ocrBoxes = "ocr_boxes"
    }
}

/// Minimal JSON value box for optional per-char OCR boxes.
public enum AnyCodableValue: Codable, Sendable {
    case string(String)
    case double(Double)
    case int(Int)
    case bool(Bool)
    case null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let i = try? c.decode(Int.self) { self = .int(i) }
        else if let d = try? c.decode(Double.self) { self = .double(d) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else { self = .null }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .double(let d): try c.encode(d)
        case .int(let i): try c.encode(i)
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        }
    }
}
