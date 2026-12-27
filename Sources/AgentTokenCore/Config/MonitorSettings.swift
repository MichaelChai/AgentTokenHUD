import Foundation

public struct AgentBudgetConfig: Codable, Sendable, Equatable {
    public var fiveHourTokens: Int
    public var weeklyTokens: Int
    public var monthlyTokens: Int

    public init(fiveHourTokens: Int = 0, weeklyTokens: Int = 0, monthlyTokens: Int = 0) {
        self.fiveHourTokens = max(0, fiveHourTokens)
        self.weeklyTokens = max(0, weeklyTokens)
        self.monthlyTokens = max(0, monthlyTokens)
    }
}

public struct MonitorSettings: Codable, Sendable, Equatable {
    // UI & Floating HUD
    public var showFloatingHUD: Bool
    public var hudDisplayMode: HUDDisplayMode
    public var hudClickThrough: Bool
    public var menuBarMetricMode: MenuBarMetricMode
    public var showSubagentsByDefault: Bool
    /// Preferred display order of Agent cards (supports macOS 27 drag-to-reorder & dynamic AgentIDs).
    public var agentOrder: [AgentID]
    /// Optional conversation ID pinned to the Floating HUD.
    public var pinnedSessionId: String?

    // Polling & Alerts
    public var refreshIntervalSeconds: Double
    public var enableQuotaAlerts: Bool
    public var alertThresholdPercent: Double

    // Antigravity
    public var enableAgyCLIQuota: Bool
    public var customAgyCLIPath: String
    public var antigravityRootPath: String
    public var antigravity5hBudgetTokens: Int
    public var antigravityWeeklyBudgetTokens: Int
    public var antigravityMonthlyBudgetTokens: Int

    // Codex
    public var codexRootPath: String
    public var codexMonthlyBudgetTokens: Int

    // Grok Build (formerly Cursor)
    public var grokPlanMode: GrokPlanMode
    /// Day of month (1...28) when legacy Cursor monthly quota resets.
    public var grokBillingCycleDay: Int
    public var grokMonthlyBudgetTokens: Int
    public var grokWeeklyBudgetTokens: Int
    public var grokRootPath: String
    public var cursorGlobalStoragePath: String
    /// Optional official Cursor/Grok Build Teams Admin API Key (read-only usage endpoint).
    public var grokAdminAPIKey: String

    // Dynamic Model Catalog (Layer 2 LiteLLM sync)
    public var enableRemoteModelCatalog: Bool
    public var customModelCatalogURL: String

    // v2.0 Extensible Providers & Custom Budgets
    /// Security boundary: external script plugins require explicit user opt-in.
    public var enableExternalScriptPlugins: Bool
    /// Custom provider definitions directory (`~/.config/agenttokenhud/providers` by default).
    public var customProvidersDirectory: String
    /// Optional per-agent token budgets for dynamically registered plugin agents.
    public var customAgentBudgets: [String: AgentBudgetConfig]

    public init(
        showFloatingHUD: Bool = true,
        hudDisplayMode: HUDDisplayMode = .pill,
        hudClickThrough: Bool = false,
        menuBarMetricMode: MenuBarMetricMode = .autoActive,
        showSubagentsByDefault: Bool = false,
        agentOrder: [AgentID] = [.antigravity, .codex, .grokBuild],
        pinnedSessionId: String? = nil,
        refreshIntervalSeconds: Double = 5.0,
        enableQuotaAlerts: Bool = true,
        alertThresholdPercent: Double = 85.0,
        enableAgyCLIQuota: Bool = true,
        customAgyCLIPath: String = "",
        antigravityRootPath: String = "",
        antigravity5hBudgetTokens: Int = 0,
        antigravityWeeklyBudgetTokens: Int = 0,
        antigravityMonthlyBudgetTokens: Int = 0,
        codexRootPath: String = "",
        codexMonthlyBudgetTokens: Int = 0,
        grokPlanMode: GrokPlanMode = .legacyCursorMonthly,
        grokBillingCycleDay: Int = 1,
        grokMonthlyBudgetTokens: Int = 0,
        grokWeeklyBudgetTokens: Int = 0,
        grokRootPath: String = "",
        cursorGlobalStoragePath: String = "",
        grokAdminAPIKey: String = "",
        enableRemoteModelCatalog: Bool = true,
        customModelCatalogURL: String = "",
        enableExternalScriptPlugins: Bool = false,
        customProvidersDirectory: String = "",
        customAgentBudgets: [String: AgentBudgetConfig] = [:]
    ) {
        self.showFloatingHUD = showFloatingHUD
        self.hudDisplayMode = hudDisplayMode
        self.hudClickThrough = hudClickThrough
        self.menuBarMetricMode = menuBarMetricMode
        self.showSubagentsByDefault = showSubagentsByDefault
        self.agentOrder = agentOrder
        self.pinnedSessionId = pinnedSessionId
        self.refreshIntervalSeconds = refreshIntervalSeconds
        self.enableQuotaAlerts = enableQuotaAlerts
        self.alertThresholdPercent = alertThresholdPercent
        self.enableAgyCLIQuota = enableAgyCLIQuota
        self.customAgyCLIPath = customAgyCLIPath
        self.antigravityRootPath = antigravityRootPath
        self.antigravity5hBudgetTokens = antigravity5hBudgetTokens
        self.antigravityWeeklyBudgetTokens = antigravityWeeklyBudgetTokens
        self.antigravityMonthlyBudgetTokens = antigravityMonthlyBudgetTokens
        self.codexRootPath = codexRootPath
        self.codexMonthlyBudgetTokens = codexMonthlyBudgetTokens
        self.grokPlanMode = grokPlanMode
        self.grokBillingCycleDay = min(28, max(1, grokBillingCycleDay))
        self.grokMonthlyBudgetTokens = grokMonthlyBudgetTokens
        self.grokWeeklyBudgetTokens = grokWeeklyBudgetTokens
        self.grokRootPath = grokRootPath
        self.cursorGlobalStoragePath = cursorGlobalStoragePath
        self.grokAdminAPIKey = grokAdminAPIKey
        self.enableRemoteModelCatalog = enableRemoteModelCatalog
        self.customModelCatalogURL = customModelCatalogURL
        self.enableExternalScriptPlugins = enableExternalScriptPlugins
        self.customProvidersDirectory = customProvidersDirectory
        self.customAgentBudgets = customAgentBudgets
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MonitorSettings.default
        self.showFloatingHUD = try c.decodeIfPresent(Bool.self, forKey: .showFloatingHUD) ?? d.showFloatingHUD
        self.hudDisplayMode = try c.decodeIfPresent(HUDDisplayMode.self, forKey: .hudDisplayMode) ?? d.hudDisplayMode
        self.hudClickThrough = try c.decodeIfPresent(Bool.self, forKey: .hudClickThrough) ?? d.hudClickThrough
        self.menuBarMetricMode = try c.decodeIfPresent(MenuBarMetricMode.self, forKey: .menuBarMetricMode) ?? d.menuBarMetricMode
        self.showSubagentsByDefault = try c.decodeIfPresent(Bool.self, forKey: .showSubagentsByDefault) ?? d.showSubagentsByDefault
        self.agentOrder = try c.decodeIfPresent([AgentID].self, forKey: .agentOrder) ?? d.agentOrder
        self.pinnedSessionId = try c.decodeIfPresent(String.self, forKey: .pinnedSessionId)
        self.refreshIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .refreshIntervalSeconds) ?? d.refreshIntervalSeconds
        self.enableQuotaAlerts = try c.decodeIfPresent(Bool.self, forKey: .enableQuotaAlerts) ?? d.enableQuotaAlerts
        self.alertThresholdPercent = try c.decodeIfPresent(Double.self, forKey: .alertThresholdPercent) ?? d.alertThresholdPercent
        self.enableAgyCLIQuota = try c.decodeIfPresent(Bool.self, forKey: .enableAgyCLIQuota) ?? d.enableAgyCLIQuota
        self.customAgyCLIPath = try c.decodeIfPresent(String.self, forKey: .customAgyCLIPath) ?? d.customAgyCLIPath
        self.antigravityRootPath = try c.decodeIfPresent(String.self, forKey: .antigravityRootPath) ?? d.antigravityRootPath
        self.antigravity5hBudgetTokens = try c.decodeIfPresent(Int.self, forKey: .antigravity5hBudgetTokens) ?? d.antigravity5hBudgetTokens
        self.antigravityWeeklyBudgetTokens = try c.decodeIfPresent(Int.self, forKey: .antigravityWeeklyBudgetTokens) ?? d.antigravityWeeklyBudgetTokens
        self.antigravityMonthlyBudgetTokens = try c.decodeIfPresent(Int.self, forKey: .antigravityMonthlyBudgetTokens) ?? d.antigravityMonthlyBudgetTokens
        self.codexRootPath = try c.decodeIfPresent(String.self, forKey: .codexRootPath) ?? d.codexRootPath
        self.codexMonthlyBudgetTokens = try c.decodeIfPresent(Int.self, forKey: .codexMonthlyBudgetTokens) ?? d.codexMonthlyBudgetTokens
        self.grokPlanMode = try c.decodeIfPresent(GrokPlanMode.self, forKey: .grokPlanMode) ?? d.grokPlanMode
        self.grokBillingCycleDay = min(28, max(1, try c.decodeIfPresent(Int.self, forKey: .grokBillingCycleDay) ?? d.grokBillingCycleDay))
        self.grokMonthlyBudgetTokens = try c.decodeIfPresent(Int.self, forKey: .grokMonthlyBudgetTokens) ?? d.grokMonthlyBudgetTokens
        self.grokWeeklyBudgetTokens = try c.decodeIfPresent(Int.self, forKey: .grokWeeklyBudgetTokens) ?? d.grokWeeklyBudgetTokens
        self.grokRootPath = try c.decodeIfPresent(String.self, forKey: .grokRootPath) ?? d.grokRootPath
        self.cursorGlobalStoragePath = try c.decodeIfPresent(String.self, forKey: .cursorGlobalStoragePath) ?? d.cursorGlobalStoragePath
        self.grokAdminAPIKey = try c.decodeIfPresent(String.self, forKey: .grokAdminAPIKey) ?? d.grokAdminAPIKey
        self.enableRemoteModelCatalog = try c.decodeIfPresent(Bool.self, forKey: .enableRemoteModelCatalog) ?? d.enableRemoteModelCatalog
        self.customModelCatalogURL = try c.decodeIfPresent(String.self, forKey: .customModelCatalogURL) ?? d.customModelCatalogURL
        self.enableExternalScriptPlugins = try c.decodeIfPresent(Bool.self, forKey: .enableExternalScriptPlugins) ?? d.enableExternalScriptPlugins
        self.customProvidersDirectory = try c.decodeIfPresent(String.self, forKey: .customProvidersDirectory) ?? d.customProvidersDirectory
        self.customAgentBudgets = try c.decodeIfPresent([String: AgentBudgetConfig].self, forKey: .customAgentBudgets) ?? d.customAgentBudgets
    }

    public static let `default` = MonitorSettings()

    // MARK: - Budget Lookup Helper

    public func budget(for agent: AgentID, window: QuotaWindowType) -> Int? {
        let value: Int
        switch agent {
        case .antigravity:
            switch window {
            case .fiveHour: value = antigravity5hBudgetTokens
            case .weekly: value = antigravityWeeklyBudgetTokens
            case .monthly: value = antigravityMonthlyBudgetTokens
            }
        case .codex:
            switch window {
            case .fiveHour, .weekly: value = customAgentBudgets[agent.rawValue].map { window == .fiveHour ? $0.fiveHourTokens : $0.weeklyTokens } ?? 0
            case .monthly: value = codexMonthlyBudgetTokens
            }
        case .grokBuild:
            switch window {
            case .fiveHour: value = customAgentBudgets[agent.rawValue]?.fiveHourTokens ?? 0
            case .weekly: value = grokWeeklyBudgetTokens
            case .monthly: value = grokMonthlyBudgetTokens
            }
        default:
            guard let cfg = customAgentBudgets[agent.rawValue] else { return nil }
            switch window {
            case .fiveHour: value = cfg.fiveHourTokens
            case .weekly: value = cfg.weeklyTokens
            case .monthly: value = cfg.monthlyTokens
            }
        }
        return value > 0 ? value : nil
    }

    // MARK: - Resolved Paths

    public var resolvedAntigravityBrainDir: URL {
        if !antigravityRootPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: NSString(string: antigravityRootPath).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
    }

    public var resolvedCodexSessionsDir: URL {
        if !codexRootPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: NSString(string: codexRootPath).expandingTildeInPath)
        }
        if let codexHome = ProcessInfo.processInfo.environment["CODEX_HOME"], !codexHome.isEmpty {
            return URL(fileURLWithPath: codexHome).appendingPathComponent("sessions", isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/sessions", isDirectory: true)
    }

    public var resolvedGrokRootDir: URL {
        if !grokRootPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: NSString(string: grokRootPath).expandingTildeInPath)
        }
        if let grokHome = ProcessInfo.processInfo.environment["GROK_HOME"], !grokHome.isEmpty {
            return URL(fileURLWithPath: grokHome, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".grok", isDirectory: true)
    }

    public var resolvedCursorStateDB: URL {
        if !cursorGlobalStoragePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: NSString(string: cursorGlobalStoragePath).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb")
    }

    public var resolvedProvidersDirectory: URL {
        if !customProvidersDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: NSString(string: customProvidersDirectory).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/agenttokenhud/providers", isDirectory: true)
    }

    public var resolvedModelCatalogConfiguration: ModelCatalogConfiguration {
        let codexHome = resolvedCodexSessionsDir.deletingLastPathComponent()
        let codexModelsCache = codexHome.appendingPathComponent("models_cache.json")
        let grokCatalog = resolvedGrokRootDir.appendingPathComponent("build-desktop/model-catalog.json")
        let trimmedURL = customModelCatalogURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let remoteURL = URL(string: trimmedURL) ?? ModelCatalogConfiguration.defaultLiteLLMURL
        return ModelCatalogConfiguration(
            codexModelsCacheURL: codexModelsCache,
            grokModelCatalogURL: grokCatalog,
            remoteCatalogURL: remoteURL,
            enableRemoteSync: enableRemoteModelCatalog
        )
    }

    // MARK: - Persistence & v1 -> v2 Seamless Migration

    public static let legacyV1StorageKey = "com.agenttokenhud.settings.v1"
    public static let storageKey = "com.agenttokenhud.settings.v2"

    public static func load(from defaults: UserDefaults = .standard) -> MonitorSettings {
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(MonitorSettings.self, from: data) {
            return decoded
        }
        // Seamless v1 migration: inherit agentOrder, budgets, billing cycle, pinned session, etc.
        if let legacyData = defaults.data(forKey: legacyV1StorageKey),
           let migrated = try? JSONDecoder().decode(MonitorSettings.self, from: legacyData) {
            migrated.save(to: defaults)
            return migrated
        }
        return .default
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
