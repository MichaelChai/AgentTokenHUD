import AgentTokenCore
import Foundation
import SQLite3
import Testing

@Suite("Antigravity Provider")
struct AntigravityProviderTests {

    @Test func `Transcript separates cache read from uncached input and includes checkpoints`() throws {
        let jsonl = """
        {"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-26T13:00:31Z","content":"<USER_REQUEST>\\n帮我分析 token 消耗\\n</USER_REQUEST>"}
        {"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-26T13:00:31Z","model":"gemini-4-neon-high","input_tokens":23644,"cache_read_tokens":0,"output_tokens":572}
        {"step_index":2,"source":"SYSTEM","type":"GENERIC","status":"DONE","created_at":"2026-12-26T13:00:40Z"}
        {"step_index":5,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-26T13:00:55Z","model":"gemini-4-neon-high","input_tokens":6744,"cache_read_tokens":23645,"output_tokens":947}
        {"step_index":6,"source":"SYSTEM","type":"GENERIC","status":"DONE","created_at":"2026-12-26T13:01:10Z"}
        {"step_index":7,"source":"MODEL","type":"CHECKPOINT","status":"DONE","created_at":"2026-12-26T13:01:20Z","input_tokens":30000,"cache_read_tokens":0,"output_tokens":1000}
        """

        let parsed = AntigravityProvider.parseTranscriptContent(jsonl, conversationId: "conv-12345678")
        let session = try #require(parsed.session)
        #expect(parsed.hasUserRequestWrapper)
        #expect(parsed.turns.count == 3)
        #expect(session.title == "帮我分析 token 消耗")
        #expect(session.modelName == "Gemini 4 Neon (High)")
        #expect(session.tokens.uncachedInput == 23644 + 6744 + 30000)
        #expect(session.tokens.cacheRead == 23645)
        #expect(session.tokens.output == 572 + 947 + 1000)
        #expect(session.tokens.reasoning == nil)
        #expect(session.tokens.totalInput == 23644 + 6744 + 30000 + 23645)
        #expect(session.contextUsedTokens == 30389)
        #expect(session.contextWindowLimit == 512_000)

        let latestSpeed = try #require(session.latestTokensPerSec)
        #expect(abs(latestSpeed - (947.0 / 15.0)) < 0.1)
    }

    @Test func `agy usage JSON parser extracts 5-hour and weekly quota signals`() throws {
        let sample = """
        {
          "planName": "Google AI Pro",
          "quotas": [
            { "window": "5h_rolling", "usedPercent": 35.0, "resetsAt": "2026-12-26T18:00:00Z" },
            { "window": "weekly", "remainingPercent": 72.0, "resetsAt": "2027-01-01T00:00:00Z" }
          ]
        }
        """
        let json = try JSONSerialization.jsonObject(with: Data(sample.utf8))
        let parsed = AntigravityProvider.parseAgyUsageJSON(json)

        #expect(parsed.planLabel == "Google AI Pro")
        #expect(parsed.signals.count == 2)
        #expect(parsed.signals.first(where: { $0.windowType == .fiveHour })?.usedPercent == 35.0)
        #expect(parsed.signals.first(where: { $0.windowType == .weekly })?.usedPercent == 28.0)
    }

    @Test func `Single-flight async agy CLI deduplicates concurrent collects, persists disk cache, and preserves quota on transient failure`() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("agy-sf-\(UUID().uuidString)")
        let brainDir = tmpDir.appendingPathComponent("brain", isDirectory: true)
        let convLogs = brainDir.appendingPathComponent("conv-1/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: convLogs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let transcript = """
        {"step_index":0,"type":"USER_INPUT","status":"DONE","created_at":"2026-12-27T10:00:00Z","content":"<USER_REQUEST>hello</USER_REQUEST>"}
        {"step_index":1,"type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-27T10:00:02Z","model":"gemini-4-neon-high","input_tokens":1000,"cache_read_tokens":500,"output_tokens":200}
        """
        try transcript.write(to: convLogs.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

        let cacheURL = tmpDir.appendingPathComponent("agy_quota_cache.json")
        let validJSON = """
        {
          "planName": "Google AI Pro",
          "quotas": [
            { "window": "5h_rolling", "remainingPercent": 88.0, "resetsAt": "2026-12-27T18:00:00Z" },
            { "window": "weekly", "remainingPercent": 64.0, "resetsAt": "2027-01-01T00:00:00Z" }
          ]
        }
        """

        actor Counter {
            var count = 0
            var shouldFail = false
            func incrementAndShouldFail() -> (Int, Bool) {
                count += 1
                return (count, shouldFail)
            }
            func setShouldFail(_ fail: Bool) { shouldFail = fail }
        }
        let counter = Counter()

        var mutableSettings = MonitorSettings.default
        mutableSettings.antigravityRootPath = brainDir.path
        mutableSettings.enableAgyCLIQuota = true
        let settings = mutableSettings

        let provider = AntigravityProvider(
            quotaCacheURL: cacheURL,
            successTTLSeconds: 180,
            failureRetrySeconds: 25,
            cliRunner: { _ in
                let (_, fail) = await counter.incrementAndShouldFail()
                try? await Task.sleep(for: .milliseconds(120))
                return fail ? nil : validJSON
            }
        )

        // 1) Launch 5 concurrent collect() calls -> must return immediately (non-blocking) AND spawn ONLY ONE CLI run!
        let results = await withTaskGroup(of: ProviderCollectResult.self) { group in
            for _ in 0..<5 {
                group.addTask {
                    await provider.collect(settings: settings, now: Date())
                }
            }
            var out: [ProviderCollectResult] = []
            for await r in group { out.append(r) }
            return out
        }

        #expect(results.count == 5)
        #expect(results.allSatisfy { $0.isDetected && $0.sessions.count == 1 })
        // Wait for the single background task to finish
        await provider.ensureFreshCLIQuota(settings: settings, now: Date())
        let runsAfterBurst = await counter.count
        #expect(runsAfterBurst == 1)

        // Subsequent collect() immediately gets the fresh official quota and disk cache exists
        let hydrated = await provider.collect(settings: settings, now: Date())
        #expect(hydrated.quotaSignals.first(where: { $0.windowType == .fiveHour })?.usedPercent == 12.0)
        #expect(hydrated.quotaSignals.first(where: { $0.windowType == .weekly })?.usedPercent == 36.0)
        #expect(FileManager.default.fileExists(atPath: cacheURL.path))

        // 2) Simulate app restart with a brand-new provider reading disk cache + a failing CLI fetch on stale expiry
        await counter.setShouldFail(true)
        let restartedProvider = AntigravityProvider(
            quotaCacheURL: cacheURL,
            successTTLSeconds: 180,
            failureRetrySeconds: 25,
            cliRunner: { _ in
                let (_, fail) = await counter.incrementAndShouldFail()
                return fail ? nil : validJSON
            }
        )

        // Immediate launch read gets persisted disk quota right away (zero blank/local flicker!)
        let instantBoot = await restartedProvider.collect(settings: settings, now: Date())
        #expect(instantBoot.quotaSignals.first(where: { $0.windowType == .fiveHour })?.usedPercent == 12.0)

        // After TTL expires, transient CLI failure MUST preserve lastGoodCLIQuota instead of dropping signals!
        let futureNow = Date().addingTimeInterval(400)
        await restartedProvider.ensureFreshCLIQuota(settings: settings, now: futureNow)
        let afterTransientFail = await restartedProvider.collect(settings: settings, now: futureNow)
        #expect(afterTransientFail.quotaSignals.first(where: { $0.windowType == .fiveHour })?.usedPercent == 12.0)
        #expect(afterTransientFail.quotaSignals.first(where: { $0.windowType == .weekly })?.usedPercent == 36.0)
    }
}

@Suite("Codex Provider")
struct CodexProviderTests {

    @Test func `Rollout parses token_usage_record, reasoning tokens, speed, and rate_limits without double counting`() throws {
        let jsonl = """
        {"timestamp":"2026-12-20T04:06:23.000Z","type":"session_meta","payload":{"id":"sess-abc","cwd":"/tmp/demo-app"}}
        {"timestamp":"2026-12-20T04:06:24.000Z","type":"event_msg","payload":{"type":"user_message","message":"重构登录模块并补充单测"}}
        {"timestamp":"2026-12-20T04:06:28.000Z","type":"token_usage_record","payload":{"response_id":"resp_1","model":"gpt-6.3-astra","usage":{"input_tokens":16519,"cached_input_tokens":11136,"cache_write_input_tokens":0,"output_tokens":200,"reasoning_output_tokens":45,"total_tokens":16719}}}
        {"timestamp":"2026-12-20T04:06:28.100Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":16519,"cached_input_tokens":11136,"cache_write_input_tokens":0,"output_tokens":200,"reasoning_output_tokens":45,"total_tokens":16719},"last_token_usage":{"input_tokens":16519,"cached_input_tokens":11136,"cache_write_input_tokens":0,"output_tokens":200,"reasoning_output_tokens":45,"total_tokens":16719},"model_context_window":258400},"rate_limits":{"plan_type":"prolite","primary":{"used_percent":42.0,"window_minutes":300,"resets_at":1797914688},"secondary":{"used_percent":18.0,"window_minutes":10080,"resets_at":1798519488}}}}
        {"timestamp":"2026-12-20T04:06:28.200Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":16519,"cached_input_tokens":11136,"cache_write_input_tokens":0,"output_tokens":200,"reasoning_output_tokens":45,"total_tokens":16719}},"rate_limits":{"plan_type":"prolite","primary":{"used_percent":42.0,"window_minutes":300,"resets_at":1797914688},"secondary":{"used_percent":18.0,"window_minutes":10080,"resets_at":1798519488}}}}
        """

        let isolatedCatalog = ModelCatalogService(
            configuration: ModelCatalogConfiguration(
                codexModelsCacheURL: URL(fileURLWithPath: "/nonexistent/codex.json"),
                grokModelCatalogURL: URL(fileURLWithPath: "/nonexistent/grok.json"),
                liteLLMCacheURL: URL(fileURLWithPath: "/nonexistent/litellm.json"),
                overrideFileURLs: [],
                enableRemoteSync: false
            ),
            loadImmediately: true
        )
        let parsed = CodexProvider.parseRolloutContent(jsonl, fallbackSessionId: "fallback", catalog: isolatedCatalog)
        let session = try #require(parsed.session)
        #expect(parsed.turns.count == 1)
        #expect(session.title == "重构登录模块并补充单测")
        #expect(session.modelName == "gpt-6.3-astra")
        #expect(session.tokens.uncachedInput == 16519 - 11136)
        #expect(session.tokens.cacheRead == 11136)
        #expect(session.tokens.output == 200)
        #expect(session.tokens.reasoning == 45)
        #expect(session.tokens.totalTokens == 16719)
        #expect(session.contextWindowLimit == 258400)

        let speed = try #require(session.latestTokensPerSec)
        #expect(abs(speed - 50.0) < 0.1)
        #expect(parsed.latestRateLimit?.planType == "prolite")
        #expect(parsed.latestRateLimit?.primaryUsedPercent == 42.0)
        #expect(parsed.latestRateLimit?.secondaryUsedPercent == 18.0)
    }

    @Test func `Legacy token_count fallback deduplicates identical cumulative snapshots`() throws {
        let jsonl = """
        {"timestamp":"2026-12-20T04:00:00.000Z","type":"turn_context","payload":{"model":"codex-mini"}}
        {"timestamp":"2026-12-20T04:00:05.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":5000,"cached_input_tokens":3000,"output_tokens":100,"reasoning_output_tokens":20,"total_tokens":5100}}}}
        {"timestamp":"2026-12-20T04:00:05.050Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":5000,"cached_input_tokens":3000,"output_tokens":100,"reasoning_output_tokens":20,"total_tokens":5100}}}}
        {"timestamp":"2026-12-20T04:00:15.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":12000,"cached_input_tokens":9000,"output_tokens":400,"reasoning_output_tokens":120,"total_tokens":12400}}}}
        """
        let parsed = CodexProvider.parseRolloutContent(jsonl, fallbackSessionId: "legacy-1")
        let session = try #require(parsed.session)
        #expect(parsed.turns.count == 2)
        #expect(session.tokens.totalTokens == 12400)
        #expect(session.tokens.reasoning == 120)
    }

    @Test func `Expired rate_limit resets to zero used percent automatically`() throws {
        let now = try #require(DateParsing.parseISO8601("2026-12-26T14:00:00Z"))
        let sampledAt = now.addingTimeInterval(-7200)

        let expiredSignal = CodexProvider.makeQuotaSignal(
            windowType: .weekly,
            rawUsedPercent: 35.0,
            resetsAt: now.addingTimeInterval(-3600),
            sampledAt: sampledAt,
            now: now
        )
        #expect(expiredSignal.usedPercent == 0.0)
        #expect(expiredSignal.resetsAt == nil)
        #expect(expiredSignal.sampledAt == sampledAt)

        let activeSignal = CodexProvider.makeQuotaSignal(
            windowType: .fiveHour,
            rawUsedPercent: 12.0,
            resetsAt: now.addingTimeInterval(3600),
            sampledAt: sampledAt,
            authNewerThanLog: true,
            now: now
        )
        #expect(activeSignal.usedPercent == 12.0)
        #expect(activeSignal.note != nil)
    }
}

@Suite("Grok Build & Billing Cycles")
struct GrokBuildProviderTests {

    @Test func `Read-only Cursor state.vscdb extracts model, token breakdown, and exact speed`() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("grok-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dbURL = tmpDir.appendingPathComponent("state.vscdb")
        var db: OpaquePointer?
        try #require(sqlite3_open(dbURL.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }

        let createSQL = "CREATE TABLE cursorDiskKV (key TEXT PRIMARY KEY, value BLOB);"
        try #require(sqlite3_exec(db, createSQL, nil, nil, nil) == SQLITE_OK)

        let compJSON = #"{"name":"优化 SwiftUI 列表性能","createdAt":1766700000000,"modelConfig":{"modelName":"claude-4.5-sonnet"}}"#
        let bubbleJSON = #"{"type":2,"createdAt":"2026-12-26T10:00:00Z","tokenCount":{"inputTokens":12000,"outputTokens":1500,"cacheReadTokens":8000},"modelInfo":{"modelName":"claude-4.5-sonnet"},"timingInfo":{"clientStartTime":1766743200000,"clientEndTime":1766743215000}}"#

        func insert(key: String, val: String) throws {
            var stmt: OpaquePointer?
            sqlite3_prepare_v2(db, "INSERT INTO cursorDiskKV (key, value) VALUES (?, ?);", -1, &stmt, nil)
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, (key as NSString).utf8String, -1, nil)
            sqlite3_bind_text(stmt, 2, (val as NSString).utf8String, -1, nil)
            try #require(sqlite3_step(stmt) == SQLITE_DONE)
        }

        try insert(key: "composerData:comp-1", val: compJSON)
        try insert(key: "bubbleId:comp-1:bub-1", val: bubbleJSON)

        let parsed = GrokBuildProvider.parseCursorStateDB(at: dbURL)
        let session = try #require(parsed.sessions.first)
        #expect(parsed.sessions.count == 1)
        #expect(session.title == "优化 SwiftUI 列表性能")
        #expect(session.modelName == "claude-4.5-sonnet")
        #expect(session.tokens.uncachedInput == 4000)
        #expect(session.tokens.cacheRead == 8000)
        #expect(session.tokens.output == 1500)
        let speed = try #require(session.latestTokensPerSec)
        #expect(abs(speed - 100.0) < 0.1)
    }

    struct BillingCycleCase: Sendable {
        let year: Int
        let month: Int
        let day: Int
        let cycleDay: Int
        let expectedStart: String
        let expectedReset: String
    }

    @Test(
        "Legacy Cursor monthly billing cycle calculates accurate reset windows",
        arguments: [
            BillingCycleCase(year: 2026, month: 12, day: 26, cycleDay: 15, expectedStart: "2026-12-15", expectedReset: "2027-01-15"),
            BillingCycleCase(year: 2026, month: 12, day: 10, cycleDay: 15, expectedStart: "2026-11-15", expectedReset: "2026-12-15"),
            BillingCycleCase(year: 2026, month: 12, day: 1, cycleDay: 1, expectedStart: "2026-12-01", expectedReset: "2027-01-01"),
            BillingCycleCase(year: 2027, month: 1, day: 5, cycleDay: 28, expectedStart: "2026-12-28", expectedReset: "2027-01-28")
        ]
    )
    func monthlyBillingCycle(_ testCase: BillingCycleCase) throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(secondsFromGMT: 8 * 3600))
        let now = try #require(cal.date(from: DateComponents(year: testCase.year, month: testCase.month, day: testCase.day, hour: 12)))

        let range = DateParsing.currentMonthlyCycleRange(now: now, cycleDay: testCase.cycleDay, calendar: cal)
        #expect(DateParsing.localDayKey(for: range.start, calendar: cal) == testCase.expectedStart)
        #expect(DateParsing.localDayKey(for: range.nextReset, calendar: cal) == testCase.expectedReset)
    }
}

@Suite("Metrics Aggregation & Guardrails")
struct MetricsAggregatorTests {

    @Test func `Depletion pacing predicts exhaustion and honors custom agent order`() throws {
        let now = try #require(DateParsing.parseISO8601("2026-12-26T14:00:00Z"))
        let turn = TurnUsageEvent(
            id: "t1",
            agent: .codex,
            sessionId: "s1",
            timestamp: now.addingTimeInterval(-600),
            modelName: "gpt-6.3-astra",
            tokens: TokenBreakdown(uncachedInput: 50_000, cacheRead: 150_000, output: 10_000, reasoning: 3_000)
        )

        let codexRes = ProviderCollectResult(
            agent: .codex,
            isDetected: true,
            planLabel: "Plus",
            sessions: [],
            turns: [turn],
            quotaSignals: [
                ProviderQuotaSignal(
                    windowType: .fiveHour,
                    usedPercent: 50.0,
                    resetsAt: now.addingTimeInterval(3 * 3600),
                    source: .localLogRateLimit
                )
            ]
        )

        let grokRes = ProviderCollectResult(
            agent: .grokBuild,
            isDetected: true,
            planLabel: "原 Cursor 按月套餐",
            sessions: [],
            turns: [],
            quotaSignals: []
        )

        var settings = MonitorSettings.default
        settings.grokPlanMode = .legacyCursorMonthly
        settings.grokBillingCycleDay = 15
        settings.agentOrder = [.grokBuild, .codex, .antigravity]

        let snap = MetricsAggregator.buildSnapshot(from: [codexRes, grokRes], settings: settings, now: now)
        #expect(snap.agents.map(\.agent) == [.grokBuild, .codex])

        let codexSnap = try #require(snap.agents.first(where: { $0.agent == .codex }))
        let fiveHour = try #require(codexSnap.quotas.first(where: { $0.windowType == .fiveHour }))
        #expect(fiveHour.remainingPercent == 50.0)
        #expect(fiveHour.willExhaustBeforeReset)

        let grokSnap = try #require(snap.agents.first(where: { $0.agent == .grokBuild }))
        #expect(grokSnap.quotas.first?.windowType == .monthly)
    }

    @Test func `AgentSnapshot equality ignores volatile lastSyncedAt timestamp`() {
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_000_005)
        let s1 = AgentSnapshot(agent: .codex, isDetected: true, lastSyncedAt: t1)
        let s2 = AgentSnapshot(agent: .codex, isDetected: true, lastSyncedAt: t2)
        #expect(s1 == s2)
    }

    @Test(
        "Turn throughput filters implausible duration or speed artifacts",
        arguments: [
            (output: 100, duration: 2.0, valid: true),
            (output: 500, duration: 0.1, valid: false),
            (output: 0, duration: 5.0, valid: false),
            (output: 50_000, duration: 1.0, valid: false)
        ]
    )
    func speedSanityGuard(output: Int, duration: Double, valid: Bool) {
        let turn = TurnUsageEvent(
            id: "speed-test",
            agent: .antigravity,
            sessionId: "s",
            timestamp: Date(),
            modelName: "Gemini 4 Neon (High)",
            tokens: TokenBreakdown(output: output),
            durationSeconds: duration,
            speedConfidence: .liveEstimated
        )
        #expect((turn.tokensPerSecond != nil) == valid)
    }

    @Test func `MonitorEngine coalesces overlapping refreshNow calls without concurrent sweeps`() async {
        actor OverlapProbe: AgentProvider {
            nonisolated let agentID: AgentID = "probe"
            nonisolated let descriptor = AgentDescriptor(id: "probe", displayName: "Probe", shortName: "PRB")
            var active = 0
            var maxConcurrent = 0
            var totalCalls = 0

            func collect(settings: MonitorSettings, now: Date) async -> ProviderCollectResult {
                active += 1
                totalCalls += 1
                if active > maxConcurrent { maxConcurrent = active }
                try? await Task.sleep(for: .milliseconds(60))
                active -= 1
                return ProviderCollectResult(agent: agentID, descriptor: descriptor, isDetected: true)
            }
        }

        let probe = OverlapProbe()
        let engine = MonitorEngine(settings: .default, providers: [probe])

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<5 {
                group.addTask {
                    _ = await engine.refreshNow()
                }
            }
        }

        let maxC = await probe.maxConcurrent
        let calls = await probe.totalCalls
        #expect(maxC == 1)
        #expect(calls <= 2)
    }
}

@Suite("Dynamic Model Catalog (4-Layer)")
struct ModelCatalogServiceTests {

    @Test func `Four-layer priority resolves client cache, LiteLLM, user overrides, and family fallback`() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("catalog-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // Layer 1a: Codex models_cache.json (272000 * 95% = 258400)
        let codexURL = tmpDir.appendingPathComponent("models_cache.json")
        let codexJSON = """
        {
          "models": [
            {
              "slug": "gpt-6.3-astra",
              "display_name": "GPT-6.3-Astra",
              "context_window": 272000,
              "effective_context_window_percent": 95
            }
          ]
        }
        """
        try codexJSON.write(to: codexURL, atomically: true, encoding: .utf8)

        // Layer 1b: Grok Build model-catalog.json (nested accounts.slots.catalog.value)
        let grokURL = tmpDir.appendingPathComponent("model-catalog.json")
        let grokJSON = """
        {
          "version": 1,
          "accounts": {
            "acct-1": {
              "usedAtMs": 1766700000000,
              "slots": {
                "catalog": {
                  "atMs": 1766700000000,
                  "value": {
                    "options": [
                      {
                        "id": "grok-4.7",
                        "label": "Grok 4.7",
                        "clientDisplayName": "Grok 4.7",
                        "serverModelName": "grok-4.7",
                        "knownNames": ["grok-4.7", "grok-4.7-high"],
                        "contextWindow": { "standard": 256000, "max": 500000 }
                      }
                    ],
                    "names": {
                      "grok-4.7-high": "Grok 4.7 High"
                    }
                  }
                }
              }
            }
          }
        }
        """
        try grokJSON.write(to: grokURL, atomically: true, encoding: .utf8)

        // Layer 2: LiteLLM cached JSON (raw format) — includes gemini-4-neon-high with native 1M context
        let liteURL = tmpDir.appendingPathComponent("litellm_catalog_cache.json")
        let liteJSON = """
        {
          "gpt-6.3-astra": {
            "input_cost_per_token": 0.0000025,
            "cache_read_input_token_cost": 0.00000025,
            "cache_creation_input_token_cost": 0.000003,
            "output_cost_per_token": 0.000012,
            "max_input_tokens": 300000
          },
          "anthropic/claude-sonnet-4-5": {
            "input_cost_per_token": 0.000003,
            "cache_read_input_token_cost": 0.0000003,
            "cache_creation_input_token_cost": 0.00000375,
            "output_cost_per_token": 0.000015,
            "max_input_tokens": 200000
          },
          "gemini-4-neon-high": {
            "input_cost_per_token": 0.00000125,
            "cache_read_input_token_cost": 0.00000031,
            "output_cost_per_token": 0.00001,
            "max_input_tokens": 1000000
          }
        }
        """
        try liteJSON.write(to: liteURL, atomically: true, encoding: .utf8)

        // Layer 3: User model_overrides.json (highest priority when matched)
        let overrideURL = tmpDir.appendingPathComponent("model_overrides.json")
        let overrideJSON = """
        {
          "schemaVersion": 1,
          "rules": [
            {
              "matchPrefix": "my-custom-",
              "displayName": "My Custom LLM",
              "contextWindow": 131072,
              "rates": {
                "uncachedInputPer1M": 0.5,
                "cacheReadPer1M": 0.05,
                "cacheWritePer1M": 0.5,
                "outputPer1M": 1.5
              }
            },
            {
              "model": "claude-sonnet-4-5",
              "rates": {
                "uncachedInputPer1M": 1.0,
                "cacheReadPer1M": 0.1,
                "cacheWritePer1M": 1.25,
                "outputPer1M": 5.0
              }
            }
          ]
        }
        """
        try overrideJSON.write(to: overrideURL, atomically: true, encoding: .utf8)

        let catalog = ModelCatalogService(
            configuration: ModelCatalogConfiguration(
                codexModelsCacheURL: codexURL,
                grokModelCatalogURL: grokURL,
                liteLLMCacheURL: liteURL,
                overrideFileURLs: [overrideURL],
                enableRemoteSync: false
            ),
            loadImmediately: true
        )

        // 1) Codex model hits Client Cache for displayName & effective context (258400 beats LiteLLM 300000),
        //    and falls through to LiteLLM for pricing rates!
        let codexMeta = catalog.resolve(modelName: "gpt-6.3-astra", agentId: "codex")
        #expect(codexMeta.displayName == "GPT-6.3-Astra")
        #expect(codexMeta.displayNameSource == .clientLocalCache)
        #expect(codexMeta.contextWindow == 258_400)
        #expect(codexMeta.contextWindowSource == .clientLocalCache)
        #expect(abs(codexMeta.rate.uncachedInputPer1M - 2.5) < 0.001)
        #expect(abs(codexMeta.rate.outputPer1M - 12.0) < 0.001)
        #expect(codexMeta.rateSource == .remoteLiteLLM)

        // 2) Grok Build model hits Client Cache nested catalog + names map
        let grokMeta = catalog.resolve(modelName: "grok-4.7-high", agentId: "grokBuild")
        #expect(grokMeta.displayName == "Grok 4.7 High")
        #expect(grokMeta.contextWindow == 256_000)
        #expect(grokMeta.contextWindowSource == .clientLocalCache)

        // 3) User override beats LiteLLM for rate, while unspecified contextWindow still resolves from LiteLLM!
        let claudeMeta = catalog.resolve(modelName: "claude-sonnet-4-5", agentId: "claudeCode")
        #expect(claudeMeta.contextWindow == 200_000)
        #expect(claudeMeta.contextWindowSource == .remoteLiteLLM)
        #expect(abs(claudeMeta.rate.outputPer1M - 5.0) < 0.001)
        #expect(claudeMeta.rateSource == .userOverride)

        // 4) User model_overrides.json prefix match
        let customMeta = catalog.resolve(modelName: "my-custom-v2", agentId: "custom")
        #expect(customMeta.displayName == "My Custom LLM")
        #expect(customMeta.displayNameSource == .userOverride)
        #expect(customMeta.contextWindow == 131_072)
        #expect(customMeta.contextWindowSource == .userOverride)
        #expect(abs(customMeta.rate.outputPer1M - 1.5) < 0.001)
        #expect(customMeta.rateSource == .userOverride)

        // 5) Platform-specific Antigravity Gemini 4 rule (512K) beats LiteLLM's upstream 1M context,
        //    while non-Antigravity agents still receive LiteLLM's native 1M context!
        let agyMeta = catalog.resolve(modelName: "gemini-4-neon-high", agentId: "antigravity")
        #expect(agyMeta.displayName == "Gemini 4 Neon (High)")
        #expect(agyMeta.displayNameSource == .builtInRule)
        #expect(agyMeta.contextWindow == 512_000)
        #expect(agyMeta.contextWindowSource == .builtInRule)
        #expect(agyMeta.rateSource == .remoteLiteLLM)

        let genericGeminiMeta = catalog.resolve(modelName: "gemini-4-neon-high", agentId: "geminiCLI")
        #expect(genericGeminiMeta.contextWindow == 1_000_000)
        #expect(genericGeminiMeta.contextWindowSource == .remoteLiteLLM)

        // 6) Unknown brand-new model falls back cleanly to Family Fallback
        let fallbackMeta = catalog.resolve(modelName: "brand-new-unknown-model", agentId: "other")
        #expect(fallbackMeta.displayName == "brand-new-unknown-model")
        #expect(fallbackMeta.contextWindowSource == .familyFallback)
        #expect(fallbackMeta.rateSource == .familyFallback)
        #expect(fallbackMeta.contextWindow == 200_000)
    }

    @Test func `User model_overrides.json overrides built-in platform rule and client local cache`() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("catalog-override-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let codexURL = tmpDir.appendingPathComponent("models_cache.json")
        let codexJSON = """
        {
          "models": [
            {
              "slug": "gpt-6.3-astra",
              "display_name": "GPT-6.3-Astra",
              "context_window": 272000,
              "effective_context_window_percent": 95
            }
          ]
        }
        """
        try codexJSON.write(to: codexURL, atomically: true, encoding: .utf8)

        let overrideURL = tmpDir.appendingPathComponent("model_overrides.json")
        let overrideJSON = """
        [
          {
            "matchPrefix": "gemini-4",
            "agentId": "antigravity",
            "contextWindow": 1000000
          },
          {
            "model": "gpt-6.3-astra",
            "contextWindow": 128000
          }
        ]
        """
        try overrideJSON.write(to: overrideURL, atomically: true, encoding: .utf8)

        let catalog = ModelCatalogService(
            configuration: ModelCatalogConfiguration(
                codexModelsCacheURL: codexURL,
                grokModelCatalogURL: tmpDir.appendingPathComponent("missing-grok.json"),
                liteLLMCacheURL: tmpDir.appendingPathComponent("missing-lite.json"),
                overrideFileURLs: [overrideURL],
                enableRemoteSync: false
            ),
            loadImmediately: true
        )

        let meta = catalog.resolve(modelName: "gemini-4-neon-high", agentId: "antigravity")
        #expect(meta.contextWindow == 1_000_000)
        #expect(meta.contextWindowSource == .userOverride)
        // Display name still resolves from built-in rule because user override omitted displayName
        #expect(meta.displayName == "Gemini 4 Neon (High)")
        #expect(meta.displayNameSource == .builtInRule)

        // User override also beats Codex client local cache for contextWindow while keeping client displayName
        let codexMeta = catalog.resolve(modelName: "gpt-6.3-astra", agentId: "codex")
        #expect(codexMeta.contextWindow == 128_000)
        #expect(codexMeta.contextWindowSource == .userOverride)
        #expect(codexMeta.displayName == "GPT-6.3-Astra")
        #expect(codexMeta.displayNameSource == .clientLocalCache)
    }
}

@Suite("Declarative JSONL & Script Plugin Providers")
struct PluggableProviderTests {

    @Test func `Claude Code declarative JSONL template parses usage, cache write, reasoning, and title`() throws {
        let jsonl = """
        {"type":"summary","summary":"重构认证中间层并补充测试","timestamp":"2026-12-26T10:00:00Z"}
        {"type":"user","timestamp":"2026-12-26T10:00:01Z","message":{"role":"user","content":[{"type":"text","text":"请重构登录流程"}]}}
        {"type":"assistant","timestamp":"2026-12-26T10:00:11Z","message":{"model":"claude-sonnet-4-5","usage":{"input_tokens":1200,"cache_read_input_tokens":18000,"cache_creation_input_tokens":500,"output_tokens":600,"thinking_tokens":180}}}
        """
        let isolatedCatalog = ModelCatalogService(
            configuration: ModelCatalogConfiguration(
                codexModelsCacheURL: URL(fileURLWithPath: "/nonexistent/c.json"),
                grokModelCatalogURL: URL(fileURLWithPath: "/nonexistent/g.json"),
                liteLLMCacheURL: URL(fileURLWithPath: "/nonexistent/l.json"),
                overrideFileURLs: [],
                enableRemoteSync: false
            ),
            loadImmediately: true
        )

        let parsed = DeclarativeJSONLProvider.parseJSONLContent(
            jsonl,
            fallbackSessionId: "claude-sess-1",
            config: DeclarativeProviderTemplates.claudeCode,
            catalog: isolatedCatalog
        )
        let session = try #require(parsed.session)
        #expect(parsed.turns.count == 1)
        #expect(session.agent == .claudeCode)
        #expect(session.title == "重构认证中间层并补充测试")
        #expect(session.modelName == "claude-sonnet-4-5")
        // inputIncludesCache == false -> uncachedInput stays 1200, separate from cacheRead 18000 & cacheWrite 500
        #expect(session.tokens.uncachedInput == 1200)
        #expect(session.tokens.cacheRead == 18000)
        #expect(session.tokens.cacheWrite == 500)
        #expect(session.tokens.output == 600)
        #expect(session.tokens.reasoning == 180)
        #expect(session.tokens.totalTokens == 20300)
        let speed = try #require(session.latestTokensPerSec)
        #expect(abs(speed - 60.0) < 0.1)
    }

    @Test func `Gemini CLI declarative JSON template parses single-file chats array`() throws {
        let json = """
        {
          "sessionId": "gem-chat-42",
          "startTime": "2026-12-26T12:00:00Z",
          "messages": [
            {"type": "user", "timestamp": "2026-12-26T12:00:00Z", "content": "解释 Swift 6 Actor 隔离规则"},
            {"type": "gemini", "timestamp": "2026-12-26T12:00:08Z", "model": "gemini-2.5-pro", "tokens": {"input": 10000, "cached": 7000, "output": 400, "thoughts": 120}}
          ]
        }
        """
        let isolatedCatalog = ModelCatalogService(
            configuration: ModelCatalogConfiguration(
                codexModelsCacheURL: URL(fileURLWithPath: "/nonexistent/c.json"),
                grokModelCatalogURL: URL(fileURLWithPath: "/nonexistent/g.json"),
                liteLLMCacheURL: URL(fileURLWithPath: "/nonexistent/l.json"),
                overrideFileURLs: [],
                enableRemoteSync: false
            ),
            loadImmediately: true
        )
        let fakeURL = URL(fileURLWithPath: "/tmp/chats/session-gem-42.json")
        let parsed = DeclarativeJSONLProvider.parseFileContent(
            json,
            fileURL: fakeURL,
            fallbackSessionId: "session-gem-42",
            config: DeclarativeProviderTemplates.geminiCLI,
            catalog: isolatedCatalog
        )
        let session = try #require(parsed.session)
        #expect(session.agent == .geminiCLI)
        #expect(session.title == "解释 Swift 6 Actor 隔离规则")
        // inputIncludesCache == true -> uncachedInput = 10000 - 7000 = 3000
        #expect(session.tokens.uncachedInput == 3000)
        #expect(session.tokens.cacheRead == 7000)
        #expect(session.tokens.output == 400)
        #expect(session.tokens.reasoning == 120)
        #expect(session.contextWindowLimit == 1_000_000)
    }

    @Test func `Schema drift detection flags recent non-empty logs that yield zero turns`() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("drift-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let logFile = tmpDir.appendingPathComponent("session-1.jsonl")
        try #"{"event":"new_v2_format","metrics":{"prompt":999,"completion":88}}"#.write(
            to: logFile,
            atomically: true,
            encoding: .utf8
        )

        var cfg = DeclarativeProviderTemplates.claudeCode
        cfg.source.rootPaths = [tmpDir.path]

        let provider = DeclarativeJSONLProvider(config: cfg)
        let result = await provider.collect(settings: .default, now: Date())

        #expect(result.isDetected)
        #expect(result.turns.isEmpty)
        #expect(result.statusNote == DeclarativeJSONLProvider.schemaDriftStatusNote)
    }

    @Test func `ScriptPluginProvider enforces opt-in security boundary and parses stdout JSON when enabled`() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("plugin-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let markerFile = tmpDir.appendingPathComponent("executed.flag")
        let scriptURL = tmpDir.appendingPathComponent("mock-plugin.sh")
        let scriptBody = """
        #!/bin/sh
        touch "\(markerFile.path)"
        cat <<'EOF'
        {
          "isDetected": true,
          "planLabel": "Corp Gateway",
          "statusNote": "Synced from mock plugin",
          "quotas": [
            {
              "windowType": "monthly",
              "usedPercent": 25.0,
              "source": "officialAPI"
            }
          ],
          "turns": [
            {
              "id": "gw-1",
              "agent": "corpGateway",
              "sessionId": "s-gw",
              "timestamp": "2026-12-26T13:30:00Z",
              "modelName": "claude-sonnet-4-5",
              "tokens": { "uncachedInput": 2000, "cacheRead": 1000, "cacheWrite": 0, "output": 500 },
              "speedConfidence": "unavailable",
              "isCheckpoint": false
            }
          ]
        }
        EOF
        """
        try scriptBody.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let manifest = ScriptPluginManifest(
            agent: AgentDescriptor(
                id: "corpGateway",
                displayName: "Corp Gateway",
                shortName: "CGW",
                accentHex: "#8B5CF6"
            ),
            script: ScriptPluginSpec(
                executablePath: scriptURL.path,
                pollIntervalSeconds: 60,
                timeoutSeconds: 5,
                readOnlyDescription: "Mock read-only plugin"
            )
        )
        let provider = ScriptPluginProvider(manifest: manifest)

        // 1) Security boundary: default settings have enableExternalScriptPlugins == false -> NEVER execute script!
        let disabledRes = await provider.collect(settings: .default)
        #expect(!disabledRes.isDetected)
        #expect(disabledRes.statusNote == ScriptPluginProvider.disabledStatusNote)
        #expect(!FileManager.default.fileExists(atPath: markerFile.path))

        // 2) Explicitly enabled -> executes script and parses ProviderPluginOutput
        var enabledSettings = MonitorSettings.default
        enabledSettings.enableExternalScriptPlugins = true
        let enabledRes = await provider.collect(settings: enabledSettings)
        #expect(FileManager.default.fileExists(atPath: markerFile.path))
        #expect(enabledRes.isDetected)
        #expect(enabledRes.planLabel == "Corp Gateway")
        #expect(enabledRes.turns.count == 1)
        #expect(enabledRes.quotaSignals.first?.usedPercent == 25.0)
    }

    @Test func `ProviderLoader loads custom JSONL files and hides undetected built-in templates`() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("loader-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let customConfig = DeclarativeProviderConfig(
            agent: AgentDescriptor(
                id: "myCustomCLI",
                displayName: "My CLI",
                shortName: "MYC",
                accentHex: "#10B981",
                hideWhenNotDetected: false
            ),
            source: DeclarativeSourceSpec(rootPaths: [tmpDir.path], filePattern: "*.jsonl"),
            mapping: DeclarativeMappingSpec(
                usagePaths: DeclarativeUsagePaths(input: ["in"], output: ["out"])
            )
        )
        let data = try JSONEncoder().encode(customConfig)
        try data.write(to: tmpDir.appendingPathComponent("my-custom.json"))

        let registry = AgentRegistry()
        let loaded = ProviderLoader.loadDynamicProviders(
            from: tmpDir,
            includeBuiltInTemplates: true,
            registry: registry
        )

        #expect(loaded.dynamicDescriptors.contains(where: { $0.id == "myCustomCLI" }))
        #expect(registry.descriptor(for: "myCustomCLI").displayName == "My CLI")

        // Undetected built-in template with hideWhenNotDetected == true should be omitted from MonitorSnapshot
        let hiddenResult = ProviderCollectResult(
            agent: .claudeCode,
            descriptor: DeclarativeProviderTemplates.claudeCode.agent,
            isDetected: false
        )
        let visibleResult = ProviderCollectResult(
            agent: "myCustomCLI",
            descriptor: customConfig.agent,
            isDetected: true
        )
        let snap = MetricsAggregator.buildSnapshot(
            from: [hiddenResult, visibleResult],
            settings: .default,
            registry: registry
        )
        #expect(snap.agents.map(\.agent) == ["myCustomCLI"])
    }
}

@Suite("Settings Backward Compatibility (v1 -> v2)")
struct SettingsMigrationTests {

    @Test func `Legacy v1 UserDefaults payload migrates cleanly into v2 without losing config`() throws {
        let suiteName = "com.agenttokenhud.test.migration.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Exact v1 JSON schema before v2.0 fields existed
        let v1JSON = """
        {
          "showFloatingHUD": false,
          "hudDisplayMode": "card",
          "hudClickThrough": true,
          "menuBarMetricMode": "todayTokens",
          "showSubagentsByDefault": true,
          "agentOrder": ["grokBuild", "codex", "antigravity"],
          "pinnedSessionId": "codex:sess-999",
          "refreshIntervalSeconds": 10.0,
          "enableQuotaAlerts": false,
          "alertThresholdPercent": 90.0,
          "enableAgyCLIQuota": false,
          "customAgyCLIPath": "/opt/homebrew/bin/agy",
          "antigravityRootPath": "",
          "antigravity5hBudgetTokens": 500000,
          "antigravityWeeklyBudgetTokens": 2000000,
          "antigravityMonthlyBudgetTokens": 8000000,
          "codexRootPath": "",
          "codexMonthlyBudgetTokens": 10000000,
          "grokPlanMode": "legacyCursorMonthly",
          "grokBillingCycleDay": 18,
          "grokMonthlyBudgetTokens": 4000000,
          "grokWeeklyBudgetTokens": 0,
          "grokRootPath": "",
          "cursorGlobalStoragePath": "",
          "grokAdminAPIKey": ""
        }
        """
        defaults.set(Data(v1JSON.utf8), forKey: MonitorSettings.legacyV1StorageKey)

        let migrated = MonitorSettings.load(from: defaults)
        #expect(migrated.showFloatingHUD == false)
        #expect(migrated.hudDisplayMode == .card)
        #expect(migrated.hudClickThrough == true)
        #expect(migrated.menuBarMetricMode == .todayTokens)
        #expect(migrated.agentOrder == [.grokBuild, .codex, .antigravity])
        #expect(migrated.pinnedSessionId == "codex:sess-999")
        #expect(migrated.antigravity5hBudgetTokens == 500_000)
        #expect(migrated.codexMonthlyBudgetTokens == 10_000_000)
        #expect(migrated.grokBillingCycleDay == 18)
        #expect(migrated.grokMonthlyBudgetTokens == 4_000_000)
        // New v2 defaults safely applied
        #expect(migrated.enableRemoteModelCatalog == true)
        #expect(migrated.enableExternalScriptPlugins == false)
        // Persisted into v2 storage key
        #expect(defaults.data(forKey: MonitorSettings.storageKey) != nil)
    }
}
