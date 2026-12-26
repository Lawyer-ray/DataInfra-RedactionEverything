import Foundation
import RedactionCore

/// Pure-Swift DOCX reader/writer (zip + XML) replacing python-docx.
/// Parse mirrors `FileParser._parse_docx_sync`: body paragraphs (non-empty, trimmed)
/// then table rows ("cell | cell").
/// Redaction mirrors `TextRedactorMixin._redact_docx`: in-place replacement over
/// paragraph runs (`<w:p>/<w:r>/<w:t>`), keeping run styles; plus header/footer/
/// comments/footnotes/endnotes parts.
public final class DocxDocument {
    public let archive: ZipArchive

    public init(data: Data) throws {
        self.archive = try ZipArchive.read(data)
    }

    public init(archive: ZipArchive) {
        self.archive = archive
    }

    // MARK: - Parsing

    public func extractText() throws -> String {
        guard let entry = archive.entry(named: "word/document.xml") else {
            return ""
        }
        let doc = try XMLDocument(data: entry.data, options: [])
        let ns = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
        var parts: [String] = []

        // python-docx doc.paragraphs: top-level body paragraphs only (not inside tables).
        let bodyParagraphs = try doc.nodes(forXPath: "//w:body/w:p")
        for node in bodyParagraphs {
            let text = paragraphText(node as? XMLElement).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { parts.append(text) }
        }
        // Tables: python-docx doc.tables (top-level tables), rows, cells.
        let tables = try doc.nodes(forXPath: "//w:body/w:tbl")
        for t in tables {
            guard let tbl = t as? XMLElement else { continue }
            let rows = (try? tbl.nodes(forXPath: "./w:tr")) ?? []
            for r in rows {
                guard let tr = r as? XMLElement else { continue }
                let cells = (try? tr.nodes(forXPath: "./w:tc")) ?? []
                var rowTexts: [String] = []
                for c in cells {
                    guard let tc = c as? XMLElement else { continue }
                    let innerParas = (try? tc.nodes(forXPath: ".//w:p")) ?? []
                    let cellText = innerParas.compactMap { paragraphText($0 as? XMLElement) }
                        .joined(separator: "\n")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cellText.isEmpty { rowTexts.append(cellText) }
                }
                if !rowTexts.isEmpty { parts.append(rowTexts.joined(separator: " | ")) }
            }
        }
        _ = ns
        return parts.joined(separator: "\n")
    }

    public func paragraphText(_ element: XMLElement?) -> String {
        guard let element else { return "" }
        let nodes = (try? element.nodes(forXPath: ".//w:t")) ?? []
        return nodes.compactMap { $0.stringValue }.joined()
    }

    // MARK: - Redaction

    /// Replace entity texts inside the DOCX; returns (new DOCX data, redacted count).
    public func redacting(entities: [Entity], config: RedactionConfig) throws -> (Data, Int, [String: String]) {
        let ctx = RedactionContext(mode: config.replacementMode)
        ctx.setCustomReplacements(config.customReplacements)
        var replacements: [String: String] = [:]
        for entity in entities where entity.selected {
            guard !entity.text.isEmpty, replacements[entity.text] == nil else { continue }
            replacements[entity.text] = ctx.getReplacement(entity)
        }

        var newEntries: [ZipEntry] = []
        var total = 0
        let textPartNames: Set<String> = ["word/document.xml"]
        for entry in archive.entries {
            let isHeaderFooter = entry.name.hasPrefix("word/header") || entry.name.hasPrefix("word/footer")
                || entry.name == "word/comments.xml" || entry.name == "word/footnotes.xml"
                || entry.name == "word/endnotes.xml"
            let shouldProcess = !replacements.isEmpty && (textPartNames.contains(entry.name) || isHeaderFooter)
                && entry.name.hasSuffix(".xml")
            if !shouldProcess {
                newEntries.append(entry)
                continue
            }
            guard let doc = try? XMLDocument(data: entry.data, options: []) else {
                newEntries.append(entry)
                continue
            }
            var partCount = 0
            let paragraphs = (try? doc.nodes(forXPath: "//w:p")) ?? []
            for p in paragraphs {
                guard let para = p as? XMLElement else { continue }
                partCount += Self.replace(inParagraph: para, replacements: replacements)
            }
            if partCount > 0 {
                let outData = doc.xmlData(options: [])
                newEntries.append(ZipEntry(name: entry.name, data: outData, compressionMethod: 8))
                total += partCount
            } else {
                newEntries.append(entry)
            }
        }
        let outArchive = ZipArchive(entries: newEntries)
        return (try outArchive.write(), total, ctx.entityMap)
    }

    /// Port of _replace_in_paragraph: operate on `<w:t>` text nodes as the run text units.
    static func replace(inParagraph para: XMLElement, replacements: [String: String]) -> Int {
        let nodes = ((try? para.nodes(forXPath: ".//w:t")) ?? []).compactMap { $0 as? XMLElement }
        if nodes.isEmpty { return 0 }
        let nodeTexts = nodes.map { $0.stringValue ?? "" }
        let fullText = nodeTexts.joined()
        if fullText.isEmpty { return 0 }

        // style_ids: node index repeated per character (UTF-16 aware)
        var nodeIDs: [Int] = []
        for (i, t) in nodeTexts.enumerated() {
            nodeIDs.append(contentsOf: Array(repeating: i, count: t.utf16.count))
        }
        let fullNS = fullText as NSString
        var matches: [(Int, Int, String)] = []
        for (old, new) in replacements where !old.isEmpty {
            var start = 0
            while start < fullNS.length {
                let r = fullNS.range(of: old, options: [], range: NSRange(location: start, length: fullNS.length - start))
                if r.location == NSNotFound { break }
                matches.append((r.location, r.location + r.length, new))
                start = r.location + max(r.length, 1)
            }
        }
        if matches.isEmpty { return 0 }
        matches.sort { a, b in
            if a.0 != b.0 { return a.0 < b.0 }
            return (a.1 - a.0) > (b.1 - b.0)
        }
        var filtered: [(Int, Int, String)] = []
        var lastEnd = -1
        for m in matches where m.0 >= lastEnd {
            filtered.append(m)
            lastEnd = m.1
        }
        if filtered.isEmpty { return 0 }

        var replaceMap: [Int: (Int, String, Int)] = [:]
        for (start, end, rep) in filtered {
            let spanIDs = end <= nodeIDs.count ? Array(nodeIDs[start..<end]) : Array(nodeIDs[start...])
            var counts: [Int: Int] = [:]
            for id in spanIDs { counts[id, default: 0] += 1 }
            let target = counts.max { a, b in a.value < b.value }?.key ?? spanIDs.first ?? nodeIDs[start]
            replaceMap[start] = (end, rep, target)
        }

        var outputs = [[String]](repeating: [], count: nodes.count)
        var i = 0
        var replaced = 0
        while i < fullNS.length {
            if let (end, rep, target) = replaceMap[i] {
                outputs[target].append(rep)
                i = end
                replaced += 1
            } else {
                let idx = nodeIDs[i]
                outputs[idx].append(fullNS.substring(with: NSRange(location: i, length: 1)))
                i += 1
            }
        }
        for (idx, node) in nodes.enumerated() {
            let newText = outputs[idx].joined()
            if (node.stringValue ?? "") != newText {
                node.stringValue = newText
            }
        }
        return replaced
    }
}
