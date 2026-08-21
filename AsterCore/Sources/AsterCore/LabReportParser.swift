import Foundation

public struct LabSourceLine: Equatable, Sendable {
    public let pageNumber: Int
    public let text: String
    public let confidence: Float

    public init(pageNumber: Int, text: String, confidence: Float) {
        self.pageNumber = pageNumber
        self.text = text
        self.confidence = confidence
    }
}

public struct LabParseResult: Equatable, Sendable {
    public let results: [LabResult]
    public let unrecognized: [LabSourceLine]
}

/// 只认「名称 + 缩写 + 数值 + 标志位 + 单位 + 参考区间」这一种完整行。
/// 少一样就整行退回未识别：漏掉的行用户能手工补，猜出来的行会变成
/// 一条查不出出处的假健康事实。
public enum LabReportParser {
    private static let pattern = try! NSRegularExpression(
        pattern: #"^\s*(.+?)\s+([A-Za-z][A-Za-z0-9%\-]*)\s+([<>]?\d+(?:\.\d+)?)\s+(↑|↓|H|L|-)\s+([^\s]+)\s+(.+?)\s*$"#
    )

    public static func parse(_ lines: [LabSourceLine]) -> LabParseResult {
        var results: [LabResult] = []
        var unrecognized: [LabSourceLine] = []
        for line in lines {
            let range = NSRange(line.text.startIndex..., in: line.text)
            guard
                let match = pattern.firstMatch(in: line.text, range: range),
                let name = capture(1, match, line.text),
                let abbreviation = capture(2, match, line.text),
                let rawValue = capture(3, match, line.text),
                let flag = capture(4, match, line.text),
                let unit = capture(5, match, line.text),
                let referenceRange = capture(6, match, line.text)
            else {
                unrecognized.append(line)
                continue
            }
            let numeric = Double(rawValue.trimmingCharacters(in: CharacterSet(charactersIn: "<>")))
            results.append(
                LabResult(
                    id: UUID(),
                    rawName: "\(name) \(abbreviation)",
                    standardCode: nil,
                    value: rawValue,
                    numericValue: numeric,
                    unit: unit,
                    referenceRange: referenceRange,
                    sourceFlag: flag == "-" ? nil : flag,
                    method: nil,
                    sourcePage: line.pageNumber,
                    rawLine: line.text,
                    wasConfirmedByUser: false
                )
            )
        }
        return LabParseResult(results: results, unrecognized: unrecognized)
    }

    private static func capture(
        _ index: Int,
        _ match: NSTextCheckingResult,
        _ text: String
    ) -> String? {
        guard let range = Range(match.range(at: index), in: text) else { return nil }
        return String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
