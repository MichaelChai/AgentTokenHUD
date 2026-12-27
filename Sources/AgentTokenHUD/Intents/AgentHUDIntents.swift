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

// MARK: - Dynamic AgentAppEntity + AgentEntityQuery (macOS 26 / Spotlight / Shortcuts)

/// Dynamic AppEntity backed by `AgentRegistry` + live `UsageStore`, automatically discovering
/// built-in Agents and any user-configured declarative JSONL / script plugin Agents.
public struct AgentAppEntity: AppEntity {
    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "AI Agent"
    public static let defaultQuery = AgentEntityQuery()

    public static let allIdentifier = "all"

    public var id: String

    @Property(title: "名称")
    public var displayName: String

    @Property(title: "简称")
    public var shortName: String

    public var subtitle: String
    public var symbolName: String

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(displayName)",
            subtitle: subtitle.isEmpty ? nil : "\(subtitle)",
            image: .init(systemName: symbolName)
        )
    }

    public init(id: String, displayName: String, shortName: String, subtitle: String = "", symbolName: String = "cpu") {
        self.id = id
        self.subtitle = subtitle
        self.symbolName = symbolName
        self.displayName = displayName
        self.shortName = shortName
    }

    public init(descriptor: AgentDescriptor) {
        self.id = descriptor.id.rawValue
        self.subtitle = descriptor.subtitle
        self.symbolName = descriptor.symbolName
        self.displayName = descriptor.displayName
        self.shortName = descriptor.shortName
    }

    public static var allAgentsEntity: AgentAppEntity {
        AgentAppEntity(
            id: allIdentifier,
            displayName: "全部 Agent",
            shortName: "ALL",
            subtitle: "查看所有已接入的 AI Agent",
            symbolName: "gauge.with.dots.needle.67percent"
        )
    }

    public var targetAgentID: AgentID? {
        id == Self.allIdentifier ? nil : AgentID(rawValue: id)
    }
}

public struct AgentEntityQuery: EntityStringQuery {
    @Dependency private var store: UsageStore

    public init() {}

    public func entities(for identifiers: [String]) async throws -> [AgentAppEntity] {
        let all = await currentEntities()
        let map = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        return identifiers.compactMap { id in
            if let hit = map[id] { return hit }
            if id == AgentAppEntity.allIdentifier { return .allAgentsEntity }
            return AgentAppEntity(descriptor: AgentRegistry.shared.descriptor(for: AgentID(rawValue: id)))
        }
    }

    public func entities(matching string: String) async throws -> [AgentAppEntity] {
        let query = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = await currentEntities()
        guard !query.isEmpty else { return all }
        return all.filter { entity in
            entity.displayName.lowercased().contains(query)
                || entity.shortName.lowercased().contains(query)
                || entity.id.lowercased().contains(query)
                || entity.subtitle.lowercased().contains(query)
        }
    }

    public func suggestedEntities() async throws -> [AgentAppEntity] {
        await currentEntities()
    }

    @MainActor
    private func currentEntities() -> [AgentAppEntity] {
        var seen = Set<String>()
        var result: [AgentAppEntity] = [.allAgentsEntity]
        seen.insert(AgentAppEntity.allIdentifier)

        for snap in store.agents {
            if seen.insert(snap.descriptor.id.rawValue).inserted {
                result.append(AgentAppEntity(descriptor: snap.descriptor))
            }
        }
        for desc in AgentRegistry.shared.allDescriptors() {
            if !desc.hideWhenNotDetected && seen.insert(desc.id.rawValue).inserted {
                result.append(AgentAppEntity(descriptor: desc))
            }
        }
        return result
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
    public static let description = IntentDescription("查看已接入的任意 AI Agent（含自定义插件 Agent）的今日 Token 消耗与剩余额度。")
    public static var supportedModes: IntentModes { .background }

    @Parameter(title: "Agent")
    public var agent: AgentAppEntity?

    @Dependency private var store: UsageStore

    public static var parameterSummary: some ParameterSummary {
        Summary("查询 \(\.$agent) 的 Token 消耗与剩余额度")
    }

    public init() {}

    public init(agent: AgentAppEntity?) {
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

    private static func buildSummaryDialog(snapshot: MonitorSnapshot, filter: AgentAppEntity?) -> String {
        let targets = filter?.targetAgentID.map { id in
            snapshot.agents.filter { $0.agent == id }
        } ?? snapshot.agents

        let parts = targets.map { snap -> String in
            let today = TokenFormatter.compactTokens(snap.todayTokens.totalTokens)
            if let q = snap.primaryQuota, let rem = q.remainingPercent {
                return "\(snap.descriptor.displayName) 今日 \(today)，\(q.windowType.shortLabel)余 \(Int(rem.rounded()))%"
            }
            return "\(snap.descriptor.displayName) 今日 \(today)"
        }
        return parts.isEmpty ? "当前暂无可用的 Agent 数据" : parts.joined(separator: "；")
    }
}

/// Side-effect-free macOS 26 Interactive Snippet hosting live `Button(intent:)` controls.
public struct AgentQuotaSnippetIntent: SnippetIntent {
    public static let title: LocalizedStringResource = "Agent 额度概览卡片"

    @Parameter(title: "Agent")
    public var agent: AgentAppEntity?

    @Dependency private var store: UsageStore

    public init() {}

    public init(agent: AgentAppEntity?) {
        self.agent = agent
    }

    @MainActor
    public func perform() async throws -> some IntentResult & ShowsSnippetView {
        // Pure read only — safe for repeated system redraws
        let targetAgents = agent?.targetAgentID.map { id in
            store.agents.filter { $0.agent == id }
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
                    AgentPillBadge(descriptor: snap.descriptor, compact: true)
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
                            .foregroundStyle(snap.descriptor.accentColor)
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
