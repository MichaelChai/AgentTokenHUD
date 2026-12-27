import Foundation

/// API-equivalent USD pricing per 1 million tokens for rough cost comparison across models.
public struct ModelRate: Codable, Sendable, Equatable {
    public let uncachedInputPer1M: Double
    public let cacheReadPer1M: Double
    public let cacheWritePer1M: Double
    public let outputPer1M: Double

    public init(
        uncachedInputPer1M: Double,
        cacheReadPer1M: Double,
        cacheWritePer1M: Double,
        outputPer1M: Double
    ) {
        self.uncachedInputPer1M = uncachedInputPer1M
        self.cacheReadPer1M = cacheReadPer1M
        self.cacheWritePer1M = cacheWritePer1M
        self.outputPer1M = outputPer1M
    }
}

/// Thin compatibility facade backed by the 4-layer dynamic `ModelCatalogService`.
public enum PricingTable {
    public static func rate(for modelName: String, agent: AgentID) -> ModelRate {
        ModelCatalogService.shared.rate(for: modelName, agentId: agent.rawValue)
    }

    public static func rate(for modelName: String, agentId: String) -> ModelRate {
        ModelCatalogService.shared.rate(for: modelName, agentId: agentId)
    }

    public static func estimateCostUSD(tokens: TokenBreakdown, modelName: String, agent: AgentID) -> Double {
        ModelCatalogService.shared.estimateCostUSD(tokens: tokens, modelName: modelName, agentId: agent.rawValue)
    }

    public static func estimateCostUSD(tokens: TokenBreakdown, modelName: String, agentId: String) -> Double {
        ModelCatalogService.shared.estimateCostUSD(tokens: tokens, modelName: modelName, agentId: agentId)
    }

    public static func formatModelDisplayName(_ raw: String, agent: AgentID? = nil) -> String {
        ModelCatalogService.shared.displayName(for: raw, agentId: agent?.rawValue)
    }

    public static func formatModelDisplayName(_ raw: String, agentId: String) -> String {
        ModelCatalogService.shared.displayName(for: raw, agentId: agentId)
    }

    public static func defaultContextLimit(for modelName: String, agent: AgentID) -> Int {
        ModelCatalogService.shared.contextLimit(for: modelName, agentId: agent.rawValue)
    }

    public static func defaultContextLimit(for modelName: String, agentId: String) -> Int {
        ModelCatalogService.shared.contextLimit(for: modelName, agentId: agentId)
    }
}
