import Foundation

public struct MiniPiSkillMetadataDocument: Equatable, Sendable {
    public let id: String
    public let frontmatter: String

    public init(id: String, frontmatter: String) {
        self.id = id
        self.frontmatter = frontmatter
    }
}

public protocol MiniPiSkillSource: Sendable {
    func metadataDocuments() throws -> [MiniPiSkillMetadataDocument]
    func fullDocument(id: String) throws -> String
}

public struct MiniPiSkillMetadata: Codable, Equatable, Sendable {
    public let id: String
    public let description: String
    public let allowedTools: Set<String>
    public let disableModelInvocation: Bool

    public init(
        id: String,
        description: String,
        allowedTools: Set<String>,
        disableModelInvocation: Bool
    ) {
        self.id = id
        self.description = description
        self.allowedTools = allowedTools
        self.disableModelInvocation = disableModelInvocation
    }
}

public struct MiniPiSkillDocument: Equatable, Sendable {
    public let metadata: MiniPiSkillMetadata
    public let instructions: String

    public init(metadata: MiniPiSkillMetadata, instructions: String) {
        self.metadata = metadata
        self.instructions = instructions
    }
}

public enum MiniPiSkillError: Error, Equatable, Sendable {
    case malformedDocument
    case unknownFrontmatterKey(String)
    case missingField(String)
    case invalidID(String)
    case duplicateID(String)
    case undeclaredTool(String)
    case documentTooLarge(String)
    case metadataMismatch(String)
    case unavailable(String)
}

public struct MiniPiSkillCatalog: Sendable {
    public static let maximumDocumentBytes = 24 * 1024
    public static let knownToolNames: Set<String> = [
        "load_skill", "read_health_summary", "compare_health_baseline",
        "read_recent_activity", "read_recent_mood", "read_weather_constraint",
    ]

    private let source: any MiniPiSkillSource
    public let metadata: [MiniPiSkillMetadata]

    public init(source: any MiniPiSkillSource) throws {
        self.source = source
        var seen: Set<String> = []
        var parsed: [MiniPiSkillMetadata] = []
        for document in try source.metadataDocuments() {
            let value = try Self.parseFrontmatter(document.frontmatter)
            guard value.id == document.id else {
                throw MiniPiSkillError.metadataMismatch(document.id)
            }
            guard seen.insert(value.id).inserted else {
                throw MiniPiSkillError.duplicateID(value.id)
            }
            try Self.validate(value)
            parsed.append(value)
        }
        metadata = parsed.sorted { $0.id < $1.id }
    }

    public func load(id: String) throws -> MiniPiSkillDocument {
        guard let expected = metadata.first(where: { $0.id == id }) else {
            throw MiniPiSkillError.unavailable(id)
        }
        let raw = try source.fullDocument(id: id)
        guard raw.utf8.count <= Self.maximumDocumentBytes else {
            throw MiniPiSkillError.documentTooLarge(id)
        }
        let parts = try Self.split(raw)
        let actual = try Self.parseFrontmatter(parts.frontmatter)
        guard actual == expected else { throw MiniPiSkillError.metadataMismatch(id) }
        guard !parts.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MiniPiSkillError.malformedDocument
        }
        return MiniPiSkillDocument(metadata: actual, instructions: parts.instructions)
    }

    private static func validate(_ metadata: MiniPiSkillMetadata) throws {
        let pattern = try? NSRegularExpression(pattern: "^[a-z0-9]+(?:-[a-z0-9]+)*$")
        let range = NSRange(metadata.id.startIndex..., in: metadata.id)
        guard pattern?.firstMatch(in: metadata.id, range: range) != nil else {
            throw MiniPiSkillError.invalidID(metadata.id)
        }
        guard !metadata.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MiniPiSkillError.missingField("description")
        }
        for tool in metadata.allowedTools where !knownToolNames.contains(tool) {
            throw MiniPiSkillError.undeclaredTool(tool)
        }
    }

    private static func split(_ raw: String) throws -> (frontmatter: String, instructions: String) {
        let lines = raw.components(separatedBy: .newlines)
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else {
            throw MiniPiSkillError.malformedDocument
        }
        return (
            lines[1..<end].joined(separator: "\n"),
            lines[(end + 1)...].joined(separator: "\n")
        )
    }

    private static func parseFrontmatter(_ input: String) throws -> MiniPiSkillMetadata {
        var values: [String: String] = [:]
        let allowed = Set(["name", "description", "allowed-tools", "disable-model-invocation"])
        for line in input.components(separatedBy: .newlines) where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { throw MiniPiSkillError.malformedDocument }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            guard allowed.contains(key) else { throw MiniPiSkillError.unknownFrontmatterKey(key) }
            guard values[key] == nil else { throw MiniPiSkillError.malformedDocument }
            values[key] = value
        }
        guard let id = values["name"] else { throw MiniPiSkillError.missingField("name") }
        guard let description = values["description"] else { throw MiniPiSkillError.missingField("description") }
        guard let tools = values["allowed-tools"] else { throw MiniPiSkillError.missingField("allowed-tools") }
        guard let disabled = values["disable-model-invocation"], let disabledValue = Bool(disabled) else {
            throw MiniPiSkillError.missingField("disable-model-invocation")
        }
        return MiniPiSkillMetadata(
            id: id,
            description: description,
            allowedTools: Set(tools.split(separator: " ").map(String.init)),
            disableModelInvocation: disabledValue
        )
    }
}

public struct BundledMiniPiSkillSource: MiniPiSkillSource {
    public static let skillIDs = [
        "activity-gap", "mood-streak", "recovery-training",
        "reminder-fatigue", "sleep-recovery", "stress-signal",
    ]

    public init() {}

    public func metadataDocuments() throws -> [MiniPiSkillMetadataDocument] {
        try Self.skillIDs.map { id in
            let raw = try fullDocument(id: id)
            let lines = raw.components(separatedBy: .newlines)
            guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else {
                throw MiniPiSkillError.malformedDocument
            }
            return MiniPiSkillMetadataDocument(
                id: id,
                frontmatter: lines[1..<end].joined(separator: "\n")
            )
        }
    }

    public func fullDocument(id: String) throws -> String {
        guard Self.skillIDs.contains(id) else { throw MiniPiSkillError.unavailable(id) }
        #if SWIFT_PACKAGE
        let resourceBundle = Bundle.module
        #else
        let resourceBundle = Bundle.main
        #endif
        guard let url = resourceBundle.url(
            forResource: "SKILL", withExtension: "md", subdirectory: "Skills/\(id)"
        ) else { throw MiniPiSkillError.unavailable(id) }
        return try String(contentsOf: url, encoding: .utf8)
    }
}
