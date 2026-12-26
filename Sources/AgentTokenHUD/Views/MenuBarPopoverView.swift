import AgentTokenCore
import AppKit
import Charts
import SwiftUI

public struct MenuBarPopoverView: View {
    @Bindable var store: UsageStore

    public init(store: UsageStore) {
        self.store = store
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 12) {
                    summaryBanner
                    agentQuotaSection
                    conversationsSection
                    dailyTrendChartSection
                }
                .padding(14)
            }

            Divider()
            footerBar
        }
        .frame(width: 468, height: 640)
        .background(.regularMaterial)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.tint)
                Text("AgentTokenHUD")
                    .font(.system(size: 13.5, weight: .semibold))
            }

            Spacer()

            // Prominent Floating HUD Show/Hide toggle
            Button {
                store.toggleFloatingHUD()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: store.settings.showFloatingHUD ? "pip.fill" : "pip")
                        .font(.system(size: 11))
                    Text(store.settings.showFloatingHUD ? "隐藏悬浮窗" : "显示悬浮窗")
                        .font(.system(size: 11, weight: .medium))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    store.settings.showFloatingHUD ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .help("随时切换桌面悬浮窗显示/隐藏")

            if store.settings.showFloatingHUD {
                Button {
                    store.toggleHUDMode()
                } label: {
                    Image(systemName: store.settings.hudDisplayMode == .pill ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                        .font(.system(size: 11.5))
                        .padding(5)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .help("切换悬浮窗形态：胶囊条 / 迷你卡片")
            }

            Button {
                store.refreshNow()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5))
                    .rotationEffect(.degrees(store.isRefreshing ? 360 : 0))
                    .animation(store.isRefreshing ? .linear(duration: 0.8).repeatForever(autoreverses: false) : .default, value: store.isRefreshing)
                    .padding(5)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .help("立即刷新")

            Button {
                store.onOpenSettingsRequested?()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 11.5))
                    .padding(5)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .help("打开设置")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Top Summary Banner

    private var summaryBanner: some View {
        HStack(spacing: 10) {
            metricTile(
                title: "今日总消耗",
                value: TokenFormatter.compactTokens(store.snapshot.totalTodayTokens.totalTokens),
                sub: "≈ \(TokenFormatter.costUSD(store.snapshot.totalTodayCostUSD)) · 缓存 \(TokenFormatter.percent(store.snapshot.totalTodayTokens.cacheHitRate * 100))"
            )
            metricTile(
                title: "本月总消耗",
                value: TokenFormatter.compactTokens(store.snapshot.totalMonthTokens.totalTokens),
                sub: "≈ \(TokenFormatter.costUSD(store.snapshot.totalMonthCostUSD))"
            )
        }
    }

    private func metricTile(title: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .monospaced))
            Text(sub)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Agent Quota Cards

    private var agentQuotaSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("各 Agent 额度与状态")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            ForEach(store.snapshot.agents) { agentSnap in
                agentQuotaCard(agentSnap)
            }
        }
    }

    private func agentQuotaCard(_ snap: AgentSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                AgentPillBadge(agent: snap.agent)

                if let plan = snap.planLabel, !plan.isEmpty {
                    Text(plan)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }

                Spacer()

                if let tps = snap.activeTokensPerSec {
                    HStack(spacing: 3) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 9))
                        Text(TokenFormatter.speed(tps))
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(snap.agent.accentColor)
                }

                if let url = snap.agent.dashboardURL {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("在浏览器打开官方用量页面")
                }

                if snap.agent == .grokBuild, let legacyURL = snap.agent.legacyDashboardURL {
                    Button {
                        NSWorkspace.shared.open(legacyURL)
                    } label: {
                        Text("Cursor")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                    .help("打开原 Cursor 月度用量面板")
                }
            }

            if !snap.isDetected {
                Text(snap.statusNote ?? "未检测到本地数据")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 7) {
                    ForEach(snap.quotas) { q in
                        QuotaBarRow(quota: q, agentColor: snap.agent.accentColor)
                    }
                }

                if let note = snap.statusNote, !note.isEmpty {
                    Text(note)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(snap.agent.accentColor.opacity(0.18), lineWidth: 0.75)
        )
    }

    // MARK: - Conversations List & Filter

    private var conversationsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("对话消耗明细")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Toggle("含子 Agent", isOn: $store.showSubagents)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            // Time filter pills (defaults to 最近活跃)
            HStack(spacing: 4) {
                ForEach(ConversationTimeFilter.allCases) { f in
                    Button {
                        store.timeFilter = f
                    } label: {
                        Text(f.label)
                            .font(.system(size: 10.5, weight: store.timeFilter == f ? .semibold : .regular))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(
                                store.timeFilter == f ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05),
                                in: Capsule()
                            )
                            .foregroundStyle(store.timeFilter == f ? Color.accentColor : .secondary)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }

            // Agent filter pills
            HStack(spacing: 4) {
                agentFilterChip(title: "全部", agent: nil)
                ForEach(AgentKind.allCases) { kind in
                    agentFilterChip(title: kind.displayName, agent: kind)
                }
                Spacer()
            }

            let sessions = store.filteredSessions
            if sessions.isEmpty {
                Text("当前筛选条件下暂无对话记录")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 18)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
            } else {
                LazyVStack(spacing: 6) {
                    ForEach(sessions) { session in
                        conversationRow(session)
                    }
                }
            }
        }
    }

    private func agentFilterChip(title: String, agent: AgentKind?) -> some View {
        let isSelected = store.selectedAgent == agent
        return Button {
            store.selectedAgent = agent
        } label: {
            Text(title)
                .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(
                    isSelected ? (agent?.accentColor ?? Color.accentColor).opacity(0.18) : Color.clear,
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .strokeBorder(Color.primary.opacity(isSelected ? 0 : 0.12), lineWidth: 0.6)
                )
                .foregroundStyle(isSelected ? (agent?.accentColor ?? Color.accentColor) : .secondary)
        }
        .buttonStyle(.plain)
    }

    private func conversationRow(_ session: ConversationSession) -> some View {
        let isExpanded = store.expandedSessionId == session.id

        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle()
                    .fill(session.isActive ? Color.green : session.agent.accentColor.opacity(0.65))
                    .frame(width: 6, height: 6)

                Text(session.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)

                if session.isSubagent {
                    Text("子Agent")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 3))
                }

                Spacer(minLength: 4)

                Text(TokenFormatter.compactTokens(session.tokens.totalTokens))
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
            }

            HStack(spacing: 6) {
                AgentPillBadge(agent: session.agent, compact: true)

                Text(session.modelName)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()

                if let tps = session.displayTokensPerSec {
                    Text("\(TokenFormatter.speed(tps))")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(session.agent.accentColor)
                }

                Text(TokenFormatter.relativeTime(from: session.lastActivityAt, now: store.snapshot.generatedAt))
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }

            // Context window pressure bar if known
            if let fill = session.contextFillFraction, let used = session.contextUsedTokens, let limit = session.contextWindowLimit {
                HStack(spacing: 6) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            Capsule()
                                .fill(ThemeHelpers.contextColor(fraction: fill))
                                .frame(width: max(2, geo.size.width * CGFloat(fill)))
                        }
                    }
                    .frame(height: 3.5)

                    Text("上下文 \(TokenFormatter.compactTokens(used))/\(TokenFormatter.compactTokens(limit))")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }

            if isExpanded {
                Divider().padding(.vertical, 2)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 10) {
                        detailStat("新增输入", TokenFormatter.compactTokens(session.tokens.uncachedInput))
                        detailStat("缓存读取", TokenFormatter.compactTokens(session.tokens.cacheRead))
                        detailStat("输出", TokenFormatter.compactTokens(session.tokens.output))
                        if let reas = session.tokens.reasoning {
                            detailStat("含思考", TokenFormatter.compactTokens(reas))
                        }
                    }
                    HStack(spacing: 10) {
                        detailStat("缓存命中率", TokenFormatter.percent(session.tokens.cacheHitRate * 100))
                        detailStat("估算费用", TokenFormatter.costUSD(session.estimatedCostUSD))
                        detailStat("轮次", "\(session.turnCount)")
                        if let avg = session.averageTokensPerSec {
                            detailStat("均速", TokenFormatter.speed(avg))
                        }
                    }
                }
            }
        }
        .padding(8)
        .background(Color.primary.opacity(isExpanded ? 0.07 : 0.035), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.16)) {
                store.expandedSessionId = isExpanded ? nil : session.id
            }
        }
    }

    private func detailStat(_ label: String, _ value: String) -> some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 7-Day Swift Charts Stacked Bar

    private var dailyTrendChartSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("近 7 天 Token 趋势")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            if store.snapshot.dailySeries.allSatisfy({ $0.tokens.totalTokens == 0 }) {
                Text("近 7 天暂无 Token 消耗数据")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
            } else {
                Chart(store.snapshot.dailySeries) { point in
                    BarMark(
                        x: .value("日期", shortDayLabel(point.dayKey)),
                        y: .value("Tokens", point.tokens.totalTokens)
                    )
                    .foregroundStyle(by: .value("Agent", point.agent.displayName))
                    .cornerRadius(2)
                }
                .chartForegroundStyleScale([
                    AgentKind.antigravity.displayName: AgentKind.antigravity.accentColor,
                    AgentKind.codex.displayName: AgentKind.codex.accentColor,
                    AgentKind.grokBuild.displayName: AgentKind.grokBuild.accentColor
                ])
                .chartYAxis {
                    AxisMarks(position: .leading) { val in
                        AxisGridLine()
                        if let intVal = val.as(Int.self) {
                            AxisValueLabel(TokenFormatter.compactTokens(intVal))
                                .font(.system(size: 9, design: .monospaced))
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks { val in
                        AxisValueLabel()
                            .font(.system(size: 9, design: .monospaced))
                    }
                }
                .chartLegend(position: .bottom, alignment: .leading)
                .frame(height: 120)
                .padding(8)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private func shortDayLabel(_ dayKey: String) -> String {
        let parts = dayKey.split(separator: "-")
        guard parts.count == 3 else { return dayKey }
        return "\(parts[1])/\(parts[2])"
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            Text("更新于 \(store.snapshot.generatedAt.formatted(date: .omitted, time: .standard))")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.tertiary)

            Spacer()

            Button("退出") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}
