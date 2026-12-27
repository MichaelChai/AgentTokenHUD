import AgentTokenCore
import SwiftUI

extension Color {
    /// Parses a `#RRGGBB` or `RRGGBB` hex string into a SwiftUI `Color`.
    init(hex: String, fallback: Color = .accentColor) {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6, let rgb = UInt64(cleaned, radix: 16) else {
            self = fallback
            return
        }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        self = Color(red: r, green: g, blue: b)
    }
}

extension AgentDescriptor {
    var accentColor: Color {
        Color(hex: accentHex)
    }
}

extension AgentID {
    var descriptor: AgentDescriptor {
        AgentRegistry.shared.descriptor(for: self)
    }

    var displayName: String { descriptor.displayName }
    var shortName: String { descriptor.shortName }
    var symbolName: String { descriptor.symbolName }
    var accentColor: Color { descriptor.accentColor }
}

enum ThemeHelpers {
    static func quotaColor(remainingPercent: Double?) -> Color {
        guard let rem = remainingPercent else { return .secondary }
        if rem <= 15 { return .red }
        if rem <= 35 { return .orange }
        return .green
    }

    static func contextColor(fraction: Double) -> Color {
        if fraction >= 0.85 { return .red }
        if fraction >= 0.65 { return .orange }
        return .blue
    }
}

struct AgentPillBadge: View {
    let descriptor: AgentDescriptor
    var compact: Bool = false

    init(descriptor: AgentDescriptor, compact: Bool = false) {
        self.descriptor = descriptor
        self.compact = compact
    }

    init(agent: AgentID, compact: Bool = false) {
        self.descriptor = agent.descriptor
        self.compact = compact
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: descriptor.symbolName)
                .font(.system(size: compact ? 9 : 10, weight: .semibold))
            Text(compact ? descriptor.shortName : descriptor.displayName)
                .font(.system(size: compact ? 10 : 11, weight: .semibold))
        }
        .foregroundStyle(descriptor.accentColor)
        .padding(.horizontal, compact ? 5 : 7)
        .padding(.vertical, 2)
        .background(descriptor.accentColor.opacity(0.14), in: Capsule())
    }
}

struct QuotaBarRow: View {
    let quota: QuotaWindow
    let agentColor: Color
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(compact ? quota.windowType.shortLabel : quota.displayTitle)
                    .font(.system(size: compact ? 10 : 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if !compact {
                    Text(quota.source.badgeText)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 3))

                    if let sampled = quota.sampledAt, Date().timeIntervalSince(sampled) >= 3600 {
                        Text("快照 \(TokenFormatter.relativeTime(from: sampled))")
                            .font(.system(size: 9))
                            .foregroundStyle(.orange)
                    }
                }

                Spacer(minLength: 4)

                if let rem = quota.remainingPercent {
                    Text("余 \(TokenFormatter.percent(rem))")
                        .font(.system(size: compact ? 10 : 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ThemeHelpers.quotaColor(remainingPercent: rem))
                } else {
                    Text(TokenFormatter.compactTokens(quota.localTokensInWindow))
                        .font(.system(size: compact ? 10 : 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)
                }

                if let reset = quota.resetsAt {
                    Text("· \(TokenFormatter.countdown(to: reset))")
                        .font(.system(size: compact ? 9 : 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }

            if let used = quota.usedPercent {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(ThemeHelpers.quotaColor(remainingPercent: quota.remainingPercent))
                            .frame(width: max(2, geo.size.width * CGFloat(min(1.0, max(0.0, used / 100.0)))))
                    }
                }
                .frame(height: compact ? 4 : 5)

                if !compact && quota.willExhaustBeforeReset, let exhaust = quota.projectedExhaustionAt {
                    HStack(spacing: 4) {
                        Image(systemName: "flame.fill")
                            .font(.system(size: 9))
                        Text("按当前速率预计 \(TokenFormatter.countdown(to: exhaust)) 后耗尽（早于重置）")
                            .font(.system(size: 9.5))
                    }
                    .foregroundStyle(.orange)
                }
            } else if !compact {
                HStack(spacing: 6) {
                    Text("本地累计：\(TokenFormatter.compactTokens(quota.localTokensInWindow)) tokens")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                    if quota.localCostUSD > 0 {
                        Text("≈ \(TokenFormatter.costUSD(quota.localCostUSD))")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }
}
