import Foundation

/// Aggregates normalized provider outputs into 5-hour / weekly / monthly windows,
/// daily 7-day trend points, and burn-rate depletion pacing forecasts.
public enum MetricsAggregator {

    public static func buildSnapshot(
        from results: [ProviderCollectResult],
        settings: MonitorSettings,
        registry: AgentRegistry = .shared,
        catalog: ModelCatalogService = .shared,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> MonitorSnapshot {
        var agentSnapshots: [AgentSnapshot] = []
        var allDailyPoints: [DailyUsagePoint] = []

        for result in results {
            let descriptor = result.descriptor ?? registry.descriptor(for: result.agent)
            if descriptor.hideWhenNotDetected && !result.isDetected && result.sessions.isEmpty && result.turns.isEmpty {
                continue
            }
            let snap = buildAgentSnapshot(
                result: result,
                descriptor: descriptor,
                settings: settings,
                catalog: catalog,
                now: now,
                calendar: calendar
            )
            agentSnapshots.append(snap)
            allDailyPoints.append(contentsOf: buildDailySeries(
                turns: result.turns,
                agent: result.agent,
                catalog: catalog,
                now: now,
                calendar: calendar
            ))
        }

        // Preserve user-customized AgentID order (falling back to registry/result order for newly discovered agents)
        var order = settings.agentOrder
        for id in registry.allIDs() where !order.contains(id) {
            order.append(id)
        }
        for snap in agentSnapshots where !order.contains(snap.agent) {
            order.append(snap.agent)
        }
        agentSnapshots.sort { a, b in
            (order.firstIndex(of: a.agent) ?? Int.max) < (order.firstIndex(of: b.agent) ?? Int.max)
        }

        return MonitorSnapshot(
            generatedAt: now,
            agents: agentSnapshots,
            dailySeries: allDailyPoints
        )
    }

    private static func buildAgentSnapshot(
        result: ProviderCollectResult,
        descriptor: AgentDescriptor,
        settings: MonitorSettings,
        catalog: ModelCatalogService,
        now: Date,
        calendar: Calendar
    ) -> AgentSnapshot {
        let startOfToday = calendar.startOfDay(for: now)
        let fiveHoursAgo = now.addingTimeInterval(-5 * 3600)
        let sevenDaysAgo = now.addingTimeInterval(-7 * 86400)

        let monthStart: Date
        let monthNextReset: Date
        if result.agent == .grokBuild && settings.grokPlanMode == .legacyCursorMonthly {
            let cycle = DateParsing.currentMonthlyCycleRange(now: now, cycleDay: settings.grokBillingCycleDay, calendar: calendar)
            monthStart = cycle.start
            monthNextReset = cycle.nextReset
        } else {
            let cycle = DateParsing.currentMonthlyCycleRange(now: now, cycleDay: 1, calendar: calendar)
            monthStart = cycle.start
            monthNextReset = cycle.nextReset
        }

        var todayTokens = TokenBreakdown.zero
        var todayCost = 0.0
        var fiveHourTokens = TokenBreakdown.zero
        var fiveHourCost = 0.0
        var weekTokens = TokenBreakdown.zero
        var weekCost = 0.0
        var monthTokens = TokenBreakdown.zero
        var monthCost = 0.0

        // Recent 60-min burn rate for depletion pacing
        let oneHourAgo = now.addingTimeInterval(-3600)
        var lastHourTokens = 0

        for turn in result.turns {
            let cost = catalog.estimateCostUSD(tokens: turn.tokens, modelName: turn.modelName, agentId: result.agent.rawValue)
            if turn.timestamp >= startOfToday {
                todayTokens = todayTokens + turn.tokens
                todayCost += cost
            }
            if turn.timestamp >= fiveHoursAgo {
                fiveHourTokens = fiveHourTokens + turn.tokens
                fiveHourCost += cost
            }
            if turn.timestamp >= sevenDaysAgo {
                weekTokens = weekTokens + turn.tokens
                weekCost += cost
            }
            if turn.timestamp >= monthStart {
                monthTokens = monthTokens + turn.tokens
                monthCost += cost
            }
            if turn.timestamp >= oneHourAgo {
                lastHourTokens += turn.tokens.totalTokens
            }
        }

        let quotas = buildQuotas(
            agent: result.agent,
            descriptor: descriptor,
            signals: result.quotaSignals,
            settings: settings,
            fiveHourTokens: fiveHourTokens.totalTokens,
            fiveHourCost: fiveHourCost,
            weekTokens: weekTokens.totalTokens,
            weekCost: weekCost,
            monthTokens: monthTokens.totalTokens,
            monthCost: monthCost,
            monthNextReset: monthNextReset,
            tokensPerHourBurnRate: Double(lastHourTokens),
            now: now
        )

        let activeSpeed = result.sessions
            .first(where: { $0.isActive && $0.displayTokensPerSec != nil })?
            .displayTokensPerSec
            ?? result.sessions.first(where: { $0.displayTokensPerSec != nil })?.displayTokensPerSec

        return AgentSnapshot(
            agent: result.agent,
            descriptor: descriptor,
            isDetected: result.isDetected,
            planLabel: result.planLabel,
            statusNote: result.statusNote,
            quotas: quotas,
            sessions: result.sessions,
            todayTokens: todayTokens,
            todayCostUSD: todayCost,
            weekTokens: weekTokens,
            weekCostUSD: weekCost,
            monthTokens: monthTokens,
            monthCostUSD: monthCost,
            activeTokensPerSec: activeSpeed,
            lastSyncedAt: now
        )
    }

    private static func buildQuotas(
        agent: AgentID,
        descriptor: AgentDescriptor,
        signals: [ProviderQuotaSignal],
        settings: MonitorSettings,
        fiveHourTokens: Int,
        fiveHourCost: Double,
        weekTokens: Int,
        weekCost: Double,
        monthTokens: Int,
        monthCost: Double,
        monthNextReset: Date,
        tokensPerHourBurnRate: Double,
        now: Date
    ) -> [QuotaWindow] {
        var windows: [QuotaWindow] = []

        func signal(for type: QuotaWindowType) -> ProviderQuotaSignal? {
            signals.first(where: { $0.windowType == type })
        }

        // 1) 5-Hour Window (driven by AgentDescriptor.supportsFiveHourWindow or an explicit signal)
        if descriptor.supportsFiveHourWindow || signal(for: .fiveHour) != nil {
            if let sig = signal(for: .fiveHour) {
                let projected = projectExhaustion(
                    usedPercent: sig.usedPercent,
                    localTokensInWindow: fiveHourTokens,
                    tokensPerHourBurnRate: tokensPerHourBurnRate,
                    now: now
                )
                windows.append(QuotaWindow(
                    windowType: .fiveHour,
                    labelSuffix: sig.labelSuffix,
                    usedPercent: sig.usedPercent,
                    resetsAt: sig.resetsAt,
                    localTokensInWindow: fiveHourTokens,
                    localBudgetTokens: nil,
                    localCostUSD: fiveHourCost,
                    source: sig.source,
                    projectedExhaustionAt: projected,
                    sampledAt: sig.sampledAt,
                    note: sig.note
                ))
            } else {
                let budget = settings.budget(for: agent, window: .fiveHour)
                let usedPct = budget.map { min(100.0, Double(fiveHourTokens) / Double($0) * 100.0) }
                let projected = projectExhaustionFromBudget(
                    usedTokens: fiveHourTokens,
                    budgetTokens: budget,
                    tokensPerHourBurnRate: tokensPerHourBurnRate,
                    now: now
                )
                windows.append(QuotaWindow(
                    windowType: .fiveHour,
                    usedPercent: usedPct,
                    resetsAt: nil,
                    localTokensInWindow: fiveHourTokens,
                    localBudgetTokens: budget,
                    localCostUSD: fiveHourCost,
                    source: budget != nil ? .localBudget : .localRollupOnly,
                    projectedExhaustionAt: projected
                ))
            }
        }

        // 2) Weekly Window
        if let sig = signal(for: .weekly) {
            let projected = projectExhaustion(
                usedPercent: sig.usedPercent,
                localTokensInWindow: weekTokens,
                tokensPerHourBurnRate: tokensPerHourBurnRate,
                now: now
            )
            windows.append(QuotaWindow(
                windowType: .weekly,
                labelSuffix: sig.labelSuffix,
                usedPercent: sig.usedPercent,
                resetsAt: sig.resetsAt,
                localTokensInWindow: weekTokens,
                localBudgetTokens: nil,
                localCostUSD: weekCost,
                source: sig.source,
                projectedExhaustionAt: projected,
                sampledAt: sig.sampledAt,
                note: sig.note
            ))
        } else {
            let budget = settings.budget(for: agent, window: .weekly)
            let usedPct = budget.map { min(100.0, Double(weekTokens) / Double($0) * 100.0) }
            let projected = projectExhaustionFromBudget(
                usedTokens: weekTokens,
                budgetTokens: budget,
                tokensPerHourBurnRate: tokensPerHourBurnRate,
                now: now
            )
            let weeklySuffix: String? = (agent == .grokBuild && settings.grokPlanMode == .xSubscriptionWeekly) ? "X 订阅池" : nil
            windows.append(QuotaWindow(
                windowType: .weekly,
                labelSuffix: weeklySuffix,
                usedPercent: usedPct,
                resetsAt: nil,
                localTokensInWindow: weekTokens,
                localBudgetTokens: budget,
                localCostUSD: weekCost,
                source: budget != nil ? .localBudget : .localRollupOnly,
                projectedExhaustionAt: projected
            ))
        }

        // 3) Monthly Window
        let monthlyBudget = settings.budget(for: agent, window: .monthly)
        if let sig = signal(for: .monthly) {
            let monthlyWindow = QuotaWindow(
                windowType: .monthly,
                labelSuffix: sig.labelSuffix,
                usedPercent: sig.usedPercent,
                resetsAt: sig.resetsAt ?? monthNextReset,
                localTokensInWindow: monthTokens,
                localBudgetTokens: monthlyBudget,
                localCostUSD: monthCost,
                source: sig.source,
                sampledAt: sig.sampledAt,
                note: sig.note
            )
            if shouldPrioritizeMonthly(agent: agent, descriptor: descriptor, settings: settings) {
                windows.insert(monthlyWindow, at: 0)
            } else {
                windows.append(monthlyWindow)
            }
        } else {
            let suffix: String? = (agent == .grokBuild && settings.grokPlanMode == .legacyCursorMonthly)
                ? "每月\(settings.grokBillingCycleDay)日重置"
                : nil
            let usedPct = monthlyBudget.map { min(100.0, Double(monthTokens) / Double($0) * 100.0) }
            let projected = projectExhaustionFromBudget(
                usedTokens: monthTokens,
                budgetTokens: monthlyBudget,
                tokensPerHourBurnRate: tokensPerHourBurnRate,
                now: now
            )
            let monthlyWindow = QuotaWindow(
                windowType: .monthly,
                labelSuffix: suffix,
                usedPercent: usedPct,
                resetsAt: monthNextReset,
                localTokensInWindow: monthTokens,
                localBudgetTokens: monthlyBudget,
                localCostUSD: monthCost,
                source: monthlyBudget != nil ? .localBudget : .localRollupOnly,
                projectedExhaustionAt: projected
            )

            if shouldPrioritizeMonthly(agent: agent, descriptor: descriptor, settings: settings) {
                windows.insert(monthlyWindow, at: 0)
            } else {
                windows.append(monthlyWindow)
            }
        }

        return windows
    }

    private static func shouldPrioritizeMonthly(
        agent: AgentID,
        descriptor: AgentDescriptor,
        settings: MonitorSettings
    ) -> Bool {
        if agent == .grokBuild {
            return settings.grokPlanMode == .legacyCursorMonthly
        }
        return !descriptor.supportsFiveHourWindow && descriptor.defaultBillingCycle == .customMonthlyDay
    }

    /// Estimates exhaustion time when we know official `usedPercent` + local tokens in the window + recent burn rate.
    public static func projectExhaustion(
        usedPercent: Double?,
        localTokensInWindow: Int,
        tokensPerHourBurnRate: Double,
        now: Date
    ) -> Date? {
        guard let used = usedPercent, used >= 5.0, used < 100.0,
              localTokensInWindow > 0, tokensPerHourBurnRate > 1_000 else {
            return nil
        }
        let impliedTotalCapacity = Double(localTokensInWindow) / (used / 100.0)
        let remainingTokens = max(0, impliedTotalCapacity - Double(localTokensInWindow))
        let hoursRemaining = remainingTokens / tokensPerHourBurnRate
        guard hoursRemaining > 0, hoursRemaining < 24 * 30 else { return nil }
        return now.addingTimeInterval(hoursRemaining * 3600)
    }

    public static func projectExhaustionFromBudget(
        usedTokens: Int,
        budgetTokens: Int?,
        tokensPerHourBurnRate: Double,
        now: Date
    ) -> Date? {
        guard let budget = budgetTokens, budget > 0, usedTokens < budget, tokensPerHourBurnRate > 1_000 else {
            return nil
        }
        let hoursRemaining = Double(budget - usedTokens) / tokensPerHourBurnRate
        guard hoursRemaining > 0, hoursRemaining < 24 * 30 else { return nil }
        return now.addingTimeInterval(hoursRemaining * 3600)
    }

    private static func buildDailySeries(
        turns: [TurnUsageEvent],
        agent: AgentID,
        catalog: ModelCatalogService,
        now: Date,
        calendar: Calendar
    ) -> [DailyUsagePoint] {
        let todayStart = calendar.startOfDay(for: now)
        var buckets: [String: (date: Date, tokens: TokenBreakdown, cost: Double)] = [:]

        for offset in (0..<7).reversed() {
            if let day = calendar.date(byAdding: .day, value: -offset, to: todayStart) {
                let key = DateParsing.localDayKey(for: day, calendar: calendar)
                buckets[key] = (day, .zero, 0)
            }
        }

        for turn in turns {
            let key = DateParsing.localDayKey(for: turn.timestamp, calendar: calendar)
            guard var entry = buckets[key] else { continue }
            entry.tokens = entry.tokens + turn.tokens
            entry.cost += catalog.estimateCostUSD(tokens: turn.tokens, modelName: turn.modelName, agentId: agent.rawValue)
            buckets[key] = entry
        }

        return buckets
            .sorted { $0.key < $1.key }
            .map { key, val in
                DailyUsagePoint(dayKey: key, date: val.date, agent: agent, tokens: val.tokens, estimatedCostUSD: val.cost)
            }
    }
}
