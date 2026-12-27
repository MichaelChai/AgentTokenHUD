import Foundation

/// Parses OpenAI Codex local rollout JSONL logs (`~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`).
/// Extracts exact model names, input/cache/output/reasoning tokens, millisecond-derived tok/s,
/// and authoritative 5-hour / weekly rate_limits.
public actor CodexProvider: AgentProvider {
    public nonisolated let agentID: AgentID = .codex
    public nonisolated let descriptor: AgentDescriptor = .codex

    public nonisolated func watchedPaths(for settings: MonitorSettings) -> [String] {
        [
            settings.resolvedCodexSessionsDir.path,
            settings.resolvedCodexSessionsDir.deletingLastPathComponent().path
        ]
    }

    private struct CachedSessionFile {
        var mtime: Date
        var size: UInt64
        var output: RolloutParseOutput
    }

    public struct RateLimitRecord: Sendable, Equatable {
        public var timestamp: Date
        public var planType: String?
        public var primaryUsedPercent: Double?
        public var primaryWindowMinutes: Int?
        public var primaryResetsAt: Date?
        public var secondaryUsedPercent: Double?
        public var secondaryWindowMinutes: Int?
        public var secondaryResetsAt: Date?
    }

    public struct RolloutParseOutput: Sendable {
        public var session: ConversationSession?
        public var turns: [TurnUsageEvent]
        public var latestRateLimit: RateLimitRecord?
    }

    private var fileCache: [String: CachedSessionFile] = [:]

    public init() {}

    public func collect(settings: MonitorSettings, now: Date = Date()) async -> ProviderCollectResult {
        let sessionsDir = settings.resolvedCodexSessionsDir
        let fm = FileManager.default
        guard fm.fileExists(atPath: sessionsDir.path) else {
            return ProviderCollectResult(
                agent: .codex,
                isDetected: false,
                statusNote: "未找到 Codex 日志目录 (~/.codex/sessions)"
            )
        }

        let rolloutURLs = Self.findRolloutFiles(in: sessionsDir)

        var activePaths = Set<String>()
        var sessions: [ConversationSession] = []
        var allTurns: [TurnUsageEvent] = []
        var newestRateLimit: RateLimitRecord?

        for url in rolloutURLs {
            let path = url.path
            activePaths.insert(path)
            let attrs = try? fm.attributesOfItem(atPath: path)
            let mtime = (attrs?[.modificationDate] as? Date) ?? Date.distantPast
            let size = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0

            let parsed: RolloutParseOutput
            if let cached = fileCache[path], cached.mtime == mtime, cached.size == size {
                parsed = cached.output
            } else {
                let raw = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                parsed = Self.parseRolloutContent(raw, fallbackSessionId: url.deletingPathExtension().lastPathComponent, now: now)
                fileCache[path] = CachedSessionFile(mtime: mtime, size: size, output: parsed)
            }

            allTurns.append(contentsOf: parsed.turns)
            if var session = parsed.session {
                session.isActive = now.timeIntervalSince(session.lastActivityAt) <= 180
                sessions.append(session)
            }
            if let rl = parsed.latestRateLimit {
                if newestRateLimit == nil || rl.timestamp > newestRateLimit!.timestamp {
                    newestRateLimit = rl
                }
            }
        }

        for key in fileCache.keys where !activePaths.contains(key) {
            fileCache.removeValue(forKey: key)
        }

        sessions.sort { $0.lastActivityAt > $1.lastActivityAt }

        var quotaSignals: [ProviderQuotaSignal] = []
        var planLabel: String?
        var extraStatusNote = "已包含独立思考 Token（reasoning_output_tokens）"

        // Check if auth.json was updated after the last logged rate_limits (e.g. account switch / plan renewal)
        let authURL = sessionsDir.deletingLastPathComponent().appendingPathComponent("auth.json")
        let authMtime = (try? fm.attributesOfItem(atPath: authURL.path)[.modificationDate]) as? Date

        if let rl = newestRateLimit {
            planLabel = rl.planType?.capitalized
            let authNewerThanLog = authMtime.map { $0 > rl.timestamp.addingTimeInterval(60) } ?? false
            if authNewerThanLog {
                extraStatusNote = "本地额度为上次对话快照（账号状态已更新，发一条新消息后将自动同步最新余额）"
            }

            if let pUsed = rl.primaryUsedPercent {
                let wType: QuotaWindowType = (rl.primaryWindowMinutes ?? 300) <= 600 ? .fiveHour : .weekly
                quotaSignals.append(Self.makeQuotaSignal(
                    windowType: wType,
                    rawUsedPercent: pUsed,
                    resetsAt: rl.primaryResetsAt,
                    sampledAt: rl.timestamp,
                    authNewerThanLog: authNewerThanLog,
                    now: now
                ))
            }
            if let sUsed = rl.secondaryUsedPercent {
                let wType: QuotaWindowType = (rl.secondaryWindowMinutes ?? 10080) <= 600 ? .fiveHour : .weekly
                quotaSignals.append(Self.makeQuotaSignal(
                    windowType: wType,
                    rawUsedPercent: sUsed,
                    resetsAt: rl.secondaryResetsAt,
                    sampledAt: rl.timestamp,
                    authNewerThanLog: authNewerThanLog,
                    now: now
                ))
            }
        }

        return ProviderCollectResult(
            agent: .codex,
            isDetected: true,
            planLabel: planLabel,
            statusNote: extraStatusNote,
            sessions: sessions,
            turns: allTurns,
            quotaSignals: quotaSignals
        )
    }

    public static func makeQuotaSignal(
        windowType: QuotaWindowType,
        rawUsedPercent: Double,
        resetsAt: Date?,
        sampledAt: Date,
        authNewerThanLog: Bool = false,
        now: Date
    ) -> ProviderQuotaSignal {
        // If the recorded reset timestamp has already passed, the window has reset to 0% used (100% remaining).
        if let resetsAt, resetsAt <= now {
            return ProviderQuotaSignal(
                windowType: windowType,
                usedPercent: 0.0,
                resetsAt: nil,
                source: .localLogRateLimit,
                sampledAt: sampledAt,
                note: "重置时间已过，已自动归零（下次对话刷新周期）"
            )
        }
        let note: String? = authNewerThanLog ? "上次对话旧快照，待新对话刷新" : nil
        return ProviderQuotaSignal(
            windowType: windowType,
            usedPercent: rawUsedPercent,
            resetsAt: resetsAt,
            source: .localLogRateLimit,
            sampledAt: sampledAt,
            note: note
        )
    }

    private static func findRolloutFiles(in sessionsDir: URL) -> [URL] {
        var rolloutURLs: [URL] = []
        if let enumerator = FileManager.default.enumerator(
            at: sessionsDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                if url.pathExtension == "jsonl" && url.lastPathComponent.hasPrefix("rollout-") {
                    rolloutURLs.append(url)
                }
            }
        }
        return rolloutURLs
    }

    // MARK: - Rollout JSONL Parser (Pure + Testable)

    public static func parseRolloutContent(
        _ content: String,
        fallbackSessionId: String,
        now: Date = Date(),
        catalog: ModelCatalogService = .shared
    ) -> RolloutParseOutput {
        var sessionId = fallbackSessionId
        var isSubagent = false
        var title: String?
        var currentModel = "Codex"
        var contextWindowLimit: Int?
        var latestContextUsed: Int?

        var startedAt: Date?
        var lastActivityAt: Date?
        var lastBoundaryTimestamp: Date?

        var explicitUsageTurns: [TurnUsageEvent] = []
        var fallbackTokenCountTurns: [TurnUsageEvent] = []
        var prevCumulativeTotal = 0
        var prevCumulativeInput = 0
        var prevCumulativeCached = 0
        var prevCumulativeCacheWrite = 0
        var prevCumulativeOutput = 0
        var prevCumulativeReasoning = 0

        var latestRateLimit: RateLimitRecord?

        for (lineIdx, rawLine) in content.split(separator: "\n", omittingEmptySubsequences: true).enumerated() {
            // Fast path: inspect ONLY the first ~320 UTF-8 bytes (`timestamp`, `type`, `payload.type`)
            // so multi-hundred-KB tool outputs are skipped in O(1) without Unicode scanning or JSON decode.
            let head = String(decoding: rawLine.utf8.prefix(320), as: UTF8.self)
            let headUTF8 = head.utf8
            let needsJSONDecode = headUTF8.containsASCII("\"token_usage_record\"")
                || headUTF8.containsASCII("\"token_count\"")
                || headUTF8.containsASCII("\"session_meta\"")
                || headUTF8.containsASCII("\"turn_context\"")
                || headUTF8.containsASCII("\"user_message\"")
                || headUTF8.containsASCII("\"task_started\"")
                || (title == nil && headUTF8.containsASCII("\"role\":\"user\""))

            if !needsJSONDecode {
                if let ts = DateParsing.extractJSONDateField("timestamp", from: head[...]) {
                    if startedAt == nil || ts < startedAt! { startedAt = ts }
                    if lastActivityAt == nil || ts > lastActivityAt! { lastActivityAt = ts }
                    if headUTF8.containsASCII("\"message\"")
                        || headUTF8.containsASCII("\"function_call_output\"")
                        || headUTF8.containsASCII("\"custom_tool_call_output\"") {
                        lastBoundaryTimestamp = ts
                    }
                }
                continue
            }

            autoreleasepool {
                guard let data = rawLine.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    return
                }

                let ts = DateParsing.parseISO8601(obj["timestamp"] as? String)
                if let ts {
                    if startedAt == nil || ts < startedAt! { startedAt = ts }
                    if lastActivityAt == nil || ts > lastActivityAt! { lastActivityAt = ts }
                }

                let type = (obj["type"] as? String) ?? ""
                let payload = obj["payload"] as? [String: Any]

                switch type {
                case "session_meta":
                    if let p = payload {
                        if let sid = p["id"] as? String, !sid.isEmpty {
                            sessionId = sid
                        }
                        if let parent = p["parent_thread_id"] as? String, !parent.isEmpty, parent != sessionId {
                            isSubagent = true
                        }
                        if let cwd = p["cwd"] as? String, !cwd.isEmpty, title == nil {
                            let folder = URL(fileURLWithPath: cwd).lastPathComponent
                            if !folder.isEmpty { title = folder }
                        }
                        if let model = p["model"] as? String, !model.isEmpty {
                            currentModel = model
                        }
                    }
                    if let ts { lastBoundaryTimestamp = ts }

                case "turn_context":
                    if let p = payload {
                        if let m = p["model"] as? String, !m.isEmpty {
                            currentModel = m
                        }
                    }
                    if let ts { lastBoundaryTimestamp = ts }

                case "response_item":
                    if let p = payload {
                        let pType = (p["type"] as? String) ?? ""
                        if pType == "message", (p["role"] as? String) == "user", title == nil || title?.contains("/") == false {
                            if let extracted = extractCodexUserPromptTitle(from: p) {
                                title = extracted
                            }
                        }
                        if pType == "message" || pType == "function_call_output" || pType == "custom_tool_call_output" {
                            if let ts { lastBoundaryTimestamp = ts }
                        }
                    }

                case "token_usage_record":
                    guard let p = payload, let usage = p["usage"] as? [String: Any] else { return }
                    let model = (p["model"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? currentModel
                    currentModel = model

                    let input = (usage["input_tokens"] as? Int) ?? 0
                    let cached = (usage["cached_input_tokens"] as? Int) ?? 0
                    let cacheWrite = (usage["cache_write_input_tokens"] as? Int) ?? 0
                    let output = (usage["output_tokens"] as? Int) ?? 0
                    let reasoning = (usage["reasoning_output_tokens"] as? Int) ?? 0

                    let uncached = max(0, input - cached)
                    let breakdown = TokenBreakdown(
                        uncachedInput: uncached,
                        cacheRead: cached,
                        cacheWrite: cacheWrite,
                        output: output,
                        reasoning: reasoning
                    )

                    latestContextUsed = input

                    var duration: Double?
                    var confidence: SpeedConfidence = .unavailable
                    if let ts, let boundary = lastBoundaryTimestamp {
                        let delta = ts.timeIntervalSince(boundary)
                        if delta >= 0.25 && delta <= 600 {
                            duration = delta
                            confidence = .timestampDerived
                        }
                    }
                    if let ts { lastBoundaryTimestamp = ts }

                    let turnId = (p["response_id"] as? String) ?? "\(sessionId)#tur-\(lineIdx)"
                    explicitUsageTurns.append(TurnUsageEvent(
                        id: turnId,
                        agent: .codex,
                        sessionId: sessionId,
                        timestamp: ts ?? lastActivityAt ?? now,
                        modelName: model,
                        tokens: breakdown,
                        durationSeconds: duration,
                        speedConfidence: confidence,
                        isCheckpoint: false
                    ))

                case "event_msg":
                    guard let p = payload else { return }
                    let pType = (p["type"] as? String) ?? ""

                    if pType == "user_message" || pType == "task_started" {
                        if let msg = p["message"] as? String, !msg.isEmpty {
                            let clean = msg.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                            if !clean.isEmpty {
                                title = clean.count <= 48 ? clean : String(clean.prefix(48)) + "…"
                            }
                        }
                        if let ts { lastBoundaryTimestamp = ts }
                        return
                    }

                    guard pType == "token_count" else { return }

                    if let rl = p["rate_limits"] as? [String: Any] {
                        let primary = rl["primary"] as? [String: Any]
                        let secondary = rl["secondary"] as? [String: Any]
                        let rec = RateLimitRecord(
                            timestamp: ts ?? now,
                            planType: rl["plan_type"] as? String,
                            primaryUsedPercent: (primary?["used_percent"] as? NSNumber)?.doubleValue,
                            primaryWindowMinutes: primary?["window_minutes"] as? Int,
                            primaryResetsAt: DateParsing.parseUnix((primary?["resets_at"] as? NSNumber)?.doubleValue),
                            secondaryUsedPercent: (secondary?["used_percent"] as? NSNumber)?.doubleValue,
                            secondaryWindowMinutes: secondary?["window_minutes"] as? Int,
                            secondaryResetsAt: DateParsing.parseUnix((secondary?["resets_at"] as? NSNumber)?.doubleValue)
                        )
                        if rec.primaryUsedPercent != nil || rec.secondaryUsedPercent != nil {
                            latestRateLimit = rec
                        }
                    }

                    if let info = p["info"] as? [String: Any] {
                        if let cw = info["model_context_window"] as? Int, cw > 0 {
                            contextWindowLimit = cw
                        }
                        if let lastUsage = info["last_token_usage"] as? [String: Any],
                           let lastInput = lastUsage["input_tokens"] as? Int, lastInput > 0 {
                            latestContextUsed = lastInput
                        }
                        if let tot = info["total_token_usage"] as? [String: Any] {
                            let totAll = (tot["total_tokens"] as? Int) ?? 0
                            if totAll > prevCumulativeTotal {
                                let totIn = (tot["input_tokens"] as? Int) ?? 0
                                let totCached = (tot["cached_input_tokens"] as? Int) ?? 0
                                let totCW = (tot["cache_write_input_tokens"] as? Int) ?? 0
                                let totOut = (tot["output_tokens"] as? Int) ?? 0
                                let totReas = (tot["reasoning_output_tokens"] as? Int) ?? 0

                                let dIn = max(0, totIn - prevCumulativeInput)
                                let dCached = max(0, totCached - prevCumulativeCached)
                                let dCW = max(0, totCW - prevCumulativeCacheWrite)
                                let dOut = max(0, totOut - prevCumulativeOutput)
                                let dReas = max(0, totReas - prevCumulativeReasoning)

                                prevCumulativeTotal = totAll
                                prevCumulativeInput = totIn
                                prevCumulativeCached = totCached
                                prevCumulativeCacheWrite = totCW
                                prevCumulativeOutput = totOut
                                prevCumulativeReasoning = totReas

                                let breakdown = TokenBreakdown(
                                    uncachedInput: max(0, dIn - dCached),
                                    cacheRead: dCached,
                                    cacheWrite: dCW,
                                    output: dOut,
                                    reasoning: dReas
                                )

                                var duration: Double?
                                var confidence: SpeedConfidence = .unavailable
                                if let ts, let boundary = lastBoundaryTimestamp {
                                    let delta = ts.timeIntervalSince(boundary)
                                    if delta >= 0.25 && delta <= 600 {
                                        duration = delta
                                        confidence = .timestampDerived
                                    }
                                }
                                if let ts { lastBoundaryTimestamp = ts }

                                fallbackTokenCountTurns.append(TurnUsageEvent(
                                    id: "\(sessionId)#tc-\(lineIdx)",
                                    agent: .codex,
                                    sessionId: sessionId,
                                    timestamp: ts ?? lastActivityAt ?? now,
                                    modelName: currentModel,
                                    tokens: breakdown,
                                    durationSeconds: duration,
                                    speedConfidence: confidence,
                                    isCheckpoint: false
                                ))
                            }
                        }
                    }

                default:
                    break
                }
            }
        }

        let turns = explicitUsageTurns.isEmpty ? fallbackTokenCountTurns : explicitUsageTurns
        guard !turns.isEmpty, let start = startedAt, let last = lastActivityAt else {
            return RolloutParseOutput(session: nil, turns: [], latestRateLimit: latestRateLimit)
        }

        var totalTokens = TokenBreakdown.zero
        var totalCost = 0.0
        var speedSamples: [Double] = []
        var latestSpeed: Double?
        var latestConfidence: SpeedConfidence = .unavailable

        for t in turns {
            totalTokens = totalTokens + t.tokens
            totalCost += catalog.estimateCostUSD(tokens: t.tokens, modelName: t.modelName, agentId: AgentID.codex.rawValue)
            if let tps = t.tokensPerSecond {
                speedSamples.append(tps)
                latestSpeed = tps
                latestConfidence = t.speedConfidence
            }
        }

        let avgSpeed = speedSamples.isEmpty ? nil : speedSamples.reduce(0, +) / Double(speedSamples.count)
        let resolvedMeta = catalog.resolve(modelName: currentModel, agentId: AgentID.codex.rawValue)
        let session = ConversationSession(
            id: "codex:\(sessionId)",
            agent: .codex,
            title: title ?? "Codex \(String(sessionId.prefix(8)))",
            modelName: resolvedMeta.displayName,
            startedAt: start,
            lastActivityAt: last,
            tokens: totalTokens,
            estimatedCostUSD: totalCost,
            latestTokensPerSec: latestSpeed,
            averageTokensPerSec: avgSpeed,
            speedConfidence: latestConfidence,
            turnCount: turns.count,
            contextUsedTokens: latestContextUsed,
            contextWindowLimit: contextWindowLimit ?? resolvedMeta.contextWindow,
            isActive: false,
            isSubagent: isSubagent
        )

        return RolloutParseOutput(session: session, turns: turns, latestRateLimit: latestRateLimit)
    }

    private static func extractCodexUserPromptTitle(from payload: [String: Any]) -> String? {
        guard let content = payload["content"] as? [[String: Any]] else { return nil }
        for item in content {
            if let text = item["text"] as? String {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty || trimmed.hasPrefix("<") || trimmed.hasPrefix("# AGENTS.md") {
                    continue
                }
                let oneLine = trimmed.replacingOccurrences(of: "\n", with: " ")
                return oneLine.count <= 48 ? oneLine : String(oneLine.prefix(48)) + "…"
            }
        }
        return nil
    }
}
