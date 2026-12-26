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

        let parsed = CodexProvider.parseRolloutContent(jsonl, fallbackSessionId: "fallback")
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
}
