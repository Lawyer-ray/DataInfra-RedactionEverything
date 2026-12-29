import Foundation

/// Core data types mirrored from the Python oracle models (app/models/*.py).
/// Offsets: UTF-16 code-unit offsets into the parsed text, matching JS/Python
/// BMP behavior (see docs/native/DECISIONS.md D-012).

public enum EntitySource: String, Codable, Sendable {
    case regex, llm, manual, has, rule, visual
}

public struct Entity: Codable, Equatable, Sendable {
    public var id: String
    public var text: String
    public var type: String
    public var start: Int
    public var end: Int
    public var page: Int
    public var confidence: Double
    public var source: EntitySource?
    public var corefId: String?
    public var replacement: String?
    public var selected: Bool
    public var customTypeId: String?

    public init(id: String, text: String, type: String, start: Int, end: Int,
                page: Int = 1, confidence: Double = 1.0, source: EntitySource? = nil,
                corefId: String? = nil, replacement: String? = nil,
                selected: Bool = true, customTypeId: String? = nil) {
        self.id = id; self.text = text; self.type = type
        self.start = start; self.end = end; self.page = page
        self.confidence = confidence; self.source = source
        self.corefId = corefId; self.replacement = replacement
        self.selected = selected; self.customTypeId = customTypeId
    }

    enum CodingKeys: String, CodingKey {
        case id, text, type, start, end, page, confidence, source
        case corefId = "coref_id"
        case replacement, selected
        case customTypeId = "custom_type_id"
    }
}

public struct BoundingBox: Codable, Equatable, Sendable {
    public var id: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var page: Int
    public var type: String
    public var text: String?
    public var corefId: String?
    public var selected: Bool
    public var confidence: Double
    public var source: String?
    public var sourceDetail: String?
    public var evidenceSource: String?
    public var warnings: [String]

    public init(id: String, x: Double, y: Double, width: Double, height: Double,
                page: Int = 1, type: String, text: String? = nil, corefId: String? = nil,
                selected: Bool = true, confidence: Double = 1.0, source: String? = nil,
                sourceDetail: String? = nil, evidenceSource: String? = nil, warnings: [String] = []) {
        self.id = id; self.x = x; self.y = y; self.width = width; self.height = height
        self.page = page; self.type = type; self.text = text; self.corefId = corefId
        self.selected = selected; self.confidence = confidence; self.source = source
        self.sourceDetail = sourceDetail; self.evidenceSource = evidenceSource; self.warnings = warnings
    }

    enum CodingKeys: String, CodingKey {
        case id, x, y, width, height, page, type, text, selected, confidence, source, warnings
        case corefId = "coref_id"
        case sourceDetail = "source_detail"
        case evidenceSource = "evidence_source"
    }
}

public enum ReplacementMode: String, Codable, Sendable {
    case smart, mask, structured, custom
}

public struct RedactionConfig: Codable, Sendable {
    public var replacementMode: ReplacementMode
    public var entityTypes: [String]
    public var customEntityTypes: [String]
    public var customReplacements: [String: String]
    public var bidMode: Bool
    public var bidKeepNames: [String]
    public var imageRedactionMethod: String?
    public var imageRedactionStrength: Int
    public var imageFillColor: String
    public var watermarkText: String?

    public init(replacementMode: ReplacementMode = .smart,
                entityTypes: [String] = ["PERSON", "PHONE", "ID_CARD"],
                customEntityTypes: [String] = [],
                customReplacements: [String: String] = [:],
                bidMode: Bool = false, bidKeepNames: [String] = [],
                imageRedactionMethod: String? = "mosaic",
                imageRedactionStrength: Int = 75,
                imageFillColor: String = "#000000",
                watermarkText: String? = nil) {
        self.replacementMode = replacementMode; self.entityTypes = entityTypes
        self.customEntityTypes = customEntityTypes; self.customReplacements = customReplacements
        self.bidMode = bidMode; self.bidKeepNames = bidKeepNames
        self.imageRedactionMethod = imageRedactionMethod
        self.imageRedactionStrength = imageRedactionStrength
        self.imageFillColor = imageFillColor; self.watermarkText = watermarkText
    }

    enum CodingKeys: String, CodingKey {
        case replacementMode = "replacement_mode"
        case entityTypes = "entity_types"
        case customEntityTypes = "custom_entity_types"
        case customReplacements = "custom_replacements"
        case bidMode = "bid_mode"
        case bidKeepNames = "bid_keep_names"
        case imageRedactionMethod = "image_redaction_method"
        case imageRedactionStrength = "image_redaction_strength"
        case imageFillColor = "image_fill_color"
        case watermarkText = "watermark_text"
    }
}

public enum FileKind: String, Codable, Sendable {
    case txt, docx, pdfText = "pdf_text", pdfScanned = "pdf_scanned", image
}

public struct ParseResult: Codable, Sendable {
    public var fileType: String
    public var isScanned: Bool
    public var pageCount: Int
    public var content: String
    public var pages: [String]

    public init(fileType: String, isScanned: Bool, pageCount: Int, content: String = "", pages: [String] = []) {
        self.fileType = fileType; self.isScanned = isScanned
        self.pageCount = pageCount; self.content = content; self.pages = pages
    }

    enum CodingKeys: String, CodingKey {
        case fileType = "file_type"
        case isScanned = "is_scanned"
        case pageCount = "page_count"
        case content, pages
    }
}

/// Canonical type id normalization (oracle: type_mapping.canonical_type_id).
public func canonicalTypeID(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    return trimmed
        .replacingOccurrences(of: "-", with: "_")
        .replacingOccurrences(of: " ", with: "_")
        .replacingOccurrences(of: "/", with: "_")
}

public struct TypeRegistryEntry: Codable, Sendable {
    public let name: String
    public let label: String
    public let cn: String
    public let tagTemplate: String?
    public let defaultEnabled: Bool
    public let dataDomain: String?
    public let description: String
    public let color: String
    public let corefEnabled: Bool

    enum CodingKeys: String, CodingKey {
        case name, label, cn, description, color
        case tagTemplate = "tag_template"
        case defaultEnabled = "default_enabled"
        case dataDomain = "data_domain"
        case corefEnabled = "coref_enabled"
    }
}

public final class TypeRegistry: @unchecked Sendable {
    public static let shared = TypeRegistry()
    public let entries: [String: TypeRegistryEntry]

    private init() {
        let entries = Self.loadEntries()
        self.entries = entries
    }

    private static func loadEntries() -> [String: TypeRegistryEntry] {
        // SwiftPM's generated Bundle.module looks beside the executable or in
        // the build tree. A relocated .app stores resources under Contents.
        let packaged = Bundle.main.url(forResource: "type_registry", withExtension: "json")
        guard let url = packaged ?? Bundle.module.url(forResource: "type_registry", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            return [:]
        }
        struct File: Decodable { let types: [String: TypeRegistryEntry] }
        guard let file = try? JSONDecoder().decode(File.self, from: data) else { return [:] }
        return file.types
    }

    public func label(for typeID: String) -> String? {
        entries[canonicalTypeID(typeID)]?.label
    }

    public func name(for typeID: String) -> String? {
        entries[canonicalTypeID(typeID)]?.name
    }

    public func tagTemplate(for typeID: String) -> String? {
        entries[canonicalTypeID(typeID)]?.tagTemplate
    }

    public func defaultEnabledTypeIDs() -> [String] {
        entries.filter { $0.value.defaultEnabled }.map { $0.key }.sorted()
    }
}


/// Abstraction so pipelines (app/CLI) don't depend on RedactionNER directly.
public protocol HybridNERLike: Sendable {
    /// Run OCR+HaS NER over a page's OCR block texts; returns (type, text) entities.
    func extractScanBlocks(blockTexts: [String]) async -> [(type: String, text: String)]
}
