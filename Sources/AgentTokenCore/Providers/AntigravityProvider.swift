import Foundation
import os

/// Parses Google Antigravity local conversation transcripts and optionally queries read-only `agy usage --json`.
public actor AntigravityProvider: AgentProvider {
    public nonisolated let agentID: AgentID = .antigravity
    public nonisolated let descriptor: AgentDescriptor = .antigravity

    public nonisolated func watchedPaths(for settings: MonitorSettings) -> [String] {
        [settings.resolvedAntigravityBrainDir.path]
    }

    private struct CachedFileState {
        var mtime: Date
        var size: UInt64
        var session: ConversationSession?
        var turns: [TurnUsageEvent]
        var spawnedSubagentIds: Set<String>
        var hasUserRequestWrapper: Bool
    }

    private struct CachedCLIQuota: Codable, Sendable {
        var fetchedAt: Date
        var planLabel: String?
        var signals: [ProviderQuotaSignal]
        var note: String?
        var isFailure: Bool

        init(
            fetchedAt: Date,
            planLabel: String?,
            signals: [ProviderQuotaSignal],
            note: String?,
            isFailure: Bool = false
        ) {
            self.fetchedAt = fetchedAt
            self.planLabel = planLabel
            self.signals = signals
            self.note = note
            self.isFailure = isFailure
        }
    }

    private var fileCache: [String: CachedFileState] = [:]
    private var observedCompletionTimes: [String: Date] = [:]
    private var hasCompletedInitialScan = false

    private var cliQuotaCache: CachedCLIQuota?
    private var lastGoodCLIQuota: CachedCLIQuota?
    private var hasLoadedDiskQuotaCache = false
    private var inFlightCLITask: Task<CachedCLIQuota?, Never>?
    private var onAsyncQuotaUpdated: (@Sendable () -> Void)?

    private let quotaCacheURL: URL
    private let cliRunner: (@Sendable (String) async -> String?)?
    private let successTTLSeconds: TimeInterval
    private let failureRetrySeconds: TimeInterval

    public static let defaultQuotaCacheURL: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/AgentTokenHUD/agy_quota_cache.json")

    public init(
        quotaCacheURL: URL = AntigravityProvider.defaultQuotaCacheURL,
        successTTLSeconds: TimeInterval = 180,
        failureRetrySeconds: TimeInterval = 25,
        cliRunner: (@Sendable (String) async -> String?)? = nil
    ) {
        self.quotaCacheURL = quotaCacheURL
        self.successTTLSeconds = successTTLSeconds
        self.failureRetrySeconds = failureRetrySeconds
        self.cliRunner = cliRunner
    }

    public func setAsyncQuotaUpdateHandler(_ handler: (@Sendable () -> Void)?) {
        self.onAsyncQuotaUpdated = handler
    }

    /// Awaits any currently running `agy usage --json` fetch (or starts one if stale) so headless CLI `--snapshot`
    /// can print fresh official quota before exiting, while GUI startup remains instant and non-blocking.
    public func ensureFreshCLIQuota(settings: MonitorSettings, now: Date = Date()) async {
        guard settings.enableAgyCLIQuota else { return }
        loadDiskQuotaCacheIfNeeded()
        _ = await resolveCLIQuota(settings: settings, now: now, waitForFetch: true)
    }

    public func collect(settings: MonitorSettings, now: Date = Date()) async -> ProviderCollectResult {
        let brainDir = settings.resolvedAntigravityBrainDir
        let fm = FileManager.default
        guard fm.fileExists(atPath: brainDir.path) else {
            return ProviderCollectResult(
                agent: .antigravity,
                isDetected: false,
                statusNote: "未找到 Antigravity 日志目录 (~/.gemini/antigravity/brain)"
            )
        }

        let convDirs = (try? fm.contentsOfDirectory(
            at: brainDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        var allSpawnedSubagentIds = Set<String>()
        var parsedEntries: [(convId: String, state: CachedFileState)] = []
        var activePaths = Set<String>()

        for dir in convDirs {
            let transcriptURL = dir
                .appendingPathComponent(".system_generated/logs/transcript.jsonl")
            let path = transcriptURL.path
            guard fm.fileExists(atPath: path) else { continue }
            activePaths.insert(path)

            let attrs = try? fm.attributesOfItem(atPath: path)
            let mtime = (attrs?[.modificationDate] as? Date) ?? Date.distantPast
            let size = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0

            let state: CachedFileState
            if let cached = fileCache[path], cached.mtime == mtime, cached.size == size {
                state = cached
            } else {
                let parsed = parseTranscriptFile(
                    at: transcriptURL,
                    conversationId: dir.lastPathComponent,
                    isLiveUpdate: hasCompletedInitialScan,
                    now: now
                )
                state = CachedFileState(
                    mtime: mtime,
                    size: size,
                    session: parsed.session,
                    turns: parsed.turns,
                    spawnedSubagentIds: parsed.spawnedSubagentIds,
                    hasUserRequestWrapper: parsed.hasUserRequestWrapper
                )
                fileCache[path] = state
            }

            allSpawnedSubagentIds.formUnion(state.spawnedSubagentIds)
            parsedEntries.append((dir.lastPathComponent, state))
        }

        // Prune deleted transcripts from cache
        for key in fileCache.keys where !activePaths.contains(key) {
            fileCache.removeValue(forKey: key)
        }
        hasCompletedInitialScan = true

        var sessions: [ConversationSession] = []
        var allTurns: [TurnUsageEvent] = []

        for (convId, state) in parsedEntries {
            allTurns.append(contentsOf: state.turns)
            if var session = state.session {
                let isSub = allSpawnedSubagentIds.contains(convId) || !state.hasUserRequestWrapper
                session.isSubagent = isSub
                session.isActive = now.timeIntervalSince(session.lastActivityAt) <= 180
                sessions.append(session)
            }
        }

        sessions.sort { $0.lastActivityAt > $1.lastActivityAt }

        // Optional read-only `agy usage --json` (Plan A — non-blocking, single-flight, stale-while-revalidate)
        var quotaSignals: [ProviderQuotaSignal] = []
        var planLabel: String?
        var statusNote: String? = "思考消耗已计入 Output（无单独拆分字段）"

        if settings.enableAgyCLIQuota {
            if let cliResult = await resolveCLIQuota(settings: settings, now: now, waitForFetch: false) {
                quotaSignals = cliResult.signals
                planLabel = cliResult.planLabel
                if let note = cliResult.note {
                    statusNote = note
                }
            }
        } else {
            statusNote = "仅本地日志模式（已关闭 agy CLI 额度查询）"
        }

        return ProviderCollectResult(
            agent: .antigravity,
            descriptor: descriptor,
            isDetected: true,
            planLabel: planLabel,
            statusNote: statusNote,
            sessions: sessions,
            turns: allTurns,
            quotaSignals: quotaSignals
        )
    }

    // MARK: - Transcript Parser (Pure + Testable)

    public struct TranscriptParseOutput: Sendable {
        public var session: ConversationSession?
        public var turns: [TurnUsageEvent]
        public var spawnedSubagentIds: Set<String>
        public var hasUserRequestWrapper: Bool
    }

    private func parseTranscriptFile(
        at url: URL,
        conversationId: String,
        isLiveUpdate: Bool,
        now: Date
    ) -> TranscriptParseOutput {
        guard let rawText = try? String(contentsOf: url, encoding: .utf8) else {
            return TranscriptParseOutput(session: nil, turns: [], spawnedSubagentIds: [], hasUserRequestWrapper: true)
        }
        return Self.parseTranscriptContent(
            rawText,
            conversationId: conversationId,
            observedCompletions: &observedCompletionTimes,
            recordLiveCompletions: isLiveUpdate,
            now: now
        )
    }

    public static func parseTranscriptContent(
        _ content: String,
        conversationId: String,
        now: Date = Date()
    ) -> TranscriptParseOutput {
        var empty: [String: Date] = [:]
        return parseTranscriptContent(
            content,
            conversationId: conversationId,
            observedCompletions: &empty,
            recordLiveCompletions: false,
            now: now
        )
    }

    public static func parseTranscriptContent(
        _ content: String,
        conversationId: String,
        observedCompletions: inout [String: Date],
        recordLiveCompletions: Bool,
        now: Date = Date()
    ) -> TranscriptParseOutput {
        struct RawStep {
            let stepIndex: Int
            let type: String
            let status: String
            let createdAt: Date?
            let model: String?
            let inputTokens: Int
            let cacheReadTokens: Int
            let outputTokens: Int
            let textContent: String?
        }

        var steps: [RawStep] = []
        var spawnedSubagents = Set<String>()
        var hasUserRequestTag = false
        var firstUserTitle: String?

        for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
            // Fast path: check only the UTF-8 header prefix (~320 bytes) to avoid O(N) Unicode grapheme
            // scans over multi-hundred-KB tool outputs.
            let head = String(decoding: line.utf8.prefix(320), as: UTF8.self)
            let isImportant = head.utf8.containsASCII("PLANNER_RESPONSE")
                || head.utf8.containsASCII("CHECKPOINT")
                || (firstUserTitle == nil && head.utf8.containsASCII("USER_INPUT"))
                || (line.utf8.count < 4096 && line.utf8.containsASCII("Created the following subagent"))

            if !isImportant {
                let ts = DateParsing.extractJSONDateField("created_at", from: head[...])
                steps.append(RawStep(
                    stepIndex: steps.count,
                    type: "OTHER",
                    status: "DONE",
                    createdAt: ts,
                    model: nil,
                    inputTokens: 0,
                    cacheReadTokens: 0,
                    outputTokens: 0,
                    textContent: nil
                ))
                continue
            }

            autoreleasepool {
                guard let data = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    return
                }

                let stepIndex = (obj["step_index"] as? Int) ?? steps.count
                let type = (obj["type"] as? String) ?? ""
                let status = (obj["status"] as? String) ?? ""
                let createdAt = DateParsing.parseISO8601(obj["created_at"] as? String)
                let model = obj["model"] as? String
                let inputTokens = (obj["input_tokens"] as? Int) ?? 0
                let cacheRead = (obj["cache_read_tokens"] as? Int) ?? 0
                let outputTokens = (obj["output_tokens"] as? Int) ?? 0
                let text = obj["content"] as? String

                if type == "USER_INPUT", firstUserTitle == nil, let text {
                    if text.contains("<USER_REQUEST>") {
                        hasUserRequestTag = true
                    }
                    firstUserTitle = extractAntigravityTitle(from: text)
                }

                // Detect spawned subagent conversation IDs from tool responses
                if let text, text.contains("conversationId"), text.contains("Created the following subagent") {
                    for id in extractConversationIds(from: text) {
                        spawnedSubagents.insert(id)
                    }
                }

                steps.append(RawStep(
                    stepIndex: stepIndex,
                    type: type,
                    status: status,
                    createdAt: createdAt,
                    model: model,
                    inputTokens: inputTokens,
                    cacheReadTokens: cacheRead,
                    outputTokens: outputTokens,
                    textContent: nil
                ))
            }
        }

        var turns: [TurnUsageEvent] = []
        var totalTokens = TokenBreakdown.zero
        var totalCost = 0.0
        var latestModelRaw = ""
        var startedAt: Date?
        var lastActivityAt: Date?
        var latestContextUsed: Int?
        var speedSamples: [Double] = []
        var latestSpeed: Double?
        var latestSpeedConfidence: SpeedConfidence = .unavailable

        for (idx, step) in steps.enumerated() {
            if let dt = step.createdAt {
                if startedAt == nil || dt < startedAt! { startedAt = dt }
                if lastActivityAt == nil || dt > lastActivityAt! { lastActivityAt = dt }
            }

            guard step.type == "PLANNER_RESPONSE" || step.type == "CHECKPOINT" else { continue }
            guard step.inputTokens > 0 || step.cacheReadTokens > 0 || step.outputTokens > 0 else { continue }

            let isCheckpoint = (step.type == "CHECKPOINT")
            let rawModel = step.model ?? (latestModelRaw.isEmpty ? "gemini-4" : latestModelRaw)
            if let m = step.model, !m.isEmpty {
                latestModelRaw = m
            }
            let displayModel = PricingTable.formatModelDisplayName(rawModel)

            // Antigravity: input_tokens is uncached input; cache_read_tokens is separate.
            // Output includes thinking tokens (no separate thinking_tokens field).
            let breakdown = TokenBreakdown(
                uncachedInput: step.inputTokens,
                cacheRead: step.cacheReadTokens,
                cacheWrite: 0,
                output: step.outputTokens,
                reasoning: nil
            )

            if !isCheckpoint {
                latestContextUsed = step.inputTokens + step.cacheReadTokens
            }

            let stepTimestamp = step.createdAt ?? lastActivityAt ?? now

            // Estimate duration:
            // 1) Next step timestamp minus current step start timestamp (historical & intermediate steps)
            // 2) Live FSEvents observed completion minus step start timestamp (live final turn)
            var duration: Double?
            var confidence: SpeedConfidence = .unavailable

            if idx + 1 < steps.count, let nextTime = steps[idx + 1].createdAt, let startTime = step.createdAt {
                let delta = nextTime.timeIntervalSince(startTime)
                if delta >= 0.5 && delta <= 600 {
                    duration = delta
                    confidence = .timestampDerived
                }
            }

            let stepKey = "\(conversationId)#\(step.stepIndex)"
            if duration == nil, recordLiveCompletions, step.status == "DONE", let startTime = step.createdAt {
                let doneAt: Date
                if let existing = observedCompletions[stepKey] {
                    doneAt = existing
                } else {
                    doneAt = now
                    observedCompletions[stepKey] = now
                }
                let delta = doneAt.timeIntervalSince(startTime)
                if delta >= 0.5 && delta <= 600 {
                    duration = delta
                    confidence = .liveEstimated
                }
            }

            let turn = TurnUsageEvent(
                id: stepKey,
                agent: .antigravity,
                sessionId: conversationId,
                timestamp: stepTimestamp,
                modelName: displayModel,
                tokens: breakdown,
                durationSeconds: duration,
                speedConfidence: confidence,
                isCheckpoint: isCheckpoint
            )

            turns.append(turn)
            totalTokens = totalTokens + breakdown
            totalCost += PricingTable.estimateCostUSD(tokens: breakdown, modelName: rawModel, agent: .antigravity)

            if let tps = turn.tokensPerSecond {
                speedSamples.append(tps)
                latestSpeed = tps
                latestSpeedConfidence = confidence
            }
        }

        guard !turns.isEmpty, let start = startedAt, let last = lastActivityAt else {
            return TranscriptParseOutput(
                session: nil,
                turns: [],
                spawnedSubagentIds: spawnedSubagents,
                hasUserRequestWrapper: hasUserRequestTag
            )
        }

        let rawFinalModel = latestModelRaw.isEmpty ? "Gemini" : latestModelRaw
        let finalModel = PricingTable.formatModelDisplayName(rawFinalModel, agent: .antigravity)
        let avgSpeed = speedSamples.isEmpty ? nil : speedSamples.reduce(0, +) / Double(speedSamples.count)

        let session = ConversationSession(
            id: "antigravity:\(conversationId)",
            agent: .antigravity,
            title: firstUserTitle ?? "对话 \(String(conversationId.prefix(8)))",
            modelName: finalModel,
            startedAt: start,
            lastActivityAt: last,
            tokens: totalTokens,
            estimatedCostUSD: totalCost,
            latestTokensPerSec: latestSpeed,
            averageTokensPerSec: avgSpeed,
            speedConfidence: latestSpeedConfidence,
            turnCount: turns.count,
            contextUsedTokens: latestContextUsed,
            contextWindowLimit: PricingTable.defaultContextLimit(for: rawFinalModel, agent: .antigravity),
            isActive: false,
            isSubagent: false
        )

        return TranscriptParseOutput(
            session: session,
            turns: turns,
            spawnedSubagentIds: spawnedSubagents,
            hasUserRequestWrapper: hasUserRequestTag
        )
    }

    private static func extractAntigravityTitle(from raw: String) -> String {
        var text = raw
        if let startRange = text.range(of: "<USER_REQUEST>"),
           let endRange = text.range(of: "</USER_REQUEST>", range: startRange.upperBound..<text.endIndex) {
            text = String(text[startRange.upperBound..<endRange.lowerBound])
        }
        let cleaned = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return "新对话" }
        if cleaned.count <= 48 { return cleaned }
        return String(cleaned.prefix(48)) + "…"
    }

    private static func extractConversationIds(from text: String) -> [String] {
        let pattern = #"conversationId["\s:]+([0-9a-fA-F-]{36})"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            guard match.numberOfRanges >= 2 else { return nil }
            return ns.substring(with: match.range(at: 1))
        }
    }

    // MARK: - Optional Read-Only `agy usage --json` (Single-Flight + Stale-While-Revalidate + Disk Cache)

    private func loadDiskQuotaCacheIfNeeded() {
        guard !hasLoadedDiskQuotaCache else { return }
        hasLoadedDiskQuotaCache = true

        guard let data = try? Data(contentsOf: quotaCacheURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let disk = try? decoder.decode(CachedCLIQuota.self, from: data),
              !disk.isFailure,
              !disk.signals.isEmpty else {
            return
        }
        lastGoodCLIQuota = disk
        if cliQuotaCache == nil {
            cliQuotaCache = disk
        }
    }

    private func saveDiskQuotaCache(_ quota: CachedCLIQuota) {
        guard !quota.isFailure, !quota.signals.isEmpty else { return }
        let dir = quotaCacheURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(quota) {
            try? data.write(to: quotaCacheURL, options: .atomic)
        }
    }

    private func resolveCLIQuota(
        settings: MonitorSettings,
        now: Date,
        waitForFetch: Bool
    ) async -> CachedCLIQuota? {
        loadDiskQuotaCacheIfNeeded()

        if let cache = cliQuotaCache {
            let ttl = cache.isFailure ? failureRetrySeconds : successTTLSeconds
            if now.timeIntervalSince(cache.fetchedAt) < ttl {
                return cache
            }
        }

        // Single-flight: reuse any in-flight `agy usage --json` task instead of spawning duplicate 315MB processes!
        let task: Task<CachedCLIQuota?, Never>
        if let existing = inFlightCLITask {
            task = existing
        } else {
            guard let binary = resolveAgyBinary(customPath: settings.customAgyCLIPath) else {
                let fallback = CachedCLIQuota(
                    fetchedAt: now,
                    planLabel: nil,
                    signals: [],
                    note: "未检测到 agy CLI（当前使用本地统计；安装 agy 后自动获取官方 5h/周额度）",
                    isFailure: true
                )
                cliQuotaCache = fallback
                return fallback
            }

            let runner = self.cliRunner
            let shouldNotify = !waitForFetch
            let newTask = Task<CachedCLIQuota?, Never> {
                let output: String?
                if let runner {
                    output = await runner(binary)
                } else {
                    output = await Self.runReadOnlyAgyUsage(binaryPath: binary)
                }
                let completedAt = Date()
                return self.finishCLIFetch(rawOutput: output, completedAt: completedAt, notifyOnCompletion: shouldNotify)
            }
            inFlightCLITask = newTask
            task = newTask
        }

        if waitForFetch {
            return await task.value
        }

        // Non-blocking GUI path: return last known good quota immediately (stale-while-revalidate),
        // or show a calm syncing note on very first launch ever — zero UI flicker!
        if let good = lastGoodCLIQuota {
            return CachedCLIQuota(
                fetchedAt: good.fetchedAt,
                planLabel: good.planLabel,
                signals: good.signals,
                note: good.note,
                isFailure: false
            )
        }
        return CachedCLIQuota(
            fetchedAt: now,
            planLabel: nil,
            signals: [],
            note: "正在后台同步官方 agy 额度…",
            isFailure: false
        )
    }

    private func finishCLIFetch(
        rawOutput: String?,
        completedAt: Date,
        notifyOnCompletion: Bool
    ) -> CachedCLIQuota? {
        inFlightCLITask = nil

        guard let rawOutput,
              let data = rawOutput.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) else {
            // Preserve last known good official quota on transient timeout/error (never flash back to local fallback!)
            if let good = lastGoodCLIQuota {
                let staleRetained = CachedCLIQuota(
                    fetchedAt: completedAt,
                    planLabel: good.planLabel,
                    signals: good.signals,
                    note: "官方额度同步稍慢，暂展示上次快照（稍后自动重试）",
                    isFailure: true
                )
                cliQuotaCache = staleRetained
                return staleRetained
            }
            let errCache = CachedCLIQuota(
                fetchedAt: completedAt,
                planLabel: nil,
                signals: [],
                note: "已检测到 agy CLI，但本次读取 usage 失败，已降级为本地统计（稍后自动重试）",
                isFailure: true
            )
            cliQuotaCache = errCache
            if notifyOnCompletion {
                onAsyncQuotaUpdated?()
            }
            return errCache
        }

        let parsed = Self.parseAgyUsageJSON(json, sampledAt: completedAt)
        let result = CachedCLIQuota(
            fetchedAt: completedAt,
            planLabel: parsed.planLabel,
            signals: parsed.signals,
            note: parsed.signals.isEmpty ? "agy usage 未返回 5h/周配额字段（可能为 API Key 模式）" : nil,
            isFailure: false
        )
        cliQuotaCache = result
        if !result.signals.isEmpty {
            lastGoodCLIQuota = result
            saveDiskQuotaCache(result)
        }
        if notifyOnCompletion {
            onAsyncQuotaUpdated?()
        }
        return result
    }

    private func resolveAgyBinary(customPath: String) -> String? {
        if cliRunner != nil {
            let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "/usr/local/bin/agy" : trimmed
        }
        let fm = FileManager.default
        let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let expanded = NSString(string: trimmed).expandingTildeInPath
            if fm.isExecutableFile(atPath: expanded) { return expanded }
        }
        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = [
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            "\(home)/.local/bin/agy",
            "\(home)/.antigravity/bin/agy",
            "/Applications/Antigravity.app/Contents/Resources/app/bin/agy"
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private static func runReadOnlyAgyUsage(binaryPath: String) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: binaryPath)
                proc.arguments = ["usage", "--json"]
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = FileHandle.nullDevice

                // Drain stdout concurrently on a background queue to avoid any pipe buffer deadlock
                let dataQueue = DispatchQueue(label: "com.agenttokenhud.agy.stdout")
                let outputBox = OSAllocatedUnfairLock<Data>(initialState: Data())
                let readDone = DispatchSemaphore(value: 0)
                dataQueue.async {
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    outputBox.withLock { $0 = data }
                    readDone.signal()
                }

                let terminated = DispatchSemaphore(value: 0)
                proc.terminationHandler = { _ in terminated.signal() }

                do {
                    try proc.run()
                } catch {
                    try? pipe.fileHandleForWriting.close()
                    continuation.resume(returning: nil)
                    return
                }

                // Close parent's write end so EOF is delivered as soon as the child exits
                try? pipe.fileHandleForWriting.close()

                // Cold-starting the ~315MB `agy` binary + RPC typically takes 7-12s; use a 20s ceiling.
                let deadline = DispatchTime.now() + .seconds(20)
                if terminated.wait(timeout: deadline) == .timedOut {
                    proc.terminate()
                    continuation.resume(returning: nil)
                    return
                }
                guard proc.terminationStatus == 0 else {
                    continuation.resume(returning: nil)
                    return
                }
                _ = readDone.wait(timeout: .now() + .seconds(2))
                let rawData = outputBox.withLock { $0 }
                continuation.resume(returning: String(data: rawData, encoding: .utf8))
            }
        }
    }

    /// Flexibly extracts 5-hour & weekly quota windows from `agy usage --json`.
    public static func parseAgyUsageJSON(_ json: Any, sampledAt: Date? = nil) -> (planLabel: String?, signals: [ProviderQuotaSignal]) {
        var planLabel: String?
        var fiveHourSignal: ProviderQuotaSignal?
        var weeklySignal: ProviderQuotaSignal?

        func walk(_ node: Any, contextKey: String) {
            if let dict = node as? [String: Any] {
                if planLabel == nil {
                    for k in ["plan", "planName", "tier", "plan_type"] {
                        if let s = dict[k] as? String, !s.isEmpty {
                            planLabel = s
                        }
                    }
                }

                let lowerCtx = contextKey.lowercased()
                let label = (dict["name"] as? String ?? dict["label"] as? String ?? dict["window"] as? String ?? contextKey).lowercased()

                let usedPct = extractPercent(from: dict, keys: ["usedPercent", "used_percent", "usagePercent", "usage_percent"])
                let remPct = extractPercent(from: dict, keys: ["remainingPercent", "remaining_percent", "remainingFraction", "remaining_fraction"])
                let resolvedUsed: Double? = usedPct ?? remPct.map { 100.0 - $0 }
                let resetDate = extractResetDate(from: dict)

                if let resolvedUsed {
                    if label.contains("5h") || label.contains("five") || label.contains("rolling") || lowerCtx.contains("five") || lowerCtx.contains("5h") {
                        if fiveHourSignal == nil || resolvedUsed > (fiveHourSignal?.usedPercent ?? 0) {
                            fiveHourSignal = ProviderQuotaSignal(
                                windowType: .fiveHour,
                                usedPercent: resolvedUsed,
                                resetsAt: resetDate,
                                source: .officialCLI,
                                sampledAt: sampledAt
                            )
                        }
                    } else if label.contains("week") || label.contains("7d") || lowerCtx.contains("week") {
                        if weeklySignal == nil || resolvedUsed > (weeklySignal?.usedPercent ?? 0) {
                            weeklySignal = ProviderQuotaSignal(
                                windowType: .weekly,
                                usedPercent: resolvedUsed,
                                resetsAt: resetDate,
                                source: .officialCLI,
                                sampledAt: sampledAt
                            )
                        }
                    }
                }

                for (k, v) in dict {
                    walk(v, contextKey: k)
                }
            } else if let arr = node as? [Any] {
                for item in arr {
                    walk(item, contextKey: contextKey)
                }
            }
        }

        walk(json, contextKey: "root")
        return (planLabel, [fiveHourSignal, weeklySignal].compactMap { $0 })
    }

    private static func extractPercent(from dict: [String: Any], keys: [String]) -> Double? {
        for key in keys {
            if let num = dict[key] as? NSNumber {
                let val = num.doubleValue
                if key.lowercased().contains("fraction") || (val > 0 && val <= 1.0 && key.lowercased().contains("remaining") && dict["remainingFraction"] != nil) {
                    return min(100.0, max(0.0, val * 100.0))
                }
                return min(100.0, max(0.0, val))
            }
        }
        return nil
    }

    private static func extractResetDate(from dict: [String: Any]) -> Date? {
        for key in ["resetsAt", "resets_at", "resetTime", "reset_time", "nextResetAt"] {
            if let s = dict[key] as? String, let d = DateParsing.parseISO8601(s) {
                return d
            }
            if let n = dict[key] as? NSNumber, let d = DateParsing.parseUnix(n.doubleValue) {
                return d
            }
        }
        return nil
    }
}
