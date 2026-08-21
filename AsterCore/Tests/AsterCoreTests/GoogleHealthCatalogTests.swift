import Testing
@testable import AsterCore

/// 取数口径：一个类型是按「当日总量」读，还是按「每一条记录」读。
///
/// 这件事过去只写在 catalog 的 `rollup:` 标记里，而请求侧硬编码只认 steps，
/// 于是活动能量、活跃分钟这些标了 rollup 的类型全走逐条列表，展示值取
/// `points.first`——**最近一分钟**那一格。全天活动能量因此显示 0 千卡。
/// 两边任何一侧改回去都不会报错，只会安静地显示一个错的数，所以钉在这里。
@Suite("Google Health 取数口径")
struct GoogleHealthCatalogTests {
    /// 价值在每一条记录本身的类型：久坐要每段起止、心率要一整天的点、
    /// 睡眠要分期、运动要每次明细。日汇总把它们压成一个数就全没了——
    /// 久坐卡和心率曲线会同时空掉，而且同样不报错。
    @Test(
        "要逐条记录的类型不能走日汇总",
        arguments: ["sedentary-period", "heart-rate", "sleep", "exercise"]
    )
    func recordListTypesAvoidDailyRollup(id: String) throws {
        let dataType = try #require(GoogleHealthDirectCatalog.dataType(id: id))
        #expect(dataType.supportsDailyRollup == false)
    }

    /// 反过来：当日总量类必须能走日汇总——要么自己标了 rollup，要么压根
    /// 不支持逐条列表（那时请求侧也会走汇总）。
    @Test(
        "当日总量类走日汇总",
        arguments: [
            "steps", "active-energy-burned", "active-minutes",
            "active-zone-minutes", "total-calories", "distance", "floors",
        ]
    )
    func dailyTotalsUseRollup(id: String) throws {
        let dataType = try #require(GoogleHealthDirectCatalog.dataType(id: id))
        #expect(dataType.supportsDailyRollup || !dataType.supportsList)
    }
}
