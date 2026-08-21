import Foundation
import Testing
@testable import AsterCore

/// 视觉模型的回答格式各家各样，也随版本漂。这套用例就是把「实际会收到什么」
/// 钉下来：只要还能从里面读出食物和热量，就不该退化成一句
/// 「AI 服务返回了无法识别的响应」。
@Suite("餐食照片识别的容错解析", .pinnedChinese)
struct MealVisionParserTests {
    private func meal(_ raw: String) throws -> MealAnalysisResponse {
        guard case let .meal(response) = MealVisionParser.outcome(raw) else {
            Issue.record("没解析出餐食：\(raw)")
            throw MealVisionTestError.notAMeal
        }
        return response
    }

    enum MealVisionTestError: Error {
        case notAMeal
    }

    @Test("认标准格式")
    func parsesTheDocumentedShape() throws {
        let response = try meal("""
        {"title":"午餐","items":[
          {"name":"米饭","quantity":1,"unit":"碗","caloriesPerUnit":230,"confidence":0.8}
        ]}
        """)
        #expect(response.title == "午餐")
        #expect(response.items.first?.caloriesPerUnit == 230)
    }

    /// 围栏、前后散文、顶层数组——三种最常见的「格式没对上」。
    @Test("认围栏、散文包裹和顶层数组")
    func parsesWrappedShapes() throws {
        let fenced = try meal("""
        看起来是一份三文鱼饭。
        ```json
        {"title":"晚餐","items":[{"name":"三文鱼","quantity":1,"unit":"份","caloriesPerUnit":320,"confidence":0.7}]}
        ```
        希望有帮助！
        """)
        #expect(fenced.items.first?.name == "三文鱼")

        let bare = try meal("""
        [{"name":"拿铁","quantity":1,"unit":"杯","calories":120}]
        """)
        #expect(bare.items.first?.name == "拿铁")
        #expect(bare.items.first?.caloriesPerUnit == 120)

        // 只给一道菜、没有外层数组也没有 items 键。
        let single = try meal("""
        {"name":"煎蛋","quantity":2,"unit":"个","calories":160}
        """)
        #expect(single.items.count == 1)
        // 给的是这一项的总热量，两个蛋 160 kcal ⇒ 单个 80。
        #expect(single.items.first?.caloriesPerUnit == 80)
    }

    /// 键名和数字类型是漂得最厉害的两处。
    @Test("认同义键名与写成字符串的数字")
    func parsesSynonymKeysAndStringNumbers() throws {
        let response = try meal("""
        {"dish":"早餐","foods":[
          {"food":"燕麦粥","amount":"1","units":"碗","kcal":"约 180 kcal","certainty":"0.6"},
          {"label":"牛奶","count":1,"portion":"杯","energy":130}
        ]}
        """)
        #expect(response.title == "早餐")
        #expect(response.items.count == 2)
        #expect(response.items.first?.name == "燕麦粥")
        #expect(response.items.first?.caloriesPerUnit == 180)
        #expect(response.items.last?.caloriesPerUnit == 130)

        // 下划线和大小写不该影响取值。
        let snake = try meal("""
        {"items":[{"Name":"包子","quantity":2,"unit":"个","calories_per_unit":200}]}
        """)
        #expect(snake.items.first?.caloriesPerUnit == 200)
    }

    /// 「这不是食物」是一个结论，不是一次失败——界面上要说换张照片，
    /// 而不是让人去查网络或换模型。
    @Test("把「不是食物」和「没法当结果用」分开")
    func separatesNotFoodFromUnparseable() {
        #expect(MealVisionParser.outcome("""
        {"isFood":false,"reason":"这是一包湿巾"}
        """) == .notFood)
        #expect(MealVisionParser.outcome("""
        {"notFood":true}
        """) == .notFood)
        #expect(MealVisionParser.outcome("""
        {"title":"未知","items":[]}
        """) == .notFood)

        // 纯散文、空串、乱码：没法当结果用。
        #expect(MealVisionParser.outcome("我看不清这张图。") == .unparseable)
        #expect(MealVisionParser.outcome("") == .unparseable)
        #expect(MealVisionParser.outcome("{{{") == .unparseable)
    }

    /// 容错不等于放行。数字仍旧要落回人能核对的范围。
    @Test("容错之后该夹的还是夹")
    func stillSanitizes() throws {
        let response = try meal("""
        {"items":[
          {"name":"米饭","quantity":1,"unit":"碗","calories":230},
          {"name":"份量为零","quantity":0,"unit":"份","calories":100},
          {"name":"离谱热量","quantity":1,"unit":"份","calories":99999,"confidence":2}
        ]}
        """)
        #expect(response.items.count == 2)
        #expect(response.items.last?.caloriesPerUnit == 3_000)
        #expect(response.items.last?.confidence == 1)
    }

    /// 旧的 `parse` 还有调用方，行为要和 `.meal` 一致。
    @Test("parse 仍是 outcome 的薄封装")
    func parseStaysCompatible() {
        #expect(MealVisionParser.parse("""
        {"items":[{"name":"米饭","quantity":1,"unit":"碗","caloriesPerUnit":230}]}
        """) != nil)
        #expect(MealVisionParser.parse("这张图里没有食物") == nil)
    }
}
