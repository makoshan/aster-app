import Foundation
import Testing
#if os(macOS)
import Darwin
#endif
@testable import AsterCore

@Suite("Aster state")
struct AsterStoreTests {
    @Test("production state contains no demo or synthetic user data")
    func productionStateStartsEmpty() throws {
        let state = AsterState.production
        let json = String(
            decoding: try JSONEncoder().encode(state),
            as: UTF8.self
        )

        #expect(state.recovery.score == 0)
        // 静息心率仍在采集但不再占首页那一行，所以不能再拿 allCases 数。
        #expect(state.metrics.count == MetricKind.allCases.filter(\.isHomeCard).count)
        #expect(state.metrics.allSatisfy { $0.id.isHomeCard })
        #expect(state.metrics.allSatisfy { $0.value == "—" })
        #expect(state.metrics.allSatisfy { $0.samples.isEmpty })
        #expect(state.timeline.isEmpty)
        #expect(state.mealRecords.isEmpty)
        #expect(state.currentMeal.items.isEmpty)
        #expect(state.healthDetails.origin == .unavailable)
        #expect(!state.hasRealHealthData)
        #expect(!json.contains("8,426"))
        #expect(!json.contains("三文鱼"))
        #expect(!json.contains("演示数据"))
    }

    @Test("sleeping longer than the reference band is not penalised like a shortfall")
    func longSleepIsNotTreatedAsEquivalentDeficit() {
        func sleepScore(minutes: Int) -> Int {
            let summary = LiveHealthSummary(
                sleepMinutes: minutes,
                hrvMilliseconds: nil,
                restingHeartRate: nil,
                steps: nil
            )
            return DailyHealthRecord
                .recoveryAssessment(for: summary)
                .contributions
                .first { $0.kind == .sleep }?
                .score ?? -1
        }

        // Inside the 7–9 h reference band scores full marks.
        #expect(sleepScore(minutes: 450) == 100)
        #expect(sleepScore(minutes: 480) == 100)
        // Just past the band tapers gently rather than falling off.
        #expect(sleepScore(minutes: 555) >= 95)

        // A shortfall is penalised; oversleeping by the same amount is not
        // scored as an equivalent deficit.
        let short = sleepScore(minutes: 330)
        let long = sleepScore(minutes: 630)
        #expect(short < 100)
        #expect(long > short)
        #expect(long >= 70)
    }

    @Test("production sanitizer drops mock-session coach messages")
    func sanitizerRemovesLeakedMockCoachTranscript() {
        var polluted = AsterState.mockAccount()
        polluted.appendCoachMessage(
            AIConversationMessage(
                role: .assistant,
                content: "这是模拟账户。旧版本测试说明不应进入正式账户。",
                providerLabel: "本机隐私模式"
            )
        )
        #expect(polluted.coachMessages.contains { $0.content.contains("这是模拟账户") })

        let sanitized = polluted.sanitizedForProduction()
        #expect(!sanitized.coachMessages.contains { $0.content.contains("这是模拟账户") })
    }

    @Test("QA mock account coach begins with starter prompts instead of a transcript")
    func mockAccountCoachStartsEmpty() {
        #expect(AsterState.mockAccount().coachMessages.isEmpty)
    }

    @Test("production sanitizer strips mock Google Health data from a polluted state file")
    func sanitizerRemovesLeakedMockGoogleHealthData() {
        // Simulates a state file written by a pre-fix mock session: mock
        // Google Health reads must not survive into a production launch.
        let polluted = AsterState.mockAccount()
        let sanitized = polluted.sanitizedForProduction()

        #expect(sanitized.googleHealthMetrics.isEmpty)
        #expect(sanitized.googleHealthCoverage == .empty)
        #expect(!sanitized.hasRealHealthData)
    }

    @Test("removing a timeline event also drops a paired meal record")
    func removeTimelineEventKeepsNutritionConsistent() {
        var state = AsterState.mockAccount()
        guard let mealEvent = state.timeline.first(where: { $0.kind == .meal })
        else {
            Issue.record("mock account should seed at least one meal event")
            return
        }
        let mealRecordsBefore = state.mealRecords.count
        let timelineBefore = state.timeline.count

        let removed = state.removeTimelineEvent(id: mealEvent.id)
        #expect(removed)
        #expect(state.timeline.count == timelineBefore - 1)
        #expect(state.mealRecords.count <= mealRecordsBefore)
        #expect(!state.timeline.contains { $0.id == mealEvent.id })
        // Unknown ids are a no-op and report failure.
        let removedUnknown = state.removeTimelineEvent(id: UUID())
        #expect(!removedUnknown)
    }

    @Test("QA mock account covers every mapped health type and historical views")
    func qaMockAccountIsCompleteAndClearlySynthetic() {
        let now = Date(timeIntervalSince1970: 1_785_389_400)
        let state = AsterState.mockAccount(for: now)

        // 对着目录本身断言，而不是写死一个数字：目录增删是常事，
        // 写死的数字只会在每次增删时把这条测试变成噪声。
        let catalogTotal = GoogleHealthDirectCatalog.dataTypes.count
        #expect(state.googleHealthCoverage.catalogTotal == catalogTotal)
        #expect(state.googleHealthCoverage.modelMapped == catalogTotal)
        #expect(state.googleHealthCoverage.availableTypes == catalogTotal)
        #expect(state.googleHealthMetrics.count == catalogTotal)
        #expect(state.googleHealthMetrics.allSatisfy { $0.isAvailable })
        #expect(state.healthHistory.count >= 30)
        #expect(!state.mealRecords.isEmpty)
        #expect(!state.bodyMeasurements.isEmpty)
        #expect(state.healthDetails.origin == .demo)
    }

    @Test("headline cards and the recovery explanation describe the same day")
    func headlineMetricsMatchRecoveryEvidence() {
        let now = Date(timeIntervalSince1970: 1_785_389_400)
        let state = AsterState.mockAccount(for: now)

        let today = try! #require(state.healthHistory.last)
        let sleepMinutes = try! #require(today.sleepMinutes)
        let hrv = try! #require(today.hrvMilliseconds)
        let restingHeartRate = try! #require(today.restingHeartRate)

        // The home cards read `metrics`; the recovery explanation reads
        // `healthHistory`. A user can move between them with one tap, so they
        // must never disagree.
        #expect(
            state.metrics.first { $0.id == .sleep }?.value
                == "\(sleepMinutes / 60)时\(sleepMinutes % 60)分"
        )
        #expect(state.metrics.first { $0.id == .hrv }?.value == "\(hrv) 毫秒")
        // 静息心率不再有卡，但必须仍然进历史——DailyLoad 在 HRV 缺席时靠它兜底。
        #expect(
            state.healthHistory.last?.restingHeartRate
                == restingHeartRate
        )
        #expect(state.recovery.score == state.recoveryAssessment.score)
    }

    @Test("production state exposes only metrics actually returned by a provider")
    func productionStateDoesNotFillMissingMetrics() {
        var state = AsterState.production

        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: nil,
                hrvMilliseconds: 51,
                restingHeartRate: nil,
                steps: 9_120
            )
        )

        #expect(state.metrics.first { $0.id == .sleep }?.value == "—")
        #expect(state.metrics.first { $0.id == .hrv }?.value == "51 毫秒")
        #expect(state.healthHistory.last?.restingHeartRate == nil)
        #expect(state.metrics.first { $0.id == .steps }?.value == "9,120")
        #expect(state.hasRealHealthData)
    }

    @Test("disconnecting Google Health erases what that source wrote")
    func disconnectingGoogleHealthClearsItsData() {
        var state = AsterState.production
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 430,
                hrvMilliseconds: 55,
                restingHeartRate: 58,
                steps: 9_120
            ),
            source: "Google Health"
        )
        // 用户自己写的东西：断开一条云端来源不该把它们也带走。
        state.addTimelineEvent(
            TimelineEvent(
                timestamp: Date(timeIntervalSince1970: 1_700_000_000),
                kind: .calendar,
                title: "下午散步",
                subtitle: "手动记录"
            )
        )
        let napStart = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try? state.recordManualNap(
            startedAt: napStart,
            endedAt: napStart.addingTimeInterval(20 * 60),
            now: napStart.addingTimeInterval(3_600)
        )

        #expect(state.hasRealHealthData)
        #expect(state.hasRecoveryScore)

        state.clearGoogleHealthData()

        // 撤销授权之后，这条来源写进来的每一样都不该再显示或留存。
        #expect(!state.hasRecoveryScore)
        #expect(state.googleHealthMetrics.isEmpty)
        #expect(state.googleHealthSyncedAt == nil)
        #expect(state.sedentaryPeriods.isEmpty)
        #expect(state.healthHistory.isEmpty)
        #expect(state.metrics.allSatisfy { $0.value == "—" })
        #expect(state.healthDetails.sleep.asleepMinutes == 0)

        // 手动记录原样保留。
        #expect(state.timeline.contains { $0.title == "下午散步" })
        #expect(state.sleepNaps.contains { $0.origin == .manual })

        // 没有任何手动记录时，断开之后首页回到「还没有你的数据」那一屏，
        // 而不是继续显示上一次同步的读数。
        var cloudOnly = AsterState.production
        cloudOnly.apply(
            health: LiveHealthSummary(
                sleepMinutes: 430,
                hrvMilliseconds: 55,
                restingHeartRate: 58,
                steps: 9_120
            ),
            source: "Google Health"
        )
        cloudOnly.clearGoogleHealthData()
        #expect(!cloudOnly.hasRealHealthData)
    }

    @Test("disconnecting Google keeps body age derived from Apple history")
    func disconnectingGoogleKeepsAppleBodyAge() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 60 * 60)!
        let appleDay = Date(timeIntervalSince1970: 1_787_027_200)
        let googleDay = appleDay.addingTimeInterval(24 * 60 * 60)
        var state = AsterState.production
        state.birthDate = calendar.date(
            from: DateComponents(year: 1990, month: 6, day: 18)
        )
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 430,
                hrvMilliseconds: 55,
                restingHeartRate: 58,
                steps: 9_120
            ),
            at: appleDay,
            source: "Apple Health",
            calendar: calendar
        )
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 420,
                hrvMilliseconds: 52,
                restingHeartRate: 60,
                steps: 8_200
            ),
            at: googleDay,
            source: GoogleHealthSummary.directSourceName,
            calendar: calendar
        )

        state.clearGoogleHealthData()

        #expect(state.healthHistory.count == 1)
        #expect(state.healthDetails.biologicalAge != nil)
    }

    @Test("disconnecting Apple Health erases its records and leaves Google's alone")
    func disconnectingAppleHealthClearsOnlyItsData() {
        let calendar = Calendar.autoupdatingCurrent
        let yesterday = calendar.date(
            byAdding: .day,
            value: -1,
            to: Date()
        ) ?? Date()
        var state = AsterState.production
        // 昨天由 Google 写，今天由 Apple 写：断开 Apple 之后云端那天要还在。
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 430,
                hrvMilliseconds: 55,
                restingHeartRate: 58,
                steps: 9_120
            ),
            at: yesterday,
            source: "Google Health"
        )
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 402,
                hrvMilliseconds: 47,
                restingHeartRate: 61,
                steps: 7_400
            ),
            source: "Apple Health"
        )
        state.addTimelineEvent(
            TimelineEvent(
                timestamp: Date(timeIntervalSince1970: 1_700_000_000),
                kind: .calendar,
                title: "下午散步",
                subtitle: "手动记录"
            )
        )

        #expect(state.healthHistory.count == 2)

        state.clearAppleHealthData()

        // Apple 写的那天没了，Google 写的那天原样留着。
        #expect(state.healthHistory.count == 1)
        #expect(
            state.healthHistory.allSatisfy { record in
                record.sources.contains { $0.contains("Google") }
            }
        )
        #expect(
            !state.healthHistory.contains { record in
                record.sources.contains { $0.contains("Apple") }
            }
        )
        #expect(state.metrics.allSatisfy { $0.value == "—" })
        // 手动记录跟来源无关，一律保留。
        #expect(state.timeline.contains { $0.title == "下午散步" })

        // 只有 Apple 一条来源时，断开之后首页回到「还没有你的数据」。
        var appleOnly = AsterState.production
        appleOnly.apply(
            health: LiveHealthSummary(
                sleepMinutes: 402,
                hrvMilliseconds: 47,
                restingHeartRate: 61,
                steps: 7_400
            ),
            source: "Apple Health"
        )
        #expect(appleOnly.hasRealHealthData)
        appleOnly.clearAppleHealthData()
        #expect(!appleOnly.hasRealHealthData)
    }

    @Test("recovery score is derived only when enough real recovery metrics exist")
    func productionRecoveryRequiresRealEvidence() {
        var stepsOnly = AsterState.production
        stepsOnly.apply(
            health: LiveHealthSummary(
                sleepMinutes: nil,
                hrvMilliseconds: nil,
                restingHeartRate: nil,
                steps: 9_120
            )
        )

        var recoveryData = AsterState.production
        recoveryData.apply(
            health: LiveHealthSummary(
                sleepMinutes: 430,
                hrvMilliseconds: 55,
                hrvMethod: .sdnn,
                restingHeartRate: 58,
                steps: 9_120
            )
        )

        #expect(!stepsOnly.hasRecoveryScore)
        #expect(stepsOnly.recovery.status == "等待真实数据")
        #expect(recoveryData.hasRecoveryScore)
        #expect((1...100).contains(recoveryData.recovery.score))
        #expect(recoveryData.recovery.status != "等待真实数据")
    }

    @Test("recovery assessment explains every contribution and its data completeness")
    func recoveryAssessmentIsExplainable() throws {
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: 420,
                hrvMilliseconds: 50,
                hrvMethod: .sdnn,
                restingHeartRate: 60,
                steps: 8_000
            )
        )

        #expect(assessment.score != nil)
        #expect(assessment.contributions.count == 3)
        #expect(assessment.availableEvidenceCount == 3)
        #expect(assessment.expectedEvidenceCount == 3)
        #expect(assessment.completeness == 1)
        // 三项齐，但这个调用没给基线，三项全是拿人群区间换算的。
        // 凭据数量够，质量不够——v3 起这种日子是「中」，不是「高」。
        #expect(assessment.flags.contains(.populationFallback))
        #expect(assessment.confidence == .medium)
        #expect(assessment.contributions.map(\.kind) == [.sleep, .hrv, .restingHeartRate])
        #expect(assessment.contributions.allSatisfy { (0...100).contains($0.score) })
        #expect(assessment.contributions.first?.observedValue == "7时")
    }

    @Test("recovery assessment stays honest when only the minimum evidence exists")
    func recoveryAssessmentReportsPartialConfidence() {
        let assessment = DailyHealthRecord.recoveryAssessment(
            for: LiveHealthSummary(
                sleepMinutes: nil,
                hrvMilliseconds: 42,
                hrvMethod: .sdnn,
                restingHeartRate: 68,
                steps: nil
            )
        )

        #expect(assessment.score != nil)
        #expect(assessment.availableEvidenceCount == 2)
        #expect(assessment.completeness > 0.6)
        #expect(assessment.completeness < 0.7)
        #expect(assessment.confidence == .medium)
        #expect(assessment.missingEvidenceTitles == ["睡眠"])
    }

    @Test("real health sync creates one merged record per local day")
    func realHealthSyncCreatesMergedDailyHistory() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 60 * 60)!
        let firstSync = Date(timeIntervalSince1970: 1_785_335_400)
        let secondSync = firstSync.addingTimeInterval(60 * 60)
        var state = AsterState.production

        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 412,
                hrvMilliseconds: 49,
                hrvMethod: .sdnn,
                restingHeartRate: nil,
                steps: nil
            ),
            at: firstSync,
            source: "Apple Health",
            calendar: calendar
        )
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: nil,
                hrvMilliseconds: nil,
                restingHeartRate: 57,
                steps: 8_421
            ),
            at: secondSync,
            source: "Google Health",
            calendar: calendar
        )

        #expect(state.healthHistory.count == 1)
        #expect(state.healthHistory[0].date == calendar.startOfDay(for: firstSync))
        #expect(state.healthHistory[0].sleepMinutes == 412)
        #expect(state.healthHistory[0].hrvMilliseconds == 49)
        #expect(state.healthHistory[0].restingHeartRate == 57)
        #expect(state.healthHistory[0].steps == 8_421)
        #expect(state.healthHistory[0].sources == ["Apple Health", "Google Health"])
        #expect(state.healthHistory[0].recoveryScore != nil)
    }

    @Test("health history stores only days that really synchronized")
    func healthHistoryNeverFabricatesMissingDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 60 * 60)!
        let firstDay = Date(timeIntervalSince1970: 1_785_335_400)
        let thirdDay = firstDay.addingTimeInterval(2 * 24 * 60 * 60)
        var state = AsterState.production

        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: nil,
                hrvMilliseconds: nil,
                restingHeartRate: nil,
                steps: 3_210
            ),
            at: firstDay,
            source: "Apple Health",
            calendar: calendar
        )
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 450,
                hrvMilliseconds: 58,
                restingHeartRate: nil,
                steps: nil
            ),
            at: thirdDay,
            source: "Apple Health",
            calendar: calendar
        )

        #expect(state.healthHistory.count == 2)
        #expect(state.healthHistory.map(\.date) == [
            calendar.startOfDay(for: firstDay),
            calendar.startOfDay(for: thirdDay),
        ])
        #expect(state.healthHistory[0].recoveryScore == nil)
        #expect(state.healthHistory[1].steps == nil)
    }

    @Test("importing real provider history does not overwrite today's headline metrics")
    func importingProviderHistoryKeepsCurrentMetrics() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 60 * 60)!
        let day = Date(timeIntervalSince1970: 1_785_162_600)
        var state = AsterState.production
        let originalMetrics = state.metrics

        state.mergeHealthHistory(
            [
                DailyHealthRecord(
                    date: day,
                    sleepMinutes: 438,
                    hrvMilliseconds: 52,
                    restingHeartRate: 59,
                    steps: 9_876,
                    recoveryScore: 78,
                    sources: ["Apple Health"]
                ),
            ],
            calendar: calendar
        )

        #expect(state.metrics == originalMetrics)
        #expect(state.healthHistory.count == 1)
        #expect(state.healthHistory[0].date == calendar.startOfDay(for: day))
        #expect(state.healthHistory[0].steps == 9_876)
    }

    @Test("merging provider history preserves overnight recovery signals")
    func mergingProviderHistoryPreservesOvernightRecoverySignals() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 60 * 60)!
        let day = Date(timeIntervalSince1970: 1_785_162_600)
        var state = AsterState.production

        state.mergeHealthHistory(
            [
                DailyHealthRecord(
                    date: day,
                    respiratoryRate: 14.2,
                    sources: ["Apple Health"]
                ),
                DailyHealthRecord(
                    date: day,
                    steps: 8_200,
                    sources: ["Google Health / Fitbit"]
                ),
            ],
            calendar: calendar
        )

        #expect(state.healthHistory.count == 1)
        #expect(state.healthHistory[0].respiratoryRate == 14.2)
        #expect(state.healthHistory[0].steps == 8_200)
    }

    @Test("legacy demo state is removed before production use")
    func legacyDemoStateIsSanitized() {
        let state = AsterState.preview.sanitizedForProduction()
        var legacyWithoutOrigin = AsterState.preview
        legacyWithoutOrigin.healthDetails = .unavailable
        let migratedLegacy = legacyWithoutOrigin.sanitizedForProduction()

        #expect(state.metrics.allSatisfy { $0.value == "—" })
        #expect(state.timeline.isEmpty)
        #expect(state.mealRecords.isEmpty)
        #expect(state.healthDetails.origin == .unavailable)
        #expect(!state.hasRealHealthData)
        #expect(migratedLegacy.metrics.allSatisfy { $0.value == "—" })
        #expect(migratedLegacy.timeline.isEmpty)
    }

    @Test("live health summary replaces only values that were actually returned")
    func applyingLiveHealthSummaryPreservesMissingMetrics() {
        var state = AsterState.preview

        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: 420,
                hrvMilliseconds: nil,
                restingHeartRate: 51,
                steps: 9_120
            )
        )

        #expect(state.metrics.first { $0.id == .sleep }?.value == "7时")
        #expect(state.metrics.first { $0.id == .hrv }?.value == "62 毫秒")
        #expect(state.healthHistory.last?.restingHeartRate == 51)
        #expect(state.metrics.first { $0.id == .steps }?.value == "9,120")
    }

    @Test("blank or insecure backend URL keeps the app in demo mode")
    func invalidBackendURLUsesDemoMode() {
        #expect(BackendConfiguration(baseURLString: " ") == nil)
        #expect(BackendConfiguration(baseURLString: "ftp://example.com") == nil)
        #expect(BackendConfiguration(baseURLString: "http://api.example.com") == nil)
    }

    @Test("HTTPS backend URL enables live mode")
    func validBackendURLUsesLiveMode() {
        let configuration = BackendConfiguration(baseURLString: "https://api.example.com/")
        let localDevelopment = BackendConfiguration(
            baseURLString: "http://127.0.0.1:8080/"
        )

        #expect(configuration?.baseURL.absoluteString == "https://api.example.com/")
        #expect(localDevelopment?.baseURL.absoluteString == "http://127.0.0.1:8080/")
    }

    @Test("Google Health authorization goes directly to Google with native PKCE")
    func googleHealthAuthorizationUsesGoogleDirectly() throws {
        let configuration = try #require(
            GoogleHealthDirectConfiguration(
                clientID: "123.apps.googleusercontent.com",
                callbackScheme: "com.googleusercontent.apps.123"
            )
        )
        let url = try #require(
            configuration.authorizationURL(
                state: "csrf-state",
                codeChallenge: "abcdefghijklmnopqrstuvwxyzABCDEFG0123456789_-abc"
            )
        )
        let components = try #require(
            URLComponents(url: url, resolvingAgainstBaseURL: false)
        )
        let query = Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).map {
                ($0.name, $0.value ?? "")
            }
        )

        #expect(url.scheme == "https")
        #expect(url.host == "accounts.google.com")
        #expect(url.path == "/o/oauth2/v2/auth")
        #expect(query["client_id"] == "123.apps.googleusercontent.com")
        #expect(
            query["redirect_uri"]
                == "com.googleusercontent.apps.123:/oauth2redirect"
        )
        #expect(query["response_type"] == "code")
        #expect(query["access_type"] == "offline")
        #expect(query["prompt"] == "consent")
        #expect(query["state"] == "csrf-state")
        #expect(query["code_challenge_method"] == "S256")
        #expect(
            query["code_challenge"]
                == "abcdefghijklmnopqrstuvwxyzABCDEFG0123456789_-abc"
        )
        #expect(query["scope"] == configuration.scopes.joined(separator: " "))
        #expect(url.absoluteString.contains("workers.dev") == false)
        #expect(url.absoluteString.contains("client_secret") == false)
    }

    @Test("Google Health rejects a callback scheme from another OAuth client")
    func googleHealthRejectsMismatchedCallbackScheme() {
        #expect(
            GoogleHealthDirectConfiguration(
                clientID: "123.apps.googleusercontent.com",
                callbackScheme: "com.googleusercontent.apps.someone-else"
            ) == nil
        )
    }

    @Test("Google Health token exchange uses PKCE without a client secret")
    func googleHealthTokenExchangeIsDeviceOnly() throws {
        let configuration = try #require(
            GoogleHealthDirectConfiguration(
                clientID: "123.apps.googleusercontent.com",
                callbackScheme: "com.googleusercontent.apps.123"
            )
        )
        let request = configuration.tokenExchangeRequest(
            code: "authorization-code",
            codeVerifier: "device-only-verifier"
        )
        let body = String(decoding: try #require(request.httpBody), as: UTF8.self)

        #expect(request.url?.absoluteString == "https://oauth2.googleapis.com/token")
        #expect(request.httpMethod == "POST")
        #expect(body.contains("code=authorization-code"))
        #expect(body.contains("code_verifier=device-only-verifier"))
        #expect(body.contains("client_id=123.apps.googleusercontent.com"))
        #expect(body.contains("client_secret") == false)
    }

    @Test("Google Health refresh and data requests stay between device and Google")
    func googleHealthRefreshAndReadAreDeviceOnly() throws {
        let configuration = try #require(
            GoogleHealthDirectConfiguration(
                clientID: "123.apps.googleusercontent.com",
                callbackScheme: "com.googleusercontent.apps.123"
            )
        )
        let refresh = configuration.refreshTokenRequest(
            refreshToken: "refresh-token"
        )
        let refreshBody = String(
            decoding: try #require(refresh.httpBody),
            as: UTF8.self
        )
        let read = try #require(
            configuration.healthDataPointsRequest(
                dataType: "sleep",
                accessToken: "access-token",
                queryItems: [URLQueryItem(name: "pageSize", value: "25")]
            )
        )

        #expect(refresh.url?.host == "oauth2.googleapis.com")
        #expect(refreshBody.contains("refresh_token=refresh-token"))
        #expect(refreshBody.contains("client_secret") == false)
        #expect(read.url?.host == "health.googleapis.com")
        #expect(read.url?.path == "/v4/users/me/dataTypes/sleep/dataPoints")
        #expect(read.value(forHTTPHeaderField: "Authorization") == "Bearer access-token")
        #expect(read.url?.absoluteString.contains("workers.dev") == false)
    }

    @Test("Google OAuth refresh preserves the device-only refresh token")
    func googleHealthTokenRefreshPreservesRefreshToken() throws {
        let decoder = JSONDecoder()
        let initial = try decoder.decode(
            GoogleHealthOAuthTokenResponse.self,
            from: Data(
                #"{"access_token":"access-1","refresh_token":"refresh-1","expires_in":3600,"scope":"scope-a scope-b","token_type":"Bearer"}"#.utf8
            )
        )
        let refreshed = try decoder.decode(
            GoogleHealthOAuthTokenResponse.self,
            from: Data(
                #"{"access_token":"access-2","expires_in":1800,"scope":"scope-a scope-b","token_type":"Bearer"}"#.utf8
            )
        )
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let first = GoogleHealthOAuthTokenSet(
            response: initial,
            previous: nil,
            now: now
        )
        let second = GoogleHealthOAuthTokenSet(
            response: refreshed,
            previous: first,
            now: now.addingTimeInterval(60)
        )

        #expect(first.refreshToken == "refresh-1")
        #expect(second.accessToken == "access-2")
        #expect(second.refreshToken == "refresh-1")
        #expect(second.expiresAt == now.addingTimeInterval(1_860))
    }

    @Test("Google Health raw responses become a local-only native summary")
    func googleHealthDirectResponsesBuildSummaryOnDevice() throws {
        let probes = [
            GoogleHealthDirectProbe(
                id: "steps",
                data: Data(
                    #"{"rollupDataPoints":[{"civilStartTime":{"date":{"year":2026,"month":8,"day":2}},"steps":{"countSum":"8426"}}]}"#.utf8
                )
            ),
            GoogleHealthDirectProbe(
                id: "daily-heart-rate-variability",
                data: Data(
                    #"{"dataPoints":[{"dataSource":{"platform":"FITBIT"},"dailyHeartRateVariability":{"date":{"year":2026,"month":8,"day":1},"averageHeartRateVariabilityMilliseconds":57.4}}]}"#.utf8
                )
            ),
            GoogleHealthDirectProbe(
                id: "daily-resting-heart-rate",
                data: Data(
                    #"{"dataPoints":[{"dataSource":{"platform":"FITBIT"},"dailyRestingHeartRate":{"date":{"year":2026,"month":8,"day":1},"beatsPerMinute":54}}]}"#.utf8
                )
            ),
            GoogleHealthDirectProbe(
                id: "sleep",
                data: Data(
                    #"{"dataPoints":[{"name":"main-sleep","dataSource":{"platform":"FITBIT"},"sleep":{"interval":{"startTime":"2026-08-01T22:00:00Z","endTime":"2026-08-02T05:03:00Z"},"summary":{"minutesAsleep":423},"metadata":{"processed":true,"nap":false}}},{"name":"nap-1","dataSource":{"device":{"displayName":"Fitbit Air"}},"sleep":{"interval":{"startTime":"2026-08-02T06:00:00Z","endTime":"2026-08-02T06:30:00Z"},"summary":{"minutesAsleep":30},"metadata":{"processed":true,"nap":true}}}]}"#.utf8
                )
            ),
        ]
        let devices = Data(
            #"{"pairedDevices":[{"displayName":"Fitbit Air"},{"name":"users/123/pairedDevices/secret"}]}"#.utf8
        )
        let now = try #require(
            ISO8601DateFormatter().date(from: "2026-08-02T12:00:00Z")
        )

        let summary = GoogleHealthDirectSummaryBuilder.build(
            probes: probes,
            pairedDevicesData: devices,
            now: now
        )

        #expect(summary.steps == 8_426)
        #expect(summary.hrvMilliseconds == 57)
        // Google Health API 对 averageHeartRateVariabilityMilliseconds 写明
        // 用的是 RMSSD，所以真实解析路径必须给出口径，而不是「未知」。
        #expect(summary.hrvMethod == .rmssd)
        #expect(summary.restingHeartRate == 54)
        #expect(summary.sleepMinutes == 423)
        #expect(summary.sleepEndedAt == ISO8601DateFormatter().date(from: "2026-08-02T05:03:00Z"))
        #expect(summary.naps.map(\.durationMinutes) == [30])
        #expect(summary.deviceNames == ["Fitbit Air"])
        #expect(summary.metrics.count == 4)
        #expect(summary.metrics.allSatisfy { $0.status == .available })
        #expect(summary.coverage.catalogTotal == 4)
        #expect(summary.coverage.availableTypes == 4)
        #expect(summary.updatedAt == now)
    }

    @Test("body age works from Google readings once a birth date is known")
    func biologicalAgeUsesAnyAvailableReadings() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let now = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 8, day: 3))
        )

        var state = AsterState.production
        // No Apple Watch: readings arrive from Google Fitbit only.
        state.apply(
            googleHealth: GoogleHealthSummary(
                sleepMinutes: 430,
                hrvMilliseconds: 58,
                restingHeartRate: 56,
                steps: 8_200,
                source: "Google Health / Fitbit",
                deviceNames: ["Charge 6"],
                updatedAt: now
            )
        )
        #expect(state.healthDetails.biologicalAge == nil)

        state.birthDate = calendar.date(
            from: DateComponents(year: 1990, month: 6, day: 18)
        )
        state.refreshBiologicalAge(at: now, calendar: calendar)

        let estimate = try #require(state.healthDetails.biologicalAge)
        #expect(estimate.chronologicalAge == 36)
        #expect(estimate.isDisplayable)
        // Google 的 HRV 没有可核实口径（SDNN/RMSSD 未知），不参与身体年龄；
        // 剩下睡眠、静息心率、步数三个因子照常工作。
        #expect(estimate.factors.count == 3)
        #expect(!estimate.factors.contains { $0.id == "hrv" })
    }

    @Test("an unknown or impossible birth date leaves body age unset")
    func biologicalAgeRequiresAPlausibleBirthDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let now = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 8, day: 3))
        )
        var state = AsterState.production

        state.refreshBiologicalAge(at: now, calendar: calendar)
        #expect(state.healthDetails.biologicalAge == nil)

        state.birthDate = calendar.date(
            from: DateComponents(year: 2030, month: 1, day: 1)
        )
        #expect(state.chronologicalAge(on: now, calendar: calendar) == nil)
        state.refreshBiologicalAge(at: now, calendar: calendar)
        #expect(state.healthDetails.biologicalAge == nil)
    }

    @Test("身体年龄取 7 天中位数，一夜 HRV 塌陷不该让人当场老几岁")
    func bodyAgeSmoothsSingleNightNoise() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let now = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 8, day: 3))
        )
        var state = AsterState.production
        state.birthDate = calendar.date(
            from: DateComponents(year: 1990, month: 6, day: 18)
        )
        state.biologicalSex = .male

        let steady = (1...6).compactMap { offset -> DailyHealthRecord? in
            guard
                let day = calendar.date(byAdding: .day, value: -offset, to: now)
            else { return nil }
            return DailyHealthRecord(
                date: day,
                sleepMinutes: 450,
                hrvMilliseconds: 55,
                restingHeartRate: 56,
                steps: 9_000
            )
        }
        // 最后一夜 HRV 塌到 18 ms——喝了酒、感冒、或者表没戴好都会这样。
        let noisyNight = DailyHealthRecord(
            date: now,
            sleepMinutes: 450,
            hrvMilliseconds: 18,
            restingHeartRate: 56,
            steps: 9_000
        )
        state.mergeHealthHistory(steady + [noisyNight], calendar: calendar)
        state.refreshBiologicalAge(at: now, calendar: calendar)

        let smoothed = try #require(state.healthDetails.biologicalAge)
        let rawLatestDay = BiologicalAgeEstimator.estimate(
            chronologicalAge: smoothed.chronologicalAge,
            sex: .male,
            restingHeartRate: 56,
            hrvMilliseconds: 18,
            sleepMinutes: 450,
            steps: 9_000
        )
        #expect(smoothed.estimatedAge < rawLatestDay.estimatedAge)

        let trend = state.healthDetails.bodyAgeTrend
        #expect(trend.count >= 3)
        #expect(trend.last?.chronologicalAge == 36)
        #expect(trend.last?.estimatedAge == smoothed.estimatedAge)
        // 曲线必须是时间递增的，否则 Charts 画出来是一团乱线。
        #expect(zip(trend, trend.dropFirst()).allSatisfy { $0.date < $1.date })
    }

    @Test("direct probes surface real numbers instead of a read-only placeholder")
    func googleHealthDirectProbesShowConcreteValues() throws {
        let probes = [
            GoogleHealthDirectProbe(
                id: "daily-oxygen-saturation",
                data: Data(
                    #"{"dataPoints":[{"dataSource":{"platform":"FITBIT"},"dailyOxygenSaturation":{"date":{"year":2026,"month":8,"day":3},"averagePercentage":96.4,"lowerBoundPercentage":94.1,"upperBoundPercentage":98.2}}]}"#.utf8
                )
            ),
            GoogleHealthDirectProbe(
                id: "active-energy-burned",
                data: Data(
                    #"{"rollupDataPoints":[{"civilStartTime":{"date":{"year":2026,"month":8,"day":3}},"activeEnergyBurned":{"kcalSum":"532.8"}}]}"#.utf8
                )
            ),
            GoogleHealthDirectProbe(
                id: "weight",
                data: Data(
                    #"{"dataPoints":[{"dataSource":{"platform":"FITBIT"},"weight":{"weightGrams":70450}}]}"#.utf8
                )
            ),
            GoogleHealthDirectProbe(
                id: "daily-respiratory-rate",
                data: Data(
                    #"{"dataPoints":[{"dataSource":{"platform":"FITBIT"},"dailyRespiratoryRate":{"breathsPerMinute":14.6}}]}"#.utf8
                )
            ),
            GoogleHealthDirectProbe(
                id: "distance",
                data: Data(
                    #"{"rollupDataPoints":[{"distance":{"millimetersSum":"5230000"}}]}"#.utf8
                )
            ),
        ]
        let now = try #require(
            ISO8601DateFormatter().date(from: "2026-08-03T12:00:00Z")
        )

        let summary = GoogleHealthDirectSummaryBuilder.build(
            probes: probes,
            pairedDevicesData: nil,
            now: now
        )
        let byID = Dictionary(
            uniqueKeysWithValues: summary.metrics.map { ($0.id, $0) }
        )

        #expect(byID["daily-oxygen-saturation"]?.displayValue == "96.4%")
        #expect(byID["daily-oxygen-saturation"]?.detail == "94.1–98.2%")
        #expect(byID["active-energy-burned"]?.displayValue == "533 千卡")
        #expect(byID["weight"]?.displayValue == "70.5 千克")
        #expect(byID["daily-respiratory-rate"]?.displayValue == "14.6 次/分")
        #expect(byID["distance"]?.displayValue == "5.23 公里")
        #expect(summary.metrics.allSatisfy { $0.hasConcreteValue })
    }

    @Test("Google/Fitbit 活动消耗进入当天记录和首页指标")
    func googleHealthActiveEnergyReachesHomeMetric() throws {
        let now = try #require(
            ISO8601DateFormatter().date(from: "2026-08-03T12:00:00Z")
        )
        let summary = GoogleHealthDirectSummaryBuilder.build(
            probes: [
                GoogleHealthDirectProbe(
                    id: "active-energy-burned",
                    data: Data(
                        #"{"rollupDataPoints":[{"civilStartTime":{"date":{"year":2026,"month":8,"day":3}},"activeEnergyBurned":{"kcalSum":"532.8"}}]}"#.utf8
                    )
                )
            ],
            pairedDevicesData: nil,
            now: now
        )
        var state = AsterState.production

        #expect(summary.activeEnergyKilocalories == 533)
        state.apply(googleHealth: summary)

        #expect(state.healthHistory.last?.activeEnergyKilocalories == 533)
        #expect(
            state.metrics.first(where: { $0.id == .activeEnergy })?.value
                == "533 千卡"
        )
    }

    @Test("Google/Fitbit 数据不能冒充 Apple Health 已连接")
    func googleHealthDataDoesNotCountAsAppleHealthData() throws {
        let now = try #require(
            ISO8601DateFormatter().date(from: "2026-08-03T12:00:00Z")
        )
        var state = AsterState.production
        state.apply(
            googleHealth: GoogleHealthSummary(
                sleepMinutes: 420,
                hrvMilliseconds: nil,
                restingHeartRate: nil,
                steps: 8_000,
                source: GoogleHealthSummary.directSourceName,
                deviceNames: [],
                updatedAt: now
            )
        )

        #expect(!state.hasAppleHealthData)

        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: nil,
                hrvMilliseconds: nil,
                restingHeartRate: nil,
                steps: 8_100
            ),
            at: now,
            source: "Apple Health"
        )

        #expect(state.hasAppleHealthData)
    }

    @Test("Google/Fitbit VO₂ Max 进入当天历史")
    func googleHealthVO2MaxReachesDailyHistory() throws {
        let now = try #require(
            ISO8601DateFormatter().date(from: "2026-08-03T12:00:00Z")
        )
        let summary = GoogleHealthDirectSummaryBuilder.build(
            probes: [
                GoogleHealthDirectProbe(
                    id: "daily-vo2-max",
                    data: Data(
                        #"{"dataPoints":[{"dailyVo2Max":{"vo2Max":46.2}}]}"#.utf8
                    )
                )
            ],
            pairedDevicesData: nil,
            now: now
        )
        var state = AsterState.production

        #expect(summary.vo2Max == 46.2)
        state.apply(googleHealth: summary)
        #expect(state.healthHistory.last?.vo2Max == 46.2)
    }

    @Test("Google/Fitbit 呼吸频率进入当天历史")
    func googleHealthRespiratoryRateReachesDailyHistory() throws {
        let now = try #require(
            ISO8601DateFormatter().date(from: "2026-08-03T12:00:00Z")
        )
        let summary = GoogleHealthDirectSummaryBuilder.build(
            probes: [
                GoogleHealthDirectProbe(
                    id: "daily-respiratory-rate",
                    data: Data(
                        #"{"dataPoints":[{"dailyRespiratoryRate":{"breathsPerMinute":14.6}}]}"#.utf8
                    )
                )
            ],
            pairedDevicesData: nil,
            now: now
        )
        var state = AsterState.production

        #expect(summary.respiratoryRate == 14.6)
        state.apply(googleHealth: summary)
        #expect(state.healthHistory.last?.respiratoryRate == 14.6)
    }

    @Test("只有 Google 请求全失败时才判整次刷新失败")
    func googleHealthDistinguishesTotalFailureFromPartialSuccess() {
        let networkFailure = GoogleHealthMetricError(
            code: "network_error",
            message: "offline"
        )
        let failed = GoogleHealthDirectSummaryBuilder.build(
            probes: [
                GoogleHealthDirectProbe(id: "steps", error: networkFailure),
                GoogleHealthDirectProbe(id: "sleep", error: networkFailure),
                .permissionRequired(id: "weight"),
            ],
            pairedDevicesData: nil
        )
        let partial = GoogleHealthDirectSummaryBuilder.build(
            probes: [
                GoogleHealthDirectProbe(id: "steps", error: networkFailure),
                GoogleHealthDirectProbe(id: "sleep", data: Data(#"{"dataPoints":[]}"#.utf8)),
            ],
            pairedDevicesData: nil
        )

        #expect(failed.allRequestedMetricsFailed)
        #expect(failed.allRequestedMetricFailuresAreNetwork)
        #expect(!partial.allRequestedMetricsFailed)
    }

    @Test("活动消耗历史会生成首页趋势")
    func activeEnergyHistoryBuildsHomeSparkline() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let first = try #require(
            ISO8601DateFormatter().date(from: "2026-08-02T12:00:00Z")
        )
        let second = try #require(
            ISO8601DateFormatter().date(from: "2026-08-03T12:00:00Z")
        )
        var state = AsterState.production
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: nil,
                hrvMilliseconds: nil,
                restingHeartRate: nil,
                steps: nil,
                activeEnergyKilocalories: 250
            ),
            at: first,
            calendar: calendar
        )
        state.apply(
            health: LiveHealthSummary(
                sleepMinutes: nil,
                hrvMilliseconds: nil,
                restingHeartRate: nil,
                steps: nil,
                activeEnergyKilocalories: 500
            ),
            at: second,
            calendar: calendar
        )

        let samples = state.metrics.first(where: { $0.id == .activeEnergy })?.samples
        #expect(samples == [0.5, 1])
    }

    @Test("Google Health direct catalog keeps all diagnostics on device")
    func googleHealthDirectCatalogIsComplete() {
        // 只有 Apple Watch 才能产生的类型已经从目录里去掉，数量会变；
        // 这里守的是「每一项都有 id、标题和 scope」，不是某个具体数字。
        #expect(GoogleHealthDirectCatalog.dataTypes.count >= 35)
        #expect(
            GoogleHealthDirectCatalog.dataTypes
                .first(where: { $0.id == "steps" })?
                .scope == GoogleHealthDirectConfiguration.defaultScopes[0]
        )
        #expect(
            GoogleHealthDirectCatalog.dataTypes
                .first(where: { $0.id == "sleep" })?
                .scope == GoogleHealthDirectConfiguration.defaultScopes[2]
        )
        #expect(
            GoogleHealthDirectCatalog.dataTypes
                .first(where: { $0.id == "nutrition-log" })?
                .isAuthorized(by: Set(GoogleHealthDirectConfiguration.defaultScopes))
                == false
        )
    }

    @Test("Google Health OAuth requests only the three core read scopes")
    func googleHealthOAuthUsesCoreReadScopesOnly() {
        #expect(
            GoogleHealthDirectConfiguration.defaultScopes == [
                "https://www.googleapis.com/auth/googlehealth.activity_and_fitness.readonly",
                "https://www.googleapis.com/auth/googlehealth.health_metrics_and_measurements.readonly",
                "https://www.googleapis.com/auth/googlehealth.sleep.readonly",
            ]
        )
        #expect(
            GoogleHealthDirectConfiguration.defaultScopes
                .contains("https://www.googleapis.com/auth/googlehealth.settings.readonly")
                == false
        )
    }

    @Test("Google Health settings rollup devices and revoke requests target Google only")
    func googleHealthAuxiliaryRequestsAreDeviceOnly() throws {
        let configuration = try #require(
            GoogleHealthDirectConfiguration(
                clientID: "123.apps.googleusercontent.com",
                callbackScheme: "com.googleusercontent.apps.123"
            )
        )
        let range = GoogleHealthCivilRange(
            start: .init(year: 2026, month: 8, day: 2),
            end: .init(year: 2026, month: 8, day: 3)
        )
        let rollup = try #require(
            configuration.dailyRollupRequest(
                dataType: "steps",
                accessToken: "access-token",
                range: range
            )
        )
        let settings = configuration.settingsRequest(accessToken: "access-token")
        let devices = configuration.pairedDevicesRequest(accessToken: "access-token")
        let revoke = configuration.revokeRequest(token: "refresh-token")

        #expect(rollup.url?.host == "health.googleapis.com")
        #expect(rollup.httpMethod == "POST")
        #expect(rollup.value(forHTTPHeaderField: "Authorization") == "Bearer access-token")
        #expect(String(decoding: try #require(rollup.httpBody), as: UTF8.self).contains("windowSizeDays"))
        #expect(settings.url?.absoluteString == "https://health.googleapis.com/v4/users/me/settings")
        #expect(devices.url?.host == "health.googleapis.com")
        #expect(revoke.url?.absoluteString == "https://oauth2.googleapis.com/revoke")
        #expect(String(decoding: try #require(revoke.httpBody), as: UTF8.self).contains("token=refresh-token"))
        for request in [rollup, settings, devices, revoke] {
            #expect(request.url?.absoluteString.contains("workers.dev") == false)
        }
    }

    @Test("Google Health PKCE challenge matches RFC 7636 S256")
    func googleHealthPKCEMatchesRFC7636() {
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"

        #expect(
            GoogleHealthPKCE.challenge(for: verifier)
                == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        )
    }

    @Test("Google Health summary decodes Fitbit metrics for the native dashboard")
    func googleHealthSummaryDecodes() throws {
        let data = Data(
            """
            {
              "sleepMinutes": 423,
              "hrvMilliseconds": 57,
              "restingHeartRate": 54,
              "steps": 9120,
              "source": "Google Health / Fitbit",
              "deviceNames": ["Fitbit tracker"],
              "metrics": [
                {
                  "id": "weight",
                  "title": "体重",
                  "category": "健康指标",
                  "status": "available",
                  "displayValue": "68.3 千克",
                  "numericValue": 68.3,
                  "unit": "千克",
                  "period": "最近记录",
                  "source": "FITBIT",
                  "observedAt": "2026-07-29T12:20:00Z",
                  "detail": null,
                  "error": null
                },
                {
                  "id": "blood-glucose",
                  "title": "血糖",
                  "category": "健康指标",
                  "status": "empty",
                  "displayValue": null,
                  "numericValue": null,
                  "unit": "mg/dL",
                  "period": "最近记录",
                  "source": null,
                  "observedAt": null,
                  "detail": null,
                  "error": null
                }
              ],
              "coverage": {
                "catalogTotal": 39,
                "modelMapped": 39,
                "authorizedTypes": 33,
                "availableTypes": 5,
                "emptyTypes": 28,
                "failedTypes": 0,
                "permissionRequiredTypes": 6
              },
              "updatedAt": "2026-07-29T12:30:00Z"
            }
            """.utf8
        )
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let summary = try decoder.decode(GoogleHealthSummary.self, from: data)

        #expect(summary.liveHealthSummary.sleepMinutes == 423)
        #expect(summary.liveHealthSummary.hrvMilliseconds == 57)
        #expect(summary.liveHealthSummary.restingHeartRate == 54)
        #expect(summary.liveHealthSummary.steps == 9_120)
        #expect(summary.deviceNames == ["Fitbit tracker"])
        #expect(summary.metrics.count == 2)
        #expect(summary.metrics.first?.id == "weight")
        #expect(summary.metrics.first?.numericValue == 68.3)
        #expect(summary.coverage.modelMapped == 39)
        #expect(summary.coverage.authorizedTypes == 33)
        #expect(summary.coverage.availableTypes == 5)
    }

    @Test("Google Health date-only metric timestamps decode as UTC civil dates")
    func googleHealthDateOnlyMetricTimestampDecodes() throws {
        struct Payload: Decodable {
            let observedAt: Date
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(
            GoogleHealthDateDecoder.decode
        )
        let payload = try decoder.decode(
            Payload.self,
            from: Data(#"{"observedAt":"2026-07-30"}"#.utf8)
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: payload.observedAt
        )

        #expect(components.year == 2026)
        #expect(components.month == 7)
        #expect(components.day == 30)
        #expect(components.hour == 0)
        #expect(components.minute == 0)
        #expect(components.second == 0)
    }

    @Test("Google Health summary keeps backward compatibility with the four-field response")
    func legacyGoogleHealthSummaryDecodes() throws {
        let data = Data(
            """
            {
              "sleepMinutes": 423,
              "hrvMilliseconds": null,
              "restingHeartRate": 54,
              "steps": 9120,
              "source": "Google Health / Fitbit",
              "deviceNames": [],
              "updatedAt": "2026-07-29T12:30:00Z"
            }
            """.utf8
        )
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let summary = try decoder.decode(GoogleHealthSummary.self, from: data)

        #expect(summary.metrics.isEmpty)
        #expect(summary.coverage == .empty)
    }

    @Test("Google Health replaces returned metrics without discarding missing values")
    func applyingGoogleHealthSummaryPreservesMissingMetrics() {
        var state = AsterState.preview
        let summary = GoogleHealthSummary(
            sleepMinutes: 390,
            hrvMilliseconds: nil,
            restingHeartRate: 58,
            steps: nil,
            source: "Google Health / Fitbit",
            deviceNames: ["Fitbit tracker"],
            updatedAt: Date(timeIntervalSince1970: 1_785_328_400)
        )

        state.apply(googleHealth: summary)

        #expect(state.metrics.first { $0.id == .sleep }?.value == "6时30分")
        #expect(state.metrics.first { $0.id == .hrv }?.value == "62 毫秒")
        #expect(state.healthHistory.last?.restingHeartRate == 58)
        #expect(state.metrics.first { $0.id == .steps }?.value == "8,426")
    }

    @Test("Google Health sleep total also reaches the sleep detail model")
    func applyingGoogleHealthSummaryUpdatesSleepDetails() {
        var state = AsterState.production
        let summary = GoogleHealthSummary(
            sleepMinutes: 390,
            hrvMilliseconds: nil,
            restingHeartRate: nil,
            steps: nil,
            source: "Google Health / Fitbit",
            deviceNames: ["Fitbit tracker"],
            updatedAt: Date(timeIntervalSince1970: 1_785_328_400)
        )

        state.apply(googleHealth: summary)

        #expect(state.healthDetails.sleep.asleepMinutes == 390)
        #expect(state.healthDetails.sleep.source == "Google Health / Fitbit")
        #expect(state.healthDetails.sleep.isLive)
        #expect(state.healthDetails.origin == .live)
    }

    @Test("Google Health nap sessions decode without changing the main sleep total")
    func googleHealthNapSessionsDecodeSeparately() throws {
        let data = Data(
            """
            {
              "sleepMinutes": 390,
              "sleepEndedAt": "2026-07-30T06:30:00Z",
              "hrvMilliseconds": null,
              "restingHeartRate": null,
              "steps": null,
              "source": "Google Health / Fitbit",
              "deviceNames": ["Charge 6"],
              "naps": [
                {
                  "id": "users/me/dataTypes/sleep/dataPoints/nap-35",
                  "startedAt": "2026-07-30T09:25:00Z",
                  "endedAt": "2026-07-30T10:00:00Z",
                  "durationMinutes": 35,
                  "source": "Charge 6",
                  "origin": "device"
                }
              ],
              "updatedAt": "2026-07-30T12:00:00Z"
            }
            """.utf8
        )
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let summary = try decoder.decode(GoogleHealthSummary.self, from: data)

        #expect(summary.sleepMinutes == 390)
        #expect(summary.sleepEndedAt == ISO8601DateFormatter().date(from: "2026-07-30T06:30:00Z"))
        #expect(summary.naps.count == 1)
        #expect(summary.naps.first?.durationMinutes == 35)
        #expect(summary.naps.first?.origin == .device)
    }

    @Test("manual naps support a few minutes, persist, validate, and delete")
    func manualNapLifecycle() throws {
        let now = Date(timeIntervalSince1970: 1_785_412_800)
        var state = AsterState.production
        let nap = try state.recordManualNap(
            startedAt: now.addingTimeInterval(-5 * 60),
            endedAt: now,
            now: now
        )

        #expect(nap.durationMinutes == 5)
        #expect(nap.origin == .manual)
        #expect(state.sleepNaps == [nap])

        let data = try JSONEncoder().encode(state)
        var restored = try JSONDecoder().decode(AsterState.self, from: data)
        #expect(restored.sleepNaps == [nap])
        let removed = restored.removeManualNap(id: nap.id)
        #expect(removed)
        #expect(restored.sleepNaps.isEmpty)

        #expect(throws: AsterStateError.invalidNapInterval) {
            try state.recordManualNap(startedAt: now, endedAt: now, now: now)
        }
        #expect(throws: AsterStateError.napTooShort) {
            try state.recordManualNap(
                startedAt: now.addingTimeInterval(-30),
                endedAt: now,
                now: now
            )
        }
        let oneMinute = try state.recordManualNap(
            startedAt: now.addingTimeInterval(-60),
            endedAt: now,
            now: now
        )
        #expect(oneMinute.durationMinutes == 1)
        #expect(throws: AsterStateError.napEndsInFuture) {
            try state.recordManualNap(
                startedAt: now,
                endedAt: now.addingTimeInterval(60),
                now: now
            )
        }
        #expect(throws: AsterStateError.napTooLong) {
            try state.recordManualNap(
                startedAt: now.addingTimeInterval(-181 * 60),
                endedAt: now,
                now: now
            )
        }
    }

    @Test("device naps merge idempotently and stay outside nightly recovery scoring")
    func googleHealthNapsMergeWithoutInflatingNightSleep() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = try #require(
            ISO8601DateFormatter().date(from: "2026-07-30T12:00:00Z")
        )
        let nap = SleepNapSession(
            id: "users/me/dataTypes/sleep/dataPoints/nap-35",
            startedAt: now.addingTimeInterval(-155 * 60),
            endedAt: now.addingTimeInterval(-120 * 60),
            durationMinutes: 35,
            source: "Charge 6",
            origin: .device
        )
        let summary = GoogleHealthSummary(
            sleepMinutes: 390,
            hrvMilliseconds: nil,
            restingHeartRate: nil,
            steps: nil,
            source: "Google Health / Fitbit",
            deviceNames: ["Charge 6"],
            naps: [nap],
            sleepEndedAt: now.addingTimeInterval(-5 * 60 * 60),
            updatedAt: now
        )
        var state = AsterState.production

        state.apply(googleHealth: summary)
        state.apply(googleHealth: summary)

        #expect(state.sleepNaps == [nap])
        #expect(state.todayNapMinutes(now: now, calendar: calendar) == 35)
        #expect(state.todayTotalSleepMinutes(now: now, calendar: calendar) == 425)
        #expect(
            state.todayTotalSleepMinutes(
                now: now.addingTimeInterval(24 * 60 * 60),
                calendar: calendar
            ) == 0
        )
        #expect(state.healthDetails.sleep.asleepMinutes == 390)
        #expect(
            state.recoveryAssessment.contributions
                .first { $0.kind == .sleep }?
                .observedValue == "6时30分"
        )
    }

    @Test("zero-minute Google sleep is rejected as missing evidence")
    func applyingZeroGoogleSleepDoesNotUpdateDashboardOrRecovery() {
        var state = AsterState.production
        let summary = GoogleHealthSummary(
            sleepMinutes: 0,
            hrvMilliseconds: 28,
            restingHeartRate: 68,
            steps: 6_828,
            source: "Google Health / Fitbit",
            deviceNames: ["Fitbit tracker"],
            updatedAt: Date(timeIntervalSince1970: 1_785_328_400)
        )

        state.apply(googleHealth: summary)

        #expect(state.metrics.first { $0.id == .sleep }?.value == "—")
        #expect(state.healthDetails.sleep.asleepMinutes == 0)
        #expect(!state.healthDetails.sleep.isLive)
        #expect(state.recoveryAssessment.missingEvidenceTitles.contains("睡眠"))
        #expect(
            state.healthHistory.last?.sleepMinutes == nil
        )
    }

    @Test("production sanitation removes a previously persisted zero sleep")
    func productionSanitationRemovesPersistedZeroSleep() {
        let timestamp = Date(timeIntervalSince1970: 1_785_328_400)
        let state = AsterState(
            recovery: RecoverySnapshot(
                score: 29,
                status: "优先休息",
                deltaFromYesterday: 0
            ),
            metrics: [
                HealthMetric(
                    id: .sleep,
                    title: "睡眠",
                    value: "0时",
                    detail: "实时",
                    samples: []
                ),
                HealthMetric(
                    id: .hrv,
                    title: "HRV",
                    value: "28 毫秒",
                    detail: "实时",
                    samples: []
                ),
                HealthMetric(
                    id: .restingHeartRate,
                    title: "静息心率",
                    value: "68 次/分",
                    detail: "实时",
                    samples: []
                ),
                HealthMetric(
                    id: .steps,
                    title: "步数",
                    value: "6,828",
                    detail: "实时",
                    samples: []
                ),
            ],
            currentMeal: MealDraft(title: "待记录餐食", items: []),
            timeline: [],
            healthDetails: HealthDetailsSnapshot(
                sleep: .summary(
                    asleepMinutes: 0,
                    source: "Google Health / Fitbit",
                    isLive: true
                ),
                biologicalAge: nil,
                origin: .live
            ),
            healthHistory: [
                DailyHealthRecord(
                    date: timestamp,
                    sleepMinutes: 0,
                    hrvMilliseconds: 28,
                    restingHeartRate: 68,
                    steps: 6_828,
                    recoveryScore: 29,
                    sources: ["Google Health / Fitbit"]
                ),
            ]
        )

        let sanitized = state.sanitizedForProduction()

        #expect(sanitized.metrics.first { $0.id == .sleep }?.value == "—")
        #expect(sanitized.metrics.first { $0.id == .sleep }?.detail == "暂无有效睡眠")
        #expect(sanitized.healthHistory.last?.sleepMinutes == nil)
        #expect(!sanitized.healthDetails.sleep.isLive)
    }

    @Test("an empty production meal cannot be saved")
    func emptyMealCannotBeSaved() {
        var state = AsterState.production
        state.confirmCurrentMeal()

        #expect(throws: AsterStateError.emptyMeal) {
            try state.saveCurrentMeal()
        }
        #expect(state.mealRecords.isEmpty)
        #expect(state.timeline.isEmpty)
    }

    @Test("Google Health stores every returned metric and exposes only real available values")
    func applyingGoogleHealthStoresDynamicMetrics() {
        var state = AsterState.production
        let summary = GoogleHealthSummary(
            sleepMinutes: nil,
            hrvMilliseconds: nil,
            restingHeartRate: nil,
            steps: nil,
            source: "Google Health / Fitbit",
            deviceNames: ["Pixel Watch"],
            metrics: [
                GoogleHealthMetricSummary(
                    id: "weight",
                    title: "体重",
                    category: "健康指标",
                    status: .available,
                    displayValue: "68.3 千克",
                    numericValue: 68.3,
                    unit: "千克",
                    period: "最近记录",
                    source: "FITBIT",
                    observedAt: Date(timeIntervalSince1970: 1_785_377_600),
                    detail: nil,
                    error: nil
                ),
                GoogleHealthMetricSummary(
                    id: "blood-glucose",
                    title: "血糖",
                    category: "健康指标",
                    status: .empty,
                    displayValue: nil,
                    numericValue: nil,
                    unit: "mg/dL",
                    period: "最近记录",
                    source: nil,
                    observedAt: nil,
                    detail: nil,
                    error: nil
                ),
            ],
            coverage: GoogleHealthCoverage(
                catalogTotal: 39,
                modelMapped: 39,
                authorizedTypes: 33,
                availableTypes: 1,
                emptyTypes: 32,
                failedTypes: 0,
                permissionRequiredTypes: 6
            ),
            updatedAt: Date(timeIntervalSince1970: 1_785_377_600)
        )

        state.apply(googleHealth: summary)

        #expect(state.googleHealthMetrics.count == 2)
        #expect(state.availableGoogleHealthMetrics.map(\.id) == ["weight"])
        #expect(state.googleHealthCoverage.availableTypes == 1)
        #expect(state.hasRealHealthData)
    }

    @Test("backend meal analysis converts into an editable meal draft")
    func mealAnalysisCreatesDraft() {
        let response = MealAnalysisResponse(
            title: "午餐",
            items: [
                MealAnalysisItem(
                    name: "鸡胸肉沙拉",
                    quantity: 1,
                    unit: "份",
                    caloriesPerUnit: 430,
                    confidence: 0.91
                ),
            ],
            visibleGroups: [.staple, .wholeGrain, .vegetable, .soy],
            balanceConfidence: 0.9
        )

        let draft = response.mealDraft

        #expect(draft.title == "午餐")
        #expect(draft.items.first?.name == "鸡胸肉沙拉")
        #expect(draft.estimatedCalories == 430)
        #expect(draft.requiresConfirmation)
        #expect(draft.balanceGap == .balanced)
    }

    @Test("餐食搭配只提示最优先的一项，低把握时不猜")
    func mealBalanceUsesVisibleGroupsOnly() {
        #expect(
            MealDraft(
                title: "午餐",
                items: [],
                visibleGroups: [.staple, .animalProtein],
                balanceConfidence: 0.9
            ).balanceGap == .vegetable
        )
        #expect(
            MealDraft(
                title: "午餐",
                items: [],
                visibleGroups: [.staple],
                balanceConfidence: 0.4
            ).balanceGap == .lowConfidence
        )
    }

    @Test("calendar summary carries only the minimum Agent context")
    func calendarSummaryIsMinimal() {
        let summary = LiveCalendarSummary(
            totalEvents: 5,
            eventsBeforeNoon: 3,
            nextEventTitle: "产品评审",
            nextEventStart: Date(timeIntervalSince1970: 1_784_640_000)
        )

        #expect(summary.totalEvents == 5)
        #expect(summary.eventsBeforeNoon == 3)
        #expect(summary.nextEventTitle == "产品评审")
    }

    @Test("live coordinator returns system data without requiring a backend")
    func coordinatorSupportsLocalOnlyMode() async {
        let health = LiveHealthSummary(
            sleepMinutes: 450,
            hrvMilliseconds: 68,
            restingHeartRate: 52,
            steps: 10_203
        )
        let calendar = LiveCalendarSummary(
            totalEvents: 4,
            eventsBeforeNoon: 2,
            nextEventTitle: "周会",
            nextEventStart: nil
        )
        let coordinator = LiveDataCoordinator(
            healthProvider: StubHealthProvider(summary: health),
            calendarProvider: StubCalendarProvider(summary: calendar),
            backend: nil
        )

        let result = await coordinator.connectAndRefresh()

        #expect(result.health == health)
        #expect(result.calendar == calendar)
        #expect(result.insight == nil)
        #expect(result.issues.isEmpty)
    }

    @Test("live coordinator reports one denied source without discarding another")
    func coordinatorReturnsPartialData() async {
        let calendar = LiveCalendarSummary(
            totalEvents: 2,
            eventsBeforeNoon: 1,
            nextEventTitle: nil,
            nextEventStart: nil
        )
        let coordinator = LiveDataCoordinator(
            healthProvider: DeniedHealthProvider(),
            calendarProvider: StubCalendarProvider(summary: calendar),
            backend: nil
        )

        let result = await coordinator.connectAndRefresh()

        #expect(result.health == nil)
        #expect(result.calendar == calendar)
        #expect(result.issues.map(\.source) == [.health])
    }

    @Test("live coordinator asks the backend only after both summaries are available")
    func coordinatorReturnsBackendInsight() async {
        let response = DailyInsightResponse(
            title: "今日建议",
            body: "下午安排一次轻量散步。",
            evidence: ["睡眠", "日历"]
        )
        let coordinator = LiveDataCoordinator(
            healthProvider: StubHealthProvider(
                summary: LiveHealthSummary(
                    sleepMinutes: 420,
                    hrvMilliseconds: 65,
                    restingHeartRate: 53,
                    steps: 8_000
                )
            ),
            calendarProvider: StubCalendarProvider(
                summary: LiveCalendarSummary(
                    totalEvents: 3,
                    eventsBeforeNoon: 2,
                    nextEventTitle: "项目同步",
                    nextEventStart: nil
                )
            ),
            backend: StubBackend(insight: response)
        )

        let result = await coordinator.connectAndRefresh()

        #expect(result.insight == response)
        #expect(result.issues.isEmpty)
    }

    @Test("preview content defaults to Simplified Chinese")
    func previewContentDefaultsToSimplifiedChinese() {
        let state = AsterState.preview

        #expect(state.recovery.status == "适合专注")
        #expect(state.metrics.map(\.title) == ["睡眠", "HRV", "活动消耗", "步数"])
        #expect(state.currentMeal.title == "晚餐")
        #expect(state.currentMeal.items.map(\.name) == ["三文鱼饭", "味噌汤", "绿茶"])
        #expect(state.timeline.first?.title == "早餐")
    }

    @Test("persisted state survives a JSON round trip")
    func stateSurvivesJSONRoundTrip() throws {
        var state = AsterState.preview
        state.confirmCurrentMeal()
        try state.saveCurrentMeal(at: Date(timeIntervalSince1970: 1_785_328_400))
        state.respondToInsight(.accepted)

        let data = try JSONEncoder().encode(state)
        let restored = try JSONDecoder().decode(AsterState.self, from: data)

        #expect(restored == state)
        #expect(restored.timeline.last?.title == "晚餐")
        #expect(restored.insightFeedback == .accepted)
    }

    @Test("file store restores the state after a relaunch")
    func fileStoreRestoresState() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "AsterCoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let fileURL = directory.appending(path: "state.json")
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let store = AsterStateFileStore(fileURL: fileURL)
        var state = AsterState.preview
        state.respondToInsight(.dismissed)

        try store.save(state)
        let restored = store.load()

        #expect(restored == state)
        #expect(restored?.insightFeedback == .dismissed)
    }

    @Test("secure file store encrypts health state and excludes it from backup")
    func secureFileStoreEncryptsAndExcludesBackup() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(
                path: "AsterSecureStoreTests-\(UUID().uuidString)",
                directoryHint: .isDirectory
            )
        let fileURL = directory.appending(path: "state.pulse")
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let key = Data(repeating: 0x2A, count: 32)
        let store = AsterStateFileStore(
            fileURL: fileURL,
            encryptionKey: key
        )

        let expectedState = AsterState.preview
        try store.save(expectedState)

        let rawData = try Data(contentsOf: fileURL)
        let restored = store.load()
        #expect(rawData.starts(with: Data("PULSE1".utf8)))
        #expect(!rawData.contains(Data("三文鱼".utf8)))
        #expect(restored == expectedState)
        #if os(macOS)
        // macOS 26 can report `false` through URLResourceValues even though
        // Foundation successfully wrote the backup-exclusion xattr. Verify
        // the persisted marker directly on the host test platform.
        let attributeSize = fileURL.path.withCString { path in
            "com.apple.metadata:com_apple_backup_excludeItem".withCString { name in
                getxattr(path, name, nil, 0, 0, 0)
            }
        }
        #expect(attributeSize > 0)
        #else
        let resourceValues = try fileURL.resourceValues(
            forKeys: [.isExcludedFromBackupKey]
        )
        #expect(resourceValues.isExcludedFromBackup == true)
        #endif
    }

    @Test("secure file store migrates legacy JSON and supports verified deletion")
    func secureFileStoreMigratesAndDeletes() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(
                path: "AsterMigrationTests-\(UUID().uuidString)",
                directoryHint: .isDirectory
            )
        let fileURL = directory.appending(path: "state.pulse")
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let legacyState = AsterState.preview
        try JSONEncoder().encode(legacyState).write(to: fileURL)
        let store = AsterStateFileStore(
            fileURL: fileURL,
            encryptionKey: Data(repeating: 0x19, count: 32)
        )

        #expect(store.load() == legacyState)
        try store.migrateLegacyFileIfNeeded()
        #expect(try Data(contentsOf: fileURL).starts(with: Data("PULSE1".utf8)))

        try store.delete()
        #expect(!FileManager.default.fileExists(atPath: fileURL.path()))
        #expect(store.load() == nil)
    }

    @Test("rekeying keeps the store writable and orphans the old ciphertext")
    func rekeyedStoreWritesUnderTheNewKey() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(
                path: "AsterRekeyTests-\(UUID().uuidString)",
                directoryHint: .isDirectory
            )
        let fileURL = directory.appending(path: "state.pulse")
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let oldKey = Data(repeating: 0x11, count: 32)
        let store = AsterStateFileStore(
            fileURL: fileURL,
            encryptionKey: oldKey
        )
        try store.save(AsterState.preview)
        let staleCiphertext = try Data(contentsOf: fileURL)

        // 「删除全部数据」会把旧密钥一起扔掉，然后换一把新的。换完还得能正常
        // 读写——否则删除之后录的东西下次启动就解不开了。
        try store.delete()
        let newKey = Data(repeating: 0x22, count: 32)
        let rekeyed = store.rekeyed(encryptionKey: newKey)
        try rekeyed.save(AsterState.production)

        #expect(rekeyed.load() == AsterState.production)
        #expect(rekeyed.fileURL == store.fileURL)

        // 旧密文即使被备份捞回来，新密钥也解不开它。
        try staleCiphertext.write(to: fileURL)
        #expect(rekeyed.load() == nil)
    }

    @Test("starter content is aligned to the user's current day")
    func starterContentUsesCurrentDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = calendar.date(
            from: DateComponents(year: 2026, month: 7, day: 29, hour: 22, minute: 15)
        )!

        let state = AsterState.starter(for: now, calendar: calendar)

        #expect(state.timeline.allSatisfy { calendar.isDate($0.timestamp, inSameDayAs: now) })
        #expect(state.timeline.first.map { calendar.component(.hour, from: $0.timestamp) } == 7)
    }

    @Test("Chinese day header uses the current time and date")
    func chineseDayHeaderUsesCurrentDate() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = calendar.date(
            from: DateComponents(year: 2026, month: 7, day: 29, hour: 22, minute: 15)
        )!

        let header = ChineseDayHeader.make(
            at: now,
            calendar: calendar,
            language: .chineseSimplified
        )

        #expect(header.greeting == "晚上好")
        #expect(header.dateText == "7月29日，星期三")
    }

    @Test("the day header switches language without switching calendars")
    func dayHeaderFollowsInterfaceLanguage() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = calendar.date(
            from: DateComponents(year: 2026, month: 7, day: 29, hour: 22, minute: 15)
        )!

        let english = ChineseDayHeader.make(at: now, calendar: calendar, language: .english)

        #expect(english.greeting == "Good evening")
        #expect(english.dateText == "Wednesday, July 29")
        // 同一时刻、同一时区，换语言不该换成另一天。
        let chinese = ChineseDayHeader.make(
            at: now,
            calendar: calendar,
            language: .chineseSimplified
        )
        #expect(chinese.dateText.contains("29"))
    }

    @Test("Chinese keeps its five-part day, English collapses to three")
    func greetingBucketsDifferPerLanguage() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        func greeting(hour: Int, _ language: AppLanguage) -> String {
            let date = calendar.date(
                from: DateComponents(year: 2026, month: 7, day: 29, hour: hour)
            )!
            return ChineseDayHeader.make(at: date, calendar: calendar, language: language).greeting
        }

        // 10 点和 13 点在中文里是两句不同的话，在英文里是同一句。
        #expect(greeting(hour: 10, .chineseSimplified) == "上午好")
        #expect(greeting(hour: 13, .chineseSimplified) == "中午好")
        #expect(greeting(hour: 10, .english) == greeting(hour: 11, .english))
        #expect(greeting(hour: 13, .english) == "Good afternoon")
    }

    @Test("local meal classification maps known food labels to editable Chinese estimates")
    func localMealClassificationMapsKnownFood() throws {
        let result = try #require(
            LocalMealClassifier.analyze(
                labels: [
                    MealImageLabel(identifier: "salmon, fish", confidence: 0.82),
                    MealImageLabel(identifier: "plate", confidence: 0.61),
                ]
            )
        )

        #expect(result.title == "餐食")
        #expect(result.items.first?.name == "三文鱼餐")
        #expect(result.items.first?.caloriesPerUnit == 650)
        // 设备端热量永远来自常量表，跟图里的份量无关，所以置信度封顶 0.5——
        // 别把 Vision 对"这是三文鱼"的 0.82 借给那个 650 kcal。
        #expect(result.items.first?.confidence == 0.5)
        #expect(result.mealDraft.requiresConfirmation)
    }

    /// 认不出来时不编数字。旧行为是给一条「餐食（待确认）500 kcal」——
    /// 对着一包湿巾也照给，用户一保存就把 500 kcal 记进了当天。
    @Test("local meal classification invents nothing when it recognizes no food")
    func localMealClassificationReturnsNilWhenUnsure() {
        #expect(
            LocalMealClassifier.analyze(
                labels: [MealImageLabel(identifier: "tableware", confidence: 0.91)]
            ) == nil
        )
        #expect(LocalMealClassifier.analyze(labels: []) == nil)
        // 认得出来的还是照常给。
        #expect(
            LocalMealClassifier.analyze(
                labels: [MealImageLabel(identifier: "salmon", confidence: 0.8)]
            ) != nil
        )
    }

    @Test("editing a meal item recalculates the estimated total")
    func editingMealRecalculatesTotal() throws {
        let salmonID = UUID()
        let soupID = UUID()
        var draft = MealDraft(
            title: "Dinner",
            items: [
                MealItem(
                    id: salmonID,
                    name: "Salmon bowl",
                    quantity: 1,
                    unit: "bowl",
                    caloriesPerUnit: 650,
                    confidence: 0.86
                ),
                MealItem(
                    id: soupID,
                    name: "Miso soup",
                    quantity: 1,
                    unit: "cup",
                    caloriesPerUnit: 80,
                    confidence: 0.92
                ),
            ]
        )

        try draft.updateQuantity(for: salmonID, to: 0.5)

        #expect(draft.items[0].estimatedCalories == 325)
        #expect(draft.estimatedCalories == 405)
        #expect(draft.requiresConfirmation)
    }

    @Test("editing a detected meal can correct its name and calories")
    func editingMealCorrectsRecognition() throws {
        let itemID = UUID()
        var draft = MealDraft(
            title: "餐食",
            items: [
                MealItem(
                    id: itemID,
                    name: "餐食（待确认）",
                    quantity: 1,
                    unit: "份",
                    caloriesPerUnit: 500,
                    confidence: 0.35
                ),
            ]
        )

        try draft.updateItem(
            itemID,
            name: "三文鱼饭",
            quantity: 1.5,
            caloriesPerUnit: 650
        )

        #expect(draft.items.first?.name == "三文鱼饭")
        #expect(draft.items.first?.quantity == 1.5)
        #expect(draft.estimatedCalories == 975)
        #expect(draft.requiresConfirmation)
    }

    @Test("a meal draft rejects non-positive quantities")
    func mealDraftRejectsInvalidQuantity() {
        let itemID = UUID()
        var draft = MealDraft(
            title: "Lunch",
            items: [
                MealItem(
                    id: itemID,
                    name: "Salmon bowl",
                    quantity: 1,
                    unit: "bowl",
                    caloriesPerUnit: 650,
                    confidence: 0.86
                ),
            ]
        )

        #expect(throws: MealDraftError.invalidQuantity) {
            try draft.updateQuantity(for: itemID, to: 0)
        }
    }

    @Test("saving a confirmed meal adds it to the timeline")
    func savingMealAddsTimelineEvent() throws {
        let savedAt = Date(timeIntervalSince1970: 1_784_681_200)
        var state = AsterState.preview
        let beforeCount = state.timeline.count

        state.confirmCurrentMeal()
        try state.saveCurrentMeal(at: savedAt)

        #expect(state.timeline.count == beforeCount + 1)
        #expect(state.timeline.contains { event in
            event.kind == .meal &&
                event.title == "晚餐" &&
                event.timestamp == savedAt
        })
    }

    @Test("manual timeline events are inserted in chronological order")
    func manualTimelineEventsStayChronological() {
        var state = AsterState.preview
        let timestamp = state.timeline[1].timestamp.addingTimeInterval(-60)
        let event = TimelineEvent(
            timestamp: timestamp,
            kind: .movement,
            title: "拉伸 5 分钟",
            subtitle: "手动记录"
        )

        state.addTimelineEvent(event)

        #expect(state.timeline.contains(event))
        #expect(state.timeline.map(\.timestamp) == state.timeline.map(\.timestamp).sorted())
    }

    @Test("local coach gives evidence-based Chinese activity guidance")
    func localCoachUsesCurrentState() {
        let answer = LocalCoach.answer(
            to: .activity,
            state: .preview
        )

        #expect(answer.title == "今天适合怎么动？")
        #expect(answer.body.contains("轻量"))
        #expect(answer.evidence.contains("恢复 84"))
        #expect(answer.disclaimer.contains("医疗"))
    }

    @Test("local coach uses personal baseline for today's exercise advice")
    func localCoachUsesReadinessBaseline() {
        let now = Date(timeIntervalSince1970: 1_801_526_400)
        let calendar = Calendar(identifier: .gregorian)
        func record(daysAgo: Int, hrv: Int, rhr: Int) -> DailyHealthRecord {
            DailyHealthRecord(
                date: calendar.date(byAdding: .day, value: -daysAgo, to: now)!,
                sleepMinutes: 450,
                hrvMilliseconds: hrv,
                hrvMethod: .sdnn,
                restingHeartRate: rhr,
                steps: 6_000
            )
        }
        var state = AsterState.production
        state.healthHistory = [
            record(daysAgo: 4, hrv: 52, rhr: 54),
            record(daysAgo: 3, hrv: 50, rhr: 55),
            record(daysAgo: 2, hrv: 54, rhr: 53),
            record(daysAgo: 1, hrv: 52, rhr: 54),
            record(daysAgo: 0, hrv: 39, rhr: 59),
        ]

        let answer = LocalCoach.answer(
            to: .activity,
            state: state,
            now: now
        )

        #expect(answer.body.contains("低强度"))
        #expect(answer.evidence.contains { $0.contains("HRV") })
    }

    @Test("saving an unconfirmed estimate is blocked")
    func savingUnconfirmedMealIsBlocked() {
        var state = AsterState.preview

        #expect(throws: AsterStateError.mealRequiresConfirmation) {
            try state.saveCurrentMeal()
        }
    }

    @Test("responding to the daily insight records the feedback")
    func respondingToInsightRecordsFeedback() {
        var state = AsterState.preview

        state.respondToInsight(.accepted)

        #expect(state.insightFeedback == .accepted)
    }

    @Test("timeline events are returned in chronological order")
    func timelineIsChronological() {
        let state = AsterState.preview
        let timestamps = state.timeline.map(\.timestamp)

        #expect(timestamps == timestamps.sorted())
    }

    @Test("daily action is always the first home hero section")
    func dailyActionLeadsHomeHeroSections() {
        #expect(HomeHeroSection.displayOrder.first == .insight)
        #expect(HomeHeroSection.displayOrder.dropFirst() == [.recovery])
    }

    @Test("home motion staggers entry and chart bars without excessive delay")
    func homeMotionUsesBoundedStagger() {
        let motion = HomeMotionPlan(reduceMotion: false)

        #expect(motion.continuousEffectsEnabled)
        #expect(motion.entryDelay(for: 0) == 0)
        #expect(motion.entryDelay(for: 2) > motion.entryDelay(for: 1))
        #expect(motion.entryDelay(for: 20) <= 0.30)
        #expect(
            motion.metricBarDelay(cardIndex: 1, sampleIndex: 3)
                > motion.metricBarDelay(cardIndex: 0, sampleIndex: 0)
        )
        #expect(motion.metricBarDelay(cardIndex: 20, sampleIndex: 20) <= 0.28)
    }

    @Test("reduce motion removes spatial effects but preserves recovery color breathing")
    func reducedHomeMotionKeepsNonSpatialRecoveryFeedback() {
        let motion = HomeMotionPlan(reduceMotion: true)

        #expect(!motion.continuousEffectsEnabled)
        #expect(motion.recoveryColorBreathingEnabled)
        #expect(motion.entryDelay(for: 4) == 0)
        #expect(motion.metricBarDelay(cardIndex: 3, sampleIndex: 8) == 0)
    }

    @Test("recovery scores select the expected visual state at every boundary")
    func recoveryVisualStateUsesStableScoreBands() {
        #expect(RecoveryVisualState(score: 100) == .ready)
        #expect(RecoveryVisualState(score: 85) == .ready)
        #expect(RecoveryVisualState(score: 84) == .steady)
        #expect(RecoveryVisualState(score: 35) == .steady)
        #expect(RecoveryVisualState(score: 34) == .attention)
        #expect(RecoveryVisualState(score: 20) == .attention)
        #expect(RecoveryVisualState(score: 19) == .rest)
        #expect(RecoveryVisualState(score: 0) == .rest)
    }

    /// 换成个人基线口径之后，「正好站在自己中位数上」是 55 分，也是绝大多数
    /// 日子的落点。给这个常态配急促收紧的动画等于天天报警，所以「一般」和
    /// 「良好」共用平稳那一档。
    @Test("an ordinary day animates calmly, not as if something were wrong")
    func ordinaryDaysDoNotAnimateAsAlarm() {
        let centre = Int(RecoveryBaseline.centerScore)
        #expect(RecoveryLevel(score: centre) == .fair)
        #expect(RecoveryVisualState(score: centre) == .steady)
        #expect(RecoveryVisualState(score: 70) == .steady)
    }

    @Test("each recovery state has a distinct and calm motion profile")
    func recoveryVisualStatesHaveDistinctMotionProfiles() {
        let states = RecoveryVisualState.allCases

        #expect(Set(states.map(\.cycleDuration)).count == states.count)
        #expect(RecoveryVisualState.ready.haloScale > RecoveryVisualState.rest.haloScale)
        #expect(RecoveryVisualState.ready.imageScale > RecoveryVisualState.rest.imageScale)
        #expect(RecoveryVisualState.rest.rotationDegrees == 0)
    }

    @Test("recovery aura is driven by native geometry and particle profiles")
    func recoveryAuraUsesStateSpecificNativeMotion() {
        let states = RecoveryVisualState.allCases

        #expect(Set(states.map(\.morphAmplitude)).count == states.count)
        #expect(Set(states.map(\.particleCount)).count == states.count)
        #expect(Set(states.map(\.gradientTurnsPerCycle)).count == states.count)
        #expect(RecoveryVisualState.ready.morphAmplitude > RecoveryVisualState.rest.morphAmplitude)
        #expect(RecoveryVisualState.ready.particleCount > RecoveryVisualState.rest.particleCount)
    }

    @Test("recovery animation phase stays bounded and advances at device precision")
    func recoveryAnimationClockAvoidsLargeAbsoluteAngles() {
        let elapsed = 807_107_085.333
        let duration = RecoveryVisualState.rest.cycleDuration
        let first = RecoveryAnimationClock.phase(
            elapsed: elapsed,
            cycleDuration: duration
        )
        let next = RecoveryAnimationClock.phase(
            elapsed: elapsed + 1.0 / 30.0,
            cycleDuration: duration
        )

        #expect((0..<Double.pi * 2).contains(first))
        #expect((0..<Double.pi * 2).contains(next))
        #expect(Float(first) != Float(next))
    }

    @Test("every recovery state remains visibly animated")
    func recoveryMotionNeverDropsBelowPerceptibilityFloor() {
        for state in RecoveryVisualState.allCases {
            #expect(state.morphAmplitude >= 0.07)
            #expect(state.particleCount >= 12)
            #expect(abs(state.gradientTurnsPerCycle) >= 0.10)
            #expect(state.particleOrbitTurnsPerCycle >= 0.35)
        }
    }

    @Test("meal capture launch mode opens the camera while browsing does not")
    func mealCaptureLaunchModeControlsCameraPresentation() {
        #expect(MealLogLaunchMode.capture.opensCameraOnAppear)
        #expect(!MealLogLaunchMode.browse.opensCameraOnAppear)
    }

    @Test("hydration reminders stay inside the waking day")
    func hydrationReminderPlanUsesFiveCalmDailySlots() {
        let slots = WellnessReminderPlan.slots(for: .hydration)
        let times = slots.map { String(format: "%02d:%02d", $0.hour, $0.minute) }

        #expect(times == ["09:30", "11:30", "14:30", "17:00", "20:00"])
        #expect(slots.allSatisfy { $0.weekday == nil })
        #expect(Set(slots.map(\.id)).count == slots.count)
    }

    @Test("sedentary reminders are weekday prompts and never claim movement was detected")
    func sedentaryReminderPlanAvoidsFalseDetectionClaims() {
        let slots = WellnessReminderPlan.slots(for: .sedentary)

        #expect(slots.count == 15)
        #expect(Set(slots.compactMap(\.weekday)) == Set(2...6))
        #expect(slots.allSatisfy { !$0.body.contains("已久坐") })
        #expect(Set(slots.map(\.id)).count == slots.count)
    }

    @Test("recovery score is clamped to a wellness-safe range")
    func recoveryScoreIsClamped() {
        let snapshot = RecoverySnapshot(
            score: 140,
            status: "Ready for focus",
            deltaFromYesterday: 12
        )

        #expect(snapshot.score == 100)
    }

    @Test("sleep detail calculates real stage totals and quality without inventing data")
    func sleepDetailCalculatesStageTotals() {
        let start = Date(timeIntervalSince1970: 1_785_283_200)
        let segments = [
            SleepStageSegment(stage: .core, start: start, end: start.addingTimeInterval(3_600)),
            SleepStageSegment(
                stage: .deep,
                start: start.addingTimeInterval(3_600),
                end: start.addingTimeInterval(5_400)
            ),
            SleepStageSegment(
                stage: .rem,
                start: start.addingTimeInterval(5_400),
                end: start.addingTimeInterval(7_200)
            ),
            SleepStageSegment(
                stage: .awake,
                start: start.addingTimeInterval(7_200),
                end: start.addingTimeInterval(7_800)
            ),
        ]

        let detail = SleepDetailSnapshot.make(
            segments: segments,
            source: "HealthKit",
            isLive: true
        )

        #expect(detail.asleepMinutes == 120)
        #expect(detail.stageMinutes[.core] == 60)
        #expect(detail.stageMinutes[.deep] == 30)
        #expect(detail.stageMinutes[.rem] == 30)
        #expect(detail.stageMinutes[.awake] == 10)
        #expect(detail.qualityScore > 0)
        #expect(detail.isLive)
    }

    @Test("biological age estimate is deterministic and identifies contributing factors")
    func biologicalAgeEstimateUsesWellnessSignals() {
        let favorable = BiologicalAgeEstimator.estimate(
            chronologicalAge: 40,
            restingHeartRate: 55,
            hrvMilliseconds: 65,
            sleepMinutes: 450,
            steps: 10_000,
            vo2Max: 48
        )
        let limited = BiologicalAgeEstimator.estimate(
            chronologicalAge: 40,
            restingHeartRate: nil,
            hrvMilliseconds: nil,
            sleepMinutes: nil,
            steps: nil
        )

        #expect(favorable.estimatedAge < 40)
        #expect(favorable.factors.count == 5)
        #expect(favorable.confidence > limited.confidence)
        #expect(limited.estimatedAge == 40)
        #expect(limited.disclaimer.contains("医学"))
        // The rows have to add up to the headline, or the breakdown is theater.
        let summed = favorable.factors.map(\.impactYears).reduce(0, +)
        #expect(abs(summed - favorable.deltaYears) < 0.05)
        #expect(favorable.factors.allSatisfy { !$0.detail.isEmpty })
    }

    @Test("每项指标都跟同年龄同性别常模比，而不是跟一个固定阈值比")
    func biologicalAgeUsesAgeAndSexNorms() {
        // 同一个 42 ml/kg/min：对 30 岁男性是平庸，对 60 岁男性是出色。
        let young = BiologicalAgeEstimator.estimate(
            chronologicalAge: 30,
            sex: .male,
            restingHeartRate: 60,
            vo2Max: 42
        )
        let old = BiologicalAgeEstimator.estimate(
            chronologicalAge: 60,
            sex: .male,
            restingHeartRate: 60,
            vo2Max: 42
        )
        #expect(young.deltaYears > old.deltaYears)

        // 同一个 62 次/分：男性常模 62，女性常模 65，所以女性该被判得更好。
        let male = BiologicalAgeEstimator.estimate(
            chronologicalAge: 40,
            sex: .male,
            restingHeartRate: 62,
            hrvMilliseconds: 44
        )
        let female = BiologicalAgeEstimator.estimate(
            chronologicalAge: 40,
            sex: .female,
            restingHeartRate: 62,
            hrvMilliseconds: 44
        )
        #expect(female.deltaYears < male.deltaYears)
    }

    @Test("睡眠在目标区间内会减龄，而不是只能不扣分")
    func sleepInsideTargetRangeTakesYearsOff() {
        // 旧算法取的是 |睡眠 − 450| 的绝对偏差，睡得再好也只是 0 分，
        // 于是所有人都被系统性判老。这条测试是那个回归的护栏。
        let onTarget = BiologicalAgeEstimator.estimate(
            chronologicalAge: 40,
            restingHeartRate: 63,
            sleepMinutes: 465
        )
        let short = BiologicalAgeEstimator.estimate(
            chronologicalAge: 40,
            restingHeartRate: 63,
            sleepMinutes: 330
        )
        let sleepImpact = onTarget.factors.first { $0.id == "sleep" }?.impactYears
        #expect((sleepImpact ?? 0) < 0)
        #expect(onTarget.estimatedAge < short.estimatedAge)
    }

    @Test("估算区间随可用指标收窄，缺数据时不许装精确")
    func marginWidensWhenMarkersAreMissing() {
        let sparse = BiologicalAgeEstimator.estimate(
            chronologicalAge: 40,
            restingHeartRate: 58,
            hrvMilliseconds: 55
        )
        let full = BiologicalAgeEstimator.estimate(
            chronologicalAge: 40,
            restingHeartRate: 58,
            hrvMilliseconds: 55,
            sleepMinutes: 450,
            steps: 9_000,
            vo2Max: 45
        )
        #expect(sparse.marginYears > full.marginYears)
        #expect(full.lowerBoundYears < full.estimatedAge)
        #expect(full.upperBoundYears > full.estimatedAge)
        // 只有区间整体越过实际年龄，才配说「比实际年龄年轻」。
        #expect(!sparse.isConfidentlyYounger || sparse.upperBoundYears < 40)
    }

    @Test("body age requires at least two independent wellness signals")
    func bodyAgeRequiresEnoughEvidence() {
        let insufficient = BiologicalAgeEstimator.estimate(
            chronologicalAge: 40,
            restingHeartRate: 58,
            hrvMilliseconds: nil,
            sleepMinutes: nil,
            steps: nil
        )
        let sufficient = BiologicalAgeEstimator.estimate(
            chronologicalAge: 40,
            restingHeartRate: 58,
            hrvMilliseconds: 55,
            sleepMinutes: nil,
            steps: nil
        )

        #expect(!insufficient.isDisplayable)
        #expect(
            insufficient.missingFactorTitles == ["心肺耐力", "HRV", "睡眠", "日常活动"]
        )
        #expect(sufficient.isDisplayable)
        // HRV 0.22 + 静息心率 0.22 = 满分权重的 44%。
        #expect(sufficient.completeness == 0.44)
        #expect(sufficient.deltaYears == sufficient.estimatedAge - 40)
    }

    @Test("nutrition summary aggregates confirmed meal macros and calorie goal")
    func nutritionSummaryAggregatesMeals() {
        let meals = [
            MealRecord(
                timestamp: Date(timeIntervalSince1970: 1_785_283_200),
                title: "早餐",
                calories: 420,
                proteinGrams: 22,
                carbohydrateGrams: 48,
                fatGrams: 14
            ),
            MealRecord(
                timestamp: Date(timeIntervalSince1970: 1_785_304_800),
                title: "午餐",
                calories: 730,
                proteinGrams: 42,
                carbohydrateGrams: 76,
                fatGrams: 24
            ),
        ]

        let summary = NutritionSummary.make(records: meals, calorieGoal: 2_000)

        #expect(summary.calories == 1_150)
        #expect(summary.proteinGrams == 64)
        #expect(summary.carbohydrateGrams == 124)
        #expect(summary.fatGrams == 38)
        #expect(summary.goalProgress == 0.575)
    }

    @Test("confirmed meals and body measurements persist as structured health records")
    func statePersistsStructuredRecords() throws {
        var state = AsterState.preview
        state.confirmCurrentMeal()
        try state.saveCurrentMeal(at: Date(timeIntervalSince1970: 1_785_328_400))
        try state.addBodyMeasurement(
            weightKilograms: 68.3,
            at: Date(timeIntervalSince1970: 1_785_328_500)
        )

        #expect(state.mealRecords.last?.calories == 730)
        #expect(state.mealRecords.last?.proteinGrams == nil)
        #expect(state.bodyMeasurements.last?.weightKilograms == 68.3)

        let encoded = try JSONEncoder().encode(state)
        let restored = try JSONDecoder().decode(AsterState.self, from: encoded)
        #expect(restored.mealRecords == state.mealRecords)
        #expect(restored.bodyMeasurements == state.bodyMeasurements)
        #expect(restored.healthDetails == state.healthDetails)
    }

    @Test("手填的体脂率和腰围超出量程时拒绝写入，而不是悄悄夹到边界")
    func bodyCompositionEntriesAreRangeChecked() throws {
        var state = AsterState.preview
        #expect(throws: AsterStateError.invalidBodyFat) {
            try state.addBodyMeasurement(
                weightKilograms: 62.5,
                bodyFatPercentage: 0.22 // 填成小数而不是百分数
            )
        }
        #expect(throws: AsterStateError.invalidWaist) {
            try state.addBodyMeasurement(
                weightKilograms: 62.5,
                waistCentimeters: 780 // 毫米当成厘米
            )
        }
        #expect(state.bodyMeasurements.isEmpty)

        let measurement = try state.addBodyMeasurement(
            weightKilograms: 62.5,
            heightCentimeters: 170,
            bodyFatPercentage: 22.4,
            waistCentimeters: 78
        )
        #expect(measurement.bodyFatPercentage == 22.4)
        #expect(measurement.waistToHeightRatio.map { abs($0 - 0.459) < 0.001 } == true)

        // 旧记录里没有这两个字段，解码后应当是 nil 而不是解码失败。
        let encoded = try JSONEncoder().encode(state)
        let restored = try JSONDecoder().decode(AsterState.self, from: encoded)
        #expect(restored.bodyMeasurements == state.bodyMeasurements)
    }

    @Test("legacy state JSON decodes with safe defaults for new private health fields")
    func legacyStateDecodesWithDefaults() throws {
        let legacyData = try JSONSerialization.data(
            withJSONObject: [
                "recovery": [
                    "score": 70,
                    "status": "稳定",
                    "deltaFromYesterday": 0,
                ],
                "metrics": [],
                "currentMeal": [
                    "title": "餐食",
                    "items": [],
                    "isConfirmed": false,
                ],
                "timeline": [],
                "insightFeedback": "pending",
            ]
        )

        let restored = try JSONDecoder().decode(AsterState.self, from: legacyData)

        #expect(restored.mealRecords.isEmpty)
        #expect(restored.bodyMeasurements.isEmpty)
        #expect(restored.healthHistory.isEmpty)
        #expect(restored.healthDetails.origin == .unavailable)
    }

    @Test("AI providers only permit HTTPS or explicitly approved local transports")
    func aiProviderConfigurationValidatesTransport() {
        #expect(
            AIProviderConfiguration(
                kind: .deepSeek,
                endpoint: "https://api.deepseek.com/v1/",
                model: "deepseek-chat"
            )?.chatCompletionsURL.absoluteString
                == "https://api.deepseek.com/v1/chat/completions"
        )
        #expect(
            AIProviderConfiguration(
                kind: .qwen,
                endpoint: "http://dashscope.aliyuncs.com/",
                model: "qwen-plus"
            ) == nil
        )
        #expect(
            AIProviderConfiguration(
                kind: .custom,
                endpoint: "http://127.0.0.1:11434/v1/",
                model: "qwen3"
            ) != nil
        )
        #expect(
            AIProviderConfiguration(
                kind: .custom,
                endpoint: "http://192.168.1.50:11434/v1/",
                model: "qwen3:32b"
            ) != nil
        )
        #expect(
            AIProviderConfiguration(
                kind: .custom,
                endpoint: "http://10.0.0.8:11434/v1/",
                model: "qwen3:32b"
            ) != nil
        )
        #expect(
            AIProviderConfiguration(
                kind: .custom,
                endpoint: "http://172.31.0.8:11434/v1/",
                model: "qwen3:32b"
            ) != nil
        )
        #expect(
            AIProviderConfiguration(
                kind: .custom,
                endpoint: "http://172.32.0.8:11434/v1/",
                model: "qwen3:32b"
            ) == nil
        )
    }

    @Test("Custom AI has no private preset")
    func customAIRequiresUserConfiguration() throws {
        let configuration = try #require(AIProviderConfiguration(
            kind: .custom,
            endpoint: "https://example.com/v1/",
            model: "example-model"
        ))

        #expect(AIProviderKind.custom.defaultEndpoint == nil)
        #expect(AIProviderKind.custom.defaultModel == nil)
        #expect(configuration.kind == .custom)
        #expect(configuration.requiresAPIKey)
        #expect(configuration.reasoningEffort == nil)
        let selfHosted = try #require(AIProviderConfiguration(
            kind: .custom,
            endpoint: "http://192.168.1.50:11434/v1/",
            model: "qwen3:8b"
        ))
        #expect(!selfHosted.requiresAPIKey)
    }

    @Test("OpenAI and Claude presets resolve to real chat/completions endpoints")
    func openAIAndClaudePresetsUseOfficialConfiguration() throws {
        // Claude 走 Anthropic 官方的 OpenAI 兼容层，所以两家都能复用现有的
        // chat/completions + Bearer 请求层，一行请求代码都不用改。
        let expected: [(AIProviderKind, String, String)] = [
            (.openAI, "https://api.openai.com/v1/", "gpt-5.6-terra"),
            (.claude, "https://api.anthropic.com/v1/", "claude-sonnet-5"),
        ]
        for (kind, endpoint, model) in expected {
            #expect(kind.defaultEndpoint == endpoint)
            #expect(kind.defaultModel == model)
            let configuration = try #require(
                AIProviderConfiguration(kind: kind, endpoint: endpoint, model: model)
            )
            #expect(
                configuration.chatCompletionsURL.absoluteString
                    == endpoint + "chat/completions"
            )
            // 逐次授权卡依赖 function calling；图片输入两家都支持。
            #expect(configuration.supportsToolCalling)
            #expect(configuration.supportsImageInput)
            #expect(configuration.samplingTemperature == 0.2)
        }
        // 两家都要出现在设置页里，否则加了枚举也选不到。
        #expect(AIProviderKind.availableInCurrentRelease.contains(.openAI))
        #expect(AIProviderKind.availableInCurrentRelease.contains(.claude))
    }

    @Test("Kimi Coding preset uses the official OpenAI-compatible endpoint and model")
    func kimiCodingPresetUsesOfficialConfiguration() throws {
        #expect(AIProviderKind.kimiCoding.title == "Kimi Coding")
        #expect(
            AIProviderKind.kimiCoding.defaultEndpoint
                == "https://api.kimi.com/coding/v1/"
        )
        #expect(AIProviderKind.kimiCoding.defaultModel == "kimi-for-coding")
        let configuration = try #require(
            AIProviderConfiguration(
                kind: .kimiCoding,
                endpoint: AIProviderKind.kimiCoding.defaultEndpoint ?? "",
                model: AIProviderKind.kimiCoding.defaultModel ?? ""
            )
        )
        #expect(
            configuration.chatCompletionsURL.absoluteString
                == "https://api.kimi.com/coding/v1/chat/completions"
        )

        let encoded = try JSONEncoder().encode(configuration)
        let object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        #expect(object["samplingTemperature"] as? Double == 1)
    }

    @Test("Gemini preset uses Google's official OpenAI-compatible endpoint")
    func geminiPresetUsesOfficialConfiguration() throws {
        #expect(AIProviderKind.gemini.title == "Google Gemini")
        #expect(
            AIProviderKind.gemini.defaultEndpoint
                == "https://generativelanguage.googleapis.com/v1beta/openai/"
        )
        #expect(AIProviderKind.gemini.defaultModel == "gemini-3.6-flash")
        let configuration = try #require(
            AIProviderConfiguration(
                kind: .gemini,
                endpoint: AIProviderKind.gemini.defaultEndpoint ?? "",
                model: AIProviderKind.gemini.defaultModel ?? ""
            )
        )
        #expect(
            configuration.chatCompletionsURL.absoluteString
                == "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
        )
        #expect(configuration.supportsImageInput)
    }

    @Test("Review release disables iCloud synchronization")
    func reviewReleaseDisablesICloudSynchronization() {
        #expect(!ReleaseFeaturePolicy.iCloudSyncEnabled)
    }

    @Test("Apple Health source monitor recognizes Fitbit writers without matching unrelated Google apps")
    func appleHealthSourceMonitorRecognizesFitbitWriters() {
        let timestamp = Date(timeIntervalSince1970: 1_728_000_000)
        let snapshot = HealthDataOriginSnapshot.make(
            samples: [
                HealthDataOriginSample(
                    sourceName: "Google Health",
                    bundleIdentifier: "com.google.health",
                    metricName: "步数",
                    observedAt: timestamp
                ),
                HealthDataOriginSample(
                    sourceName: "Google Maps",
                    bundleIdentifier: "com.google.Maps",
                    metricName: "步数",
                    observedAt: timestamp.addingTimeInterval(60)
                ),
            ]
        )

        #expect(snapshot.includesGoogleHealthSync)
        #expect(snapshot.fitbitSourceNames == ["Google Health"])
        #expect(!snapshot.fitbitSourceNames.contains("Google Maps"))
    }

    @Test("Apple Health source monitor reports Fitbit metrics and latest arrival")
    func appleHealthSourceMonitorReportsMetricsAndLatestArrival() {
        let first = Date(timeIntervalSince1970: 1_728_000_000)
        let latest = first.addingTimeInterval(3_600)
        let snapshot = HealthDataOriginSnapshot.make(
            samples: [
                HealthDataOriginSample(
                    sourceName: "Fitbit",
                    bundleIdentifier: "com.fitbit.FitbitMobile",
                    metricName: "睡眠",
                    observedAt: first
                ),
                HealthDataOriginSample(
                    sourceName: "Fitbit",
                    bundleIdentifier: "com.fitbit.FitbitMobile",
                    metricName: "静息心率",
                    observedAt: latest
                ),
            ]
        )

        #expect(snapshot.fitbitMetricNames == ["睡眠", "静息心率"])
        #expect(snapshot.latestFitbitSampleAt == latest)
    }

    @Test("Review release omits Gemini from selectable AI providers")
    func reviewReleaseOmitsGemini() {
        #expect(!ReleaseFeaturePolicy.geminiEnabled)
        #expect(!AIProviderKind.availableInCurrentRelease.contains(.gemini))
        #expect(AIProviderKind.availableInCurrentRelease.contains(.local))
    }

    @Test("A normal cloud question has no implicit health-data capability")
    func normalCloudQuestionDoesNotAttachHealthData() {
        let context = AICloudRequestContext(
            prompt: "怎样保持专注？",
            recipient: .gemini,
            grant: nil
        )

        #expect(context.authorizedHealthPacket(from: .preview) == nil)
    }

    @Test("The authorization page never offers unavailable placeholder health values")
    func unavailableValuesAreNotGrantableCapabilities() {
        let capabilities = HealthEvidencePacket.make(from: .production)
            .availableAICapabilities
            .map(\.id)

        #expect(!capabilities.contains(.recoveryScore))
        #expect(!capabilities.contains(.meals))
    }

    @Test("A one-time grant sends only explicitly selected health fields")
    func oneTimeGrantFiltersHealthData() throws {
        let now = Date(timeIntervalSince1970: 1_785_328_500)
        let grant = AIHealthDataGrant(
            recipient: .gemini,
            prompt: "分析我今天的活动",
            selectedCapabilities: [.steps, .sleep],
            grantedAt: now
        )
        let context = AICloudRequestContext(
            prompt: "分析我今天的活动",
            recipient: .gemini,
            grant: grant
        )
        var preview = AsterState.preview
        preview.apply(
            health: LiveHealthSummary(
                sleepMinutes: 408,
                hrvMilliseconds: 58,
                hrvMethod: .sdnn,
                restingHeartRate: 56,
                steps: 8_426
            ),
            at: now
        )
        let packet = try #require(
            context.authorizedHealthPacket(from: preview, at: now)
        )
        let json = String(
            decoding: try JSONEncoder().encode(packet),
            as: UTF8.self
        )

        #expect(packet.steps == 8_426)
        #expect(packet.sleepMinutes == 408)
        #expect(packet.hrvMilliseconds == nil)
        #expect(packet.restingHeartRate == nil)
        #expect(json.contains("steps"))
        #expect(json.contains("sleepMinutes"))
        #expect(!json.contains("hrvMilliseconds"))
        #expect(!json.contains("restingHeartRate"))
        #expect(!json.contains("googleHealthMetrics"))
    }

    @Test("AI evidence uses typed sleep minutes instead of localized display text")
    func healthEvidenceUsesTypedSleepMinutes() {
        var state = AsterState.preview
        state.metrics = state.metrics.map { metric in
            guard metric.id == .sleep else { return metric }
            return HealthMetric(
                id: metric.id,
                title: metric.title,
                value: "6h 25m",
                detail: metric.detail,
                samples: metric.samples
            )
        }
        state.healthDetails.sleep = .summary(
            asleepMinutes: 385,
            source: "Fitbit",
            isLive: true
        )

        #expect(state.healthDetails.sleep.asleepMinutes == 385)
        let packet = HealthEvidencePacket.make(from: state)

        #expect(packet.sleepMinutes == 385)
    }

    // MARK: - 运动记录能力（生成锻炼方案要用到「最近做过什么」）

    private func workout(
        _ activity: WorkoutActivityKind,
        startedAt: Date
    ) -> RecordedWorkout {
        RecordedWorkout(
            activity: activity,
            startedAt: startedAt,
            endedAt: startedAt.addingTimeInterval(1_800),
            activeDuration: 1_800,
            elapsedDuration: 1_800,
            distanceMeters: activity == .outdoorRide ? 10_000 : 3_000,
            route: [
                WorkoutRoutePoint(
                    timestamp: startedAt,
                    latitude: 31.2,
                    longitude: 121.4,
                    altitudeMeters: 5,
                    horizontalAccuracyMeters: 10
                ),
            ],
            heartRateSamples: [
                WorkoutHeartRateSample(
                    timestamp: startedAt,
                    beatsPerMinute: 130,
                    source: .healthKit
                ),
            ],
            averageHeartRateBPM: 130,
            maximumHeartRateBPM: 150
        )
    }

    @Test("运动摘要只留种类和天数，30 天外的记录不计入")
    func recentWorkoutsWindowedAndMinimized() throws {
        let now = Date(timeIntervalSince1970: 1_785_328_500)
        let calendar = Calendar.autoupdatingCurrent
        var state = AsterState.production
        state.addWorkout(workout(.outdoorRun, startedAt: now.addingTimeInterval(-2 * 86_400)))
        state.addWorkout(workout(.walk, startedAt: now.addingTimeInterval(-10 * 86_400)))
        // 31 天前，应该被窗口挡在外面。
        state.addWorkout(workout(.outdoorRide, startedAt: now.addingTimeInterval(-31 * 86_400)))

        let packet = HealthEvidencePacket.make(from: state, at: now, calendar: calendar)

        #expect(packet.recentWorkouts.count == 2)
        #expect(packet.recentWorkouts.first?.activity == .outdoorRun)
        #expect(packet.recentWorkouts.first?.daysAgo == 2)
        #expect(!packet.recentWorkouts.contains { $0.activity == .outdoorRide })

        // 摘要里不该有路线、心率这类和「最近做过什么种类」无关的字段。
        let json = String(
            decoding: try JSONEncoder().encode(packet.recentWorkouts),
            as: UTF8.self
        )
        #expect(!json.contains("latitude"))
        #expect(!json.contains("beatsPerMinute"))
    }

    @Test("超过 10 条只取最近的 10 条")
    func recentWorkoutsCapsAtTen() {
        let now = Date(timeIntervalSince1970: 1_785_328_500)
        var state = AsterState.production
        for offset in 0..<15 {
            state.addWorkout(
                workout(.walk, startedAt: now.addingTimeInterval(-Double(offset) * 86_400))
            )
        }

        let packet = HealthEvidencePacket.make(from: state, at: now)
        #expect(packet.recentWorkouts.count == 10)
    }

    @Test("有运动记录时才出现在可请求目录里，预览只给种类和次数")
    func recentWorkoutsCapabilityPreviewStaysCoarse() throws {
        let now = Date(timeIntervalSince1970: 1_785_328_500)
        var state = AsterState.production
        #expect(
            !HealthEvidencePacket.make(from: state, at: now)
                .availableAICapabilities
                .contains { $0.id == .recentWorkouts }
        )

        state.addWorkout(workout(.outdoorRun, startedAt: now.addingTimeInterval(-86_400)))
        state.addWorkout(workout(.outdoorRun, startedAt: now.addingTimeInterval(-3 * 86_400)))
        state.addWorkout(workout(.walk, startedAt: now.addingTimeInterval(-5 * 86_400)))
        let capability = try #require(
            HealthEvidencePacket.make(from: state, at: now)
                .availableAICapabilities
                .first { $0.id == .recentWorkouts }
        )

        #expect(capability.title == "近 30 天运动记录")
        #expect(capability.valuePreview.contains("户外跑 2 次"))
        #expect(capability.valuePreview.contains("散步 1 次"))
        // 预览不能带具体天数——那已经是"什么时候做的"，超出了"同不同意分享"要判断的范围。
        #expect(!capability.valuePreview.contains("1 天前"))
    }

    @Test("逐次授权没勾选运动记录时，发出去的包里就不带这个字段")
    func recentWorkoutsRequireExplicitGrant() throws {
        let now = Date(timeIntervalSince1970: 1_785_328_500)
        var state = AsterState.production
        state.addWorkout(workout(.outdoorRun, startedAt: now.addingTimeInterval(-86_400)))

        let grant = AIHealthDataGrant(
            recipient: .deepSeek,
            prompt: "帮我出一份锻炼方案",
            selectedCapabilities: [.steps],
            grantedAt: now
        )
        let withoutWorkouts = try #require(
            AICloudRequestContext(
                prompt: "帮我出一份锻炼方案",
                recipient: .deepSeek,
                grant: grant
            ).authorizedHealthPacket(from: state, at: now)
        )
        #expect(withoutWorkouts.recentWorkouts == nil)
        #expect(
            !String(decoding: try JSONEncoder().encode(withoutWorkouts), as: UTF8.self)
                .contains("recentWorkouts")
        )

        let withWorkouts = try #require(
            AICloudRequestContext(
                prompt: "帮我出一份锻炼方案",
                recipient: .deepSeek,
                grant: AIHealthDataGrant(
                    recipient: .deepSeek,
                    prompt: "帮我出一份锻炼方案",
                    selectedCapabilities: [.recentWorkouts],
                    grantedAt: now
                )
            ).authorizedHealthPacket(from: state, at: now)
        )
        #expect(withWorkouts.recentWorkouts?.first?.activity == .outdoorRun)
    }

    @Test("Cloud AI sees an available capability catalog without health values")
    func cloudAIReceivesCapabilityMetadataWithoutValues() throws {
        var preview = AsterState.preview
        preview.apply(
            health: LiveHealthSummary(
                sleepMinutes: 408,
                hrvMilliseconds: 58,
                hrvMethod: .sdnn,
                restingHeartRate: 56,
                steps: 8_426
            )
        )
        let packet = HealthEvidencePacket.make(from: preview)
        let requestable = packet.availableAICapabilities.filter {
            [.steps, .sleep].contains($0.id)
        }
        let payload = AIChatRequestPayload(
            model: "gemini-3.6-flash",
            systemMessage: "system",
            history: [],
            prompt: "分析今天状态",
            imageAttachments: [],
            temperature: 0.2,
            requestableCapabilities: requestable
        )
        let json = String(
            decoding: try JSONEncoder().encode(payload),
            as: UTF8.self
        )

        #expect(json.contains("request_health_data"))
        #expect(json.contains("health.steps"))
        #expect(json.contains("health.sleep"))
        #expect(json.contains("步数"))
        #expect(json.contains("睡眠时长"))
        #expect(!json.contains("8426"))
        #expect(!json.contains("408"))
        #expect(!json.contains("已连接健康来源"))
    }

    @Test("A model data request is restricted to capabilities actually offered")
    func modelDataRequestCannotInventCapabilities() throws {
        var preview = AsterState.preview
        preview.apply(
            health: LiveHealthSummary(
                sleepMinutes: 408,
                hrvMilliseconds: 58,
                hrvMethod: .sdnn,
                restingHeartRate: 56,
                steps: 8_426
            )
        )
        let available = HealthEvidencePacket.make(from: preview)
            .availableAICapabilities
            .filter { [.steps, .sleep].contains($0.id) }
        let arguments = """
        {"capability_ids":["health.sleep","health.hrv","health.unknown"],"reason":"比较睡眠与活动"}
        """
        let request = try #require(
            AIHealthDataToolRequest.parse(
                arguments: arguments,
                availableCapabilities: available
            )
        )

        #expect(request.reason == "比较睡眠与活动")
        #expect(request.requestedCapabilities == [.sleep])

        #expect(
            AIHealthDataToolRequest.parse(
                arguments: "{\"capability_ids\":[\"health.recent-workouts\"],\"reason\":\"分析睡眠\"}",
                availableCapabilities: [
                    AIDataCapability(
                        id: .recentWorkouts,
                        title: "近 30 天运动记录",
                        valuePreview: "呼吸训练 · 1 次",
                        source: "本机"
                    ),
                ],
                prompt: "分析昨晚睡眠"
            ) == nil
        )
    }

    @Test("A health-data grant is bound to one provider, prompt, and short time window")
    func healthDataGrantCannotBeRepurposed() {
        let now = Date(timeIntervalSince1970: 1_785_328_500)
        let grant = AIHealthDataGrant(
            recipient: .gemini,
            prompt: "分析睡眠",
            selectedCapabilities: [.sleep],
            grantedAt: now
        )

        #expect(grant.authorizes(prompt: "分析睡眠", recipient: .gemini, at: now))
        #expect(!grant.authorizes(prompt: "分析心率", recipient: .gemini, at: now))
        #expect(!grant.authorizes(prompt: "分析睡眠", recipient: .qwen, at: now))
        #expect(
            !grant.authorizes(
                prompt: "分析睡眠",
                recipient: .gemini,
                at: now.addingTimeInterval(301)
            )
        )
    }

    @Test("General OpenAI-compatible providers keep the conservative temperature")
    func generalProviderUsesConservativeTemperature() throws {
        let configuration = try #require(
            AIProviderConfiguration(
                kind: .deepSeek,
                endpoint: AIProviderKind.deepSeek.defaultEndpoint ?? "",
                model: AIProviderKind.deepSeek.defaultModel ?? ""
            )
        )
        let encoded = try JSONEncoder().encode(configuration)
        let object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        #expect(object["samplingTemperature"] as? Double == 0.2)
    }

    @Test("Image attachments are limited and only enabled for compatible vision models")
    func imageAttachmentCapabilityIsExplicit() throws {
        let qwenVision = try #require(
            AIProviderConfiguration(
                kind: .qwen,
                endpoint: AIProviderKind.qwen.defaultEndpoint ?? "",
                model: "qwen3-vl-plus"
            )
        )
        let qwenText = try #require(
            AIProviderConfiguration(
                kind: .qwen,
                endpoint: AIProviderKind.qwen.defaultEndpoint ?? "",
                model: "qwen-plus"
            )
        )
        let deepSeek = try #require(
            AIProviderConfiguration(
                kind: .deepSeek,
                endpoint: AIProviderKind.deepSeek.defaultEndpoint ?? "",
                model: "deepseek-chat"
            )
        )
        let kimiCoding = try #require(
            AIProviderConfiguration(
                kind: .kimiCoding,
                endpoint: AIProviderKind.kimiCoding.defaultEndpoint ?? "",
                model: AIProviderKind.kimiCoding.defaultModel ?? ""
            )
        )
        let customVision = try #require(
            AIProviderConfiguration(
                kind: .custom,
                endpoint: "https://example.com/v1/",
                model: "vision-model"
            )
        )

        #expect(qwenVision.supportsImageInput)
        #expect(!qwenText.supportsImageInput)
        #expect(!deepSeek.supportsImageInput)
        #expect(kimiCoding.supportsImageInput)
        #expect(customVision.supportsImageInput)
        #expect(AIImageAttachment(jpegData: Data(repeating: 1, count: 512)) != nil)
        #expect(
            AIImageAttachment(
                jpegData: Data(
                    repeating: 1,
                    count: AIImageAttachment.maximumByteCount + 1
                )
            ) == nil
        )
    }

    @Test("早晨那次只读到步数的刷新不会抹掉昨晚的睡眠")
    func emptySleepDetailsDoNotWipeExistingSleep() {
        var state = AsterState.production
        state.healthDetails = HealthDetailsSnapshot(
            sleep: .summary(asleepMinutes: 485, source: "Apple 健康", isLive: true),
            biologicalAge: nil,
            origin: .live
        )

        // 手表还没同步昨晚的睡眠：这次读回来是一份空详情。
        state.merge(
            healthDetails: HealthDetailsSnapshot(
                sleep: SleepDetailSnapshot(
                    bedtime: nil,
                    wakeTime: nil,
                    stageMinutes: [:],
                    segments: [],
                    qualityScore: 0,
                    source: "Apple 健康",
                    isLive: true
                ),
                biologicalAge: nil,
                origin: .live
            )
        )
        #expect(state.healthDetails.sleep.asleepMinutes == 485)

        // 但撤销健康授权后，那份旧数据必须让位——否则界面还在展示
        // 用户刚刚收回的东西。
        state.merge(healthDetails: .unavailable)
        #expect(state.healthDetails.sleep.asleepMinutes == 0)
    }

    @Test("多张餐食照片编码进同一条 user 消息，并按上限截断")
    func mealPhotosEncodeIntoOneMessage() throws {
        let attachments = (0..<(AIImageAttachment.maximumCount + 2)).compactMap { _ in
            AIImageAttachment(jpegData: Data([0xFF, 0xD8, 0xFF, 0xD9]))
        }
        let payload = AIChatRequestPayload(
            model: "qwen3-vl-flash",
            systemMessage: "system",
            history: [],
            prompt: "同一餐",
            imageAttachments: attachments,
            temperature: 0.2
        )
        let object = try #require(
            JSONSerialization.jsonObject(with: try JSONEncoder().encode(payload))
                as? [String: Any]
        )
        let messages = try #require(object["messages"] as? [[String: Any]])
        #expect(messages.count == 2)
        let content = try #require(messages[1]["content"] as? [[String: Any]])
        // 上限张图 + 末尾一条文字
        #expect(content.count == AIImageAttachment.maximumCount + 1)
        #expect(content.last?["type"] as? String == "text")
    }

    @Test("餐食识别结果清洗掉不能进营养汇总的数值")
    func mealVisionParserRejectsUnusableValues() throws {
        let raw = """
        好的，这是分析：
        ```json
        {"title":"午餐","visibleGroups":["staple","supplement"],"balanceConfidence":2,"items":[
          {"name":"米饭","quantity":1,"unit":"碗","caloriesPerUnit":220,"confidence":0.8},
          {"name":"负份量","quantity":0,"unit":"份","caloriesPerUnit":100,"confidence":0.5},
          {"name":"负热量","quantity":1,"unit":"份","caloriesPerUnit":-50,"confidence":0.5},
          {"name":"离谱热量","quantity":1,"unit":"份","caloriesPerUnit":99999,"confidence":2}
        ]}
        ```
        """
        let response = try #require(MealVisionParser.parse(raw))
        #expect(response.title == "午餐")
        // 份量为 0 和热量为负的两条被丢掉，离谱热量被夹回上限
        #expect(response.items.count == 2)
        #expect(response.items.first?.name == "米饭")
        #expect(response.items.last?.caloriesPerUnit == 3_000)
        #expect(response.items.last?.confidence == 1)
        #expect(response.visibleGroups == [.staple])
        #expect(response.balanceConfidence == 1)
        #expect(MealVisionParser.parse("这张图里没有食物") == nil)
    }

    @Test("AI request encodes a selected image only in the current user message")
    func imageAttachmentRequestEncoding() throws {
        let attachment = try #require(
            AIImageAttachment(jpegData: Data([0xFF, 0xD8, 0xFF, 0xD9]))
        )
        let configuration = try #require(
            AIProviderConfiguration(
                kind: .qwen,
                endpoint: AIProviderKind.qwen.defaultEndpoint ?? "",
                model: "qwen3-vl-plus"
            )
        )
        let payload = AIChatRequestPayload(
            model: configuration.model,
            systemMessage: "system",
            history: [
                AIConversationMessage(role: .user, content: "以前的问题"),
                AIConversationMessage(role: .assistant, content: "以前的回答"),
            ],
            prompt: "请分析图片",
            imageAttachments: [attachment],
            temperature: configuration.samplingTemperature
        )
        let data = try JSONEncoder().encode(payload)
        let object = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        let messages = try #require(object["messages"] as? [[String: Any]])
        #expect(messages.count == 4)
        #expect(messages[1]["content"] as? String == "以前的问题")
        let currentContent = try #require(messages[3]["content"] as? [[String: Any]])
        #expect(currentContent.count == 2)
        #expect(currentContent[0]["type"] as? String == "image_url")
        let imageURL = try #require(currentContent[0]["image_url"] as? [String: Any])
        #expect(imageURL["url"] as? String == "data:image/jpeg;base64,/9j/2Q==")
        #expect(currentContent[1]["type"] as? String == "text")
        #expect(currentContent[1]["text"] as? String == "请分析图片")
        #expect(!String(decoding: data, as: UTF8.self).contains("以前的问题\",\"type\":\"text"))
    }

    @Test("health evidence packet contains minimum metrics and excludes identity and raw records")
    func evidencePacketIsMinimized() throws {
        var state = AsterState.preview
        state.addTimelineEvent(
            TimelineEvent(
                timestamp: Date(),
                kind: .calendar,
                title: "与 Alice 的秘密会议",
                subtitle: "董事会"
            )
        )
        let packet = HealthEvidencePacket.make(from: state)
        let json = String(
            decoding: try JSONEncoder().encode(packet),
            as: UTF8.self
        )

        #expect(packet.schemaVersion == 5)
        #expect(packet.evidenceWindowDays == 14)
        let authorized = AuthorizedHealthEvidencePacket(
            source: packet,
            selectedCapabilities: [.sleep]
        )
        #expect(authorized.evidenceWindowDays == 14)
        #expect(authorized.hrvMilliseconds == nil)
        #expect(packet.sleepMinutes == 408)
        // Preview's 8,426 is a localized demo label, not typed health history;
        // evidence packets must not reverse-parse UI strings.
        #expect(packet.steps == nil)
        #expect(!json.contains("Alice"))
        #expect(!json.contains("三文鱼"))
        #expect(!json.contains("董事会"))
    }

    @Test("agent write actions are parsed as pending and never execute implicitly")
    func agentActionsRequireConfirmation() {
        let action = AgentActionParser.parse("请帮我记录今天体重 68.3 kg")

        #expect(
            action == .recordBodyMeasurement(
                weightKilograms: 68.3,
                heightCentimeters: nil
            )
        )
        #expect(AgentActionParser.parse("我今天感觉不错") == nil)
    }

    @Test("agent can turn a model proposal into a structured body measurement")
    func modelProposalBecomesPendingBodyMeasurement() {
        let reply = """
        是否将以下数据记录到 Aster 中？
        体重：68.3 kg，身高：169.0 cm，BMI：23.9。
        我不能自动写入，需要你确认后提交到 App。
        """

        #expect(
            AgentActionParser.parse(reply) == .recordBodyMeasurement(
                weightKilograms: 68.3,
                heightCentimeters: 169
            )
        )
    }

    @Test("structured action markup is parsed and removed from visible assistant text")
    func structuredAgentActionMarkupIsHiddenFromConversation() {
        let reply = """
        我已整理好这条身体记录，请确认。
        <pulse_action>{"type":"record_body_measurement","weightKilograms":68.3,"heightCentimeters":169}</pulse_action>
        """

        #expect(
            AgentActionParser.parse(reply) == .recordBodyMeasurement(
                weightKilograms: 68.3,
                heightCentimeters: 169
            )
        )
        #expect(
            AgentActionParser.removingActionMarkup(from: reply) ==
                "我已整理好这条身体记录，请确认。"
        )
    }

    @Test("confirmed body action writes height and derives BMI only when explicitly applied")
    func confirmedBodyActionWritesStructuredMeasurement() throws {
        var state = AsterState.production
        let action = PendingAgentAction.recordBodyMeasurement(
            weightKilograms: 68.3,
            heightCentimeters: 169
        )

        #expect(state.bodyMeasurements.isEmpty)
        try state.apply(action)

        let measurement = try #require(state.bodyMeasurements.last)
        #expect(measurement.weightKilograms == 68.3)
        #expect(measurement.heightCentimeters == 169)
        #expect(abs((measurement.bodyMassIndex ?? 0) - 23.91) < 0.02)
    }

    @Test("confirmed AI writes return a receipt that can undo only that record")
    func confirmedAgentActionCanBeUndone() throws {
        var state = AsterState.production
        try state.addBodyMeasurement(
            weightKilograms: 70,
            heightCentimeters: 169,
            at: Date(timeIntervalSince1970: 1_785_000_000)
        )
        let original = state.bodyMeasurements
        let receipt = try state.apply(
            .recordBodyMeasurement(
                weightKilograms: 68.3,
                heightCentimeters: 169
            ),
            at: Date(timeIntervalSince1970: 1_785_100_000)
        )

        #expect(state.bodyMeasurements.count == 2)
        #expect(receipt.title.contains("68.3"))
        let didUndo = state.undo(receipt)
        #expect(didUndo)
        #expect(state.bodyMeasurements == original)
        let didUndoAgain = state.undo(receipt)
        #expect(!didUndoAgain)
    }

    @Test("Google Health metric states provide a concrete diagnosis and next action")
    func googleHealthMetricStatusIsActionable() {
        let empty = GoogleHealthMetricSummary(
            id: "sleep",
            title: "睡眠",
            category: "睡眠",
            status: .empty,
            displayValue: nil,
            numericValue: nil,
            unit: nil,
            period: "today",
            source: "Fitbit",
            observedAt: nil,
            detail: nil,
            error: nil
        )
        let denied = GoogleHealthMetricSummary(
            id: "nutrition",
            title: "营养",
            category: "营养",
            status: .permissionRequired,
            displayValue: nil,
            numericValue: nil,
            unit: nil,
            period: "today",
            source: nil,
            observedAt: nil,
            detail: nil,
            error: nil
        )
        let failed = GoogleHealthMetricSummary(
            id: "heart-rate",
            title: "心率",
            category: "心血管",
            status: .error,
            displayValue: nil,
            numericValue: nil,
            unit: nil,
            period: "today",
            source: nil,
            observedAt: nil,
            detail: nil,
            error: GoogleHealthMetricError(code: "timeout", message: "读取超时")
        )

        #expect(empty.statusExplanation.contains("没有返回样本"))
        #expect(empty.recoveryActionTitle == "检查设备与 Fitbit 同步")
        #expect(denied.statusExplanation.contains("尚未授权"))
        #expect(denied.recoveryActionTitle == "重新授权此数据")
        #expect(failed.statusExplanation == "读取超时")
        #expect(failed.recoveryActionTitle == "重试读取")
    }

    @Test("Google Health forbidden responses preserve the provider reason")
    func googleHealthForbiddenResponsePreservesProviderReason() throws {
        let payload = Data(
            """
            {
              "error": {
                "code": 403,
                "message": "Request had insufficient authentication scopes.",
                "status": "PERMISSION_DENIED",
                "details": [
                  {
                    "@type": "type.googleapis.com/google.rpc.ErrorInfo",
                    "reason": "MISSING_OAUTH_SCOPE",
                    "domain": "googleapis.com"
                  }
                ]
              }
            }
            """.utf8
        )

        let parsed = try #require(
            GoogleHealthAPIErrorParser.parse(payload, statusCode: 403)
        )

        #expect(parsed.code == "MISSING_OAUTH_SCOPE")
        #expect(parsed.message == "Request had insufficient authentication scopes.")
    }

    @Test("Google Health API 403 is reported as a provider failure, not missing consent")
    func googleHealthForbiddenIsNotFlattenedToMissingConsent() throws {
        let payload = Data(
            """
            {
              "error": {
                "code": 403,
                "message": "Google Health API has not been used in this project.",
                "status": "PERMISSION_DENIED",
                "details": [{"reason": "SERVICE_DISABLED"}]
              }
            }
            """.utf8
        )
        let probe = GoogleHealthDirectProbe.httpFailure(
            id: "steps",
            statusCode: 403,
            data: payload
        )

        let summary = GoogleHealthDirectSummaryBuilder.build(
            probes: [probe],
            pairedDevicesData: nil
        )
        let metric = try #require(summary.metrics.first)

        #expect(metric.status == .error)
        #expect(metric.error?.code == "SERVICE_DISABLED")
        #expect(metric.statusExplanation.contains("SERVICE_DISABLED"))
        #expect(metric.statusExplanation.contains("not been used"))
    }

    @Test("AI evidence includes all mapped Google Health statuses but values only when available")
    func evidencePacketIncludesUnifiedGoogleHealthMetrics() throws {
        var state = AsterState.production
        state.googleHealthMetrics = [
            GoogleHealthMetricSummary(
                id: "weight",
                title: "体重",
                category: "健康指标",
                status: .available,
                displayValue: "68.3 kg",
                numericValue: 68.3,
                unit: "kg",
                period: "latest",
                source: "Fitbit",
                observedAt: Date(timeIntervalSince1970: 1_785_328_500),
                detail: nil,
                error: nil
            ),
            GoogleHealthMetricSummary(
                id: "electrocardiogram",
                title: "心电图",
                category: "健康指标",
                status: .permissionRequired,
                displayValue: nil,
                numericValue: nil,
                unit: nil,
                period: "latest",
                source: nil,
                observedAt: nil,
                detail: "需要额外授权",
                error: nil
            ),
        ]
        state.googleHealthCoverage = GoogleHealthCoverage(
            catalogTotal: 39,
            modelMapped: 39,
            authorizedTypes: 33,
            availableTypes: 1,
            emptyTypes: 32,
            failedTypes: 0,
            permissionRequiredTypes: 6
        )

        let packet = HealthEvidencePacket.make(from: state)
        let available = try #require(
            packet.googleHealthMetrics.first { $0.id == "weight" }
        )
        let protected = try #require(
            packet.googleHealthMetrics.first { $0.id == "electrocardiogram" }
        )

        #expect(packet.schemaVersion == 5)
        #expect(packet.googleHealthCoverage?.modelMapped == 39)
        #expect(packet.googleHealthMetrics.count == 2)
        #expect(available.displayValue == "68.3 kg")
        #expect(protected.displayValue == nil)
        #expect(packet.sharedFieldNames.contains("Google Fitbit 39 项状态（1 项有值）"))
    }

    @Test("coach conversation persists without provider API keys")
    func coachConversationPersistsWithoutSecrets() throws {
        var state = AsterState.preview
        state.appendCoachMessage(
            AIConversationMessage(role: .user, content: "今天适合运动吗？")
        )
        state.appendCoachMessage(
            AIConversationMessage(role: .assistant, content: "建议轻量活动。")
        )

        let data = try JSONEncoder().encode(state)
        let json = String(decoding: data, as: UTF8.self)
        let restored = try JSONDecoder().decode(AsterState.self, from: data)

        #expect(restored.coachMessages.count == 2)
        #expect(!json.lowercased().contains("api_key"))
        #expect(!json.lowercased().contains("bearer"))
    }

    @Test("a metric archived before valueNeedsDetail existed still decodes")
    func oldMetricArchiveDecodes() throws {
        // 后加的非可选 Bool 如果走合成 Codable，旧档缺这个键会整份抛错——
        // 一次升级让所有人的首页指标读不出来。这条测试就是拦它的。
        let legacy = """
        {"id":"hrv","title":"HRV","value":"62 ms","detail":"RMSSD",
         "samples":[60,62,61],"source":"live"}
        """
        let decoded = try JSONDecoder().decode(
            HealthMetric.self,
            from: Data(legacy.utf8)
        )
        #expect(decoded.value == "62 ms")
        #expect(decoded.valueNeedsDetail == false)

        // 新写的档往返不丢
        let roundTrip = try JSONDecoder().decode(
            HealthMetric.self,
            from: JSONEncoder().encode(
                HealthMetric(
                    id: .hrv,
                    title: "HRV",
                    value: "多来源",
                    detail: "今天 2 条读数",
                    samples: [],
                    source: .live,
                    valueNeedsDetail: true
                )
            )
        )
        #expect(roundTrip.valueNeedsDetail)
    }

}

private struct StubHealthProvider: HealthDataProviding {
    let summary: LiveHealthSummary

    func requestAuthorization() async throws {}

    func fetchTodaySummary() async throws -> LiveHealthSummary {
        summary
    }
}

private struct DeniedHealthProvider: HealthDataProviding {
    func requestAuthorization() async throws {
        throw StubIntegrationError.denied
    }

    func fetchTodaySummary() async throws -> LiveHealthSummary {
        throw StubIntegrationError.denied
    }
}

private struct StubCalendarProvider: CalendarDataProviding {
    let summary: LiveCalendarSummary

    func requestAuthorization() async throws {}

    func fetchTodaySummary() async throws -> LiveCalendarSummary {
        summary
    }
}

private struct StubBackend: AsterBackend {
    let insight: DailyInsightResponse

    func dailyInsight(
        health: LiveHealthSummary,
        calendar: LiveCalendarSummary
    ) async throws -> DailyInsightResponse {
        insight
    }

    func analyzeMeal(jpegImages: [Data]) async throws -> MealAnalysisResponse {
        MealAnalysisResponse(title: "饮食", items: [])
    }
}

private enum StubIntegrationError: Error {
    case denied
}
