import Foundation

public enum MiniPiHealthField: String, Codable, CaseIterable, Hashable, Sendable {
    case recoveryScore, sleepMinutes, hrvMilliseconds, restingHeartRate
    case steps, respiratoryRate, recentActivity, recentMood, weatherConstraint
}

public struct MiniPiHealthSnapshot: Equatable, Sendable {
    public let generatedAt: Date
    public let input: AgentInsightInput
    public let recentWorkouts: [RecordedWorkout]
    public let recentMoods: [MoodCheckIn]
    public let evidenceRefsByField: [MiniPiHealthField: [String]]

    public init(
        generatedAt: Date,
        input: AgentInsightInput,
        recentWorkouts: [RecordedWorkout] = [],
        recentMoods: [MoodCheckIn] = [],
        evidenceRefsByField: [MiniPiHealthField: [String]] = [:]
    ) {
        self.generatedAt = generatedAt
        self.input = input
        self.recentWorkouts = recentWorkouts
        self.recentMoods = recentMoods
        self.evidenceRefsByField = evidenceRefsByField
    }

    public static func make(
        from state: AsterState,
        weather: WeatherSnapshot? = nil,
        at date: Date = Date(),
        calendar: Calendar = .current
    ) -> MiniPiHealthSnapshot {
        let input = AgentInsightInput.make(from: state, weather: weather, at: date, calendar: calendar)
        var refs: [MiniPiHealthField: [String]] = [:]
        for field in availableFields(in: input) {
            refs[field] = ["health:\(calendar.startOfDay(for: date).timeIntervalSince1970):\(field.rawValue)"]
        }
        if !state.workouts.isEmpty { refs[.recentActivity] = state.workouts.map { "workout:\($0.id)" } }
        if !state.moodCheckIns.isEmpty { refs[.recentMood] = state.moodCheckIns.map { "mood:\($0.id)" } }
        return MiniPiHealthSnapshot(
            generatedAt: date,
            input: input,
            recentWorkouts: state.workouts,
            recentMoods: state.moodCheckIns,
            evidenceRefsByField: refs
        )
    }

    public static func availableFields(in input: AgentInsightInput) -> Set<MiniPiHealthField> {
        var result: Set<MiniPiHealthField> = []
        if input.today.recoveryScore != nil { result.insert(.recoveryScore) }
        if input.today.sleepMinutes != nil { result.insert(.sleepMinutes) }
        if input.today.hrvMilliseconds != nil { result.insert(.hrvMilliseconds) }
        if input.today.restingHeartRate != nil { result.insert(.restingHeartRate) }
        if input.today.steps != nil { result.insert(.steps) }
        if input.today.respiratoryRate != nil { result.insert(.respiratoryRate) }
        if input.weather != nil { result.insert(.weatherConstraint) }
        return result
    }
}

public struct MiniPiHealthToolRegistry: Sendable {
    public let definitions: [MiniPiToolDefinition]
    private let skills: MiniPiSkillCatalog?

    public init(skills: MiniPiSkillCatalog? = nil) {
        self.skills = skills
        let object = MiniPiJSONValue.object([
            "type": .string("object"),
            "additionalProperties": .bool(false),
        ])
        definitions = [
            MiniPiToolDefinition(name: "load_skill", labelKey: "miniPi.tool.loadSkill.title", description: "Load one bundled signed Aster Skill by id.", parameters: object, requiresHealthGrant: false),
            MiniPiToolDefinition(name: "read_health_summary", labelKey: "miniPi.tool.readHealthSummary.title", description: "Read only explicitly requested summary fields.", parameters: object, requiresHealthGrant: true),
            MiniPiToolDefinition(name: "compare_health_baseline", labelKey: "miniPi.tool.compareHealthBaseline.title", description: "Compare one current summary with its 3-7 day personal baseline.", parameters: object, requiresHealthGrant: true),
            MiniPiToolDefinition(name: "read_recent_activity", labelKey: "miniPi.tool.readRecentActivity.title", description: "Read sanitized Aster workout summaries for at most seven days.", parameters: object, requiresHealthGrant: true),
            MiniPiToolDefinition(name: "read_recent_mood", labelKey: "miniPi.tool.readRecentMood.title", description: "Read mood categories for at most seven days, without notes.", parameters: object, requiresHealthGrant: true),
            MiniPiToolDefinition(name: "read_weather_constraint", labelKey: "miniPi.tool.readWeatherConstraint.title", description: "Read weather execution constraints without location.", parameters: object, requiresHealthGrant: true),
        ]
    }

    public func skillDocument(id: String) -> MiniPiSkillDocument? {
        try? skills?.load(id: id)
    }

    public func execute(
        call: MiniPiToolCall,
        snapshot: MiniPiHealthSnapshot,
        policy: MiniPiRunPolicy,
        loadedSkill: MiniPiSkillDocument?
    ) async -> MiniPiToolResult {
        if let deadline = policy.deadline, Date() >= deadline {
            return error(call, code: "deadline_expired", terminate: true)
        }
        guard definitions.contains(where: { $0.name == call.name }) else {
            return error(call, code: "unknown_tool", terminate: true)
        }
        if call.name == "load_skill" { return loadSkill(call) }
        guard let loadedSkill, loadedSkill.metadata.allowedTools.contains(call.name) else {
            return error(call, code: "tool_not_allowed", terminate: true)
        }

        switch call.name {
        case "read_health_summary":
            return readHealthSummary(call, snapshot: snapshot, policy: policy)
        case "compare_health_baseline":
            return compareBaseline(call, snapshot: snapshot, policy: policy)
        case "read_recent_activity":
            return readRecentActivity(call, snapshot: snapshot, policy: policy)
        case "read_recent_mood":
            return readRecentMood(call, snapshot: snapshot, policy: policy)
        case "read_weather_constraint":
            return readWeather(call, snapshot: snapshot, policy: policy)
        default:
            return error(call, code: "unknown_tool", terminate: true)
        }
    }

    private func loadSkill(_ call: MiniPiToolCall) -> MiniPiToolResult {
        guard Set(call.arguments.keys) == ["id"], case let .string(id)? = call.arguments["id"] else {
            return error(call, code: "invalid_arguments")
        }
        guard let skills, let document = try? skills.load(id: id), !document.metadata.disableModelInvocation else {
            return error(call, code: "skill_unavailable", terminate: true)
        }
        return MiniPiToolResult(
            callID: call.id,
            toolName: call.name,
            content: .object([
                "id": .string(document.metadata.id),
                "instructions": .string(document.instructions),
                "allowedTools": .array(document.metadata.allowedTools.sorted().map(MiniPiJSONValue.string)),
            ])
        )
    }

    private func readHealthSummary(
        _ call: MiniPiToolCall,
        snapshot: MiniPiHealthSnapshot,
        policy: MiniPiRunPolicy
    ) -> MiniPiToolResult {
        guard Set(call.arguments.keys) == ["fields"], let fields = requestedFields(call.arguments["fields"]),
              fields.allSatisfy(Self.summaryFields.contains) else {
            return error(call, code: "invalid_arguments")
        }
        guard allows(fields, policy: policy) else { return error(call, code: "grant_required", terminate: true) }
        var values: [String: MiniPiJSONValue] = [:]
        for field in fields { if let value = currentValue(field, input: snapshot.input) { values[field.rawValue] = value } }
        return success(call, content: .object(values), fields: fields, snapshot: snapshot)
    }

    private func compareBaseline(
        _ call: MiniPiToolCall,
        snapshot: MiniPiHealthSnapshot,
        policy: MiniPiRunPolicy
    ) -> MiniPiToolResult {
        guard Set(call.arguments.keys).isSubset(of: ["field", "days"]),
              case let .string(raw)? = call.arguments["field"],
              let field = MiniPiHealthField(rawValue: raw), Self.summaryFields.contains(field),
              let current = currentNumber(field, input: snapshot.input),
              let baseline = baselineNumber(field, input: snapshot.input) else {
            return error(call, code: "invalid_arguments")
        }
        guard allows([field], policy: policy) else { return error(call, code: "grant_required", terminate: true) }
        let requestedDays = call.arguments["days"].flatMap(Self.integer) ?? snapshot.input.baseline?.days ?? 3
        let days = min(max(requestedDays, 3), 7)
        return success(
            call,
            content: .object([
                "field": .string(field.rawValue), "current": .number(current),
                "baseline": .number(baseline), "difference": .number(current - baseline),
                "days": .number(Double(days)),
            ]),
            fields: [field], snapshot: snapshot
        )
    }

    private func readRecentActivity(
        _ call: MiniPiToolCall,
        snapshot: MiniPiHealthSnapshot,
        policy: MiniPiRunPolicy
    ) -> MiniPiToolResult {
        guard Set(call.arguments.keys).isSubset(of: ["days"]) else { return error(call, code: "invalid_arguments") }
        guard allows([.recentActivity], policy: policy) else { return error(call, code: "grant_required", terminate: true) }
        let days = min(max(call.arguments["days"].flatMap(Self.integer) ?? 7, 1), 7)
        let cutoff = snapshot.generatedAt.addingTimeInterval(-Double(days) * 86_400)
        let items = snapshot.recentWorkouts.filter { $0.startedAt >= cutoff }.suffix(20).map { workout in
            MiniPiJSONValue.object([
                "activity": .string(workout.activity.rawValue),
                "daysAgo": .number(Double(max(0, Calendar.current.dateComponents([.day], from: workout.startedAt, to: snapshot.generatedAt).day ?? 0))),
                "activeMinutes": .number((workout.activeDuration / 60).rounded()),
            ])
        }
        return success(call, content: .object(["days": .number(Double(days)), "workouts": .array(items)]), fields: [.recentActivity], snapshot: snapshot)
    }

    private func readRecentMood(
        _ call: MiniPiToolCall,
        snapshot: MiniPiHealthSnapshot,
        policy: MiniPiRunPolicy
    ) -> MiniPiToolResult {
        guard Set(call.arguments.keys).isSubset(of: ["days"]) else { return error(call, code: "invalid_arguments") }
        guard allows([.recentMood], policy: policy) else { return error(call, code: "grant_required", terminate: true) }
        let days = min(max(call.arguments["days"].flatMap(Self.integer) ?? 7, 1), 7)
        let cutoff = snapshot.generatedAt.addingTimeInterval(-Double(days) * 86_400)
        let values = snapshot.recentMoods.filter { $0.recordedAt >= cutoff }.suffix(20).map {
            MiniPiJSONValue.object([
                "valence": .number(Double($0.valence.rawValue)),
                "daysAgo": .number(Double(max(0, Calendar.current.dateComponents([.day], from: $0.recordedAt, to: snapshot.generatedAt).day ?? 0))),
            ])
        }
        return success(call, content: .object(["days": .number(Double(days)), "moods": .array(values)]), fields: [.recentMood], snapshot: snapshot)
    }

    private func readWeather(
        _ call: MiniPiToolCall,
        snapshot: MiniPiHealthSnapshot,
        policy: MiniPiRunPolicy
    ) -> MiniPiToolResult {
        guard call.arguments.isEmpty else { return error(call, code: "invalid_arguments") }
        guard allows([.weatherConstraint], policy: policy) else { return error(call, code: "grant_required", terminate: true) }
        guard let weather = snapshot.input.weather else { return error(call, code: "data_unavailable") }
        return success(call, content: .object([
            "summary": .string(weather.summary),
            "discouragesOutdoor": .bool(weather.discouragesOutdoor),
            "isHot": .bool(weather.isHot), "isCold": .bool(weather.isCold),
        ]), fields: [.weatherConstraint], snapshot: snapshot)
    }

    private static let summaryFields: Set<MiniPiHealthField> = [
        .recoveryScore, .sleepMinutes, .hrvMilliseconds,
        .restingHeartRate, .steps, .respiratoryRate,
    ]

    private func requestedFields(_ value: MiniPiJSONValue?) -> Set<MiniPiHealthField>? {
        guard case let .array(values)? = value, !values.isEmpty else { return nil }
        let fields = values.compactMap { value -> MiniPiHealthField? in
            guard case let .string(raw) = value else { return nil }
            return MiniPiHealthField(rawValue: raw)
        }
        return fields.count == values.count ? Set(fields) : nil
    }

    private func allows(_ fields: Set<MiniPiHealthField>, policy: MiniPiRunPolicy) -> Bool {
        switch policy.destination {
        case .onDevice: true
        case .cloud: fields.isSubset(of: policy.grantedFields)
        }
    }

    private func currentValue(_ field: MiniPiHealthField, input: AgentInsightInput) -> MiniPiJSONValue? {
        switch field {
        case .recoveryScore: input.today.recoveryScore.map { .number(Double($0)) }
        case .sleepMinutes: input.today.sleepMinutes.map { .number(Double($0)) }
        case .hrvMilliseconds: input.today.hrvMilliseconds.map { .number(Double($0)) }
        case .restingHeartRate: input.today.restingHeartRate.map { .number(Double($0)) }
        case .steps: input.today.steps.map { .number(Double($0)) }
        case .respiratoryRate: input.today.respiratoryRate.map(MiniPiJSONValue.number)
        default: nil
        }
    }

    private func currentNumber(_ field: MiniPiHealthField, input: AgentInsightInput) -> Double? {
        guard case let .number(value)? = currentValue(field, input: input) else { return nil }
        return value
    }

    private func baselineNumber(_ field: MiniPiHealthField, input: AgentInsightInput) -> Double? {
        guard let baseline = input.baseline else { return nil }
        return switch field {
        case .sleepMinutes: baseline.sleepMinutes.map(Double.init)
        case .hrvMilliseconds: baseline.hrvMilliseconds.map(Double.init)
        case .restingHeartRate: baseline.restingHeartRate.map(Double.init)
        case .steps: baseline.steps.map(Double.init)
        case .respiratoryRate: baseline.respiratoryRate
        default: nil
        }
    }

    private static func integer(_ value: MiniPiJSONValue) -> Int? {
        guard case let .number(number) = value, number.isFinite else { return nil }
        return Int(number.rounded(.towardZero))
    }

    private func success(
        _ call: MiniPiToolCall,
        content: MiniPiJSONValue,
        fields: Set<MiniPiHealthField>,
        snapshot: MiniPiHealthSnapshot
    ) -> MiniPiToolResult {
        MiniPiToolResult(
            callID: call.id, toolName: call.name, content: content,
            evidenceRefs: fields.sorted { $0.rawValue < $1.rawValue }.flatMap { snapshot.evidenceRefsByField[$0] ?? [] }
        )
    }

    private func error(_ call: MiniPiToolCall, code: String, terminate: Bool = false) -> MiniPiToolResult {
        MiniPiToolResult(
            callID: call.id, toolName: call.name,
            content: .object(["code": .string(code)]),
            isError: true, terminate: terminate
        )
    }
}
