import AgentTokenCore
import AppKit
import Charts
import SwiftUI

// MARK: - Top-Level Menu Bar Popover (Thin Composer)

public struct MenuBarPopoverView: View {
    let store: UsageStore

    public init(store: UsageStore) {
        self.store = store
    }

    public var body: some View {
        VStack(spacing: 0) {
            PopoverHeaderBar(
                showFloatingHUD: store.showFloatingHUD,
                hudDisplayMode: store.hudDisplayMode,
                isRefreshing: store.isRefreshing,
                onToggleHUD: { store.toggleFloatingHUD() },
                onToggleHUDMode: { store.toggleHUDMode() },
                onRefresh: { store.refreshNow() },
                onOpenSettings: { store.onOpenSettingsRequested?() }
            )
            .fixedSize(horizontal: false, vertical: true)

            Divider()

            PopoverScrollBody(store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
                .clipped()

            Divider()

            PopoverFooterBar(lastUpdatedAt: store.lastUpdatedAt)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .background(.regularMaterial)
    }
}

// MARK: - Scrollable Body

private struct PopoverScrollBody: View {
    let store: UsageStore

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 12) {
                SummaryBannerView(
                    todayTokens: store.todayTotalTokens,
                    todayCostUSD: store.todayTotalCostUSD,
                    todayCacheHitRate: store.todayCacheHitRate,
                    monthTokens: store.monthTotalTokens,
                    monthCostUSD: store.monthTotalCostUSD
                )

                AgentQuotasSectionView(
                    agents: store.agents,
                    onReorderAgents: { store.setAgentOrder($0) }
                )

                ConversationsSectionView(store: store)

                DailyTrendChartSection(points: store.dailySeries, agents: store.agents)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Header Bar

private struct PopoverHeaderBar: View {
    let showFloatingHUD: Bool
    let hudDisplayMode: HUDDisplayMode
    let isRefreshing: Bool
    let onToggleHUD: () -> Void
    let onToggleHUDMode: () -> Void
    let onRefresh: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tint)
                Text("AgentTokenHUD")
                    .font(.headline)
            }

            Spacer()

            Button(action: onToggleHUD) {
                HStack(spacing: 4) {
                    Image(systemName: showFloatingHUD ? "pip.fill" : "pip")
                        .font(.caption)
                    Text(showFloatingHUD ? "隐藏悬浮窗" : "显示悬浮窗")
                        .font(.caption.weight(.medium))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    showFloatingHUD ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .help("随时切换桌面悬浮窗显示/隐藏")

            if showFloatingHUD {
                Button(action: onToggleHUDMode) {
                    Image(systemName: hudDisplayMode == .pill ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                        .font(.caption)
                        .padding(5)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .help("切换悬浮窗形态：胶囊条 / 迷你卡片")
            }

            Button(action: onRefresh) {
                Image(systemName: "arrow.clockwise")
                    .font(.caption)
                    .rotationEffect(.degrees(isRefreshing ? 360 : 0))
                    .animation(
                        isRefreshing ? .linear(duration: 0.8).repeatForever(autoreverses: false) : .default,
                        value: isRefreshing
                    )
                    .padding(5)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .help("立即刷新")

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.caption)
                    .padding(5)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .help("打开设置")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - Summary Banner

private struct SummaryBannerView: View {
    let todayTokens: Int
    let todayCostUSD: Double
    let todayCacheHitRate: Double
    let monthTokens: Int
    let monthCostUSD: Double

    var body: some View {
        HStack(spacing: 10) {
            SummaryMetricTile(
                title: "今日总消耗",
                tokens: todayTokens,
                costUSD: todayCostUSD,
                cacheHitRate: todayCacheHitRate
            )
            SummaryMetricTile(
                title: "本月总消耗",
                tokens: monthTokens,
                costUSD: monthCostUSD,
                cacheHitRate: nil
            )
        }
    }
}

private struct SummaryMetricTile: View {
    let title: LocalizedStringKey
    let tokens: Int
    let costUSD: Double
    let cacheHitRate: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)

            Text(TokenFormatter.compactTokens(tokens))
                .font(.title3.bold().monospacedDigit())

            HStack(spacing: 4) {
                Text("≈")
                Text(costUSD, format: .currency(code: "USD"))
                if let cacheHitRate {
                    Text("· 缓存 \(TokenFormatter.percent(cacheHitRate * 100))")
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Agent Quotas Section (Drag-to-Reorder on macOS 26 & 27)

private struct AgentQuotasSectionView: View {
    let agents: [AgentSnapshot]
    let onReorderAgents: ([AgentID]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("各 Agent 额度与状态")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Text("支持拖拽排序")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            #if compiler(>=6.4)
            if #available(macOS 27, *) {
                VStack(spacing: 8) {
                    ForEach(agents) { agentSnap in
                        AgentQuotaCardView(snapshot: agentSnap)
                    }
                    .reorderable()
                }
                .reorderContainer(for: AgentSnapshot.self) { difference in
                    var ids = agents.map(\.agent)
                    let moving = Set(difference.sources)
                    var extracted: [AgentID] = []
                    ids.removeAll { id in
                        guard moving.contains(id) else { return false }
                        extracted.append(id)
                        return true
                    }
                    switch difference.destination.position {
                    case .before(let targetId):
                        let idx = ids.firstIndex(of: targetId) ?? ids.endIndex
                        ids.insert(contentsOf: extracted, at: idx)
                    case .end:
                        ids.append(contentsOf: extracted)
                    }
                    onReorderAgents(ids)
                }
            } else {
                DraggableAgentCardsFallbackView(agents: agents, onReorderAgents: onReorderAgents)
            }
            #else
            DraggableAgentCardsFallbackView(agents: agents, onReorderAgents: onReorderAgents)
            #endif
        }
    }
}

private struct DraggableAgentCardsFallbackView: View {
    let agents: [AgentSnapshot]
    let onReorderAgents: ([AgentID]) -> Void

    @State private var targetedAgentID: AgentID?

    var body: some View {
        VStack(spacing: 8) {
            ForEach(agents) { agentSnap in
                AgentQuotaCardView(snapshot: agentSnap)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Color.accentColor.opacity(targetedAgentID == agentSnap.agent ? 0.75 : 0), lineWidth: 1.5)
                    )
                    .draggable(agentSnap.agent.rawValue)
                    .dropDestination(for: String.self) { droppedItems, _ in
                        guard let sourceRaw = droppedItems.first else { return false }
                        let sourceID = AgentID(rawValue: sourceRaw)
                        let targetID = agentSnap.agent
                        guard sourceID != targetID else { return false }
                        var ids = agents.map(\.agent)
                        guard let fromIndex = ids.firstIndex(of: sourceID),
                              let toIndex = ids.firstIndex(of: targetID) else {
                            return false
                        }
                        let moved = ids.remove(at: fromIndex)
                        ids.insert(moved, at: toIndex)
                        onReorderAgents(ids)
                        return true
                    } isTargeted: { isTargeted in
                        if isTargeted {
                            targetedAgentID = agentSnap.agent
                        } else if targetedAgentID == agentSnap.agent {
                            targetedAgentID = nil
                        }
                    }
            }
        }
    }
}

private struct AgentQuotaCardView: View {
    let snapshot: AgentSnapshot

    var body: some View {
        let desc = snapshot.descriptor
        let accent = desc.accentColor

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                AgentPillBadge(descriptor: desc)

                if let plan = snapshot.planLabel, !plan.isEmpty {
                    Text(plan)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }

                Spacer()

                if let tps = snapshot.activeTokensPerSec {
                    HStack(spacing: 3) {
                        Image(systemName: "bolt.fill")
                            .font(.caption2)
                        Text(TokenFormatter.speed(tps))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                    }
                    .foregroundStyle(accent)
                }

                if let url = desc.dashboardURL {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("在浏览器打开官方用量页面")
                }

                if let legacyURL = desc.legacyDashboardURL {
                    Button {
                        NSWorkspace.shared.open(legacyURL)
                    } label: {
                        Text("Cursor")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                    .help("打开原 Cursor 月度用量面板")
                }
            }

            if !snapshot.isDetected {
                Text(snapshot.statusNote ?? "未检测到本地数据")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 7) {
                    ForEach(snapshot.quotas) { q in
                        QuotaBarRow(quota: q, agentColor: accent)
                    }
                }

                if let note = snapshot.statusNote, !note.isEmpty {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(accent.opacity(0.18), lineWidth: 0.75)
        )
    }
}

// MARK: - Conversations Section & Rows (with macOS 27 Swipe Actions)

private struct ConversationsSectionView: View {
    @Bindable var store: UsageStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("对话消耗明细")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Text("点击展开 · 悬停或右键固定/复制")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

                Spacer()

                Toggle("含子 Agent", isOn: $store.showSubagents)
                    .toggleStyle(.checkbox)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            TimeFilterBarView(selectedFilter: store.timeFilter) { newFilter in
                store.timeFilter = newFilter
            }

            AgentFilterBarView(
                descriptors: store.agents.map(\.descriptor),
                selectedAgent: store.selectedAgent
            ) { newAgent in
                store.selectedAgent = newAgent
            }

            let sessions = store.visibleSessions
            if sessions.isEmpty {
                Text("当前筛选条件下暂无对话记录")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 18)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
            } else {
                LazyVStack(spacing: 6) {
                    ForEach(sessions) { session in
                        ConversationRowView(
                            session: session,
                            isExpanded: store.expandedSessionId == session.id,
                            isPinned: store.pinnedSessionId == session.id,
                            referenceNow: store.lastUpdatedAt,
                            onToggleExpand: {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    store.expandedSessionId = (store.expandedSessionId == session.id) ? nil : session.id
                                }
                            },
                            onTogglePin: { store.togglePinSession(session.id) },
                            onCopySummary: { store.copySessionSummary(session) }
                        )
                    }
                }
            }
        }
    }
}

private struct TimeFilterBarView: View {
    let selectedFilter: ConversationTimeFilter
    let onSelect: (ConversationTimeFilter) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(ConversationTimeFilter.allCases) { filter in
                let isSelected = selectedFilter == filter
                Button {
                    onSelect(filter)
                } label: {
                    Text(filter.label)
                        .font(.caption2.weight(isSelected ? .semibold : .regular))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            isSelected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05),
                            in: Capsule()
                        )
                        .foregroundStyle(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }
}

private struct AgentFilterBarView: View {
    let descriptors: [AgentDescriptor]
    let selectedAgent: AgentID?
    let onSelect: (AgentID?) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                AgentFilterChip(title: "全部", accent: .accentColor, isSelected: selectedAgent == nil) {
                    onSelect(nil)
                }
                ForEach(descriptors) { desc in
                    AgentFilterChip(
                        title: desc.displayName,
                        accent: desc.accentColor,
                        isSelected: selectedAgent == desc.id
                    ) {
                        onSelect(desc.id)
                    }
                }
            }
        }
    }
}

private struct AgentFilterChip: View {
    let title: String
    let accent: Color
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(isSelected ? accent.opacity(0.18) : Color.clear, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(Color.primary.opacity(isSelected ? 0 : 0.12), lineWidth: 0.6)
                )
                .foregroundStyle(isSelected ? AnyShapeStyle(accent) : AnyShapeStyle(.secondary))
        }
        .buttonStyle(.plain)
    }
}

private struct ConversationRowView: View {
    let session: ConversationSession
    let isExpanded: Bool
    let isPinned: Bool
    let referenceNow: Date
    let onToggleExpand: () -> Void
    let onTogglePin: () -> Void
    let onCopySummary: () -> Void

    @State private var isHovering = false
    @State private var didJustCopy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 6) {
                Circle()
                    .fill(session.isActive ? Color.green : session.agent.accentColor.opacity(0.65))
                    .frame(width: 6, height: 6)

                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }

                Text(session.title)
                    .font(.caption.weight(.medium))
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

                if isHovering || didJustCopy {
                    HStack(spacing: 4) {
                        Button(action: onTogglePin) {
                            Image(systemName: isPinned ? "pin.slash.fill" : "pin")
                                .font(.caption2)
                                .foregroundStyle(isPinned ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                                .padding(3)
                                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                        .help(isPinned ? "取消固定到悬浮窗" : "固定到悬浮窗")

                        Button {
                            onCopySummary()
                            didJustCopy = true
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1.2))
                                didJustCopy = false
                            }
                        } label: {
                            Image(systemName: didJustCopy ? "checkmark" : "doc.on.doc")
                                .font(.caption2)
                                .foregroundStyle(didJustCopy ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                                .padding(3)
                                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                        .help("复制 Token 摘要")
                    }
                }

                Text(TokenFormatter.compactTokens(session.tokens.totalTokens))
                    .font(.caption.bold().monospacedDigit())
            }

            HStack(spacing: 6) {
                AgentPillBadge(agent: session.agent, compact: true)

                Text(session.modelName)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()

                if let tps = session.displayTokensPerSec {
                    Text(TokenFormatter.speed(tps))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(session.agent.accentColor)
                }

                Text(TokenFormatter.relativeTime(from: session.lastActivityAt, now: referenceNow))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            if let fill = session.contextFillFraction,
               let used = session.contextUsedTokens,
               let limit = session.contextWindowLimit {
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
                ConversationDetailMetricsView(session: session)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(isExpanded ? 0.07 : (isHovering ? 0.055 : 0.035)), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture(perform: onToggleExpand)
        .contextMenu {
            Button(action: onTogglePin) {
                Label(isPinned ? "取消固定到悬浮窗" : "固定到悬浮窗", systemImage: isPinned ? "pin.slash" : "pin")
            }
            Button(action: onCopySummary) {
                Label("复制 Token 摘要", systemImage: "doc.on.doc")
            }
        }
    }
}

private struct ConversationDetailMetricsView: View {
    let session: ConversationSession

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                DetailStatChip(label: "新增输入", value: TokenFormatter.compactTokens(session.tokens.uncachedInput))
                DetailStatChip(label: "缓存读取", value: TokenFormatter.compactTokens(session.tokens.cacheRead))
                DetailStatChip(label: "输出", value: TokenFormatter.compactTokens(session.tokens.output))
                if let reas = session.tokens.reasoning {
                    DetailStatChip(label: "含思考", value: TokenFormatter.compactTokens(reas))
                }
            }
            HStack(spacing: 10) {
                DetailStatChip(label: "缓存命中率", value: TokenFormatter.percent(session.tokens.cacheHitRate * 100))
                DetailStatChip(label: "估算费用", value: TokenFormatter.costUSD(session.estimatedCostUSD))
                DetailStatChip(label: "轮次", value: "\(session.turnCount)")
                if let avg = session.averageTokensPerSec {
                    DetailStatChip(label: "均速", value: TokenFormatter.speed(avg))
                }
            }
        }
    }
}

private struct DetailStatChip: View {
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - 7-Day Trend Chart

private struct DailyTrendChartSection: View {
    let points: [DailyUsagePoint]
    let agents: [AgentSnapshot]

    private var chartDomainAndRange: (domain: [String], range: [Color]) {
        var seen = Set<String>()
        var domain: [String] = []
        var range: [Color] = []
        for snap in agents {
            let name = snap.descriptor.displayName
            if seen.insert(name).inserted {
                domain.append(name)
                range.append(snap.descriptor.accentColor)
            }
        }
        for pt in points {
            let desc = pt.agent.descriptor
            if seen.insert(desc.displayName).inserted {
                domain.append(desc.displayName)
                range.append(desc.accentColor)
            }
        }
        return (domain, range)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("近 7 天 Token 趋势")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if points.allSatisfy({ $0.tokens.totalTokens == 0 }) {
                Text("近 7 天暂无 Token 消耗数据")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
            } else {
                let scale = chartDomainAndRange
                Chart(points) { point in
                    BarMark(
                        x: .value("日期", shortDayLabel(point.dayKey)),
                        y: .value("Tokens", point.tokens.totalTokens)
                    )
                    .foregroundStyle(by: .value("Agent", point.agent.displayName))
                    .cornerRadius(2)
                }
                .chartForegroundStyleScale(domain: scale.domain, range: scale.range)
                .chartYAxis {
                    AxisMarks(position: .leading) { val in
                        AxisGridLine()
                        if let intVal = val.as(Int.self) {
                            AxisValueLabel(TokenFormatter.compactTokens(intVal))
                                .font(.caption2.monospacedDigit())
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks { _ in
                        AxisValueLabel()
                            .font(.caption2.monospacedDigit())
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
}

// MARK: - Footer Bar

private struct PopoverFooterBar: View {
    let lastUpdatedAt: Date

    var body: some View {
        HStack {
            HStack(spacing: 4) {
                Text("更新于")
                Text(lastUpdatedAt, format: .dateTime.hour().minute().second())
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.tertiary)

            Spacer()

            Button("退出") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}
