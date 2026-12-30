import XCTest
@testable import Nyatabi

final class LedgerDictationRulesTests: XCTestCase {
    // Built when a test runs, not as stored properties: XCTest makes every test case when the bundle loads, and loading the
    // transliterators then stalls the app's launch on the main thread.
    private var osaka: LedgerDictationRules {
        LedgerDictationRules(members: ["innei", "nuka", "razumi"], names: ["海遊館", "鶴橋", "機場", "夜宵", "早餐", "大阪周游卡", "黒門市場", "灵隐寺"])
    }

    private var hangzhou: LedgerDictationRules {
        LedgerDictationRules(members: ["innei", "娜娜", "老王", "佳佳"], names: ["楼外楼", "灵隐寺", "河坊街"])
    }

    func testAMemberHeardAsChineseSyllablesInThePayerSlotBecomesTheMember() {
        XCTAssertEqual(osaka.apply("大阪城门票三张，一共3600李祖母先垫了").text, "大阪城门票三张，一共3600razumi先垫了")
        XCTAssertEqual(osaka.apply("刚刚打车2300日元，你祖母父的。").text, "刚刚打车2300日元，razumi付的。")
    }

    func testALatinNicknameCloseToAMemberBecomesTheMember() {
        XCTAssertEqual(osaka.apply("星巴克那边是 Niko请大家的 1950").text, "星巴克那边是 nuka请大家的 1950")
    }

    func testBookkeepingHomophonesAfterAPersonAreFixed() {
        XCTAssertEqual(hangzhou.apply("中午楼外楼一共688，娜娜负的四个人评分。").text, "中午楼外楼一共688，娜娜付的四个人平分。")
    }

    func testALedgerNameHeardAsOtherCharactersBecomesTheName() {
        XCTAssertEqual(osaka.apply("海油管门票8100，我付的。").text, "海游馆门票8100，我付的。")
        XCTAssertEqual(hangzhou.apply("积极打车去林隐寺42块老王付的。").text, "积极打车去灵隐寺42块老王付的。")
    }

    func testOrdinaryWordsAndShortNamesHeardInPassingStayAsTheyAre() {
        for text in ["早上交通卡充值3000日元，我付的。", "我也想去看看", "回关西机场的南海特急三个人一共4350", "黑门市场早饭3200，我请大家。", "我付的"] {
            XCTAssertEqual(osaka.apply(text).text, text, text)
        }
    }

    func testAnEnglishSentenceIsLeftAlone() {
        XCTAssertEqual(osaka.apply("Lunch with Nana, ramen 2400 yen.").text, "Lunch with Nana, ramen 2400 yen.")
    }
}
