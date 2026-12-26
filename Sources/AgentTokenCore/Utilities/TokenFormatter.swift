import Foundation

public enum TokenFormatter {
    public static func compactTokens(_ count: Int) -> String {
        let absVal = abs(count)
        let sign = count < 0 ? "-" : ""
        switch absVal {
        case 1_000_000_000...:
            return String(format: "%@%.2fB", sign, Double(absVal) / 1_000_000_000.0)
        case 1_000_000...:
            return String(format: "%@%.2fM", sign, Double(absVal) / 1_000_000.0)
        case 10_000...:
            return String(format: "%@%.1fK", sign, Double(absVal) / 1_000.0)
        case 1_000...:
            return String(format: "%@%.2fK", sign, Double(absVal) / 1_000.0)
        default:
            return "\(count)"
        }
    }

    public static func costUSD(_ usd: Double) -> String {
        if usd < 0.01 && usd > 0 {
            return "<$0.01"
        }
        return String(format: "$%.2f", usd)
    }

    public static func speed(_ tokPerSec: Double?) -> String {
        guard let tokPerSec else { return "—" }
        if tokPerSec >= 100 {
            return String(format: "%.0f tok/s", tokPerSec)
        }
        return String(format: "%.1f tok/s", tokPerSec)
    }

    public static func percent(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.0f%%", value)
    }

    public static func countdown(to target: Date?, now: Date = Date()) -> String {
        guard let target else { return "—" }
        let delta = target.timeIntervalSince(now)
        if delta <= 0 {
            return "即将重置"
        }
        let totalMinutes = Int(delta / 60)
        let days = totalMinutes / (60 * 24)
        let hours = (totalMinutes % (60 * 24)) / 60
        let minutes = totalMinutes % 60
        if days > 0 {
            return "\(days)d \(hours)h"
        }
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        return "\(max(1, minutes))m"
    }

    public static func relativeTime(from date: Date, now: Date = Date()) -> String {
        let delta = max(0, now.timeIntervalSince(date))
        if delta < 45 { return "刚刚" }
        if delta < 3600 { return "\(Int(delta / 60))分钟前" }
        if delta < 86400 { return "\(Int(delta / 3600))小时前" }
        return "\(Int(delta / 86400))天前"
    }
}
