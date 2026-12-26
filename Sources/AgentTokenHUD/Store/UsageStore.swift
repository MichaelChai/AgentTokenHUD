import AgentTokenCore
import AppKit
import Foundation
import Observation
import ServiceManagement
import UserNotifications

@MainActor
@Observable
public final class UsageStore {
    public var snapshot: MonitorSnapshot = .empty
    public var settings: MonitorSettings
    public var isRefreshing: Bool = false

    // Popover Conversation Filters
    public var selectedAgent: AgentKind? = nil // nil = All
    public var timeFilter: ConversationTimeFilter = .recentActive
    public var showSubagents: Bool
    public var expandedSessionId: String? = nil

    // Callbacks wired by AppDelegate
    public var onSettingsChanged: ((MonitorSettings) -> Void)?
    public var onOpenSettingsRequested: (() -> Void)?

    private let engine: MonitorEngine
    private var alertedQuotaKeys: Set<String> = []
    private var wakeObserver: NSObjectProtocol?

    public init(settings: MonitorSettings = .load()) {
        self.settings = settings
        self.showSubagents = settings.showSubagentsByDefault
        self.engine = MonitorEngine(settings: settings)
    }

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
            self.applySnapshot(snap)
            self.isRefreshing = false
        }
    }

    public func updateSettings(_ mutate: (inout MonitorSettings) -> Void) {
        var copy = settings
        mutate(&copy)
        settings = copy
        copy.save()
        onSettingsChanged?(copy)
        Task { [engine] in
            await engine.updateSettings(copy)
        }
    }

    public func toggleFloatingHUD() {
        updateSettings { $0.showFloatingHUD.toggle() }
    }

    public func toggleHUDMode() {
        updateSettings {
            $0.hudDisplayMode = ($0.hudDisplayMode == .pill) ? .card : .pill
        }
    }

    public func toggleHUDClickThrough() {
        updateSettings { $0.hudClickThrough.toggle() }
    }

    // MARK: - Filtered Conversations

    public var filteredSessions: [ConversationSession] {
        let now = snapshot.generatedAt
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: now)
        let cutoff24h = now.addingTimeInterval(-24 * 3600)
        let cutoffWeek = now.addingTimeInterval(-7 * 86400)
        let cutoffMonth = cal.date(byAdding: .day, value: -30, to: now) ?? now.addingTimeInterval(-30 * 86400)

        var list = snapshot.allSessionsSorted

        if let selectedAgent {
            list = list.filter { $0.agent == selectedAgent }
        }
        if !showSubagents {
            list = list.filter { !$0.isSubagent }
        }

        switch timeFilter {
        case .recentActive:
            let recent = list.filter { $0.lastActivityAt >= cutoff24h }
            return Array((recent.isEmpty ? list : recent).prefix(12))
        case .today:
            return list.filter { $0.lastActivityAt >= startOfToday }
        case .thisWeek:
            return list.filter { $0.lastActivityAt >= cutoffWeek }
        case .thisMonth:
            return list.filter { $0.lastActivityAt >= cutoffMonth }
        case .all:
            return Array(list.prefix(80))
        }
    }

    // MARK: - Menu Bar Compact Text

    public var menuBarCompactTitle: String {
        switch settings.menuBarMetricMode {
        case .iconOnly:
            return ""
        case .todayTokens:
            let total = snapshot.totalTodayTokens.totalTokens
            return total > 0 ? TokenFormatter.compactTokens(total) : "0"
        case .lowestQuota:
            if let (agent, q) = snapshot.lowestQuotaAcrossAgents, let rem = q.remainingPercent {
                return "\(agent.shortName) \(Int(rem.rounded()))%"
            }
            return TokenFormatter.compactTokens(snapshot.totalTodayTokens.totalTokens)
        case .autoActive:
            if let active = snapshot.allSessionsSorted.first(where: { $0.isActive }) {
                if let tps = active.displayTokensPerSec {
                    return "\(active.agent.shortName) \(Int(tps.rounded()))t/s"
                }
                return "\(active.agent.shortName) \(TokenFormatter.compactTokens(active.tokens.totalTokens))"
            }
            if let (agent, q) = snapshot.lowestQuotaAcrossAgents, let rem = q.remainingPercent {
                return "\(agent.shortName) \(Int(rem.rounded()))%"
            }
            let today = snapshot.totalTodayTokens.totalTokens
            return today > 0 ? TokenFormatter.compactTokens(today) : "HUD"
        }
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
            // Silently ignore if app is run outside signed bundle context
        }
    }

    // MARK: - Snapshot Handling & Quota Alerts

    private func applySnapshot(_ newSnapshot: MonitorSnapshot) {
        self.snapshot = newSnapshot
        checkQuotaAlertsIfNeeded(newSnapshot)
    }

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
                        title: "\(agentSnap.agent.displayName) \(q.windowType.label)预警",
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
