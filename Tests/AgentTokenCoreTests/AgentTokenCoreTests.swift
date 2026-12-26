import AgentTokenCore
import Foundation
import SQLite3
import XCTest

final class AgentTokenCoreTests: XCTestCase {

    // MARK: - 1. Antigravity Transcript Parser Tests

    func testAntigravityTranscriptAccountingAndCheckpoint() {
        let jsonl = """
        {"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-26T13:00:31Z","content":"<USER_REQUEST>\\n帮我分析 token 消耗\\n</USER_REQUEST>"}
        {"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-26T13:00:31Z","model":"gemini-4-neon-high","input_tokens":23644,"cache_read_tokens":0,"output_tokens":572}
        {"step_index":2,"source":"SYSTEM","type":"GENERIC","status":"DONE","created_at":"2026-12-26T13:00:40Z"}
        {"step_index":5,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-26T13:00:55Z","model":"gemini-4-neon-high","input_tokens":6744,"cache_read_tokens":23645,"output_tokens":947}
        {"step_index":6,"source":"SYSTEM","type":"GENERIC","status":"DONE","created_at":"2026-12-26T13:01:10Z"}
        {"step_index":7,"source":"MODEL","type":"CHECKPOINT","status":"DONE","created_at":"2026-12-26T13:01:20Z","input_tokens":30000,"cache_read_tokens":0,"output_tokens":1000}
        """

        let parsed = AntigravityProvider.parseTranscriptContent(jsonl, conversationId: "conv-12345678")
        XCTAssertNotNil(parsed.session)
        XCTAssertTrue(parsed.hasUserRequestWrapper)
        XCTAssertEqual(parsed.turns.count, 3)

        let session = parsed.session!
        XCTAssertEqual(session.title, "帮我分析 token 消耗")
        XCTAssertEqual(session.modelName, "Gemini 4 Neon (High)")
        // Antigravity: input_tokens is uncached, cache_read_tokens is separate
        XCTAssertEqual(session.tokens.uncachedInput, 23644 + 6744 + 30000)
        XCTAssertEqual(session.tokens.cacheRead, 23645)
        XCTAssertEqual(session.tokens.output, 572 + 947 + 1000)
        XCTAssertNil(session.tokens.reasoning)
        XCTAssertEqual(session.tokens.totalInput, 23644 + 6744 + 30000 + 23645)
        // Latest non-checkpoint context window usage: step 5 (6744 + 23645 = 30389)
        XCTAssertEqual(session.contextUsedTokens, 30389)
        // Derived speed from step 1 (572 / 9s ≈ 63.55 tok/s) and step 5 (947 / 15s ≈ 63.13 tok/s)
        XCTAssertNotNil(session.latestTokensPerSec)
        XCTAssertEqual(session.latestTokensPerSec!, 947.0 / 15.0, accuracy: 0.1)
    }

    func testAgyUsageJSONFlexibleParser() throws {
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
        XCTAssertEqual(parsed.planLabel, "Google AI Pro")
        XCTAssertEqual(parsed.signals.count, 2)
        XCTAssertEqual(parsed.signals.first(where: { $0.windowType == .fiveHour })?.usedPercent, 35.0)
        XCTAssertEqual(parsed.signals.first(where: { $0.windowType == .weekly })?.usedPercent, 28.0)
    }

    // MARK: - 2. Codex Rollout Parser Tests

    func testCodexTokenUsageRecordAndRateLimits() {
        let jsonl = """
        {"timestamp":"2026-12-20T04:06:23.000Z","type":"session_meta","payload":{"id":"sess-abc","cwd":"/tmp/demo-app"}}
        {"timestamp":"2026-12-20T04:06:24.000Z","type":"event_msg","payload":{"type":"user_message","message":"重构登录模块并补充单测"}}
        {"timestamp":"2026-12-20T04:06:28.000Z","type":"token_usage_record","payload":{"response_id":"resp_1","model":"gpt-6.3-astra","usage":{"input_tokens":16519,"cached_input_tokens":11136,"cache_write_input_tokens":0,"output_tokens":200,"reasoning_output_tokens":45,"total_tokens":16719}}}
        {"timestamp":"2026-12-20T04:06:28.100Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":16519,"cached_input_tokens":11136,"cache_write_input_tokens":0,"output_tokens":200,"reasoning_output_tokens":45,"total_tokens":16719},"last_token_usage":{"input_tokens":16519,"cached_input_tokens":11136,"cache_write_input_tokens":0,"output_tokens":200,"reasoning_output_tokens":45,"total_tokens":16719},"model_context_window":258400},"rate_limits":{"plan_type":"prolite","primary":{"used_percent":42.0,"window_minutes":300,"resets_at":1797914688},"secondary":{"used_percent":18.0,"window_minutes":10080,"resets_at":1798519488}}}}
        {"timestamp":"2026-12-20T04:06:28.200Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":16519,"cached_input_tokens":11136,"cache_write_input_tokens":0,"output_tokens":200,"reasoning_output_tokens":45,"total_tokens":16719}},"rate_limits":{"plan_type":"prolite","primary":{"used_percent":42.0,"window_minutes":300,"resets_at":1797914688},"secondary":{"used_percent":18.0,"window_minutes":10080,"resets_at":1798519488}}}}
        """

        let parsed = CodexProvider.parseRolloutContent(jsonl, fallbackSessionId: "fallback")
        XCTAssertNotNil(parsed.session)
        XCTAssertEqual(parsed.turns.count, 1) // Must NOT double-count token_count duplicates

        let s = parsed.session!
        XCTAssertEqual(s.title, "重构登录模块并补充单测")
        XCTAssertEqual(s.modelName, "gpt-6.3-astra")
        XCTAssertEqual(s.tokens.uncachedInput, 16519 - 11136)
        XCTAssertEqual(s.tokens.cacheRead, 11136)
        XCTAssertEqual(s.tokens.output, 200)
        XCTAssertEqual(s.tokens.reasoning, 45)
        XCTAssertEqual(s.tokens.totalTokens, 16719)
        XCTAssertEqual(s.contextWindowLimit, 258400)
        // 200 output tokens / 4.0 seconds = 50.0 tok/s
        XCTAssertEqual(s.latestTokensPerSec ?? 0, 50.0, accuracy: 0.1)

        XCTAssertEqual(parsed.latestRateLimit?.planType, "prolite")
        XCTAssertEqual(parsed.latestRateLimit?.primaryUsedPercent, 42.0)
        XCTAssertEqual(parsed.latestRateLimit?.secondaryUsedPercent, 18.0)
    }

    func testCodexExpiredRateLimitAutoResetsTo100Percent() {
        let now = DateParsing.parseISO8601("2026-12-26T14:00:00Z")!
        let pastReset = now.addingTimeInterval(-3600)
        let sampledAt = now.addingTimeInterval(-7200)

        let expiredSignal = CodexProvider.makeQuotaSignal(
            windowType: .weekly,
            rawUsedPercent: 35.0,
            resetsAt: pastReset,
            sampledAt: sampledAt,
            now: now
        )
        XCTAssertEqual(expiredSignal.usedPercent, 0.0)
        XCTAssertNil(expiredSignal.resetsAt)
        XCTAssertEqual(expiredSignal.sampledAt, sampledAt)

        let activeReset = now.addingTimeInterval(3600)
        let activeSignal = CodexProvider.makeQuotaSignal(
            windowType: .fiveHour,
            rawUsedPercent: 12.0,
            resetsAt: activeReset,
            sampledAt: sampledAt,
            authNewerThanLog: true,
            now: now
        )
        XCTAssertEqual(activeSignal.usedPercent, 12.0)
        XCTAssertNotNil(activeSignal.note)
    }

    func testCodexFallbackTokenCountDeduplication() {
        // Older rollout without token_usage_record, with duplicate token_count events
        let jsonl = """
        {"timestamp":"2026-12-20T04:00:00.000Z","type":"turn_context","payload":{"model":"codex-mini"}}
        {"timestamp":"2026-12-20T04:00:05.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":5000,"cached_input_tokens":3000,"output_tokens":100,"reasoning_output_tokens":20,"total_tokens":5100}}}}
        {"timestamp":"2026-12-20T04:00:05.050Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":5000,"cached_input_tokens":3000,"output_tokens":100,"reasoning_output_tokens":20,"total_tokens":5100}}}}
        {"timestamp":"2026-12-20T04:00:15.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":12000,"cached_input_tokens":9000,"output_tokens":400,"reasoning_output_tokens":120,"total_tokens":12400}}}}
        """
        let parsed = CodexProvider.parseRolloutContent(jsonl, fallbackSessionId: "legacy-1")
        XCTAssertEqual(parsed.turns.count, 2)
        XCTAssertEqual(parsed.session?.tokens.totalTokens, 12400)
        XCTAssertEqual(parsed.session?.tokens.reasoning, 120)
    }

    // MARK: - 3. Grok Build (Cursor SQLite + TUI) & Monthly Billing Cycle Tests

    func testGrokBuildReadOnlyCursorSQLite() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("grok-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dbURL = tmpDir.appendingPathComponent("state.vscdb")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }

        let createSQL = "CREATE TABLE cursorDiskKV (key TEXT PRIMARY KEY, value BLOB);"
        XCTAssertEqual(sqlite3_exec(db, createSQL, nil, nil, nil), SQLITE_OK)

        let compJSON = #"{"name":"优化 SwiftUI 列表性能","createdAt":1766700000000,"modelConfig":{"modelName":"claude-4.5-sonnet"}}"#
        let bubbleJSON = #"{"type":2,"createdAt":"2026-12-26T10:00:00Z","tokenCount":{"inputTokens":12000,"outputTokens":1500,"cacheReadTokens":8000},"modelInfo":{"modelName":"claude-4.5-sonnet"},"timingInfo":{"clientStartTime":1766743200000,"clientEndTime":1766743215000}}"#

        func insert(key: String, val: String) {
            var stmt: OpaquePointer?
            sqlite3_prepare_v2(db, "INSERT INTO cursorDiskKV (key, value) VALUES (?, ?);", -1, &stmt, nil)
            sqlite3_bind_text(stmt, 1, (key as NSString).utf8String, -1, nil)
            sqlite3_bind_text(stmt, 2, (val as NSString).utf8String, -1, nil)
            XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
            sqlite3_finalize(stmt)
        }

        insert(key: "composerData:comp-1", val: compJSON)
        insert(key: "bubbleId:comp-1:bub-1", val: bubbleJSON)

        let parsed = GrokBuildProvider.parseCursorStateDB(at: dbURL)
        XCTAssertEqual(parsed.sessions.count, 1)
        let s = parsed.sessions[0]
        XCTAssertEqual(s.title, "优化 SwiftUI 列表性能")
        XCTAssertEqual(s.modelName, "claude-4.5-sonnet")
        XCTAssertEqual(s.tokens.uncachedInput, 4000)
        XCTAssertEqual(s.tokens.cacheRead, 8000)
        XCTAssertEqual(s.tokens.output, 1500)
        // 1500 tokens / 15s = 100 tok/s
        XCTAssertEqual(s.latestTokensPerSec ?? 0, 100.0, accuracy: 0.1)
    }

    func testLegacyCursorMonthlyBillingCycleMath() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!

        // Dec 26, cycle resets on day 15 -> start = Dec 15, nextReset = Jan 15
        let dec26 = cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 21))!
        let r1 = DateParsing.currentMonthlyCycleRange(now: dec26, cycleDay: 15, calendar: cal)
        XCTAssertEqual(DateParsing.localDayKey(for: r1.start, calendar: cal), "2026-12-15")
        XCTAssertEqual(DateParsing.localDayKey(for: r1.nextReset, calendar: cal), "2027-01-15")

        // Dec 10, cycle resets on day 15 -> start = Nov 15, nextReset = Dec 15
        let dec10 = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 9))!
        let r2 = DateParsing.currentMonthlyCycleRange(now: dec10, cycleDay: 15, calendar: cal)
        XCTAssertEqual(DateParsing.localDayKey(for: r2.start, calendar: cal), "2026-11-15")
        XCTAssertEqual(DateParsing.localDayKey(for: r2.nextReset, calendar: cal), "2026-12-15")
    }

    // MARK: - 4. Aggregator & Depletion Pacing Tests

    func testAggregatorDepletionPacingAndLegacyMonthlyOrder() {
        let now = DateParsing.parseISO8601("2026-12-26T14:00:00Z")!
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

        let snap = MetricsAggregator.buildSnapshot(from: [codexRes, grokRes], settings: settings, now: now)
        let codexSnap = snap.agents.first(where: { $0.agent == .codex })!
        let fiveHour = codexSnap.quotas.first(where: { $0.windowType == .fiveHour })!
        XCTAssertEqual(fiveHour.remainingPercent, 50.0)
        // 210k tokens used in last hour = 50% -> remaining 210k -> projected exhaustion in ~1 hour (< 3h reset)
        XCTAssertTrue(fiveHour.willExhaustBeforeReset)

        // Legacy Cursor Monthly plan places Monthly window first
        let grokSnap = snap.agents.first(where: { $0.agent == .grokBuild })!
        XCTAssertEqual(grokSnap.quotas.first?.windowType, .monthly)
    }
}
