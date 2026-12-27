import AgentTokenCore
import AppKit
import Foundation
import Observation
import ServiceManagement
import UserNotifications

public struct LowestQuotaSummary: Equatable, Sendable {
    public let agent: AgentID
    public let windowType: QuotaWindowType
    public let remainingPercent: Double

    public init(agent: AgentID, windowType: QuotaWindowType, remainingPercent: Double) {
        self.agent = agent
        self.windowType = windowType
        self.remainingPercent = remainingPercent
    }
}

@MainActor
@Observable
public final class UsageStore {
    // MARK: - Narrow, Equatable Cached Properties (per-property SwiftUI observation)

    public private(set) var agents: [AgentSnapshot] = []
    public private(set) var dailySeries: [DailyUsagePoint] = []
    public private(set) var visibleSessions: [ConversationSession] = []
    public private(set) var topActiveSessions: [ConversationSession] = []
    public private(set) var primaryHUDSession: ConversationSession?
    public private(set) var lowestQuota: LowestQuotaSummary?

    public private(set) var todayTotalTokens: Int = 0
    public private(set) var todayTotalCostUSD: Double = 0
    public private(set) var todayCacheHitRate: Double = 0
    public private(set) var monthTotalTokens: Int = 0
    public private(set) var monthTotalCostUSD: Double = 0
    public private(set) var lastUpdatedAt: Date = Date()
    public private(set) var menuBarCompactTitle: String = "HUD"

    // MARK: - Granular UI Settings (tracked individually so toggling one won't invalidate unrelated views)

    public private(set) var showFloatingHUD: Bool
    public private(set) var hudDisplayMode: HUDDisplayMode
    public private(set) var hudClickThrough: Bool
    public private(set) var pinnedSessionId: String?

    public var isRefreshing: Bool = false

    // MARK: - Popover Conversation Filters

    public var selectedAgent: AgentID? = nil {
        didSet {
            if selectedAgent != oldValue { recomputeSessionCaches() }
        }
    }

    public var timeFilter: ConversationTimeFilter = .recentActive {
        didSet {
            if timeFilter != oldValue { recomputeSessionCaches() }
        }
    }

    public var showSubagents: Bool {
        didSet {
            if showSubagents != oldValue { recomputeSessionCaches() }
        }
    }

    public var expandedSessionId: String? = nil

    // Persisted full settings struct (kept in sync with granular properties above)
    public private(set) var settings: MonitorSettings

    // Callbacks wired by AppDelegate
    @ObservationIgnored public var onSettingsChanged: ((MonitorSettings) -> Void)?
    @ObservationIgnored public var onOpenSettingsRequested: (() -> Void)?

    @ObservationIgnored private var rawSnapshot: MonitorSnapshot = .empty
    @ObservationIgnored private let engine: MonitorEngine
    @ObservationIgnored private var alertedQuotaKeys: Set<String> = []
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?

    public init(settings: MonitorSettings = .load()) {
        self.settings = settings
        self.showFloatingHUD = settings.showFloatingHUD
        self.hudDisplayMode = settings.hudDisplayMode
        self.hudClickThrough = settings.hudClickThrough
        self.pinnedSessionId = settings.pinnedSessionId
        self.showSubagents = settings.showSubagentsByDefault
        self.engine = MonitorEngine(settings: settings)
    }

    // MARK: - KeyPath Subscript for Closure-Free SwiftUI Bindings

    public subscript<T>(setting keyPath: WritableKeyPath<MonitorSettings, T>) -> T {
        get { settings[keyPath: keyPath] }
        set { updateSettings { $0[keyPath: keyPath] = newValue } }
    }

    // MARK: - Lifecycle

    public func start() {
        Task { [weak self] in
            guard let self else { return }
            await self.engine.start { [weak self] newSnapshot in
                Task { @MainActor [weak self] in
                    self?.applySnapshot(newSnapshot)
                }
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshNow()
            }
        }
    }

    public func stop() {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        Task { [engine] in
            await engine.stop()
        }
    }

    public func refreshNow() {
        isRefreshing = true
        Task { [weak self] in
            guard let self else { return }
            let snap = await self.engine.refreshNow()
            if !snap.agents.isEmpty {
                self.applySnapshot(snap)
            }
            self.isRefreshing = false
        }
    }

    @discardableResult
    public func refreshAndReturnSnapshot() async -> MonitorSnapshot {
        let snap = await engine.refreshNow()
        applySnapshot(snap)
        return snap
    }

    public func syncRemoteModelCatalogNow() async -> Bool {
        let ok = await ModelCatalogService.shared.refreshRemoteCatalogIfNeeded(force: true)
        if ok {
            _ = await refreshAndReturnSnapshot()
        }
        return ok
    }

    public func openProvidersDirectoryInFinder() {
        let dir = settings.resolvedProvidersDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    public func openModelOverridesDirectoryInFinder() {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AgentTokenHUD", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    // MARK: - Settings Mutations

    public func updateSettings(_ mutate: (inout MonitorSettings) -> Void) {
        var copy = settings
        mutate(&copy)
        guard copy != settings else { return }
        settings = copy
        syncGranularSettings(from: copy)
        copy.save()
        recomputeSessionCaches()
        recomputeMenuBarTitle()
        onSettingsChanged?(copy)
        Task { [engine] in
            await engine.updateSettings(copy)
        }
    }

    private func syncGranularSettings(from newSettings: MonitorSettings) {
        if showFloatingHUD != newSettings.showFloatingHUD {
            showFloatingHUD = newSettings.showFloatingHUD
        }
        if hudDisplayMode != newSettings.hudDisplayMode {
            hudDisplayMode = newSettings.hudDisplayMode
        }
        if hudClickThrough != newSettings.hudClickThrough {
            hudClickThrough = newSettings.hudClickThrough
        }
        if pinnedSessionId != newSettings.pinnedSessionId {
            pinnedSessionId = newSettings.pinnedSessionId
        }
    }

    public func toggleFloatingHUD() {
        updateSettings { $0.showFloatingHUD.toggle() }
    }

    public func setFloatingHUDVisible(_ visible: Bool) {
        updateSettings { $0.showFloatingHUD = visible }
    }

    public func toggleHUDMode() {
        updateSettings {
            $0.hudDisplayMode = ($0.hudDisplayMode == .pill) ? .card : .pill
        }
    }

    public func setHUDMode(_ mode: HUDDisplayMode) {
        updateSettings { $0.hudDisplayMode = mode }
    }

    public func toggleHUDClickThrough() {
        updateSettings { $0.hudClickThrough.toggle() }
    }

    public func setAgentOrder(_ newOrder: [AgentID]) {
        guard !newOrder.isEmpty else { return }
        // Immediately reorder visible cards for crisp drag-and-drop animation
        var reordered = agents
        reordered.sort { a, b in
            (newOrder.firstIndex(of: a.agent) ?? Int.max) < (newOrder.firstIndex(of: b.agent) ?? Int.max)
        }
        if reordered != agents {
            agents = reordered
        }
        updateSettings { $0.agentOrder = newOrder }
    }

    public func togglePinSession(_ sessionId: String) {
        updateSettings {
            $0.pinnedSessionId = ($0.pinnedSessionId == sessionId) ? nil : sessionId
        }
    }

    public func copySessionSummary(_ session: ConversationSession) {
        let agentName = AgentRegistry.shared.descriptor(for: session.agent).displayName
        var lines = [
            "[\(agentName)] \(session.title)",
            "模型: \(session.modelName)",
            "总 Token: \(TokenFormatter.compactTokens(session.tokens.totalTokens)) (新增 \(TokenFormatter.compactTokens(session.tokens.uncachedInput)) / 缓存 \(TokenFormatter.compactTokens(session.tokens.cacheRead)) / 输出 \(TokenFormatter.compactTokens(session.tokens.output)))"
        ]
        if let reas = session.tokens.reasoning {
            lines.append("独立思考 Token: \(TokenFormatter.compactTokens(reas))")
        }
        if let tps = session.displayTokensPerSec {
            lines.append("生成速率: \(TokenFormatter.speed(tps))")
        }
        lines.append("估算费用: \(TokenFormatter.costUSD(session.estimatedCostUSD))")

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    // MARK: - Launch at Login (SMAppService)

    public var isLaunchAtLoginEnabled: Bool {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Silently ignore outside signed bundle context
        }
    }

    // MARK: - Snapshot Diffing & Cache Updates

    private func applySnapshot(_ newSnapshot: MonitorSnapshot) {
        rawSnapshot = newSnapshot

        // Strip volatile `lastSyncedAt` when checking if agent cards visually changed
        if agents != newSnapshot.agents {
            agents = newSnapshot.agents
        }
        if dailySeries != newSnapshot.dailySeries {
            dailySeries = newSnapshot.dailySeries
        }

        let todayTok = newSnapshot.totalTodayTokens
        if todayTotalTokens != todayTok.totalTokens { todayTotalTokens = todayTok.totalTokens }
        if todayTotalCostUSD != newSnapshot.totalTodayCostUSD { todayTotalCostUSD = newSnapshot.totalTodayCostUSD }
        if todayCacheHitRate != todayTok.cacheHitRate { todayCacheHitRate = todayTok.cacheHitRate }

        let monthTok = newSnapshot.totalMonthTokens
        if monthTotalTokens != monthTok.totalTokens { monthTotalTokens = monthTok.totalTokens }
        if monthTotalCostUSD != newSnapshot.totalMonthCostUSD { monthTotalCostUSD = newSnapshot.totalMonthCostUSD }

        let newLowest = newSnapshot.lowestQuotaAcrossAgents.flatMap { pair -> LowestQuotaSummary? in
            guard let rem = pair.1.remainingPercent else { return nil }
            return LowestQuotaSummary(agent: pair.0, windowType: pair.1.windowType, remainingPercent: rem)
        }
        if lowestQuota != newLowest {
            lowestQuota = newLowest
        }

        lastUpdatedAt = newSnapshot.generatedAt

        recomputeSessionCaches()
        recomputeMenuBarTitle()
        checkQuotaAlertsIfNeeded(newSnapshot)
    }

    private func recomputeSessionCaches() {
        let now = rawSnapshot.generatedAt
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: now)
        let cutoff24h = now.addingTimeInterval(-24 * 3600)
        let cutoffWeek = now.addingTimeInterval(-7 * 86400)
        let cutoffMonth = cal.date(byAdding: .day, value: -30, to: now) ?? now.addingTimeInterval(-30 * 86400)

        let allSorted = rawSnapshot.allSessionsSorted

        // 1) Popover filtered sessions
        var list = allSorted
        if let selectedAgent {
            list = list.filter { $0.agent == selectedAgent }
        }
        if !showSubagents {
            list = list.filter { !$0.isSubagent }
        }

        let filtered: [ConversationSession]
        switch timeFilter {
        case .recentActive:
            let recent = list.filter { $0.lastActivityAt >= cutoff24h }
            filtered = Array((recent.isEmpty ? list : recent).prefix(12))
        case .today:
            filtered = list.filter { $0.lastActivityAt >= startOfToday }
        case .thisWeek:
            filtered = list.filter { $0.lastActivityAt >= cutoffWeek }
        case .thisMonth:
            filtered = list.filter { $0.lastActivityAt >= cutoffMonth }
        case .all:
            filtered = Array(list.prefix(80))
        }
        if visibleSessions != filtered {
            visibleSessions = filtered
        }

        // 2) Floating HUD top 3 & primary session (respecting pinnedSessionId!)
        var nonSub = allSorted.filter { !$0.isSubagent }
        if let pinnedId = pinnedSessionId, let idx = nonSub.firstIndex(where: { $0.id == pinnedId }) {
            let pinned = nonSub.remove(at: idx)
            nonSub.insert(pinned, at: 0)
        }
        let top3 = Array(nonSub.prefix(3))
        if topActiveSessions != top3 {
            topActiveSessions = top3
        }

        let pinnedMatch = pinnedSessionId.flatMap { pid in allSorted.first(where: { $0.id == pid }) }
        let primary = pinnedMatch ?? rawSnapshot.mostRecentActiveSession
        if primaryHUDSession != primary {
            primaryHUDSession = primary
        }
    }

    private func recomputeMenuBarTitle() {
        let newTitle: String
        switch settings.menuBarMetricMode {
        case .iconOnly:
            newTitle = ""
        case .todayTokens:
            newTitle = todayTotalTokens > 0 ? TokenFormatter.compactTokens(todayTotalTokens) : "0"
        case .lowestQuota:
            if let lowestQuota {
                newTitle = "\(lowestQuota.agent.shortName) \(Int(lowestQuota.remainingPercent.rounded()))%"
            } else {
                newTitle = TokenFormatter.compactTokens(todayTotalTokens)
            }
        case .autoActive:
            if let active = rawSnapshot.allSessionsSorted.first(where: \.isActive) {
                if let tps = active.displayTokensPerSec {
                    newTitle = "\(active.agent.shortName) \(Int(tps.rounded()))t/s"
                } else {
                    newTitle = "\(active.agent.shortName) \(TokenFormatter.compactTokens(active.tokens.totalTokens))"
                }
            } else if let lowestQuota {
                newTitle = "\(lowestQuota.agent.shortName) \(Int(lowestQuota.remainingPercent.rounded()))%"
            } else {
                newTitle = todayTotalTokens > 0 ? TokenFormatter.compactTokens(todayTotalTokens) : "HUD"
            }
        }
        if menuBarCompactTitle != newTitle {
            menuBarCompactTitle = newTitle
        }
    }

    // MARK: - Quota Alerts

    private func checkQuotaAlertsIfNeeded(_ snap: MonitorSnapshot) {
        guard settings.enableQuotaAlerts,
              Bundle.main.bundleURL.pathExtension == "app" else { return }

        let threshold = settings.alertThresholdPercent
        for agentSnap in snap.agents {
            for q in agentSnap.quotas {
                guard let used = q.usedPercent else { continue }
                let alertKey = "\(agentSnap.agent.rawValue)-\(q.id)-\(Int(q.resetsAt?.timeIntervalSince1970 ?? 0))"
                if used >= threshold && !alertedQuotaKeys.contains(alertKey) {
                    alertedQuotaKeys.insert(alertKey)
                    sendLocalAlert(
                        title: "\(agentSnap.descriptor.displayName) \(q.windowType.label)预警",
                        body: "已消耗 \(Int(used.rounded()))%（剩余 \(Int((100 - used).rounded()))%），重置倒计时：\(TokenFormatter.countdown(to: q.resetsAt))"
                    )
                }
            }
        }
    }

    private func sendLocalAlert(title: String, body: String) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(req)
        }
    }
}
