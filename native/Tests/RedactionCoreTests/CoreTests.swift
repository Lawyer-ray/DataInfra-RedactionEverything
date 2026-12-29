import Foundation
import Testing
import SQLite3
@testable import RedactionCore
@testable import RedactionDocIO

// Synthetic values from the first two pages of native/corpus/generate_corpus.py.
// The identity and card checks require inputs with valid check digits.
private enum ContractFixture {
    static let company = "北京数联智能科技有限公司" // privacy-allow: synthetic contract fixture
    static let phone = "13811112222" // privacy-allow: synthetic contract fixture
    static let email = "wanglina@shulian.com" // privacy-allow: synthetic contract fixture
    static let id = "31010119880312456X" // privacy-allow: synthetic contract fixture
    static let card = "6222021001112223331" // privacy-allow: synthetic contract fixture
    static let secondID = "110105196512087892" // privacy-allow: synthetic contract fixture
    static let secondPhone = "13922223333" // privacy-allow: synthetic contract fixture
}

struct CoreTests {
    @Test func testCanonicalTypeID() {
        #expect(canonicalTypeID(" person ") == "PERSON")
        #expect(canonicalTypeID("id-card") == "ID_CARD")
        #expect(canonicalTypeID("a/b c") == "A_B_C")
    }

    @Test func testTypeRegistryLoads() {
        #expect(TypeRegistry.shared.name(for: "PERSON") == "姓名")
        #expect(TypeRegistry.shared.name(for: "ID_CARD") == "身份证号")
        #expect(TypeRegistry.shared.defaultEnabledTypeIDs().contains("PERSON"))
        #expect(!TypeRegistry.shared.defaultEnabledTypeIDs().contains("SOCIAL_SECURITY"))
        #expect(TypeRegistry.shared.tagTemplate(for: "PERSON") == "<姓名[{index}]>")
    }

    @Test func testSmartReplacementMatchesOracleContract() {
        // Values taken from native/corpus/golden/text_contract.oracle.json entity_map
        let entities = [
            Entity(id: "e0", text: ContractFixture.company, type: "INSTITUTION_NAME", start: 11, end: 23, source: .has),
            Entity(id: "e1", text: "张建国", type: "PERSON", start: 30, end: 33, source: .has),
            Entity(id: "e2", text: "王丽娜", type: "PERSON", start: 38, end: 41, source: .has),
            Entity(id: "e3", text: ContractFixture.phone, type: "PHONE", start: 47, end: 58, source: .has),
            Entity(id: "e4", text: ContractFixture.email, type: "EMAIL", start: 64, end: 84, source: .has),
        ]
        let map = buildPreviewEntityMap(entities: entities, config: RedactionConfig())
        #expect(map[ContractFixture.company] == "[机构名称一]")
        #expect(map["张建国"] == "[姓名一]")
        #expect(map["王丽娜"] == "[姓名二]")
        #expect(map[ContractFixture.phone] == "[电话一]")
        #expect(map[ContractFixture.email] == "[邮箱一]")
    }

    @Test func testMaskMode() {
        let ctx = RedactionContext(mode: .mask)
        #expect(ctx.getReplacement(Entity(id: "1", text: "张建国", type: "PERSON", start: 0, end: 3)) == "张**")
        #expect(ctx.getReplacement(Entity(id: "2", text: ContractFixture.phone, type: "PHONE", start: 0, end: 11)) == "138****2222")
        #expect(ctx.getReplacement(Entity(id: "3", text: ContractFixture.id, type: "ID_CARD", start: 0, end: 18)) == "310101********456X")
        #expect(ctx.getReplacement(Entity(id: "4", text: ContractFixture.card, type: "BANK_CARD", start: 0, end: 19)) == "***************3331")
    }

    @Test func testStructuredMode() {
        let ctx = RedactionContext(mode: .structured)
        #expect(ctx.getReplacement(Entity(id: "1", text: "张建国", type: "PERSON", start: 0, end: 3)) == "<姓名[001]>")
        #expect(ctx.getReplacement(Entity(id: "2", text: "王丽娜", type: "PERSON", start: 0, end: 3)) == "<姓名[002]>")
        #expect(ctx.getReplacement(Entity(id: "3", text: ContractFixture.phone, type: "PHONE", start: 0, end: 11)) == "<电话[001]>")
    }

    @Test func testTXTRedactorReplacesAllAndCounts() {
        let text = "甲方联系人张建国，电话 \(ContractFixture.phone)，邮箱 \(ContractFixture.email)。"
        let entities = [
            Entity(id: "1", text: "张建国", type: "PERSON", start: 5, end: 8, source: .has),
            Entity(id: "2", text: ContractFixture.phone, type: "PHONE", start: 13, end: 24, source: .has),
            Entity(id: "3", text: ContractFixture.email, type: "EMAIL", start: 28, end: 48, source: .has),
        ]
        let result = TXTRedactor.redact(text: text, entities: entities, config: RedactionConfig())
        #expect(!result.content.contains("张建国"))
        #expect(!result.content.contains(ContractFixture.phone))
        #expect(!result.content.contains(ContractFixture.email))
        #expect(result.content.contains("[姓名一]"))
        #expect(result.content.contains("[电话一]"))
        #expect(result.content.contains("[邮箱一]"))
        #expect(result.redactedCount == 3)
    }

    @Test func testTXTRedactorLongestMatchFirst() {
        // 张三丰 must not be partially consumed by 张三
        let text = "张三丰与张三"
        let entities = [
            Entity(id: "1", text: "张三", type: "PERSON", start: 0, end: 2),
            Entity(id: "2", text: "张三丰", type: "PERSON", start: 0, end: 3),
        ]
        let r = TXTRedactor.redact(text: text, entities: entities, config: RedactionConfig())
        #expect(r.redactedCount == 2)
        #expect(!r.content.contains("张三"))
    }

    @Test func testRuleEngineIdentityHits() {
        let text = "联系电话 \(ContractFixture.phone)，身份证号 \(ContractFixture.id)，银行卡 \(ContractFixture.card)，邮箱 \(ContractFixture.email)"
        let hits = RuleEngine.extract(text)
        let byType = Dictionary(grouping: hits, by: { $0.type })
        #expect(byType["PHONE"]?.first?.text == ContractFixture.phone)
        #expect(byType["ID_CARD"]?.first?.text == ContractFixture.id)
        #expect(byType["BANK_CARD"]?.first?.text == ContractFixture.card)
        #expect(byType["EMAIL"]?.first?.text == ContractFixture.email)
        // offsets must slice the original text
        let ns = text as NSString
        for h in hits {
            #expect(ns.substring(with: NSRange(location: h.start, length: h.end - h.start)) == h.text)
        }
    }

    @Test func testRuleEngineDoesNotFlagRandomNumbers() {
        // 18-digit non-valid-ID, non-Luhn string should not be an ID_CARD or BANK_CARD
        let text = "流水号 123456789012345678 与金额 1234567890123456"
        let hits = RuleEngine.extract(text)
        #expect(hits.filter { $0.type == "ID_CARD" || $0.type == "BANK_CARD" }.isEmpty, "\(hits)")
    }

    @Test func testLuhnAndIDValidation() {
        #expect(RuleEngine.luhnValid(ContractFixture.card))
        #expect(!RuleEngine.luhnValid("6222021001112223335"))
        #expect(RuleEngine.isValidChineseIDCard(ContractFixture.id))
        #expect(!RuleEngine.isValidChineseIDCard("310101198803124560"))
        #expect(RuleEngine.isValidChineseIDCard(ContractFixture.secondID))
    }
}

struct MissingFeatureTests {
    @Test func testStructuredCSVReadProfileAndMask() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("structured_test_\(UUID().uuidString).csv")
        let csv = "name,phone,email,id_card,amount,city\n张建国,\(ContractFixture.phone),\(ContractFixture.email),\(ContractFixture.id),12000,北京\n王丽娜,\(ContractFixture.secondPhone),lina.wang@example.com,\(ContractFixture.secondID),3500,上海\n"
        try csv.write(to: tmp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let ds = try StructuredEngine.readFile(path: tmp.path)
        #expect(ds.count == 1)
        #expect(ds[0].columns == ["name", "phone", "email", "id_card", "amount", "city"])
        let table = try StructuredEngine.loadRows(ds[0], limit: 10)
        let profiles = StructuredEngine.profile(ds[0], table: table)
        let byName = Dictionary(uniqueKeysWithValues: profiles.map { ($0.name, $0) })
        #expect(byName["phone"]?.entityType == "PHONE")
        #expect(byName["email"]?.entityType == "EMAIL")
        #expect(byName["id_card"]?.entityType == "ID_CARD")
        #expect(byName["phone"]?.recommendedPolicy == "mask")
        let policy = StructuredEngine.defaultPolicy(profiles)
        let row = table.rows[0]
        let redacted = StructuredEngine.redactRow(row, policy: policy, datasetID: ds[0].id)
        #expect(StructuredEngine.maskValue(ContractFixture.phone, entityType: "PHONE") == "138****2222")
        #expect(!String(describing: redacted["phone"] ?? "").contains(ContractFixture.phone))
        #expect(!String(describing: redacted["email"] ?? "").contains(ContractFixture.email))
        #expect(redacted["city"] as? String == "北京") // CUSTOM keep
        let exported = try StructuredEngine.exportCSV(dataset: ds[0], policy: policy)
        let out = String(decoding: exported, as: UTF8.self)
        #expect(!out.contains(ContractFixture.phone))
        #expect(out.contains("138****2222"))
    }

    @Test func testStructuredSQLiteRead() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("structured_test_\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: tmp) }
        var db: OpaquePointer?
        let opened = sqlite3_open(tmp.path, &db)
        #expect(opened == SQLITE_OK)
        sqlite3_exec(db, "CREATE TABLE t(name TEXT, phone TEXT); INSERT INTO t VALUES('张建国','\(ContractFixture.phone)');", nil, nil, nil)
        sqlite3_close(db)
        let ds = try StructuredEngine.readFile(path: tmp.path)
        #expect(ds.first?.tableName == "t")
        #expect(ds.first?.rowCount == 1)
        let table = try StructuredEngine.loadRows(ds[0], limit: 10)
        let phone = table.rows.first?["phone"] as? String
        #expect(phone == ContractFixture.phone)
    }

    @Test func testBidModeDeletedPagesAndExemption() {
        let texts: [Int: String] = [1: "封面", 2: "正文", 3: "监督评价卡 项目名称：xx"]
        #expect(BidMode.deletedPages(pageTexts: texts, pageCount: 3) == [1, 3])
        #expect(BidMode.deletedPages(pageTexts: [1: "a", 2: "b"], pageCount: 2) == [1])
        #expect(BidMode.deletedPages(pageTexts: [1: "only"], pageCount: 1) == [])
        #expect(BidMode.isSupervisionCard("监督评价表"))
        #expect(!BidMode.isSupervisionCard("正文内容"))
        var entities = [
            Entity(id: "1", text: ContractFixture.company, type: "INSTITUTION_NAME", start: 0, end: 12),
            Entity(id: "2", text: "张建国", type: "PERSON", start: 0, end: 3),
            Entity(id: "3", text: "数联智能", type: "ORG", start: 0, end: 4),
        ]
        let n = BidMode.exemptEntities(&entities, keepNames: [ContractFixture.company])
        #expect(n == 2)
        #expect(!entities[0].selected)
        #expect(entities[1].selected)
        #expect(!entities[2].selected)
    }

    @Test func testWatermarkOverlayChangesPixels() {
        var pixels = [UInt8](repeating: 255, count: 200 * 200 * 4)
        Watermark.apply(to: &pixels, width: 200, height: 200, text: "仅供测试")
        let changed = pixels.enumerated().filter { $0.offset % 4 != 3 && $0.element < 250 }.count
        #expect(changed > 0)
    }

    @Test func testPresetStoreDefaults() {
        let presets = ConfigStore.defaultPresets()
        #expect(presets.contains { $0.id == "default_text" && $0.entityTypeIDs.count == 11 })
        #expect(presets.contains { $0.kind == "vision" })
        let types = ConfigStore.defaultEntityTypes()
        #expect(types.count > 50)
        #expect(types.contains { $0.id == "PERSON" && $0.defaultEnabled })
    }
}
