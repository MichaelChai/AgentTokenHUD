import Foundation

public enum DateParsing {
    /// Ultra-fast zero-allocation UTC ISO-8601 parser (`YYYY-MM-DDTHH:MM:SS[.sss]Z`),
    /// falling back to `ISO8601DateFormatter` only for non-Z offsets.
    public static func parseISO8601(_ string: String?) -> Date? {
        guard let raw = string, !raw.isEmpty else { return nil }
        if let fast = parseFastUTCISO8601(raw) {
            return fast
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let fast = parseFastUTCISO8601(trimmed) {
            return fast
        }
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: trimmed) {
            return d
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: trimmed)
    }

    /// Parses `YYYY-MM-DDTHH:MM:SSZ` or `YYYY-MM-DDTHH:MM:SS.fffffffffZ` directly from UTF-8 bytes.
    private static func parseFastUTCISO8601(_ s: String) -> Date? {
        let bytes = Array(s.utf8)
        let n = bytes.count
        guard n >= 20,
              bytes[4] == 45, bytes[7] == 45,        // '-'
              (bytes[10] == 84 || bytes[10] == 32),  // 'T' or ' '
              bytes[13] == 58, bytes[16] == 58,      // ':'
              bytes[n - 1] == 90 else {              // 'Z'
            return nil
        }

        func digit(_ idx: Int) -> Int? {
            let b = bytes[idx]
            guard b >= 48 && b <= 57 else { return nil }
            return Int(b - 48)
        }
        func two(_ idx: Int) -> Int? {
            guard let a = digit(idx), let b = digit(idx + 1) else { return nil }
            return a * 10 + b
        }
        func four(_ idx: Int) -> Int? {
            guard let hi = two(idx), let lo = two(idx + 2) else { return nil }
            return hi * 100 + lo
        }

        guard let year = four(0),
              let month = two(5), (1...12).contains(month),
              let day = two(8), (1...31).contains(day),
              let hour = two(11), (0...23).contains(hour),
              let minute = two(14), (0...59).contains(minute),
              let second = two(17), (0...60).contains(second) else {
            return nil
        }

        var fracSeconds = 0.0
        if n > 20 {
            guard bytes[19] == 46 else { return nil } // '.'
            var scale = 0.1
            for i in 20..<(n - 1) {
                guard let d = digit(i) else { return nil }
                fracSeconds += Double(d) * scale
                scale *= 0.1
            }
        }

        // Howard Hinnant's civil-to-days algorithm (days since 1970-01-01)
        let y = year - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mAdj = month + (month > 2 ? -3 : 9)
        let doy = (153 * mAdj + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146_097 + doe - 719_468

        let epochSeconds = Double(days) * 86_400.0
            + Double(hour * 3600 + minute * 60 + second)
            + fracSeconds
        return Date(timeIntervalSince1970: epochSeconds)
    }

    /// Fast extraction of `"<key>":"<iso8601>"` from a raw JSONL line without full JSON deserialization.
    public static func extractJSONDateField(_ key: String, from line: Substring) -> Date? {
        let needle = "\"\(key)\":\""
        guard let startRange = line.range(of: needle) else { return nil }
        let after = line[startRange.upperBound...]
        guard let endQuote = after.firstIndex(of: "\"") else { return nil }
        let slice = String(after[..<endQuote])
        return parseISO8601(slice)
    }

    public static func parseUnix(_ value: Double?) -> Date? {
        guard let value, value > 0 else { return nil }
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

extension Collection where Element == UInt8 {
    /// Zero-Unicode-normalization raw byte search for ASCII needles.
    @inlinable
    func containsASCII(_ needle: StaticString) -> Bool {
        let needleCount = needle.utf8CodeUnitCount
        guard needleCount > 0 else { return true }
        let hay = Array(self)
        guard hay.count >= needleCount else { return false }
        let limit = hay.count - needleCount
        return needle.withUTF8Buffer { nBuf in
            let first = nBuf[0]
            for i in 0...limit {
                if hay[i] == first {
                    var matched = true
                    for j in 1..<needleCount {
                        if hay[i + j] != nBuf[j] {
                            matched = false
                            break
                        }
                    }
                    if matched { return true }
                }
            }
            return false
        }
    }
}
