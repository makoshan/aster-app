import Foundation
import Testing
@testable import AsterCore

@Suite("FunctionalAge")
struct FunctionalAgeTests {
    /// 一个 40 岁男性，七项全部正好等于常模。
    private static func averageInputs(age: Int, sex: BiologicalSex) -> FunctionalAgeInputs {
        var inputs = FunctionalAgeInputs()
        for test in FunctionalTest.allCases {
            inputs[test] = FunctionalAgeCalculator.norm(for: test, age: age, sex: sex).mean
        }
        return inputs
    }

    @Test("requires all seven tests")
    func requiresAllTests() {
        var inputs = FunctionalAgeInputs()
        inputs[.gripStrength] = 44

        #expect(inputs.missingTests.count == 6)
        #expect(
            FunctionalAgeCalculator.calculate(
                chronologicalAge: 40,
                sex: .male,
                inputs: inputs
            ) == nil
        )
    }

    @Test("all-average results land on chronological age")
    func averagePerformanceMatchesChronologicalAge() throws {
        let result = try #require(
            FunctionalAgeCalculator.calculate(
                chronologicalAge: 40,
                sex: .male,
                inputs: Self.averageInputs(age: 40, sex: .male)
            )
        )
        #expect(abs(result - 40) < 0.05)
    }

    /// 方向不能反：反应时间和腰高比是「越小越年轻」，其余五项相反。
    @Test("each test moves the estimate in the right direction")
    func directionsAreNotInverted() throws {
        let baseline = try #require(
            FunctionalAgeCalculator.calculate(
                chronologicalAge: 40,
                sex: .female,
                inputs: Self.averageInputs(age: 40, sex: .female)
            )
        )

        for test in FunctionalTest.allCases {
            var better = Self.averageInputs(age: 40, sex: .female)
            let norm = FunctionalAgeCalculator.norm(for: test, age: 40, sex: .female)
            let step = norm.standardDeviation
            better[test] = FunctionalAgeCalculator.higherIsBetter(test)
                ? norm.mean + step
                : norm.mean - step
            let result = try #require(
                FunctionalAgeCalculator.calculate(
                    chronologicalAge: 40,
                    sex: .female,
                    inputs: better
                )
            )
            #expect(result < baseline, "\(test.rawValue) 表现变好却没让功能年龄变小")
        }
    }

    /// 自测体能的测量误差很大，单项极端值不该把结果推到荒谬的位置。
    @Test("the total offset is capped")
    func offsetIsCapped() throws {
        var inputs = FunctionalAgeInputs()
        for test in FunctionalTest.allCases {
            let norm = FunctionalAgeCalculator.norm(for: test, age: 60, sex: .male)
            inputs[test] = FunctionalAgeCalculator.higherIsBetter(test)
                ? norm.mean + 20 * norm.standardDeviation
                : max(norm.mean - 20 * norm.standardDeviation, 0)
        }
        let result = try #require(
            FunctionalAgeCalculator.calculate(
                chronologicalAge: 60,
                sex: .male,
                inputs: inputs
            )
        )
        #expect(result >= 60 - FunctionalAgeCalculator.maximumOffsetYears)
    }

    /// 坐位体前屈够不到脚尖是负数，不能像血检那样一律要求为正。
    @Test("sit-and-reach keeps negative readings, others reject them")
    func negativeReadingsOnlyWhereTheyMakeSense() {
        var inputs = FunctionalAgeInputs()
        inputs[.sitAndReach] = -6
        inputs[.gripStrength] = -3

        #expect(inputs[.sitAndReach] == -6)
        #expect(inputs[.gripStrength] == nil)
    }

    /// 历史是这个功能的全部意义：同一天重测覆盖当天那条，换一天追加一条，
    /// 清空某一项不会把已经测过的那次抹掉。
    @Test("history keeps one point per measurement day")
    func historyUpsertsPerDay() throws {
        var state = AsterState.production
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let day1 = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 1, day: 10, hour: 9))
        )
        let day1Evening = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 1, day: 10, hour: 21))
        )
        let day2 = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 9))
        )
        state.birthDate = try #require(
            calendar.date(from: DateComponents(year: 1986, month: 1, day: 1))
        )
        state.biologicalSex = .male

        let averages = Self.averageInputs(age: 40, sex: .male)
        for test in FunctionalTest.allCases {
            state.updateFunctionalTest(
                test,
                value: averages[test],
                on: day1,
                calendar: calendar
            )
        }
        // 七项齐全前不该落任何一条。
        #expect(state.functionalAgeHistory.count == 1)

        // 同一天再改一项：覆盖，不是追加。
        let gripNorm = FunctionalAgeCalculator.norm(for: .gripStrength, age: 40, sex: .male)
        state.updateFunctionalTest(
            .gripStrength,
            value: gripNorm.mean + gripNorm.standardDeviation,
            on: day1Evening,
            calendar: calendar
        )
        #expect(state.functionalAgeHistory.count == 1)
        let firstPoint = try #require(state.functionalAgeHistory.last)
        #expect(firstPoint.estimatedAge < 40)
        #expect(firstPoint.values.count == FunctionalTest.allCases.count)

        // 换一天：追加。
        state.updateFunctionalTest(
            .pushups,
            value: 40,
            on: day2,
            calendar: calendar
        )
        #expect(state.functionalAgeHistory.count == 2)

        // 清空一项后面板不完整，但已经测过的两次要留着。
        state.updateFunctionalTest(.pushups, value: nil, on: day2, calendar: calendar)
        #expect(state.functionalAge(on: day2, calendar: calendar) == nil)
        #expect(state.functionalAgeHistory.count == 2)
    }

    /// 补记上周那次要插到正确位置，删错的那条要真能删掉——只能追加、
    /// 不能修正的曲线用久了没人敢信。
    @Test("a back-dated measurement lands in order and can be deleted")
    func backdatedMeasurementsSortAndDelete() throws {
        var state = AsterState.production
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        state.birthDate = try #require(
            calendar.date(from: DateComponents(year: 1986, month: 1, day: 1))
        )
        state.biologicalSex = .male

        let today = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 4, day: 1, hour: 10))
        )
        let lastWeek = try #require(calendar.date(byAdding: .day, value: -7, to: today))
        let twoMonthsAgo = try #require(calendar.date(byAdding: .day, value: -60, to: today))

        func fillPanel(on date: Date, pushups: Double) {
            let averages = Self.averageInputs(age: 40, sex: .male)
            for test in FunctionalTest.allCases {
                state.updateFunctionalTest(
                    test,
                    value: test == .pushups ? pushups : averages[test],
                    on: date,
                    calendar: calendar
                )
            }
        }

        // 先记今天，再补上周、再补两个月前：写入顺序和时间顺序相反。
        fillPanel(on: today, pushups: 30)
        fillPanel(on: lastWeek, pushups: 24)
        fillPanel(on: twoMonthsAgo, pushups: 18)

        #expect(state.functionalAgeHistory.count == 3)
        #expect(state.functionalAgeHistory.map(\.date) == [twoMonthsAgo, lastWeek, today])
        // 补记不改当前面板：面板上留的是最后填进去的那组值。
        #expect(state.functionalAgeInputs[.pushups] == 18)

        state.removeFunctionalMeasurement(on: lastWeek, calendar: calendar)
        #expect(state.functionalAgeHistory.map(\.date) == [twoMonthsAgo, today])

        // 删的是那一天，不是相邻的日子。
        state.removeFunctionalMeasurement(
            on: try #require(calendar.date(byAdding: .day, value: -1, to: today)),
            calendar: calendar
        )
        #expect(state.functionalAgeHistory.count == 2)
    }

    /// 抢跳留着会把结果拉得离谱地好，剔完不足三次的平均值噪声大过信号。
    @Test("a reaction-time round drops false starts and needs three valid taps")
    func reactionTimeRoundRejectsGuessing() {
        // 五次都正常：直接平均。
        #expect(ReactionTimeTrial.average(milliseconds: [260, 280, 250, 300, 270]) == 272)

        // 一次抢跳被剔掉，剩四次仍然出数——而不是把 40 ms 平均进去。
        let withFalseStart = ReactionTimeTrial.average(
            milliseconds: [40, 260, 280, 250, 300]
        )
        #expect(withFalseStart == 272.5)

        // 剔完只剩两次：不出数，让用户重测。
        #expect(ReactionTimeTrial.average(milliseconds: [40, 60, 80, 260, 280]) == nil)
        #expect(ReactionTimeTrial.average(milliseconds: []) == nil)
        #expect(ReactionTimeTrial.average(milliseconds: [.nan, 260, 280, 300]) == 280)
    }

    /// 10 分制的分数和 30 秒次数完全不通约。换测法必须清掉那一项，
    /// 已经记下的历史点则各自带着自己的口径。
    @Test("switching the lower-body protocol clears the value but keeps history")
    func sitAndRiseProtocolSwitchIsNotSilent() throws {
        var state = AsterState.production
        state.birthDate = Calendar.current.date(byAdding: .year, value: -40, to: Date())
        state.biologicalSex = .male
        for test in FunctionalTest.allCases {
            state.updateFunctionalTest(
                test,
                value: Self.averageInputs(age: 40, sex: .male)[test]
            )
        }
        let recorded = try #require(state.functionalAgeHistory.last)
        #expect(recorded.sitAndRiseProtocol == .sitAndRise)

        state.updateSitAndRiseProtocol(.chairStand)
        // 8.5 分不是 8.5 次：那个数必须重填。
        #expect(state.functionalAgeInputs[.sitAndRise] == nil)
        #expect(state.functionalAge() == nil)
        // 历史里那条仍然是按 SRT 记的，不被新口径重新解读。
        #expect(state.functionalAgeHistory.last?.sitAndRiseProtocol == .sitAndRise)
        #expect(state.functionalAgeHistory.count == 1)

        // 两套常模不共用：同一个年龄下均值差着一个数量级的量纲。
        let srt = FunctionalAgeCalculator.norm(
            for: .sitAndRise,
            age: 40,
            sex: .male,
            sitAndRise: .sitAndRise
        )
        let chair = FunctionalAgeCalculator.norm(
            for: .sitAndRise,
            age: 40,
            sex: .male,
            sitAndRise: .chairStand
        )
        #expect(srt.mean < 10)
        #expect(chair.mean > 15)

        // 换完重填就又能算出功能年龄，并按新口径记一条。
        state.updateFunctionalTest(.sitAndRise, value: chair.mean)
        #expect(state.functionalAge() != nil)
        #expect(state.functionalAgeHistory.last?.sitAndRiseProtocol == .chairStand)
    }

    /// 旧状态文件里没有口径字段，解出来必须是 SRT——那是加开关之前唯一
    /// 存在过的测法，默认成椅子起立会把历史数据整体读错。
    @Test("state written before the switch decodes as the sit-and-rise protocol")
    func legacyStateDecodesAsSitAndRise() throws {
        let legacy = Data("""
        {"values":["pushups",30]}
        """.utf8)
        let inputs = try JSONDecoder().decode(FunctionalAgeInputs.self, from: legacy)

        #expect(inputs.sitAndRiseProtocol == .sitAndRise)
        #expect(inputs[.pushups] == 30)
    }

    /// 握力换成 iGRIPS 查表之后，锚点必须和原文对得上，中间按年龄插值，
    /// 表外夹住不外推。
    @Test("grip norms match the published table and interpolate between bands")
    func gripNormsComeFromTheTable() {
        // 表里直接给的锚点：32 岁男 49.7 kg、62 岁女 26.2 kg。
        #expect(FunctionalAgeCalculator.gripStrengthNorm(age: 32, sex: .male).mean == 49.7)
        #expect(FunctionalAgeCalculator.gripStrengthNorm(age: 62, sex: .female).mean == 26.2)

        // 两个锚点之间线性插值：37 岁 49.5、42 岁 48.8，中间的 40 岁要落在里面。
        let at40 = FunctionalAgeCalculator.gripStrengthNorm(age: 40, sex: .male).mean
        #expect(at40 < 49.5 && at40 > 48.8)

        // 表外夹住：25 岁以下不外推成更大的数，90 岁以上不外推成负数。
        #expect(
            FunctionalAgeCalculator.gripStrengthNorm(age: 18, sex: .male).mean
                == FunctionalAgeCalculator.gripStrengthNorm(age: 22, sex: .male).mean
        )
        #expect(FunctionalAgeCalculator.gripStrengthNorm(age: 100, sex: .female).mean > 0)

        // 没填生理性别取两性中点，不替用户猜。
        let male = FunctionalAgeCalculator.gripStrengthNorm(age: 42, sex: .male).mean
        let female = FunctionalAgeCalculator.gripStrengthNorm(age: 42, sex: .female).mean
        let unspecified = FunctionalAgeCalculator.gripStrengthNorm(age: 42, sex: .unspecified).mean
        #expect(abs(unspecified - (male + female) / 2) < 0.001)
    }

    /// 腰高比比的是 0.5 阈值，不是人群均值——美国成人均值已经在 0.58，
    /// 拿均值当常模会把刚过线的人夸成优秀。
    @Test("waist-to-height is scored against the health threshold, not the population mean")
    func waistToHeightUsesTheThreshold() {
        let norm = FunctionalAgeCalculator.norm(
            for: .waistToHeightRatio,
            age: 40,
            sex: .male
        )
        #expect(norm.mean == 0.5)
        // 0.6（公认的高风险线）落在两个标准差外。
        #expect(abs((0.6 - norm.mean) / norm.standardDeviation - 2) < 0.001)
        // 不带年龄项：年纪大了腰更粗是事实，不是标准。
        #expect(
            FunctionalAgeCalculator.norm(for: .waistToHeightRatio, age: 70, sex: .male).mean
                == norm.mean
        )

        // 0.58 的人（美国成人均值）不该被算成「优于常模」。
        let impact = FunctionalAgeCalculator.impactYears(
            for: .waistToHeightRatio,
            value: 0.58,
            age: 40,
            sex: .male
        )
        #expect((impact ?? 0) > 0)
    }

    /// 俯卧撑、椅子起立、单腿站立三项换成查表之后的锚点。
    @Test("pushup and chair-stand norms match their published bands")
    func tabledNormsMatchTheirSources() {
        // ACSM「average」一档的中点：20–29 岁男 26.5 个、女 19.5 个。
        #expect(FunctionalAgeCalculator.pushupNorm(age: 24, sex: .male).mean == 26.5)
        #expect(FunctionalAgeCalculator.pushupNorm(age: 24, sex: .female).mean == 19.5)
        // 60 岁往上夹住，不会外推成负数。
        #expect(FunctionalAgeCalculator.pushupNorm(age: 90, sex: .male).mean == 13.5)

        // Rikli & Jones 原表锚点：60–64 岁男 16 次、90–94 岁女 8 次。
        #expect(FunctionalAgeCalculator.chairStandNorm(age: 62, sex: .male).mean == 16)
        #expect(FunctionalAgeCalculator.chairStandNorm(age: 92, sex: .female).mean == 8)
        // 60 岁以下是外推，但封顶 22 次——不能拿老年常模想象年轻人。
        #expect(FunctionalAgeCalculator.chairStandNorm(age: 25, sex: .male).mean <= 22)
        #expect(FunctionalAgeCalculator.chairStandNorm(age: 55, sex: .male).mean > 16)
    }

    /// 这条钉的是一个真实修正：闭眼单腿站立原来把 30 岁的均值放在 30 秒，
    /// 而 Springer 2007 报告的 18–39 岁均值是 13.1 秒。旧值等于把绝大多数人
    /// 判成平衡差。
    @Test("one-leg stand is anchored on the published mean, not an invented one")
    func oneLegStandUsesThePublishedAnchor() throws {
        let atThirty = FunctionalAgeCalculator.oneLegStandNorm(age: 30)
        #expect(abs(atThirty.mean - 13.1) < 0.001)
        // 随年龄下降，且不会掉到 0 或负数。
        #expect(FunctionalAgeCalculator.oneLegStandNorm(age: 70).mean < atThirty.mean)
        #expect(FunctionalAgeCalculator.oneLegStandNorm(age: 95).mean > 0)
        // 原文分性别没有显著差异，这一项不分性别。
        #expect(
            FunctionalAgeCalculator.norm(for: .oneLegStand, age: 45, sex: .male).mean
                == FunctionalAgeCalculator.norm(for: .oneLegStand, age: 45, sex: .female).mean
        )
        // 站 21 秒的 36 岁人，在旧常模里被判成偏老；按真常模应该是偏年轻。
        let impact = try #require(
            FunctionalAgeCalculator.impactYears(
                for: .oneLegStand,
                value: 21,
                age: 36,
                sex: .male
            )
        )
        #expect(impact < 0)
    }

    @Test("goals are display-only and drop when emptied")
    func goalsDoNotAffectTheEstimate() throws {
        var state = AsterState.production
        state.birthDate = Calendar.current.date(byAdding: .year, value: -40, to: Date())
        state.biologicalSex = .male
        for test in FunctionalTest.allCases {
            state.updateFunctionalTest(
                test,
                value: Self.averageInputs(age: 40, sex: .male)[test]
            )
        }
        let before = state.functionalAge()

        state.updateFunctionalTestGoal(.pushups, goal: FunctionalTestGoal(minimum: 50))
        #expect(state.functionalAgeGoals[.pushups]?.contains(60) == true)
        #expect(state.functionalAgeGoals[.pushups]?.contains(40) == false)
        #expect(state.functionalAge() == before)

        state.updateFunctionalTestGoal(.pushups, goal: FunctionalTestGoal())
        #expect(state.functionalAgeGoals[.pushups] == nil)
    }

    /// 授权前模型连「做了几个俯卧撑」都不该知道；勾选后才逐项出门。
    @Test("the seven measures leave the device only when granted")
    func functionalAgeNeedsExplicitGrant() throws {
        var state = AsterState.production
        state.birthDate = Calendar.current.date(byAdding: .year, value: -40, to: Date())
        state.biologicalSex = .male
        for test in FunctionalTest.allCases {
            state.updateFunctionalTest(
                test,
                value: test == .pushups ? 31 : Self.averageInputs(age: 40, sex: .male)[test]
            )
        }

        let packet = HealthEvidencePacket.make(from: state)
        #expect(packet.functionalAge != nil)

        // 目录只说「有一次体能自测」，预览里不带任何数值。
        let capability = try #require(
            packet.availableAICapabilities.first { $0.id == .functionalAge }
        )
        #expect(!capability.valuePreview.contains("31"))

        // 没勾选：整段不出现，JSON 里也搜不到那个数。
        let denied = AuthorizedHealthEvidencePacket(
            source: packet,
            selectedCapabilities: [.sleep]
        )
        #expect(denied.functionalAge == nil)
        let deniedJSON = String(
            decoding: try JSONEncoder().encode(denied),
            as: UTF8.self
        )
        #expect(!deniedJSON.contains("pushups"))
        #expect(!deniedJSON.contains("functionalAge"))
        // 裸数字不能拿来断言：时间戳里也会出现 "31"。查的是那一段在不在。

        // 勾选后逐项出门，键是英文测试名，模型能照着复述。
        let granted = AuthorizedHealthEvidencePacket(
            source: packet,
            selectedCapabilities: [.functionalAge]
        )
        let shared = try #require(granted.functionalAge)
        #expect(shared.tests["pushups"] == 31)
        #expect(shared.tests.count == FunctionalTest.allCases.count)
        #expect(shared.method == FunctionalAgeCalculator.methodVersion)
        // 常模和每项折算了几岁不出门：那是本机中间结果，二次推理只会更弱。
        let grantedJSON = String(
            decoding: try JSONEncoder().encode(granted),
            as: UTF8.self
        )
        #expect(!grantedJSON.contains("impactYears"))
    }

    /// 「默认全给」打开时模型该能自己翻历史，而不是顺着今天一个数往下猜；
    /// 但历史仍然只包含已授权的那几项，也仍然不带任何原始信封或照片。
    @Test("daily history goes out only with the blanket grant, and only for granted metrics")
    func dailyHistoryFollowsTheGrant() throws {
        var state = AsterState.production
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: Date())
        state.mergeHealthHistory(
            (0..<5).map { offset in
                DailyHealthRecord(
                    date: calendar.date(byAdding: .day, value: -offset, to: today)!,
                    sleepMinutes: 400 + offset,
                    hrvObservations: [
                        HRVObservation(
                            value: 50 + offset, method: .rmssd,
                            source: HealthSourceID.googleFitbit,
                            observedAt: calendar.date(byAdding: .day, value: -offset, to: today)!
                        ),
                    ],
                    restingHeartRate: 60 + offset,
                    sources: ["Google Health / Fitbit"]
                )
            },
            calendar: calendar
        )

        let packet = HealthEvidencePacket.make(from: state)

        // 逐次授权那条路：没有历史，模型只看得到今天。
        let perRequest = AuthorizedHealthEvidencePacket(
            source: packet,
            selectedCapabilities: [.sleep, .hrv]
        )
        #expect(perRequest.dailyHistory == nil)

        // 「默认全给」：历史出门，但只带勾了的项——没授权静息心率就读不到。
        let blanket = AuthorizedHealthEvidencePacket(
            source: packet,
            selectedCapabilities: [.sleep, .hrv],
            dailyHistory: state.healthHistory
        )
        let history = try #require(blanket.dailyHistory)
        #expect(history.count == 5)
        #expect(history.allSatisfy { $0.sleepMinutes != nil })
        #expect(history.allSatisfy { $0.hrvMilliseconds != nil })
        #expect(history.allSatisfy { $0.restingHeartRate == nil })

        // 三个月封顶，且 JSON 里搜不到原始信封与聊天记录这类东西。
        #expect(AuthorizedHealthEvidencePacket.historyWindowDays == 90)
        let json = String(decoding: try JSONEncoder().encode(blanket), as: UTF8.self)
        #expect(!json.contains("rawEnvelope"))
        #expect(!json.contains("coachMessages"))
    }

    @Test("tests persist with the encrypted app state")
    func persistsWithState() throws {
        var state = AsterState.production
        state.updateFunctionalTest(.pushups, value: 30)

        let restored = try JSONDecoder().decode(
            AsterState.self,
            from: JSONEncoder().encode(state)
        )
        #expect(restored.functionalAgeInputs[.pushups] == 30)
        #expect(restored.functionalAgeInputs.missingTests.count == 6)
    }
}
