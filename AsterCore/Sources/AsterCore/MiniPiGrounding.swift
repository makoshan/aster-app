import Foundation

public enum MiniPiGroundingError: Error, Equatable, Sendable {
    case malformedJSON
    case unknownField(String)
    case unloadedSkill
    case unrelatedSkill
    case unsupportedEvidence
    case unsupportedAction
    case unsafeLanguage
    case unsupportedNumber
    case textTooLong
}

public enum MiniPiGrounding {
    private static let exactKeys: Set<String> = [
        "skillID", "title", "body", "evidenceRefs", "actionID", "status",
    ]

    public static func parseAndValidate(
        modelText: String,
        request: MiniPiRunRequest,
        loadedSkill: MiniPiSkillDocument?,
        toolEvidenceRefs: Set<String>
    ) throws -> MiniPiFinalResponse {
        guard let data = modelText.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MiniPiGroundingError.malformedJSON
        }
        if let unknown = Set(object.keys).subtracting(exactKeys).sorted().first {
            throw MiniPiGroundingError.unknownField(unknown)
        }
        guard Set(object.keys) == exactKeys else { throw MiniPiGroundingError.malformedJSON }
        let decoder = JSONDecoder()
        guard let response = try? decoder.decode(MiniPiFinalResponse.self, from: data) else {
            throw MiniPiGroundingError.malformedJSON
        }
        guard loadedSkill?.metadata.id == response.skillID else {
            throw MiniPiGroundingError.unloadedSkill
        }
        guard let candidate = request.localCandidates.first(where: {
            compatibleSkillID($0.skillID) == response.skillID
        }) else { throw MiniPiGroundingError.unrelatedSkill }

        let permittedEvidence = toolEvidenceRefs.intersection(candidate.evidenceRefs)
        guard Set(response.evidenceRefs).isSubset(of: permittedEvidence),
              response.status == .insufficientSignal || !response.evidenceRefs.isEmpty else {
            throw MiniPiGroundingError.unsupportedEvidence
        }
        let approvedAction = candidate.actionToolCall?.toolID.rawValue
        guard response.actionID == nil || response.actionID == approvedAction else {
            throw MiniPiGroundingError.unsupportedAction
        }
        guard response.title.count <= 80, response.body.count <= 400 else {
            throw MiniPiGroundingError.textTooLong
        }
        let prose = "\(response.title) \(response.body)".lowercased()
        let unsafeTerms = [
            "诊断", "药物", "用药", "治疗", "处方", "diagnos", "medication", "prescription",
            "sleepminutes", "hrvmilliseconds", "restingheartrate", "recoveryscore",
            "permission_required", "healthkit", "evidence packet", "证据包",
        ]
        guard unsafeTerms.allSatisfy({ !prose.contains($0) }) else {
            throw MiniPiGroundingError.unsafeLanguage
        }

        let allowedNumbers = Set(candidate.facts.values.flatMap(numberTokens))
        guard Set(numberTokens(prose)).isSubset(of: allowedNumbers) else {
            throw MiniPiGroundingError.unsupportedNumber
        }
        return response
    }

    public static func compatibleSkillID(_ storedID: String?) -> String? {
        switch storedID {
        case "mini-pi.reminder-fatigue.v1": "reminder-fatigue"
        case "mini-pi.mood-streak.v1": "mood-streak"
        case "mini-pi.activity-gap.v1": "activity-gap"
        default: storedID
        }
    }

    private static func numberTokens(_ text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "-?[0-9]+(?:\\.[0-9]+)?") else {
            return []
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }
}
