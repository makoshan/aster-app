import Foundation

/// Thin app boundary: Core owns policy and grounding; App owns credentials and
/// the provider configuration. No second orchestration framework is needed.
struct MiniPiCoordinator {
    func run(
        request: MiniPiRunRequest,
        configuration: AIProviderConfiguration,
        apiKey: String
    ) async -> MiniPiRunResult {
        let model = MiniPiProviderAdapter(configuration: configuration, apiKey: apiKey)
        let skills = try? MiniPiSkillCatalog(source: BundledMiniPiSkillSource())
        return await MiniPiAgentLoop.run(
            request,
            model: model,
            tools: MiniPiHealthToolRegistry(skills: skills)
        )
    }
}
