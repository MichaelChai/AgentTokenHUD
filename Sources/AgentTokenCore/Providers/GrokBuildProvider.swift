import Foundation
import SQLite3

/// Strictly read-only specialized SQLite adapter for Grok Build (formerly Cursor):
/// 1. Legacy / bridged Cursor Desktop SQLite (`state.vscdb` -> `cursorDiskKV` `composerData:*` / `bubbleId:*`)
/// 2. Grok Build Desktop daemon metadata (`~/.grok/agent-host-daemon/sessions/*/session.sqlite`)
/// 3. Optional official Cursor/Grok Build Teams Admin API (when user supplies an Admin API Key)
/// Note: Grok Build TUI (`~/.grok/sessions/**/updates.jsonl`) is handled by the declarative `grok-tui` template.
public actor GrokBuildProvider: AgentProvider {
    public nonisolated let agentID: AgentID = .grokBuild
    public nonisolated let descriptor: AgentDescriptor = .grokBuild

    public nonisolated func watchedPaths(for settings: MonitorSettings) -> [String] {
        [
            settings.resolvedGrokRootDir.path,
            settings.resolvedCursorStateDB.deletingLastPathComponent().path
        ]
    }

    private struct CachedSQLiteResult {
        var mtime: Date
        var size: UInt64
        var sessions: [ConversationSession]
        var turns: [TurnUsageEvent]
    }

    private struct CachedAdminAPISummary {
        var fetchedAt: Date
        var monthlyTokens: Int
        var monthlyCostUSD: Double
    }

    private var stateDBCache: CachedSQLiteResult?
    private var adminAPICache: CachedAdminAPISummary?

    public init() {}

    public func collect(settings: MonitorSettings, now: Date = Date()) async -> ProviderCollectResult {
        let fm = FileManager.default
        let grokRoot = settings.resolvedGrokRootDir
        let cursorDB = settings.resolvedCursorStateDB

        let hasGrokRoot = fm.fileExists(atPath: grokRoot.path)
        let hasCursorDB = fm.fileExists(atPath: cursorDB.path)

        guard hasGrokRoot || hasCursorDB else {
            return ProviderCollectResult(
                agent: .grokBuild,
                isDetected: false,
                statusNote: "未检测到 Grok Build / Cursor 本地数据目录"
            )
        }

        var mergedSessions: [String: ConversationSession] = [:]
        var allTurns: [TurnUsageEvent] = []

        // 1) Cursor / Grok Build Desktop `state.vscdb` (strictly read-only!)
        if hasCursorDB {
            let dbParsed = readCursorStateDBIfChanged(at: cursorDB, now: now)
            for s in dbParsed.sessions { mergedSessions[s.id] = s }
            allTurns.append(contentsOf: dbParsed.turns)
        }

        // 2) Grok Build Desktop daemon sessions (`~/.grok/agent-host-daemon/sessions/*/session.sqlite`)
        let daemonSessionsDir = grokRoot.appendingPathComponent("agent-host-daemon/sessions", isDirectory: true)
        if fm.fileExists(atPath: daemonSessionsDir.path) {
            let daemonSessions = scanDaemonSessions(in: daemonSessionsDir, now: now)
            for s in daemonSessions {
                if mergedSessions[s.id] == nil {
                    mergedSessions[s.id] = s
                }
            }
        }

        // 4) Optional official Teams/Enterprise Admin API (read-only)
        var quotaSignals: [ProviderQuotaSignal] = []
        if !settings.grokAdminAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let admin = await fetchAdminMonthlyUsageIfNeeded(apiKey: settings.grokAdminAPIKey, settings: settings, now: now) {
                let (_, nextReset) = DateParsing.currentMonthlyCycleRange(now: now, cycleDay: settings.grokBillingCycleDay)
                let usedPct: Double? = settings.grokMonthlyBudgetTokens > 0
                    ? min(100.0, Double(admin.monthlyTokens) / Double(settings.grokMonthlyBudgetTokens) * 100.0)
                    : nil
                quotaSignals.append(ProviderQuotaSignal(
                    windowType: .monthly,
                    labelSuffix: "Teams API",
                    usedPercent: usedPct,
                    resetsAt: nextReset,
                    source: .officialAPI,
                    note: "Teams Admin API 月度用量：\(TokenFormatter.compactTokens(admin.monthlyTokens)) (\(TokenFormatter.costUSD(admin.monthlyCostUSD)))"
                ))
            }
        }

        var sessions = Array(mergedSessions.values).map { s -> ConversationSession in
            var copy = s
            copy.isActive = now.timeIntervalSince(copy.lastActivityAt) <= 180
            return copy
        }
        sessions.sort { $0.lastActivityAt > $1.lastActivityAt }

        let planLabel: String
        let statusNote: String
        switch settings.grokPlanMode {
        case .legacyCursorMonthly:
            planLabel = "原 Cursor 按月套餐"
            statusNote = "按每月 \(settings.grokBillingCycleDay) 日重置统计（个人版无官方只读配额 API，可点开网页核对官方余额）"
        case .xSubscriptionWeekly:
            planLabel = "X 订阅周额度池"
            statusNote = "本地 7 天滚动统计（个人版无官方只读配额 API，可点开网页核对官方余额）"
        }

        return ProviderCollectResult(
            agent: .grokBuild,
            isDetected: true,
            planLabel: planLabel,
            statusNote: statusNote,
            sessions: sessions,
            turns: allTurns,
            quotaSignals: quotaSignals
        )
    }

    // MARK: - 1. Grok Build TUI `updates.jsonl`

    private func scanTUISessions(in dir: URL, now: Date) -> (sessions: [ConversationSession], turns: [TurnUsageEvent]) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ([], [])
        }

        var sessions: [ConversationSession] = []
        var turns: [TurnUsageEvent] = []

        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            guard name == "updates.jsonl" || name == "unified.jsonl" else { continue }
            let sessionId = url.deletingLastPathComponent().lastPathComponent
            guard let raw = try? String(contentsOf: url, encoding: .utf8) else { continue }

            let summaryURL = url.deletingLastPathComponent().appendingPathComponent("summary.json")
            var summaryTitle: String?
            if let sData = try? Data(contentsOf: summaryURL),
               let sObj = try? JSONSerialization.jsonObject(with: sData) as? [String: Any] {
                summaryTitle = (sObj["title"] as? String) ?? (sObj["name"] as? String)
            }

            let parsed = Self.parseTUIUpdatesJSONL(raw, sessionId: sessionId, fallbackTitle: summaryTitle, now: now)
            if let s = parsed.session { sessions.append(s) }
            turns.append(contentsOf: parsed.turns)
        }
        return (sessions, turns)
    }

    public static func parseTUIUpdatesJSONL(
        _ content: String,
        sessionId: String,
        fallbackTitle: String? = nil,
        now: Date = Date()
    ) -> (session: ConversationSession?, turns: [TurnUsageEvent]) {
        var turns: [TurnUsageEvent] = []
        var totalTokens = TokenBreakdown.zero
        var totalCost = 0.0
        var latestModel = "Grok Build"
        var title = fallbackTitle
        var startedAt: Date?
        var lastActivityAt: Date?
        var lastEventTime: Date?
        var speeds: [Double] = []
        var latestSpeed: Double?

        for (idx, line) in content.split(separator: "\n", omittingEmptySubsequences: true).enumerated() {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            let ts = DateParsing.parseISO8601(obj["timestamp"] as? String)
                ?? DateParsing.parseISO8601(obj["createdAt"] as? String)
                ?? DateParsing.parseUnix((obj["timestampMs"] as? NSNumber)?.doubleValue)

            if let ts {
                if startedAt == nil || ts < startedAt! { startedAt = ts }
                if lastActivityAt == nil || ts > lastActivityAt! { lastActivityAt = ts }
            }

            if title == nil, let prompt = (obj["prompt"] as? String) ?? (obj["userMessage"] as? String) {
                let clean = prompt.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    title = clean.count <= 48 ? clean : String(clean.prefix(48)) + "…"
                }
            }

            if let m = (obj["model"] as? String) ?? (obj["modelName"] as? String), !m.isEmpty {
                latestModel = m
            }

            let usageDict = (obj["tokenUsage"] as? [String: Any])
                ?? (obj["usage"] as? [String: Any])
                ?? (obj["tokens"] as? [String: Any])

            guard let usage = usageDict else {
                if let ts { lastEventTime = ts }
                continue
            }

            let inTok = (usage["inputTokens"] as? Int) ?? (usage["input_tokens"] as? Int) ?? 0
            let cacheRead = (usage["cacheReadTokens"] as? Int) ?? (usage["cached_input_tokens"] as? Int) ?? (usage["cacheRead"] as? Int) ?? 0
            let cacheWrite = (usage["cacheWriteTokens"] as? Int) ?? (usage["cache_write_input_tokens"] as? Int) ?? (usage["cacheWrite"] as? Int) ?? 0
            let outTok = (usage["outputTokens"] as? Int) ?? (usage["output_tokens"] as? Int) ?? 0
            let reasoning = (usage["reasoningTokens"] as? Int) ?? (usage["reasoning_output_tokens"] as? Int)

            guard inTok > 0 || cacheRead > 0 || outTok > 0 else { continue }

            let uncached = max(0, inTok >= cacheRead ? inTok - cacheRead : inTok)
            let breakdown = TokenBreakdown(
                uncachedInput: uncached,
                cacheRead: cacheRead,
                cacheWrite: cacheWrite,
                output: outTok,
                reasoning: reasoning
            )

            var durationSec: Double?
            var confidence: SpeedConfidence = .unavailable
            if let ms = (obj["durationMs"] as? NSNumber)?.doubleValue ?? (obj["duration_ms"] as? NSNumber)?.doubleValue, ms >= 250 {
                durationSec = ms / 1000.0
                confidence = .exact
            } else if let ts, let prev = lastEventTime {
                let d = ts.timeIntervalSince(prev)
                if d >= 0.25 && d <= 600 {
                    durationSec = d
                    confidence = .timestampDerived
                }
            }
            if let ts { lastEventTime = ts }

            let turn = TurnUsageEvent(
                id: "grok-tui:\(sessionId)#\(idx)",
                agent: .grokBuild,
                sessionId: sessionId,
                timestamp: ts ?? lastActivityAt ?? now,
                modelName: latestModel,
                tokens: breakdown,
                durationSeconds: durationSec,
                speedConfidence: confidence,
                isCheckpoint: false
            )
            turns.append(turn)
            totalTokens = totalTokens + breakdown
            totalCost += PricingTable.estimateCostUSD(tokens: breakdown, modelName: latestModel, agent: .grokBuild)
            if let tps = turn.tokensPerSecond {
                speeds.append(tps)
                latestSpeed = tps
            }
        }

        guard !turns.isEmpty, let start = startedAt, let last = lastActivityAt else {
            return (nil, [])
        }

        let avgSpeed = speeds.isEmpty ? nil : speeds.reduce(0, +) / Double(speeds.count)
        let session = ConversationSession(
            id: "grokBuild:\(sessionId)",
            agent: .grokBuild,
            title: title ?? "Grok TUI \(String(sessionId.prefix(8)))",
            modelName: latestModel,
            startedAt: start,
            lastActivityAt: last,
            tokens: totalTokens,
            estimatedCostUSD: totalCost,
            latestTokensPerSec: latestSpeed,
            averageTokensPerSec: avgSpeed,
            speedConfidence: latestSpeed != nil ? .timestampDerived : .unavailable,
            turnCount: turns.count,
            contextUsedTokens: nil,
            contextWindowLimit: PricingTable.defaultContextLimit(for: latestModel, agent: .grokBuild),
            isActive: false,
            isSubagent: false
        )
        return (session, turns)
    }

    // MARK: - 2. Cursor / Grok Build Desktop `state.vscdb` (Read-Only SQLite)

    private func readCursorStateDBIfChanged(at dbURL: URL, now: Date) -> (sessions: [ConversationSession], turns: [TurnUsageEvent]) {
        let attrs = try? FileManager.default.attributesOfItem(atPath: dbURL.path)
        let mtime = (attrs?[.modificationDate] as? Date) ?? Date.distantPast
        let size = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0

        if let cached = stateDBCache, cached.mtime == mtime, cached.size == size {
            return (cached.sessions, cached.turns)
        }

        let parsed = Self.parseCursorStateDB(at: dbURL, now: now)
        stateDBCache = CachedSQLiteResult(mtime: mtime, size: size, sessions: parsed.sessions, turns: parsed.turns)
        return parsed
    }

    public static func parseCursorStateDB(at dbURL: URL, now: Date = Date()) -> (sessions: [ConversationSession], turns: [TurnUsageEvent]) {
        var db: OpaquePointer?
        let openFlags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(dbURL.path, &db, openFlags, nil) == SQLITE_OK, let db else {
            return ([], [])
        }
        defer { sqlite3_close(db) }

        sqlite3_busy_timeout(db, 200)
        sqlite3_exec(db, "PRAGMA query_only = ON;", nil, nil, nil)

        struct ComposerMeta {
            var title: String
            var modelName: String?
            var createdAt: Date?
            var updatedAt: Date?
        }

        var composers: [String: ComposerMeta] = [:]

        // Load composerData:* metadata
        let compSQL = "SELECT key, value FROM cursorDiskKV WHERE key LIKE 'composerData:%';"
        var compStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, compSQL, -1, &compStmt, nil) == SQLITE_OK, let compStmt {
            defer { sqlite3_finalize(compStmt) }
            while sqlite3_step(compStmt) == SQLITE_ROW {
                guard let keyCStr = sqlite3_column_text(compStmt, 0),
                      let valBytes = sqlite3_column_blob(compStmt, 1) else { continue }
                let key = String(cString: keyCStr)
                let valLen = Int(sqlite3_column_bytes(compStmt, 1))
                let data = Data(bytes: valBytes, count: valLen)
                guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

                let compId = String(key.dropFirst("composerData:".count))
                let name = (obj["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let modelCfg = obj["modelConfig"] as? [String: Any]
                let modelName = (modelCfg?["modelName"] as? String) ?? (obj["modelName"] as? String)
                let created = DateParsing.parseUnix((obj["createdAt"] as? NSNumber)?.doubleValue)
                    ?? DateParsing.parseISO8601(obj["createdAt"] as? String)
                let updated = DateParsing.parseUnix((obj["lastUpdatedAt"] as? NSNumber)?.doubleValue)
                    ?? DateParsing.parseISO8601(obj["lastUpdatedAt"] as? String)

                composers[compId] = ComposerMeta(
                    title: (name?.isEmpty == false ? name! : "Cursor 对话 \(String(compId.prefix(8)))"),
                    modelName: modelName,
                    createdAt: created,
                    updatedAt: updated
                )
            }
        }

        // Load bubbleId:<composerId>:<bubbleId> assistant bubbles with tokenCount
        struct BubbleAcc {
            var turns: [TurnUsageEvent] = []
            var tokens: TokenBreakdown = .zero
            var cost: Double = 0
            var latestModel: String?
            var startedAt: Date?
            var lastActivityAt: Date?
            var speeds: [Double] = []
            var latestSpeed: Double?
        }

        var accByComposer: [String: BubbleAcc] = [:]
        let bubbleSQL = "SELECT key, value FROM cursorDiskKV WHERE key LIKE 'bubbleId:%';"
        var bubbleStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, bubbleSQL, -1, &bubbleStmt, nil) == SQLITE_OK, let bubbleStmt {
            defer { sqlite3_finalize(bubbleStmt) }
            while sqlite3_step(bubbleStmt) == SQLITE_ROW {
                guard let keyCStr = sqlite3_column_text(bubbleStmt, 0),
                      let valBytes = sqlite3_column_blob(bubbleStmt, 1) else { continue }
                let key = String(cString: keyCStr)
                let parts = key.split(separator: ":", maxSplits: 2)
                guard parts.count == 3 else { continue }
                let compId = String(parts[1])
                let bubbleId = String(parts[2])

                let valLen = Int(sqlite3_column_bytes(bubbleStmt, 1))
                let data = Data(bytes: valBytes, count: valLen)
                guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

                guard let tc = obj["tokenCount"] as? [String: Any] else { continue }
                let inTok = (tc["inputTokens"] as? Int) ?? 0
                let outTok = (tc["outputTokens"] as? Int) ?? 0
                let cacheRead = (tc["cacheReadTokens"] as? Int) ?? 0
                guard inTok > 0 || outTok > 0 || cacheRead > 0 else { continue }

                let modelInfo = obj["modelInfo"] as? [String: Any]
                let modelName = (modelInfo?["modelName"] as? String)
                    ?? (obj["modelName"] as? String)
                    ?? composers[compId]?.modelName
                    ?? "Cursor Model"

                let createdAt = DateParsing.parseISO8601(obj["createdAt"] as? String)
                    ?? DateParsing.parseUnix((obj["createdAt"] as? NSNumber)?.doubleValue)
                    ?? composers[compId]?.updatedAt
                    ?? composers[compId]?.createdAt
                    ?? now

                var durationSec: Double?
                var confidence: SpeedConfidence = .unavailable
                if let timing = obj["timingInfo"] as? [String: Any],
                   let startMs = (timing["clientStartTime"] as? NSNumber)?.doubleValue,
                   let endMs = (timing["clientEndTime"] as? NSNumber)?.doubleValue,
                   endMs > startMs {
                    durationSec = (endMs - startMs) / 1000.0
                    confidence = .exact
                } else if let thinkMs = (obj["thinkingDurationMs"] as? NSNumber)?.doubleValue, thinkMs >= 250 {
                    durationSec = thinkMs / 1000.0
                    confidence = .timestampDerived
                }

                let uncached = max(0, inTok >= cacheRead ? inTok - cacheRead : inTok)
                let breakdown = TokenBreakdown(
                    uncachedInput: uncached,
                    cacheRead: cacheRead,
                    cacheWrite: 0,
                    output: outTok,
                    reasoning: nil
                )

                let turn = TurnUsageEvent(
                    id: "cursor:\(compId):\(bubbleId)",
                    agent: .grokBuild,
                    sessionId: compId,
                    timestamp: createdAt,
                    modelName: modelName,
                    tokens: breakdown,
                    durationSeconds: durationSec,
                    speedConfidence: confidence,
                    isCheckpoint: false
                )

                var acc = accByComposer[compId] ?? BubbleAcc()
                acc.turns.append(turn)
                acc.tokens = acc.tokens + breakdown
                acc.cost += PricingTable.estimateCostUSD(tokens: breakdown, modelName: modelName, agent: .grokBuild)
                acc.latestModel = modelName
                if acc.startedAt == nil || createdAt < acc.startedAt! { acc.startedAt = createdAt }
                if acc.lastActivityAt == nil || createdAt > acc.lastActivityAt! { acc.lastActivityAt = createdAt }
                if let tps = turn.tokensPerSecond {
                    acc.speeds.append(tps)
                    acc.latestSpeed = tps
                }
                accByComposer[compId] = acc
            }
        }

        var sessions: [ConversationSession] = []
        var allTurns: [TurnUsageEvent] = []

        for (compId, acc) in accByComposer {
            allTurns.append(contentsOf: acc.turns)
            let meta = composers[compId]
            let model = acc.latestModel ?? meta?.modelName ?? "Cursor Model"
            let start = acc.startedAt ?? meta?.createdAt ?? now
            let last = acc.lastActivityAt ?? meta?.updatedAt ?? start
            let avgSpeed = acc.speeds.isEmpty ? nil : acc.speeds.reduce(0, +) / Double(acc.speeds.count)

            let displayModel = PricingTable.formatModelDisplayName(model, agent: .grokBuild)
            sessions.append(ConversationSession(
                id: "grokBuild:\(compId)",
                agent: .grokBuild,
                title: meta?.title ?? "Grok Build \(String(compId.prefix(8)))",
                modelName: displayModel,
                startedAt: start,
                lastActivityAt: last,
                tokens: acc.tokens,
                estimatedCostUSD: acc.cost,
                latestTokensPerSec: acc.latestSpeed,
                averageTokensPerSec: avgSpeed,
                speedConfidence: acc.latestSpeed != nil ? .exact : .unavailable,
                turnCount: acc.turns.count,
                contextUsedTokens: nil,
                contextWindowLimit: PricingTable.defaultContextLimit(for: model, agent: .grokBuild),
                isActive: false,
                isSubagent: false
            ))
        }

        return (sessions, allTurns)
    }

    // MARK: - 3. Grok Build Desktop Daemon Metadata (`session.sqlite`, Read-Only)

    private func scanDaemonSessions(in dir: URL, now: Date) -> [ConversationSession] {
        let fm = FileManager.default
        let sessionDirs = (try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        var result: [ConversationSession] = []
        for sDir in sessionDirs {
            let dbURL = sDir.appendingPathComponent("session.sqlite")
            guard fm.fileExists(atPath: dbURL.path) else { continue }
            if let session = Self.parseDaemonSessionSQLite(at: dbURL, fallbackId: sDir.lastPathComponent, now: now) {
                result.append(session)
            }
        }
        return result
    }

    public static func parseDaemonSessionSQLite(at dbURL: URL, fallbackId: String, now: Date = Date()) -> ConversationSession? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK, let db else {
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 150)
        sqlite3_exec(db, "PRAGMA query_only = ON;", nil, nil, nil)

        var title: String?
        var createdAt: Date?
        var updatedAt: Date?
        var sessionId = fallbackId

        let sql = "SELECT key, value FROM ItemTable WHERE key IN ('agentHost:listingProjection', 'agentHost:sessionManifest');"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let keyC = sqlite3_column_text(stmt, 0),
                      let valBytes = sqlite3_column_blob(stmt, 1) else { continue }
                let key = String(cString: keyC)
                let len = Int(sqlite3_column_bytes(stmt, 1))
                let data = Data(bytes: valBytes, count: len)
                guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

                if key == "agentHost:listingProjection" {
                    if let t = obj["title"] as? String, !t.isEmpty { title = t }
                    if let u = (obj["updatedAtMs"] as? NSNumber)?.doubleValue {
                        updatedAt = DateParsing.parseUnix(u)
                    }
                } else if key == "agentHost:sessionManifest" {
                    if let sid = obj["sessionId"] as? String, !sid.isEmpty { sessionId = sid }
                    if let c = (obj["createdAtMs"] as? NSNumber)?.doubleValue {
                        createdAt = DateParsing.parseUnix(c)
                    }
                }
            }
        }

        guard let last = updatedAt ?? createdAt else { return nil }
        return ConversationSession(
            id: "grokBuild:\(sessionId)",
            agent: .grokBuild,
            title: title ?? "Grok Build \(String(sessionId.prefix(8)))",
            modelName: "Grok Build (桌面会话)",
            startedAt: createdAt ?? last,
            lastActivityAt: last,
            tokens: .zero,
            estimatedCostUSD: 0,
            latestTokensPerSec: nil,
            averageTokensPerSec: nil,
            speedConfidence: .unavailable,
            turnCount: 0,
            contextUsedTokens: nil,
            contextWindowLimit: nil,
            isActive: false,
            isSubagent: false
        )
    }

    // MARK: - 4. Optional Official Teams/Enterprise Admin API

    private func fetchAdminMonthlyUsageIfNeeded(
        apiKey: String,
        settings: MonitorSettings,
        now: Date
    ) async -> CachedAdminAPISummary? {
        if let cached = adminAPICache, now.timeIntervalSince(cached.fetchedAt) < 600 {
            return cached
        }
        guard let url = URL(string: "https://api.cursor.com/teams/daily-usage-data") else { return nil }
        let (cycleStart, _) = DateParsing.currentMonthlyCycleRange(now: now, cycleDay: settings.grokBillingCycleDay)
        let startMs = Int64(cycleStart.timeIntervalSince1970 * 1000)
        let endMs = Int64(now.timeIntervalSince1970 * 1000)

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let basic = Data("\(apiKey):".utf8).base64EncodedString()
        req.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = ["startDate": startMs, "endDate": endMs]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rows = json["data"] as? [[String: Any]] else {
                return nil
            }
            var totalTok = 0
            var totalCents = 0.0
            for row in rows {
                totalTok += (row["totalTokens"] as? Int) ?? 0
                totalCents += (row["totalCents"] as? NSNumber)?.doubleValue ?? 0
            }
            let summary = CachedAdminAPISummary(
                fetchedAt: now,
                monthlyTokens: totalTok,
                monthlyCostUSD: totalCents / 100.0
            )
            adminAPICache = summary
            return summary
        } catch {
            return nil
        }
    }
}
