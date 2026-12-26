import Foundation

// MARK: - Agent Identification

public enum AgentKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case antigravity
    case codex
    case grokBuild

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .codex: return "Codex"
        case .grokBuild: return "Grok Build"
        }
    }

    public var shortName: String {
        switch self {
        case .antigravity: return "AGY"
        case .codex: return "CDX"
        case .grokBuild: return "GRK"
        }
    }

    public var subtitle: String {
        switch self {
        case .antigravity: return "Google Antigravity"
        case .codex: return "OpenAI Codex"
        case .grokBuild: return "原 Cursor"
        }
    }

    public var symbolName: String {
        switch self {
        case .antigravity: return "sparkles"
        case .codex: return "terminal.fill"
        case .grokBuild: return "hammer.fill"
        }
    }

    public var dashboardURL: URL? {
        switch self {
        case .antigravity: return URL(string: "https://antigravity.google/docs/plans")
        case .codex: return URL(string: "https://chatgpt.com/codex/settings/usage")
        case .grokBuild: return URL(string: "https://grok.com/dashboard/usage")
        }
    }

    public var legacyDashboardURL: URL? {
        switch self {
        case .grokBuild: return URL(string: "https://cursor.com/dashboard?tab=usage")
        default: return nil
        }
    }
}

// MARK: - Token Breakdown

public struct TokenBreakdown: Codable, Sendable, Equatable, Hashable {
    /// Non-cached input tokens (fresh prompt tokens).
    public var uncachedInput: Int
    /// Cached prompt input tokens read from prefix cache.
    public var cacheRead: Int
    /// Tokens written into prompt cache (where separately tracked).
    public var cacheWrite: Int
    /// Total output tokens (includes reasoning/thinking tokens for both Gemini/Antigravity & OpenAI/Codex).
    public var output: Int
    /// Reasoning/thinking tokens when separately broken out by the agent (nil when merged into `output` without breakdown).
    public var reasoning: Int?

    public init(
        uncachedInput: Int = 0,
        cacheRead: Int = 0,
        cacheWrite: Int = 0,
        output: Int = 0,
        reasoning: Int? = nil
    ) {
        self.uncachedInput = max(0, uncachedInput)
        self.cacheRead = max(0, cacheRead)
        self.cacheWrite = max(0, cacheWrite)
        self.output = max(0, output)
        self.reasoning = reasoning.map { max(0, $0) }
    }

    public static let zero = TokenBreakdown()

    public var totalInput: Int {
        uncachedInput + cacheRead + cacheWrite
    }

    public var totalTokens: Int {
        totalInput + output
    }

    /// Fraction of prompt input served from cache (0.0 ... 1.0).
    public var cacheHitRate: Double {
        let denom = uncachedInput + cacheRead
        guard denom > 0 else { return 0 }
        return Double(cacheRead) / Double(denom)
    }

    /// Fraction of output that was explicit reasoning tokens, if separately available.
    public var reasoningShareOfOutput: Double? {
        guard let reasoning, output > 0 else { return nil }
        return min(1.0, Double(reasoning) / Double(output))
    }

    public static func + (lhs: TokenBreakdown, rhs: TokenBreakdown) -> TokenBreakdown {
        let combinedReasoning: Int?
        switch (lhs.reasoning, rhs.reasoning) {
        case let (a?, b?): combinedReasoning = a + b
        case let (a?, nil): combinedReasoning = a
        case let (nil, b?): combinedReasoning = b
        case (nil, nil): combinedReasoning = nil
        }
        return TokenBreakdown(
            uncachedInput: lhs.uncachedInput + rhs.uncachedInput,
            cacheRead: lhs.cacheRead + rhs.cacheRead,
            cacheWrite: lhs.cacheWrite + rhs.cacheWrite,
            output: lhs.output + rhs.output,
            reasoning: combinedReasoning
        )
    }
}

// MARK: - Turn Event (Normalized Granular Record)

public enum SpeedConfidence: String, Codable, Sendable, Equatable {
    case exact
    case liveEstimated
    case timestampDerived
    case unavailable

    public var badgeLabel: String {
        switch self {
        case .exact: return "实测"
        case .liveEstimated: return "实时"
        case .timestampDerived: return "估算"
        case .unavailable: return "—"
        }
    }
}

public struct TurnUsageEvent: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var agent: AgentKind
    public var sessionId: String
    public var timestamp: Date
    public var modelName: String
    public var tokens: TokenBreakdown
    public var durationSeconds: Double?
    public var speedConfidence: SpeedConfidence
    public var isCheckpoint: Bool

    public init(
        id: String,
        agent: AgentKind,
        sessionId: String,
        timestamp: Date,
        modelName: String,
        tokens: TokenBreakdown,
        durationSeconds: Double? = nil,
        speedConfidence: SpeedConfidence = .unavailable,
        isCheckpoint: Bool = false
    ) {
        self.id = id
        self.agent = agent
        self.sessionId = sessionId
        self.timestamp = timestamp
        self.modelName = modelName
        self.tokens = tokens
        self.durationSeconds = durationSeconds
        self.speedConfidence = speedConfidence
        self.isCheckpoint = isCheckpoint
    }

    /// Effective output tokens per second for this turn (includes thinking tokens).
    public var tokensPerSecond: Double? {
        guard let durationSeconds, durationSeconds >= 0.25, tokens.output > 0 else {
            return nil
        }
        let tps = Double(tokens.output) / durationSeconds
        // Guard against clock skew / batched log flush artifacts
        guard tps >= 0.5, tps <= 2000 else { return nil }
        return tps
    }
}

// MARK: - Conversation Session

public struct ConversationSession: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var agent: AgentKind
    public var title: String
    public var modelName: String
    public var startedAt: Date
    public var lastActivityAt: Date
    public var tokens: TokenBreakdown
    public var estimatedCostUSD: Double
    public var latestTokensPerSec: Double?
    public var averageTokensPerSec: Double?
    public var speedConfidence: SpeedConfidence
    public var turnCount: Int
    public var contextUsedTokens: Int?
    public var contextWindowLimit: Int?
    public var isActive: Bool
    public var isSubagent: Bool

    public init(
        id: String,
        agent: AgentKind,
        title: String,
        modelName: String,
        startedAt: Date,
        lastActivityAt: Date,
        tokens: TokenBreakdown,
        estimatedCostUSD: Double = 0,
        latestTokensPerSec: Double? = nil,
        averageTokensPerSec: Double? = nil,
        speedConfidence: SpeedConfidence = .unavailable,
        turnCount: Int = 0,
        contextUsedTokens: Int? = nil,
        contextWindowLimit: Int? = nil,
        isActive: Bool = false,
        isSubagent: Bool = false
    ) {
        self.id = id
        self.agent = agent
        self.title = title
        self.modelName = modelName
        self.startedAt = startedAt
        self.lastActivityAt = lastActivityAt
        self.tokens = tokens
        self.estimatedCostUSD = estimatedCostUSD
        self.latestTokensPerSec = latestTokensPerSec
        self.averageTokensPerSec = averageTokensPerSec
        self.speedConfidence = speedConfidence
        self.turnCount = turnCount
        self.contextUsedTokens = contextUsedTokens
        self.contextWindowLimit = contextWindowLimit
        self.isActive = isActive
        self.isSubagent = isSubagent
    }

    public var contextFillFraction: Double? {
        guard let used = contextUsedTokens, let limit = contextWindowLimit, limit > 0 else {
            return nil
        }
        return min(1.0, Double(used) / Double(limit))
    }

    public var displayTokensPerSec: Double? {
        latestTokensPerSec ?? averageTokensPerSec
    }
}

// MARK: - Quota Windows & Depletion Pacing

public enum QuotaWindowType: String, Codable, Sendable, Equatable, CaseIterable {
    case fiveHour
    case weekly
    case monthly

    public var label: String {
        switch self {
        case .fiveHour: return "5小时额度"
        case .weekly: return "周额度"
        case .monthly: return "月额度"
        }
    }

    public var shortLabel: String {
        switch self {
        case .fiveHour: return "5h"
        case .weekly: return "周"
        case .monthly: return "月"
        }
    }
}

public enum QuotaSource: String, Codable, Sendable, Equatable {
    case officialCLI
    case officialAPI
    case localLogRateLimit
    case localBudget
    case localRollupOnly

    public var badgeText: String {
        switch self {
        case .officialCLI: return "官方CLI"
        case .officialAPI: return "官方API"
        case .localLogRateLimit: return "服务端回传"
        case .localBudget: return "本地预算"
        case .localRollupOnly: return "本地统计"
        }
    }
}

public struct QuotaWindow: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(windowType.rawValue)-\(labelSuffix ?? "")" }
    public var windowType: QuotaWindowType
    public var labelSuffix: String?
    /// 0.0 ... 100.0
    public var usedPercent: Double?
    public var resetsAt: Date?
    public var localTokensInWindow: Int
    public var localBudgetTokens: Int?
    public var localCostUSD: Double
    public var source: QuotaSource
    /// Projected exhaustion time if current burn rate continues.
    public var projectedExhaustionAt: Date?
    /// Timestamp when this quota reading was last sampled (useful for local log snapshots).
    public var sampledAt: Date?
    public var note: String?

    public init(
        windowType: QuotaWindowType,
        labelSuffix: String? = nil,
        usedPercent: Double? = nil,
        resetsAt: Date? = nil,
        localTokensInWindow: Int = 0,
        localBudgetTokens: Int? = nil,
        localCostUSD: Double = 0,
        source: QuotaSource,
        projectedExhaustionAt: Date? = nil,
        sampledAt: Date? = nil,
        note: String? = nil
    ) {
        self.windowType = windowType
        self.labelSuffix = labelSuffix
        self.usedPercent = usedPercent.map { min(100.0, max(0.0, $0)) }
        self.resetsAt = resetsAt
        self.localTokensInWindow = localTokensInWindow
        self.localBudgetTokens = localBudgetTokens
        self.localCostUSD = localCostUSD
        self.source = source
        self.projectedExhaustionAt = projectedExhaustionAt
        self.sampledAt = sampledAt
        self.note = note
    }

    public var remainingPercent: Double? {
        guard let usedPercent else { return nil }
        return max(0.0, 100.0 - usedPercent)
    }

    public var displayTitle: String {
        if let suffix = labelSuffix, !suffix.isEmpty {
            return "\(windowType.label) (\(suffix))"
        }
        return windowType.label
    }

    public var willExhaustBeforeReset: Bool {
        guard let exhaust = projectedExhaustionAt, let reset = resetsAt else { return false }
        return exhaust < reset
    }
}

// MARK: - Daily Series & Snapshots

public struct DailyUsagePoint: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(dayKey)-\(agent.rawValue)" }
    public var dayKey: String // YYYY-MM-DD in local timezone
    public var date: Date
    public var agent: AgentKind
    public var tokens: TokenBreakdown
    public var estimatedCostUSD: Double

    public init(dayKey: String, date: Date, agent: AgentKind, tokens: TokenBreakdown, estimatedCostUSD: Double) {
        self.dayKey = dayKey
        self.date = date
        self.agent = agent
        self.tokens = tokens
        self.estimatedCostUSD = estimatedCostUSD
    }
}

public struct AgentSnapshot: Codable, Sendable, Equatable, Identifiable {
    public var id: AgentKind { agent }
    public var agent: AgentKind
    public var isDetected: Bool
    public var planLabel: String?
    public var statusNote: String?
    public var quotas: [QuotaWindow]
    public var sessions: [ConversationSession]
    public var todayTokens: TokenBreakdown
    public var todayCostUSD: Double
    public var weekTokens: TokenBreakdown
    public var weekCostUSD: Double
    public var monthTokens: TokenBreakdown
    public var monthCostUSD: Double
    public var activeTokensPerSec: Double?
    public var lastSyncedAt: Date

    public init(
        agent: AgentKind,
        isDetected: Bool,
        planLabel: String? = nil,
        statusNote: String? = nil,
        quotas: [QuotaWindow] = [],
        sessions: [ConversationSession] = [],
        todayTokens: TokenBreakdown = .zero,
        todayCostUSD: Double = 0,
        weekTokens: TokenBreakdown = .zero,
        weekCostUSD: Double = 0,
        monthTokens: TokenBreakdown = .zero,
        monthCostUSD: Double = 0,
        activeTokensPerSec: Double? = nil,
        lastSyncedAt: Date = Date()
    ) {
        self.agent = agent
        self.isDetected = isDetected
        self.planLabel = planLabel
        self.statusNote = statusNote
        self.quotas = quotas
        self.sessions = sessions
        self.todayTokens = todayTokens
        self.todayCostUSD = todayCostUSD
        self.weekTokens = weekTokens
        self.weekCostUSD = weekCostUSD
        self.monthTokens = monthTokens
        self.monthCostUSD = monthCostUSD
        self.activeTokensPerSec = activeTokensPerSec
        self.lastSyncedAt = lastSyncedAt
    }

    public var primaryQuota: QuotaWindow? {
        quotas.first(where: { $0.windowType == .fiveHour && $0.remainingPercent != nil })
            ?? quotas.first(where: { $0.windowType == .monthly && $0.remainingPercent != nil })
            ?? quotas.first(where: { $0.remainingPercent != nil })
            ?? quotas.first
    }

    public var lowestRemainingPercent: Double? {
        quotas.compactMap(\.remainingPercent).min()
    }

    /// Compare meaningful display state, ignoring volatile `lastSyncedAt` so unchanged polls skip SwiftUI redraws.
    public static func == (lhs: AgentSnapshot, rhs: AgentSnapshot) -> Bool {
        lhs.agent == rhs.agent
            && lhs.isDetected == rhs.isDetected
            && lhs.planLabel == rhs.planLabel
            && lhs.statusNote == rhs.statusNote
            && lhs.quotas == rhs.quotas
            && lhs.sessions == rhs.sessions
            && lhs.todayTokens == rhs.todayTokens
            && lhs.todayCostUSD == rhs.todayCostUSD
            && lhs.weekTokens == rhs.weekTokens
            && lhs.weekCostUSD == rhs.weekCostUSD
            && lhs.monthTokens == rhs.monthTokens
            && lhs.monthCostUSD == rhs.monthCostUSD
            && lhs.activeTokensPerSec == rhs.activeTokensPerSec
    }
}

public struct MonitorSnapshot: Codable, Sendable, Equatable {
    public var generatedAt: Date
    public var agents: [AgentSnapshot]
    public var dailySeries: [DailyUsagePoint]

    public init(generatedAt: Date = Date(), agents: [AgentSnapshot] = [], dailySeries: [DailyUsagePoint] = []) {
        self.generatedAt = generatedAt
        self.agents = agents
        self.dailySeries = dailySeries
    }

    public static let empty = MonitorSnapshot()

    public var allSessionsSorted: [ConversationSession] {
        agents.flatMap(\.sessions).sorted { $0.lastActivityAt > $1.lastActivityAt }
    }

    public var mostRecentActiveSession: ConversationSession? {
        allSessionsSorted.first(where: \.isActive) ?? allSessionsSorted.first
    }

    public var totalTodayTokens: TokenBreakdown {
        agents.reduce(.zero) { $0 + $1.todayTokens }
    }

    public var totalTodayCostUSD: Double {
        agents.reduce(0) { $0 + $1.todayCostUSD }
    }

    public var totalMonthTokens: TokenBreakdown {
        agents.reduce(.zero) { $0 + $1.monthTokens }
    }

    public var totalMonthCostUSD: Double {
        agents.reduce(0) { $0 + $1.monthCostUSD }
    }

    public var lowestQuotaAcrossAgents: (AgentKind, QuotaWindow)? {
        var best: (AgentKind, QuotaWindow, Double)?
        for snapshot in agents {
            for q in snapshot.quotas {
                guard let rem = q.remainingPercent else { continue }
                if best == nil || rem < best!.2 {
                    best = (snapshot.agent, q, rem)
                }
            }
        }
        return best.map { ($0.0, $0.1) }
    }
}

// MARK: - UI Filter & Display Enums

public enum ConversationTimeFilter: String, CaseIterable, Codable, Sendable, Identifiable {
    case recentActive
    case today
    case thisWeek
    case thisMonth
    case all

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .recentActive: return "最近活跃"
        case .today: return "今天"
        case .thisWeek: return "本周"
        case .thisMonth: return "本月"
        case .all: return "全部"
        }
    }
}

public enum HUDDisplayMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case pill
    case card

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .pill: return "胶囊条"
        case .card: return "迷你卡片"
        }
    }
}

public enum MenuBarMetricMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case autoActive
    case lowestQuota
    case todayTokens
    case iconOnly

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .autoActive: return "智能（活跃速率 / 剩余额度）"
        case .lowestQuota: return "最低剩余额度 %"
        case .todayTokens: return "今日总 Token"
        case .iconOnly: return "仅显示图标"
        }
    }
}

public enum GrokPlanMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case legacyCursorMonthly
    case xSubscriptionWeekly

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .legacyCursorMonthly: return "原 Cursor 按月套餐（月度重置）"
        case .xSubscriptionWeekly: return "X 订阅周额度池（每周重置）"
        }
    }
}
