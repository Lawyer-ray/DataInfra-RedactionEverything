import XCTest
import SQLite3
@testable import RedactionCore
@testable import RedactionDocIO

final class CoreTests: XCTestCase {
    func testCanonicalTypeID() {
        XCTAssertEqual(canonicalTypeID(" person "), "PERSON")
        XCTAssertEqual(canonicalTypeID("id-card"), "ID_CARD")
        XCTAssertEqual(canonicalTypeID("a/b c"), "A_B_C")
    }

    func testTypeRegistryLoads() {
        XCTAssertEqual(TypeRegistry.shared.name(for: "PERSON"), "姓名")
        XCTAssertEqual(TypeRegistry.shared.name(for: "ID_CARD"), "身份证号")
        XCTAssertTrue(TypeRegistry.shared.defaultEnabledTypeIDs().contains("PERSON"))
        XCTAssertFalse(TypeRegistry.shared.defaultEnabledTypeIDs().contains("SOCIAL_SECURITY"))
        XCTAssertEqual(TypeRegistry.shared.tagTemplate(for: "PERSON"), "<姓名[{index}]>")
    }

    func testSmartReplacementMatchesOracleContract() {
        // Values taken from native/corpus/golden/text_contract.oracle.json entity_map
        let entities = [
            Entity(id: "e0", text: "北京数联智能科技有限公司", type: "INSTITUTION_NAME", start: 11, end: 23, source: .has),
            Entity(id: "e1", text: "张建国", type: "PERSON", start: 30, end: 33, source: .has),
            Entity(id: "e2", text: "王丽娜", type: "PERSON", start: 38, end: 41, source: .has),
            Entity(id: "e3", text: "13811112222", type: "PHONE", start: 47, end: 58, source: .has),
            Entity(id: "e4", text: "wanglina@shulian.com", type: "EMAIL", start: 64, end: 84, source: .has),
        ]
        let map = buildPreviewEntityMap(entities: entities, config: RedactionConfig())
        XCTAssertEqual(map["北京数联智能科技有限公司"], "[机构名称一]")
        XCTAssertEqual(map["张建国"], "[姓名一]")
        XCTAssertEqual(map["王丽娜"], "[姓名二]")
        XCTAssertEqual(map["13811112222"], "[电话一]")
        XCTAssertEqual(map["wanglina@shulian.com"], "[邮箱一]")
    }

    func testMaskMode() {
        let ctx = RedactionContext(mode: .mask)
        XCTAssertEqual(ctx.getReplacement(Entity(id: "1", text: "张建国", type: "PERSON", start: 0, end: 3)),
                       "张**")
        XCTAssertEqual(ctx.getReplacement(Entity(id: "2", text: "13811112222", type: "PHONE", start: 0, end: 11)),
                       "138****2222")
        XCTAssertEqual(ctx.getReplacement(Entity(id: "3", text: "31010119880312456X", type: "ID_CARD", start: 0, end: 18)),
                       "310101********456X")
        XCTAssertEqual(ctx.getReplacement(Entity(id: "4", text: "6222021001112223331", type: "BANK_CARD", start: 0, end: 19)),
                       "***************3331")
    }

    func testStructuredMode() {
        let ctx = RedactionContext(mode: .structured)
        XCTAssertEqual(ctx.getReplacement(Entity(id: "1", text: "张建国", type: "PERSON", start: 0, end: 3)),
                       "<姓名[001]>")
        XCTAssertEqual(ctx.getReplacement(Entity(id: "2", text: "王丽娜", type: "PERSON", start: 0, end: 3)),
                       "<姓名[002]>")
        XCTAssertEqual(ctx.getReplacement(Entity(id: "3", text: "13811112222", type: "PHONE", start: 0, end: 11)),
                       "<电话[001]>")
    }

    func testTXTRedactorReplacesAllAndCounts() {
        let text = "甲方联系人张建国，电话 13811112222，邮箱 wanglina@shulian.com。"
        let entities = [
            Entity(id: "1", text: "张建国", type: "PERSON", start: 5, end: 8, source: .has),
            Entity(id: "2", text: "13811112222", type: "PHONE", start: 13, end: 24, source: .has),
            Entity(id: "3", text: "wanglina@shulian.com", type: "EMAIL", start: 28, end: 48, source: .has),
        ]
        let result = TXTRedactor.redact(text: text, entities: entities, config: RedactionConfig())
        XCTAssertFalse(result.content.contains("张建国"))
        XCTAssertFalse(result.content.contains("13811112222"))
        XCTAssertFalse(result.content.contains("wanglina@shulian.com"))
        XCTAssertTrue(result.content.contains("[姓名一]"))
        XCTAssertTrue(result.content.contains("[电话一]"))
        XCTAssertTrue(result.content.contains("[邮箱一]"))
        XCTAssertEqual(result.redactedCount, 3)
    }

    func testTXTRedactorLongestMatchFirst() {
        // 张三丰 must not be partially consumed by 张三
        let text = "张三丰与张三"
        let entities = [
            Entity(id: "1", text: "张三", type: "PERSON", start: 0, end: 2),
            Entity(id: "2", text: "张三丰", type: "PERSON", start: 0, end: 3),
        ]
        let r = TXTRedactor.redact(text: text, entities: entities, config: RedactionConfig())
        XCTAssertEqual(r.redactedCount, 2)
        XCTAssertFalse(r.content.contains("张三"))
    }

    func testRuleEngineIdentityHits() {
        let text = "联系电话 13811112222，身份证号 31010119880312456X，银行卡 6222021001112223331，邮箱 wanglina@shulian.com"
        let hits = RuleEngine.extract(text)
        let byType = Dictionary(grouping: hits, by: { $0.type })
        XCTAssertEqual(byType["PHONE"]?.first?.text, "13811112222")
        XCTAssertEqual(byType["ID_CARD"]?.first?.text, "31010119880312456X")
        XCTAssertEqual(byType["BANK_CARD"]?.first?.text, "6222021001112223331")
        XCTAssertEqual(byType["EMAIL"]?.first?.text, "wanglina@shulian.com")
        // offsets must slice the original text
        let ns = text as NSString
        for h in hits {
            XCTAssertEqual(ns.substring(with: NSRange(location: h.start, length: h.end - h.start)), h.text)
        }
    }

    func testRuleEngineDoesNotFlagRandomNumbers() {
        // 18-digit non-valid-ID, non-Luhn string should not be an ID_CARD or BANK_CARD
        let text = "流水号 123456789012345678 与金额 1234567890123456"
        let hits = RuleEngine.extract(text)
        XCTAssertTrue(hits.filter { $0.type == "ID_CARD" || $0.type == "BANK_CARD" }.isEmpty, "\(hits)")
    }

    func testLuhnAndIDValidation() {
        XCTAssertTrue(RuleEngine.luhnValid("6222021001112223331"))
        XCTAssertFalse(RuleEngine.luhnValid("6222021001112223335"))
        XCTAssertTrue(RuleEngine.isValidChineseIDCard("31010119880312456X"))
        XCTAssertFalse(RuleEngine.isValidChineseIDCard("310101198803124560"))
        XCTAssertTrue(RuleEngine.isValidChineseIDCard("110101199001011237"))
    }
}

final class MissingFeatureTests: XCTestCase {
    func testStructuredCSVReadProfileAndMask() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("structured_test_\(UUID().uuidString).csv")
        let csv = "name,phone,email,id_card,amount,city\n张建国,13811112222,wanglina@shulian.com,31010119880312456X,12000,北京\n王丽娜,13922223333,lina.wang@example.com,110105196512087892,3500,上海\n"
        try csv.write(to: tmp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let ds = try StructuredEngine.readFile(path: tmp.path)
        XCTAssertEqual(ds.count, 1)
        XCTAssertEqual(ds[0].columns, ["name", "phone", "email", "id_card", "amount", "city"])
        let table = try StructuredEngine.loadRows(ds[0], limit: 10)
        let profiles = StructuredEngine.profile(ds[0], table: table)
        let byName = Dictionary(uniqueKeysWithValues: profiles.map { ($0.name, $0) })
        XCTAssertEqual(byName["phone"]?.entityType, "PHONE")
        XCTAssertEqual(byName["email"]?.entityType, "EMAIL")
        XCTAssertEqual(byName["id_card"]?.entityType, "ID_CARD")
        XCTAssertEqual(byName["phone"]?.recommendedPolicy, "mask")
        let policy = StructuredEngine.defaultPolicy(profiles)
        let row = table.rows[0]
        let redacted = StructuredEngine.redactRow(row, policy: policy, datasetID: ds[0].id)
        XCTAssertEqual(StructuredEngine.maskValue("13811112222", entityType: "PHONE"), "138****2222")
        XCTAssertFalse("\(redacted["phone"] ?? "")".contains("13811112222"))
        XCTAssertFalse("\(redacted["email"] ?? "")".contains("wanglina@shulian.com"))
        XCTAssertEqual(redacted["city"] as? String, "北京") // CUSTOM keep
        let exported = try StructuredEngine.exportCSV(dataset: ds[0], policy: policy)
        let out = String(decoding: exported, as: UTF8.self)
        XCTAssertFalse(out.contains("13811112222"))
        XCTAssertTrue(out.contains("138****2222"))
    }

    func testStructuredSQLiteRead() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("structured_test_\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: tmp) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(tmp.path, &db), SQLITE_OK)
        sqlite3_exec(db, "CREATE TABLE t(name TEXT, phone TEXT); INSERT INTO t VALUES('张建国','13811112222');", nil, nil, nil)
        sqlite3_close(db)
        let ds = try StructuredEngine.readFile(path: tmp.path)
        XCTAssertEqual(ds.first?.tableName, "t")
        XCTAssertEqual(ds.first?.rowCount, 1)
        let table = try StructuredEngine.loadRows(ds[0], limit: 10)
        XCTAssertEqual(table.rows.first?["phone"] as? String, "13811112222")
    }

    func testBidModeDeletedPagesAndExemption() {
        let texts: [Int: String] = [1: "封面", 2: "正文", 3: "监督评价卡 项目名称：xx"]
        XCTAssertEqual(BidMode.deletedPages(pageTexts: texts, pageCount: 3), [1, 3])
        XCTAssertEqual(BidMode.deletedPages(pageTexts: [1: "a", 2: "b"], pageCount: 2), [1])
        XCTAssertEqual(BidMode.deletedPages(pageTexts: [1: "only"], pageCount: 1), [])
        XCTAssertTrue(BidMode.isSupervisionCard("监督评价表"))
        XCTAssertFalse(BidMode.isSupervisionCard("正文内容"))
        var entities = [
            Entity(id: "1", text: "北京数联智能科技有限公司", type: "INSTITUTION_NAME", start: 0, end: 12),
            Entity(id: "2", text: "张建国", type: "PERSON", start: 0, end: 3),
            Entity(id: "3", text: "数联智能", type: "ORG", start: 0, end: 4),
        ]
        let n = BidMode.exemptEntities(&entities, keepNames: ["北京数联智能科技有限公司"])
        XCTAssertEqual(n, 2)
        XCTAssertFalse(entities[0].selected)
        XCTAssertTrue(entities[1].selected)
        XCTAssertFalse(entities[2].selected)
    }

    func testWatermarkOverlayChangesPixels() {
        var pixels = [UInt8](repeating: 255, count: 200 * 200 * 4)
        Watermark.apply(to: &pixels, width: 200, height: 200, text: "仅供测试")
        let changed = pixels.enumerated().filter { $0.offset % 4 != 3 && $0.element < 250 }.count
        XCTAssertGreaterThan(changed, 0)
    }

    func testPresetStoreDefaults() {
        let presets = ConfigStore.defaultPresets()
        XCTAssertTrue(presets.contains { $0.id == "default_text" && $0.entityTypeIDs.count == 11 })
        XCTAssertTrue(presets.contains { $0.kind == "vision" })
        let types = ConfigStore.defaultEntityTypes()
        XCTAssertGreaterThan(types.count, 50)
        XCTAssertTrue(types.contains { $0.id == "PERSON" && $0.defaultEnabled })
    }
}
