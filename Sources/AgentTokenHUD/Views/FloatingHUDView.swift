import AgentTokenCore
import SwiftUI

/// Always-on-top Floating HUD supporting both Compact Pill (`胶囊条`) and Expanded Mini Card (`迷你卡片`) modes.
/// Structured as separate narrow-input views so idle polls trigger zero redundant invalidations.
public struct FloatingHUDView: View {
    let store: UsageStore

    public init(store: UsageStore) {
        self.store = store
    }

    public var body: some View {
        switch store.hudDisplayMode {
        case .pill:
            FloatingHUDPillView(
                session: store.primaryHUDSession,
                isPinned: store.pinnedSessionId != nil && store.pinnedSessionId == store.primaryHUDSession?.id,
                lowestQuota: store.lowestQuota,
                clickThrough: store.hudClickThrough,
                onToggleMode: { store.toggleHUDMode() },
                onHideHUD: { store.toggleFloatingHUD() }
            )
        case .card:
            FloatingHUDCardView(
                agents: store.agents,
                topSessions: store.topActiveSessions,
                pinnedSessionId: store.pinnedSessionId,
                todayTotalTokens: store.todayTotalTokens,
                clickThrough: store.hudClickThrough,
                onToggleMode: { store.toggleHUDMode() },
                onHideHUD: { store.toggleFloatingHUD() }
            )
        }
    }
}

// MARK: - Mode 1: Compact Pill (胶囊条)

private struct FloatingHUDPillView: View {
    let session: ConversationSession?
    let isPinned: Bool
    let lowestQuota: LowestQuotaSummary?
    let clickThrough: Bool
    let onToggleMode: () -> Void
    let onHideHUD: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(session?.isActive == true ? Color.green : (session?.agent.accentColor ?? .secondary))
                .frame(width: 7, height: 7)

            if isPinned {
                Image(systemName: "pin.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            if let session {
                Text(session.agent.shortName)
                    .font(.caption2.bold())
                    .foregroundStyle(session.agent.accentColor)

                Text(shortModelName(session.modelName))
                    .font(.caption.weight(.medium).monospaced())
                    .lineLimit(1)

                Text(TokenFormatter.compactTokens(session.tokens.totalTokens))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)

                if let tps = session.displayTokensPerSec {
                    Text("· \(TokenFormatter.speed(tps))")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(session.agent.accentColor)
                }
            } else {
                Text("AgentTokenHUD")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            if let lowestQuota {
                Divider().frame(height: 12)
                Text("\(lowestQuota.agent.shortName)\(lowestQuota.windowType.shortLabel)余\(Int(lowestQuota.remainingPercent.rounded()))%")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(ThemeHelpers.quotaColor(remainingPercent: lowestQuota.remainingPercent))
            }

            if !clickThrough {
                Divider().frame(height: 12)
                HStack(spacing: 6) {
                    Button(action: onToggleMode) {
                        Image(systemName: "rectangle.expand.vertical")
                            .font(.caption2)
                    }
                    .buttonStyle(.plain)
                    .help("展开为迷你卡片")

                    Button(action: onHideHUD) {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .help("隐藏悬浮窗（可在菜单栏随时重新开启）")
                }
                .opacity(isHovering ? 0.95 : 0.42)
                .animation(.easeInOut(duration: 0.15), value: isHovering)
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
        .onHover { isHovering = $0 }
    }

    private func shortModelName(_ name: String) -> String {
        name.count <= 20 ? name : String(name.prefix(19)) + "…"
    }
}

// MARK: - Mode 2: Expanded Mini Card (迷你卡片)

private struct FloatingHUDCardView: View {
    let agents: [AgentSnapshot]
    let topSessions: [ConversationSession]
    let pinnedSessionId: String?
    let todayTotalTokens: Int
    let clickThrough: Bool
    let onToggleMode: () -> Void
    let onHideHUD: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tint)
                Text("Agent 实时监控")
                    .font(.caption.weight(.semibold))

                Spacer()

                Text("今日 \(TokenFormatter.compactTokens(todayTotalTokens))")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)

                if !clickThrough {
                    Button(action: onToggleMode) {
                        Image(systemName: "rectangle.compress.vertical")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("折叠为胶囊条")

                    Button(action: onHideHUD) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("隐藏悬浮窗")
                }
            }

            Divider()

            VStack(spacing: 6) {
                ForEach(agents) { snap in
                    FloatingHUDAgentRow(snapshot: snap)
                }
            }

            if !topSessions.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("最近活跃对话")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ForEach(topSessions) { session in
                        FloatingHUDCompactSessionRow(
                            session: session,
                            isPinned: pinnedSessionId == session.id
                        )
                    }
                }
            }
        }
        .padding(11)
        .frame(width: 312)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 13))
        .overlay(
            RoundedRectangle(cornerRadius: 13)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.22), radius: 12, y: 4)
        .padding(6)
    }
}

private struct FloatingHUDAgentRow: View {
    let snapshot: AgentSnapshot

    var body: some View {
        let desc = snapshot.descriptor
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                AgentPillBadge(descriptor: desc, compact: true)
                if let tps = snapshot.activeTokensPerSec {
                    Text(TokenFormatter.speed(tps))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(desc.accentColor)
                }
                Spacer()
                Text("今 \(TokenFormatter.compactTokens(snapshot.todayTokens.totalTokens))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if snapshot.isDetected {
                ForEach(snapshot.quotas.prefix(2)) { q in
                    QuotaBarRow(quota: q, agentColor: desc.accentColor, compact: true)
                }
            } else {
                Text("未检测到日志")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

private struct FloatingHUDCompactSessionRow: View {
    let session: ConversationSession
    let isPinned: Bool

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(session.isActive ? Color.green : session.agent.accentColor.opacity(0.6))
                .frame(width: 5, height: 5)

            if isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 8.5))
                    .foregroundStyle(.orange)
            }

            Text(session.agent.shortName)
                .font(.caption2.bold())
                .foregroundStyle(session.agent.accentColor)

            Text(shortModelName(session.modelName))
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            Text(TokenFormatter.compactTokens(session.tokens.totalTokens))
                .font(.caption2.weight(.semibold).monospacedDigit())

            if let tps = session.displayTokensPerSec {
                Text(TokenFormatter.speed(tps))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(session.agent.accentColor)
            }
        }
    }

    private func shortModelName(_ name: String) -> String {
        name.count <= 18 ? name : String(name.prefix(17)) + "…"
    }
}
