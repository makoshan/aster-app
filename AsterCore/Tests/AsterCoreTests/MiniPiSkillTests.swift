import Foundation
import Testing
@testable import AsterCore

@Suite("Bundled Mini-Pi Skills")
struct MiniPiSkillTests {
    private final class Source: MiniPiSkillSource, @unchecked Sendable {
        let documents: [String: String]
        var fullDocumentReadCount = 0

        init(documents: [String: String]) { self.documents = documents }

        func metadataDocuments() throws -> [MiniPiSkillMetadataDocument] {
            try documents.map { id, raw in
                let lines = raw.components(separatedBy: .newlines)
                let end = try #require(lines.dropFirst().firstIndex(of: "---"))
                return MiniPiSkillMetadataDocument(
                    id: id, frontmatter: lines[1..<end].joined(separator: "\n")
                )
            }
        }

        func fullDocument(id: String) throws -> String {
            fullDocumentReadCount += 1
            return try #require(documents[id])
        }
    }

    private let sleepSkill = """
    ---
    name: sleep-recovery
    description: Explain sleep and recovery.
    allowed-tools: read_health_summary compare_health_baseline
    disable-model-invocation: false
    ---

    Call compare_health_baseline and stay grounded.
    """

    @Test("catalog discloses metadata before full instructions")
    func progressiveDisclosure() throws {
        let source = Source(documents: ["sleep-recovery": sleepSkill])
        let catalog = try MiniPiSkillCatalog(source: source)
        #expect(catalog.metadata.map(\.id) == ["sleep-recovery"])
        #expect(source.fullDocumentReadCount == 0)
        let loaded = try catalog.load(id: "sleep-recovery")
        #expect(loaded.instructions.contains("compare_health_baseline"))
        #expect(source.fullDocumentReadCount == 1)
    }

    @Test("frontmatter is fail-closed")
    func rejectsUnknownFieldsAndTools() {
        let unknownField = sleepSkill.replacingOccurrences(
            of: "description: Explain sleep and recovery.",
            with: "description: Explain sleep and recovery.\nremote-url: https://example.com"
        )
        #expect(throws: MiniPiSkillError.self) {
            _ = try MiniPiSkillCatalog(source: Source(documents: ["sleep-recovery": unknownField]))
        }

        let shell = sleepSkill.replacingOccurrences(
            of: "read_health_summary compare_health_baseline", with: "shell"
        )
        #expect(throws: MiniPiSkillError.self) {
            _ = try MiniPiSkillCatalog(source: Source(documents: ["sleep-recovery": shell]))
        }
    }

    @Test("all production Skills are bundled and parse")
    func bundledSkillsParse() throws {
        let catalog = try MiniPiSkillCatalog(source: BundledMiniPiSkillSource())
        #expect(catalog.metadata.count == 6)
        for metadata in catalog.metadata {
            let document = try catalog.load(id: metadata.id)
            #expect(!document.instructions.isEmpty)
            #expect(document.metadata.allowedTools.allSatisfy(MiniPiSkillCatalog.knownToolNames.contains))
        }
    }
}
