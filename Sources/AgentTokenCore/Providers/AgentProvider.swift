import Foundation

public struct ProviderQuotaSignal: Codable, Sendable, Equatable {
    public var windowType: QuotaWindowType
    public var labelSuffix: String?
    public var usedPercent: Double?
    public var resetsAt: Date?
    public var source: QuotaSource
    public var sampledAt: Date?
    public var note: String?

    public init(
        windowType: QuotaWindowType,
        labelSuffix: String? = nil,
        usedPercent: Double? = nil,
        resetsAt: Date? = nil,
        source: QuotaSource,
        sampledAt: Date? = nil,
        note: String? = nil
    ) {
        self.windowType = windowType
        self.labelSuffix = labelSuffix
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.source = source
        self.sampledAt = sampledAt
        self.note = note
    }
}

public struct ProviderCollectResult: Sendable {
    public var agent: AgentID
    public var descriptor: AgentDescriptor?
    public var isDetected: Bool
    public var planLabel: String?
    public var statusNote: String?
    public var sessions: [ConversationSession]
    public var turns: [TurnUsageEvent]
    public var quotaSignals: [ProviderQuotaSignal]

    public init(
        agent: AgentID,
        descriptor: AgentDescriptor? = nil,
        isDetected: Bool,
        planLabel: String? = nil,
        statusNote: String? = nil,
        sessions: [ConversationSession] = [],
        turns: [TurnUsageEvent] = [],
        quotaSignals: [ProviderQuotaSignal] = []
    ) {
        self.agent = agent
        self.descriptor = descriptor
        self.isDetected = isDetected
        self.planLabel = planLabel
        self.statusNote = statusNote
        self.sessions = sessions
        self.turns = turns
        self.quotaSignals = quotaSignals
    }
}

public protocol AgentProvider: Sendable {
    var agentID: AgentID { get }
    var descriptor: AgentDescriptor { get }
    func watchedPaths(for settings: MonitorSettings) -> [String]
    func collect(settings: MonitorSettings, now: Date) async -> ProviderCollectResult
}

public extension AgentProvider {
    func watchedPaths(for settings: MonitorSettings) -> [String] { [] }
}
