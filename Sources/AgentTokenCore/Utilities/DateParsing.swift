import Foundation

public enum DateParsing {
    /// Parses ISO-8601 strings with or without fractional seconds, or Unix timestamps (s / ms).
    public static func parseISO8601(_ string: String?) -> Date? {
        guard let raw = string?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: raw) {
            return d
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let d = plain.date(from: raw) {
            return d
        }
        return nil
    }

    public static func parseUnix(_ value: Double?) -> Date? {
        guard let value, value > 0 else { return nil }
        // Heuristic: > 10^11 is milliseconds
        let seconds = value > 100_000_000_000 ? value / 1000.0 : value
        return Date(timeIntervalSince1970: seconds)
    }

    public static func localDayKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }

    /// Computes the current monthly billing cycle [start, nextReset) for a given reset day (1...28).
    public static func currentMonthlyCycleRange(
        now: Date,
        cycleDay: Int,
        calendar: Calendar = .current
    ) -> (start: Date, nextReset: Date) {
        let clampedDay = min(28, max(1, cycleDay))
        let nowComps = calendar.dateComponents([.year, .month, .day], from: now)
        let year = nowComps.year ?? 2026
        let month = nowComps.month ?? 1
        let day = nowComps.day ?? 1

        var anchorComps = DateComponents()
        anchorComps.year = year
        anchorComps.month = month
        anchorComps.day = clampedDay
        anchorComps.hour = 0
        anchorComps.minute = 0
        anchorComps.second = 0

        let thisMonthAnchor = calendar.date(from: anchorComps) ?? now
        if day >= clampedDay {
            let nextReset = calendar.date(byAdding: .month, value: 1, to: thisMonthAnchor) ?? now.addingTimeInterval(30 * 86400)
            return (thisMonthAnchor, nextReset)
        } else {
            let prevStart = calendar.date(byAdding: .month, value: -1, to: thisMonthAnchor) ?? now.addingTimeInterval(-30 * 86400)
            return (prevStart, thisMonthAnchor)
        }
    }
}
