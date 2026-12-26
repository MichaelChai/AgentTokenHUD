import AgentTokenCore
import SwiftUI

/// Always-on-top Floating HUD supporting both Compact Pill mode (`胶囊条`) and Expanded Mini Card mode (`迷你卡片`).
public struct FloatingHUDView: View {
    @Bindable var store: UsageStore
    @State private var isHovering = false

    public init(store: UsageStore) {
        self.store = store
    }

    public var body: some View {
        Group {
            switch store.settings.hudDisplayMode {
            case .pill:
                pillView
            case .card:
                cardView
            }
        }
        .onHover { hovering in
            isHovering = hovering
        }
    }

    // MARK: - Mode 1: Compact Pill (胶囊条)

    private var pillView: some View {
        let recent = store.snapshot.mostRecentActiveSession
        let lowest = store.snapshot.lowestQuotaAcrossAgents

        return HStack(spacing: 8) {
            Circle()
                .fill(recent?.isActive == true ? Color.green : (recent?.agent.accentColor ?? .secondary))
                .frame(width: 7, height: 7)

            if let recent {
                Text(recent.agent.shortName)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(recent.agent.accentColor)

                Text(shortModelName(recent.modelName))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .lineLimit(1)

                Text(TokenFormatter.compactTokens(recent.tokens.totalTokens))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary)

                if let tps = recent.displayTokensPerSec {
                    Text("· \(TokenFormatter.speed(tps))")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(recent.agent.accentColor)
                }
            } else {
                Text("AgentTokenHUD")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            if let (qAgent, qWindow) = lowest, let rem = qWindow.remainingPercent {
                Divider().frame(height: 12)
                Text("\(qAgent.shortName)\(qWindow.windowType.shortLabel)余\(Int(rem.rounded()))%")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ThemeHelpers.quotaColor(remainingPercent: rem))
            }

            if isHovering && !store.settings.hudClickThrough {
                Divider().frame(height: 12)
                Button {
                    store.toggleHUDMode()
                } label: {
                    Image(systemName: "rectangle.expand.vertical")
                        .font(.system(size: 10))
                }
                .buttonStyle(.plain)
                .help("展开为迷你卡片")

                Button {
                    store.toggleFloatingHUD()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .buttonStyle(.plain)
                .help("隐藏悬浮窗（可在菜单栏随时重新开启）")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .padding(6)
    }

    // MARK: - Mode 2: Expanded Mini Card (迷你卡片)

    private var cardView: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Card Header
            HStack(spacing: 6) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tint)
                Text("Agent 实时监控")
                    .font(.system(size: 11.5, weight: .semibold))

                Spacer()

                Text("今日 \(TokenFormatter.compactTokens(store.snapshot.totalTodayTokens.totalTokens))")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)

                if !store.settings.hudClickThrough {
                    Button {
                        store.toggleHUDMode()
                    } label: {
                        Image(systemName: "rectangle.compress.vertical")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("折叠为胶囊条")

                    Button {
                        store.toggleFloatingHUD()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("隐藏悬浮窗")
                }
            }

            Divider()

            // Compact 3-Agent Quotas
            VStack(spacing: 6) {
                ForEach(store.snapshot.agents) { snap in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            AgentPillBadge(agent: snap.agent, compact: true)
                            if let tps = snap.activeTokensPerSec {
                                Text(TokenFormatter.speed(tps))
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(snap.agent.accentColor)
                            }
                            Spacer()
                            Text("今 \(TokenFormatter.compactTokens(snap.todayTokens.totalTokens))")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }

                        if snap.isDetected {
                            ForEach(snap.quotas.prefix(2)) { q in
                                QuotaBarRow(quota: q, agentColor: snap.agent.accentColor, compact: true)
                            }
                        } else {
                            Text("未检测到日志")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }

            // Top 3 Recent Active Sessions
            let topSessions = Array(store.snapshot.allSessionsSorted.filter { !$0.isSubagent }.prefix(3))
            if !topSessions.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("最近活跃对话")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)

                    ForEach(topSessions) { s in
                        HStack(spacing: 5) {
                            Circle()
                                .fill(s.isActive ? Color.green : s.agent.accentColor.opacity(0.6))
                                .frame(width: 5, height: 5)
                            Text(s.agent.shortName)
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(s.agent.accentColor)
                            Text(shortModelName(s.modelName))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            Text(TokenFormatter.compactTokens(s.tokens.totalTokens))
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            if let tps = s.displayTokensPerSec {
                                Text(TokenFormatter.speed(tps))
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(s.agent.accentColor)
                            }
                        }
                    }
                }
            }
        }
        .padding(11)
        .frame(width: 308)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 13))
        .overlay(
            RoundedRectangle(cornerRadius: 13)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.22), radius: 12, y: 4)
        .padding(6)
    }

    private func shortModelName(_ name: String) -> String {
        if name.count <= 20 { return name }
        return String(name.prefix(19)) + "…"
    }
}
