import AgentTokenCore
import AppIntents
import SwiftUI

// MARK: - Stable AppEnum Contracts

public enum HUDModeAppEnum: String, AppEnum {
    case pill = "pill"
    case card = "card"

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "悬浮窗形态"

    public static let caseDisplayRepresentations: [HUDModeAppEnum: DisplayRepresentation] = [
        .pill: DisplayRepresentation(title: "胶囊条", subtitle: "单行紧凑悬浮条"),
        .card: DisplayRepresentation(title: "迷你卡片", subtitle: "展示各 Agent 额度与活跃对话")
    ]

    var coreMode: HUDDisplayMode {
        switch self {
        case .pill: return .pill
        case .card: return .card
        }
    }
}

public enum AgentFilterAppEnum: String, AppEnum {
    case all = "all"
    case antigravity = "antigravity"
    case codex = "codex"
    case grokBuild = "grokBuild"

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "AI Agent"

    public static let caseDisplayRepresentations: [AgentFilterAppEnum: DisplayRepresentation] = [
        .all: DisplayRepresentation(title: "全部 Agent"),
        .antigravity: DisplayRepresentation(title: "Antigravity"),
        .codex: DisplayRepresentation(title: "Codex"),
        .grokBuild: DisplayRepresentation(title: "Grok Build（原 Cursor）")
    ]

    var agentKind: AgentKind? {
        switch self {
        case .all: return nil
        case .antigravity: return .antigravity
        case .codex: return .codex
        case .grokBuild: return .grokBuild
        }
    }
}

// MARK: - 1. Toggle Floating HUD Visibility (macOS 26 supportedModes)

public struct ToggleFloatingHUDIntent: AppIntent {
    public static let title: LocalizedStringResource = "切换悬浮窗显示"
    public static let description = IntentDescription("显示或隐藏 AgentTokenHUD 桌面置顶悬浮窗。")
    public static var supportedModes: IntentModes { .background }

    @Dependency private var store: UsageStore

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        store.toggleFloatingHUD()
        let stateText = store.showFloatingHUD ? "已显示桌面悬浮窗" : "已隐藏桌面悬浮窗"
        return .result(dialog: "\(stateText)。")
    }
}

// MARK: - 2. Switch Floating HUD Display Mode (Pill / Card)

public struct SwitchHUDModeIntent: AppIntent {
    public static let title: LocalizedStringResource = "切换悬浮窗形态"
    public static let description = IntentDescription("在胶囊条与迷你卡片之间切换悬浮窗样式。")
    public static var supportedModes: IntentModes { .background }

    @Parameter(title: "目标形态")
    public var mode: HUDModeAppEnum

    @Dependency private var store: UsageStore

    public static var parameterSummary: some ParameterSummary {
        Summary("将悬浮窗切换为 \(\.$mode)")
    }

    public init() {}

    public init(mode: HUDModeAppEnum) {
        self.mode = mode
    }

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        store.setFloatingHUDVisible(true)
        store.setHUDMode(mode.coreMode)
        return .result(dialog: "悬浮窗已切换为\(mode.coreMode.label)。")
    }
}

// MARK: - 3. Check Agent Quota & Usage (with macOS 26 Interactive SnippetIntent)

public struct CheckAgentQuotaIntent: AppIntent {
    public static let title: LocalizedStringResource = "查询 Agent 额度与消耗"
    public static let description = IntentDescription("查看 Antigravity、Codex、Grok Build 的今日 Token 消耗与剩余额度。")
    public static var supportedModes: IntentModes { .background }

    @Parameter(title: "Agent", default: .all)
    public var agent: AgentFilterAppEnum

    @Dependency private var store: UsageStore

    public static var parameterSummary: some ParameterSummary {
        Summary("查询 \(\.$agent) 的 Token 消耗与剩余额度")
    }

    public init() {}

    public init(agent: AgentFilterAppEnum) {
        self.agent = agent
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let snapshot = await store.refreshAndReturnSnapshot()
        let dialogText = Self.buildSummaryDialog(snapshot: snapshot, filter: agent)
        return .result(
            dialog: "\(dialogText)",
            snippetIntent: AgentQuotaSnippetIntent(agent: agent)
        )
    }

    private static func buildSummaryDialog(snapshot: MonitorSnapshot, filter: AgentFilterAppEnum) -> String {
        let targets = filter.agentKind.map { kind in
            snapshot.agents.filter { $0.agent == kind }
        } ?? snapshot.agents

        let parts = targets.map { snap -> String in
            let today = TokenFormatter.compactTokens(snap.todayTokens.totalTokens)
            if let q = snap.primaryQuota, let rem = q.remainingPercent {
                return "\(snap.agent.displayName) 今日 \(today)，\(q.windowType.shortLabel)余 \(Int(rem.rounded()))%"
            }
            return "\(snap.agent.displayName) 今日 \(today)"
        }
        return parts.isEmpty ? "当前暂无可用的 Agent 数据" : parts.joined(separator: "；")
    }
}

/// Side-effect-free macOS 26 Interactive Snippet hosting live `Button(intent:)` controls.
public struct AgentQuotaSnippetIntent: SnippetIntent {
    public static let title: LocalizedStringResource = "Agent 额度概览卡片"

    @Parameter(title: "Agent", default: .all)
    public var agent: AgentFilterAppEnum

    @Dependency private var store: UsageStore

    public init() {}

    public init(agent: AgentFilterAppEnum) {
        self.agent = agent
    }

    @MainActor
    public func perform() async throws -> some IntentResult & ShowsSnippetView {
        // Pure read only — safe for repeated system redraws
        let targetAgents = agent.agentKind.map { kind in
            store.agents.filter { $0.agent == kind }
        } ?? store.agents

        return .result(
            view: AgentQuotaSnippetView(
                agents: targetAgents,
                todayTotalTokens: store.todayTotalTokens,
                showFloatingHUD: store.showFloatingHUD,
                hudMode: store.hudDisplayMode
            )
        )
    }
}

private struct AgentQuotaSnippetView: View {
    let agents: [AgentSnapshot]
    let todayTotalTokens: Int
    let showFloatingHUD: Bool
    let hudMode: HUDDisplayMode

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("AgentTokenHUD", systemImage: "gauge.with.dots.needle.67percent")
                    .font(.headline)
                Spacer()
                Text("今日 \(TokenFormatter.compactTokens(todayTotalTokens))")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Divider()

            ForEach(agents) { snap in
                HStack(spacing: 8) {
                    AgentPillBadge(agent: snap.agent, compact: true)
                    if let q = snap.primaryQuota, let rem = q.remainingPercent {
                        Text("\(q.windowType.label) 余 \(Int(rem.rounded()))%")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(ThemeHelpers.quotaColor(remainingPercent: rem))
                    } else {
                        Text("今日 \(TokenFormatter.compactTokens(snap.todayTokens.totalTokens))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let tps = snap.activeTokensPerSec {
                        Text(TokenFormatter.speed(tps))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(snap.agent.accentColor)
                    }
                }
            }

            Divider()

            HStack(spacing: 8) {
                Button(intent: ToggleFloatingHUDIntent()) {
                    Label(showFloatingHUD ? "隐藏悬浮窗" : "显示悬浮窗", systemImage: showFloatingHUD ? "pip.fill" : "pip")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(intent: SwitchHUDModeIntent(mode: hudMode == .pill ? .card : .pill)) {
                    Label(hudMode == .pill ? "切卡片" : "切胶囊", systemImage: "rectangle.2.swap")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(12)
    }
}

// MARK: - App Shortcuts Provider (Spotlight & Shortcuts Zero-Config Entry Points)

public struct AgentHUDShortcuts: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CheckAgentQuotaIntent(),
            phrases: [
                "用 \(.applicationName) 查看 Agent 额度",
                "Check \(\.$agent) quota in \(.applicationName)"
            ],
            shortTitle: "查 Agent 额度",
            systemImageName: "gauge.with.dots.needle.67percent"
        )

        AppShortcut(
            intent: ToggleFloatingHUDIntent(),
            phrases: [
                "用 \(.applicationName) 切换悬浮窗",
                "Toggle HUD in \(.applicationName)"
            ],
            shortTitle: "切换悬浮窗",
            systemImageName: "pip"
        )

        AppShortcut(
            intent: SwitchHUDModeIntent(),
            phrases: [
                "在 \(.applicationName) 切换为 \(\.$mode)",
                "Switch \(.applicationName) to \(\.$mode)"
            ],
            shortTitle: "切换悬浮窗形态",
            systemImageName: "rectangle.2.swap"
        )
    }
}
