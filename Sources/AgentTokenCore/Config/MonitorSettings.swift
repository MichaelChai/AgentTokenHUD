import Foundation

public struct MonitorSettings: Codable, Sendable, Equatable {
    // UI & Floating HUD
    public var showFloatingHUD: Bool
    public var hudDisplayMode: HUDDisplayMode
    public var hudClickThrough: Bool
    public var menuBarMetricMode: MenuBarMetricMode
    public var showSubagentsByDefault: Bool
    /// Preferred display order of Agent cards (supports macOS 27 drag-to-reorder).
    public var agentOrder: [AgentKind]
    /// Optional conversation ID pinned to the Floating HUD via swipe action.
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

    public init(
        showFloatingHUD: Bool = true,
        hudDisplayMode: HUDDisplayMode = .pill,
        hudClickThrough: Bool = false,
        menuBarMetricMode: MenuBarMetricMode = .autoActive,
        showSubagentsByDefault: Bool = false,
        agentOrder: [AgentKind] = [.antigravity, .codex, .grokBuild],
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
        grokAdminAPIKey: String = ""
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
    }

    public static let `default` = MonitorSettings()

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

    // MARK: - Persistence

    private static let storageKey = "com.agenttokenhud.settings.v1"

    public static func load(from defaults: UserDefaults = .standard) -> MonitorSettings {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(MonitorSettings.self, from: data) else {
            return .default
        }
        return decoded
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
