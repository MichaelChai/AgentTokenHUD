import Foundation

/// API-equivalent USD pricing per 1 million tokens for rough cost comparison across models.
public struct ModelRate: Sendable, Equatable {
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

public enum PricingTable {
    public static func rate(for modelName: String, agent: AgentKind) -> ModelRate {
        let m = modelName.lowercased()

        // Google Gemini / Antigravity
        if m.contains("neon") || m.contains("gemini-2.5-pro") || m.contains("gemini-3") || m.contains("pro") {
            return ModelRate(uncachedInputPer1M: 1.25, cacheReadPer1M: 0.31, cacheWritePer1M: 1.25, outputPer1M: 10.0)
        }
        if m.contains("carbon") {
            return ModelRate(uncachedInputPer1M: 1.00, cacheReadPer1M: 0.25, cacheWritePer1M: 1.00, outputPer1M: 8.0)
        }
        if m.contains("hydrogen") || m.contains("flash") {
            return ModelRate(uncachedInputPer1M: 0.30, cacheReadPer1M: 0.075, cacheWritePer1M: 0.30, outputPer1M: 2.50)
        }

        // Anthropic Claude (partner models inside Antigravity / Grok Build)
        if m.contains("opus") {
            return ModelRate(uncachedInputPer1M: 15.0, cacheReadPer1M: 1.50, cacheWritePer1M: 18.75, outputPer1M: 75.0)
        }
        if m.contains("sonnet") || m.contains("claude") {
            return ModelRate(uncachedInputPer1M: 3.0, cacheReadPer1M: 0.30, cacheWritePer1M: 3.75, outputPer1M: 15.0)
        }
        if m.contains("haiku") {
            return ModelRate(uncachedInputPer1M: 0.80, cacheReadPer1M: 0.08, cacheWritePer1M: 1.00, outputPer1M: 4.0)
        }

        // OpenAI GPT / Codex / o-series
        if m.contains("mini") || m.contains("nano") {
            return ModelRate(uncachedInputPer1M: 0.25, cacheReadPer1M: 0.025, cacheWritePer1M: 0.25, outputPer1M: 2.0)
        }
        if m.contains("gpt") || m.contains("codex") || m.contains("o1") || m.contains("o3") || m.contains("o4") {
            return ModelRate(uncachedInputPer1M: 2.0, cacheReadPer1M: 0.50, cacheWritePer1M: 2.0, outputPer1M: 10.0)
        }

        // xAI Grok / Composer
        if m.contains("grok") || m.contains("composer") {
            return ModelRate(uncachedInputPer1M: 3.0, cacheReadPer1M: 0.75, cacheWritePer1M: 3.0, outputPer1M: 15.0)
        }

        switch agent {
        case .antigravity:
            return ModelRate(uncachedInputPer1M: 1.25, cacheReadPer1M: 0.31, cacheWritePer1M: 1.25, outputPer1M: 10.0)
        case .codex:
            return ModelRate(uncachedInputPer1M: 2.0, cacheReadPer1M: 0.50, cacheWritePer1M: 2.0, outputPer1M: 10.0)
        case .grokBuild:
            return ModelRate(uncachedInputPer1M: 3.0, cacheReadPer1M: 0.75, cacheWritePer1M: 3.0, outputPer1M: 15.0)
        }
    }

    public static func estimateCostUSD(tokens: TokenBreakdown, modelName: String, agent: AgentKind) -> Double {
        let r = rate(for: modelName, agent: agent)
        let perM = 1_000_000.0
        return (Double(tokens.uncachedInput) * r.uncachedInputPer1M
            + Double(tokens.cacheRead) * r.cacheReadPer1M
            + Double(tokens.cacheWrite) * r.cacheWritePer1M
            + Double(tokens.output) * r.outputPer1M) / perM
    }

    public static func formatModelDisplayName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Unknown" }
        let lower = trimmed.lowercased()
        switch lower {
        case "gemini-4-neon-high": return "Gemini 4 Neon (High)"
        case "gemini-4-neon-xhigh": return "Gemini 4 Neon (Extra)"
        case "gemini-4-neon-medium": return "Gemini 4 Neon (Medium)"
        case "gemini-4-neon-low": return "Gemini 4 Neon (Low)"
        case "gemini-4-carbon-high": return "Gemini 4 Carbon (High)"
        case "gemini-4-carbon-medium": return "Gemini 4 Carbon (Medium)"
        case "gemini-4-carbon-low": return "Gemini 4 Carbon (Low)"
        case "gemini-4-hydrogen-high": return "Gemini 4 Hydrogen (High)"
        case "gemini-4-hydrogen-medium": return "Gemini 4 Hydrogen (Medium)"
        case "gemini-4-hydrogen-low": return "Gemini 4 Hydrogen (Low)"
        default: return trimmed
        }
    }

    public static func defaultContextLimit(for modelName: String, agent: AgentKind) -> Int {
        let m = modelName.lowercased()
        if m.contains("claude") || m.contains("sonnet") || m.contains("opus") || m.contains("haiku") {
            return 200_000
        }
        if m.contains("grok") {
            return 256_000
        }
        if m.contains("gpt") || m.contains("codex") {
            return 258_400
        }
        // In Google Antigravity, Gemini 4 models (Neon / Carbon / Hydrogen) are capped at 512K context.
        if agent == .antigravity || m.contains("neon") || m.contains("carbon") || m.contains("hydrogen") {
            return 512_000
        }
        if m.contains("gemini") {
            return 1_000_000
        }
        switch agent {
        case .antigravity: return 512_000
        case .codex: return 258_400
        case .grokBuild: return 200_000
        }
    }
}
