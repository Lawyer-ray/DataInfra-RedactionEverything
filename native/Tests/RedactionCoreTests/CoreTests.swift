import XCTest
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
