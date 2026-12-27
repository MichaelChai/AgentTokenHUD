import Foundation
import os

// MARK: - Catalog Types

public enum ModelCatalogLayer: String, Codable, Sendable, Equatable {
    case clientLocalCache
    case remoteLiteLLM
    case userOverride
    case builtInRule
    case familyFallback
}

public struct ModelMetadata: Sendable, Equatable {
    public let displayName: String
    public let contextWindow: Int
    public let rate: ModelRate
    public let displayNameSource: ModelCatalogLayer
    public let contextWindowSource: ModelCatalogLayer
    public let rateSource: ModelCatalogLayer

    public init(
        displayName: String,
        contextWindow: Int,
        rate: ModelRate,
        displayNameSource: ModelCatalogLayer,
        contextWindowSource: ModelCatalogLayer,
        rateSource: ModelCatalogLayer
    ) {
        self.displayName = displayName
        self.contextWindow = contextWindow
        self.rate = rate
        self.displayNameSource = displayNameSource
        self.contextWindowSource = contextWindowSource
        self.rateSource = rateSource
    }
}

public struct ModelOverrideRule: Codable, Sendable, Equatable {
    public var model: String?
    public var matchPrefix: String?
    public var agentId: String?
    public var displayName: String?
    public var contextWindow: Int?
    public var rates: ModelRate?

    public init(
        model: String? = nil,
        matchPrefix: String? = nil,
        agentId: String? = nil,
        displayName: String? = nil,
        contextWindow: Int? = nil,
        rates: ModelRate? = nil
    ) {
        self.model = model
        self.matchPrefix = matchPrefix
        self.agentId = agentId
        self.displayName = displayName
        self.contextWindow = contextWindow
        self.rates = rates
    }
}

public struct ModelOverrideFile: Codable, Sendable, Equatable {
    public var schemaVersion: Int?
    public var rules: [ModelOverrideRule]

    public init(schemaVersion: Int? = 1, rules: [ModelOverrideRule]) {
        self.schemaVersion = schemaVersion
        self.rules = rules
    }
}

public struct ModelCatalogConfiguration: Sendable, Equatable {
    public var codexModelsCacheURL: URL
    public var grokModelCatalogURL: URL
    public var liteLLMCacheURL: URL
    public var overrideFileURLs: [URL]
    public var remoteCatalogURL: URL
    public var enableRemoteSync: Bool
    public var remoteSyncIntervalSeconds: TimeInterval

    public static let defaultLiteLLMURL = URL(
        string: "https://raw.githubusercontent.com/BerriAI/litellm/main/model_prices_and_context_window.json"
    )!

    public init(
        codexModelsCacheURL: URL? = nil,
        grokModelCatalogURL: URL? = nil,
        liteLLMCacheURL: URL? = nil,
        overrideFileURLs: [URL]? = nil,
        remoteCatalogURL: URL = ModelCatalogConfiguration.defaultLiteLLMURL,
        enableRemoteSync: Bool = true,
        remoteSyncIntervalSeconds: TimeInterval = 86_400
    ) {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let appSupport = home.appendingPathComponent("Library/Application Support/AgentTokenHUD", isDirectory: true)
        let xdgConfig = home.appendingPathComponent(".config/agenttokenhud", isDirectory: true)

        if let codexModelsCacheURL {
            self.codexModelsCacheURL = codexModelsCacheURL
        } else if let codexHome = ProcessInfo.processInfo.environment["CODEX_HOME"], !codexHome.isEmpty {
            self.codexModelsCacheURL = URL(fileURLWithPath: codexHome).appendingPathComponent("models_cache.json")
        } else {
            self.codexModelsCacheURL = home.appendingPathComponent(".codex/models_cache.json")
        }

        if let grokModelCatalogURL {
            self.grokModelCatalogURL = grokModelCatalogURL
        } else if let grokHome = ProcessInfo.processInfo.environment["GROK_HOME"], !grokHome.isEmpty {
            self.grokModelCatalogURL = URL(fileURLWithPath: grokHome).appendingPathComponent("build-desktop/model-catalog.json")
        } else {
            self.grokModelCatalogURL = home.appendingPathComponent(".grok/build-desktop/model-catalog.json")
        }

        self.liteLLMCacheURL = liteLLMCacheURL ?? appSupport.appendingPathComponent("litellm_catalog_cache.json")
        self.overrideFileURLs = overrideFileURLs ?? [
            appSupport.appendingPathComponent("model_overrides.json"),
            xdgConfig.appendingPathComponent("model_overrides.json")
        ]
        self.remoteCatalogURL = remoteCatalogURL
        self.enableRemoteSync = enableRemoteSync
        self.remoteSyncIntervalSeconds = max(300, remoteSyncIntervalSeconds)
    }
}

// MARK: - Internal Indexed Entries

struct ClientCacheEntry: Sendable, Equatable {
    var displayName: String?
    var contextWindow: Int?
    var rate: ModelRate?
}

struct CompactLiteLLMEntry: Codable, Sendable, Equatable {
    var inputPer1M: Double?
    var cacheReadPer1M: Double?
    var cacheWritePer1M: Double?
    var outputPer1M: Double?
    var maxInputTokens: Int?

    var rate: ModelRate? {
        guard let input = inputPer1M, let output = outputPer1M else { return nil }
        let read = cacheReadPer1M ?? (input * 0.25)
        let write = cacheWritePer1M ?? input
        return ModelRate(
            uncachedInputPer1M: input,
            cacheReadPer1M: read,
            cacheWritePer1M: write,
            outputPer1M: output
        )
    }
}

struct CompactLiteLLMCacheEnvelope: Codable, Sendable {
    var schemaVersion: Int
    var fetchedAt: Date
    var etag: String?
    var models: [String: CompactLiteLLMEntry]
}

// MARK: - 4-Layer Dynamic Model Catalog Service

/// Dynamic model metadata resolver with deterministic field-level priority:
/// 1. User external overrides (`model_overrides.json`) — explicit user intent always wins
/// 2. Agent-scoped platform rules (e.g. Antigravity Gemini 4 512K context cap)
/// 3. Client local auto-updated caches (`~/.codex/models_cache.json`, `~/.grok/build-desktop/model-catalog.json`)
/// 4. Remote LiteLLM open-source catalog (silently synced daily to local disk cache)
/// 5. General built-in rules (e.g. Gemini 4 pretty display names)
/// 6. Lightweight family fallback
public final class ModelCatalogService: Sendable {
    public static let shared = ModelCatalogService()

    private struct FileFingerprint: Equatable, Sendable {
        var mtime: Date
        var size: UInt64
    }

    private struct State: Sendable {
        var config: ModelCatalogConfiguration
        var codexFingerprint: FileFingerprint?
        var grokFingerprint: FileFingerprint?
        var liteLLMFingerprint: FileFingerprint?
        var overrideFingerprints: [String: FileFingerprint] = [:]

        // Layer 1: keyed by lowercased agentId -> (lowercased model key -> entry)
        var clientLocalByAgent: [String: [String: ClientCacheEntry]] = [:]
        // Layer 2: keyed by lowercased model key -> compact LiteLLM entry
        var liteLLMEntries: [String: CompactLiteLLMEntry] = [:]
        var liteLLMFetchedAt: Date?
        var liteLLMETag: String?
        var lastRemoteAttemptAt: Date?
        // Layer 3: user overrides (higher priority) + built-in default rules
        var userOverrides: [ModelOverrideRule] = []
        var builtInRules: [ModelOverrideRule] = ModelCatalogService.defaultBuiltInRules
        // Fast memoization cache for hot loops, cleared whenever any layer reloads
        var resolveCache: [String: ModelMetadata] = [:]
    }

    private let state: OSAllocatedUnfairLock<State>

    public init(configuration: ModelCatalogConfiguration = ModelCatalogConfiguration(), loadImmediately: Bool = true) {
        self.state = OSAllocatedUnfairLock(initialState: State(config: configuration))
        if loadImmediately {
            reloadLocalSources()
        }
    }

    // MARK: - Configuration & Local Reload

    public func updateConfiguration(_ newConfig: ModelCatalogConfiguration, reload: Bool = true) {
        let changed = state.withLock { s -> Bool in
            if s.config == newConfig { return false }
            s.config = newConfig
            s.codexFingerprint = nil
            s.grokFingerprint = nil
            s.liteLLMFingerprint = nil
            s.overrideFingerprints.removeAll()
            s.resolveCache.removeAll()
            return true
        }
        if reload && changed {
            reloadLocalSources()
        }
    }

    /// Synchronously reloads Layer 1, Layer 2 (disk cache), and Layer 3 files if their mtime/size changed.
    /// Zero network I/O; safe to call on cold start and periodic refreshes.
    public func reloadLocalSources() {
        let config = state.withLock { $0.config }

        // Layer 1a: Codex models_cache.json
        let codexFP = Self.fingerprint(at: config.codexModelsCacheURL)
        let shouldReloadCodex = state.withLock { $0.codexFingerprint != codexFP }
        if shouldReloadCodex {
            let entries: [String: ClientCacheEntry]
            if codexFP != nil, let data = try? Data(contentsOf: config.codexModelsCacheURL) {
                entries = Self.parseCodexModelsCache(data: data)
            } else {
                entries = [:]
            }
            state.withLock { s in
                s.codexFingerprint = codexFP
                s.clientLocalByAgent["codex"] = entries
                s.resolveCache.removeAll()
            }
        }

        // Layer 1b: Grok Build model-catalog.json
        let grokFP = Self.fingerprint(at: config.grokModelCatalogURL)
        let shouldReloadGrok = state.withLock { $0.grokFingerprint != grokFP }
        if shouldReloadGrok {
            let entries: [String: ClientCacheEntry]
            if grokFP != nil, let data = try? Data(contentsOf: config.grokModelCatalogURL) {
                entries = Self.parseGrokModelCatalog(data: data)
            } else {
                entries = [:]
            }
            state.withLock { s in
                s.grokFingerprint = grokFP
                s.clientLocalByAgent["grokbuild"] = entries
                s.resolveCache.removeAll()
            }
        }

        // Layer 2: Cached LiteLLM catalog on disk
        let liteFP = Self.fingerprint(at: config.liteLLMCacheURL)
        let shouldReloadLite = state.withLock { $0.liteLLMFingerprint != liteFP }
        if shouldReloadLite {
            let parsed: (entries: [String: CompactLiteLLMEntry], fetchedAt: Date?, etag: String?)
            if liteFP != nil, let data = try? Data(contentsOf: config.liteLLMCacheURL) {
                parsed = Self.parseLiteLLMCatalog(data: data)
            } else {
                parsed = ([:], nil, nil)
            }
            state.withLock { s in
                s.liteLLMFingerprint = liteFP
                s.liteLLMEntries = parsed.entries
                s.liteLLMFetchedAt = parsed.fetchedAt
                s.liteLLMETag = parsed.etag
                s.resolveCache.removeAll()
            }
        }

        // Layer 3: User external overrides (model_overrides.json)
        var collectedFPs: [String: FileFingerprint] = [:]
        for url in config.overrideFileURLs {
            if let fp = Self.fingerprint(at: url) {
                collectedFPs[url.path] = fp
            }
        }
        let currentOverrideFPs = collectedFPs
        let shouldReloadOverrides = state.withLock { $0.overrideFingerprints != currentOverrideFPs }
        if shouldReloadOverrides {
            var collectedRules: [ModelOverrideRule] = []
            for url in config.overrideFileURLs {
                guard let data = try? Data(contentsOf: url) else { continue }
                collectedRules.append(contentsOf: Self.parseOverrideRules(data: data))
            }
            let rules = collectedRules
            state.withLock { s in
                s.overrideFingerprints = currentOverrideFPs
                s.userOverrides = rules
                s.resolveCache.removeAll()
            }
        }
    }

    // MARK: - Layer 2 Background Remote Sync

    /// Silently fetches the remote LiteLLM JSON catalog at most once per configured interval (default 24h),
    /// using HTTP `ETag` (`If-None-Match`) and saving a compact local cache for fast offline startup.
    @discardableResult
    public func refreshRemoteCatalogIfNeeded(
        now: Date = Date(),
        force: Bool = false,
        session: URLSession = .shared
    ) async -> Bool {
        let snapshot = state.withLock { s -> (ModelCatalogConfiguration, Date?, String?, Date?) in
            (s.config, s.liteLLMFetchedAt, s.liteLLMETag, s.lastRemoteAttemptAt)
        }
        let (config, fetchedAt, etag, lastAttempt) = snapshot
        guard config.enableRemoteSync else { return false }

        if !force {
            if let fetchedAt, now.timeIntervalSince(fetchedAt) < config.remoteSyncIntervalSeconds {
                return false
            }
            // Avoid hammering on repeated offline failures (back off 1 hour between attempts)
            if let lastAttempt, now.timeIntervalSince(lastAttempt) < 3600 {
                return false
            }
        }

        state.withLock { $0.lastRemoteAttemptAt = now }

        var req = URLRequest(url: config.remoteCatalogURL)
        req.timeoutInterval = 12
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let etag, !etag.isEmpty {
            req.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else { return false }

            if http.statusCode == 304 {
                let existingModels = state.withLock { $0.liteLLMEntries }
                try? Self.writeCompactLiteLLMCache(
                    models: existingModels,
                    fetchedAt: now,
                    etag: etag,
                    to: config.liteLLMCacheURL
                )
                let newFP = Self.fingerprint(at: config.liteLLMCacheURL)
                state.withLock { s in
                    s.liteLLMFetchedAt = now
                    s.liteLLMFingerprint = newFP
                }
                return true
            }

            guard (200...299).contains(http.statusCode) else { return false }
            let parsed = Self.parseLiteLLMCatalog(data: data)
            guard !parsed.entries.isEmpty else { return false }

            let newETag = http.value(forHTTPHeaderField: "ETag") ?? parsed.etag
            try? Self.writeCompactLiteLLMCache(
                models: parsed.entries,
                fetchedAt: now,
                etag: newETag,
                to: config.liteLLMCacheURL
            )
            let newFP = Self.fingerprint(at: config.liteLLMCacheURL)
            state.withLock { s in
                s.liteLLMEntries = parsed.entries
                s.liteLLMFetchedAt = now
                s.liteLLMETag = newETag
                s.liteLLMFingerprint = newFP
                s.resolveCache.removeAll()
            }
            return true
        } catch {
            return false
        }
    }

    // MARK: - 4-Layer Resolution API

    public func resolve(modelName: String, agentId: String? = nil) -> ModelMetadata {
        let trimmed = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let agentKey = agentId?.lowercased() ?? ""
        let cacheKey = "\(agentKey)|\(trimmed)"

        if let cached = state.withLock({ $0.resolveCache[cacheKey] }) {
            return cached
        }

        let resolved = state.withLock { s -> ModelMetadata in
            let meta = Self.resolveLocked(rawModel: trimmed, agentKey: agentKey, state: s)
            if s.resolveCache.count < 512 {
                s.resolveCache[cacheKey] = meta
            }
            return meta
        }
        return resolved
    }

    public func rate(for modelName: String, agentId: String? = nil) -> ModelRate {
        resolve(modelName: modelName, agentId: agentId).rate
    }

    public func contextLimit(for modelName: String, agentId: String? = nil) -> Int {
        resolve(modelName: modelName, agentId: agentId).contextWindow
    }

    public func displayName(for modelName: String, agentId: String? = nil) -> String {
        resolve(modelName: modelName, agentId: agentId).displayName
    }

    public func estimateCostUSD(tokens: TokenBreakdown, modelName: String, agentId: String? = nil) -> Double {
        let r = rate(for: modelName, agentId: agentId)
        let perM = 1_000_000.0
        return (Double(tokens.uncachedInput) * r.uncachedInputPer1M
            + Double(tokens.cacheRead) * r.cacheReadPer1M
            + Double(tokens.cacheWrite) * r.cacheWritePer1M
            + Double(tokens.output) * r.outputPer1M) / perM
    }

    public func catalogSummary() -> (clientModelCount: Int, liteLLMModelCount: Int, userOverrideCount: Int, liteLLMFetchedAt: Date?) {
        state.withLock { s in
            let clientCount = s.clientLocalByAgent.values.reduce(0) { $0 + $1.count }
            return (clientCount, s.liteLLMEntries.count, s.userOverrides.count, s.liteLLMFetchedAt)
        }
    }

    // MARK: - Core Lookup Engine

    private static func resolveLocked(rawModel: String, agentKey: String, state s: State) -> ModelMetadata {
        let lower = rawModel.lowercased()
        let normalizedKey = normalizeLookupKey(lower)

        var displayName: String?
        var displayNameSource: ModelCatalogLayer = .familyFallback
        var contextWindow: Int?
        var contextWindowSource: ModelCatalogLayer = .familyFallback
        var rate: ModelRate?
        var rateSource: ModelCatalogLayer = .familyFallback

        // --- Priority 1: User External Overrides (model_overrides.json) ---
        // Explicit user overrides always take highest precedence over client caches, LiteLLM, and built-in rules.
        let matchingUserRules = matchOverrideRules(s.userOverrides, lower: lower, normalized: normalizedKey, agentKey: agentKey)
        for rule in matchingUserRules {
            if displayName == nil, let dn = rule.displayName, !dn.isEmpty {
                displayName = dn
                displayNameSource = .userOverride
            }
            if contextWindow == nil, let cw = rule.contextWindow, cw > 0 {
                contextWindow = cw
                contextWindowSource = .userOverride
            }
            if rate == nil, let r = rule.rates {
                rate = r
                rateSource = .userOverride
            }
        }

        // --- Priority 2: Agent-Scoped Built-In Platform Rules (e.g. Antigravity 512K cap) ---
        // Platform-specific constraints take precedence over generic upstream API catalogs (LiteLLM).
        if displayName == nil || contextWindow == nil || rate == nil {
            let platformBuiltIns = s.builtInRules.filter {
                guard let aid = $0.agentId?.trimmingCharacters(in: .whitespacesAndNewlines), !aid.isEmpty else { return false }
                return true
            }
            for rule in matchOverrideRules(platformBuiltIns, lower: lower, normalized: normalizedKey, agentKey: agentKey) {
                if displayName == nil, let dn = rule.displayName, !dn.isEmpty {
                    displayName = dn
                    displayNameSource = .builtInRule
                }
                if contextWindow == nil, let cw = rule.contextWindow, cw > 0 {
                    contextWindow = cw
                    contextWindowSource = .builtInRule
                }
                if rate == nil, let r = rule.rates {
                    rate = r
                    rateSource = .builtInRule
                }
            }
        }

        // --- Priority 3: Client Local Auto-Updated Cache ---
        if displayName == nil || contextWindow == nil || rate == nil {
            if let entry = lookupClientLocal(lower: lower, normalized: normalizedKey, agentKey: agentKey, map: s.clientLocalByAgent) {
                if displayName == nil, let dn = entry.displayName, !dn.isEmpty {
                    displayName = dn
                    displayNameSource = .clientLocalCache
                }
                if contextWindow == nil, let cw = entry.contextWindow, cw > 0 {
                    contextWindow = cw
                    contextWindowSource = .clientLocalCache
                }
                if rate == nil, let r = entry.rate {
                    rate = r
                    rateSource = .clientLocalCache
                }
            }
        }

        // --- Priority 4: Remote LiteLLM Catalog Cache ---
        if contextWindow == nil || rate == nil {
            if let lite = lookupLiteLLM(lower: lower, normalized: normalizedKey, entries: s.liteLLMEntries) {
                if contextWindow == nil, let cw = lite.maxInputTokens, cw > 0 {
                    contextWindow = cw
                    contextWindowSource = .remoteLiteLLM
                }
                if rate == nil, let r = lite.rate {
                    rate = r
                    rateSource = .remoteLiteLLM
                }
            }
        }

        // --- Priority 5: General (Non-Agent-Scoped) Built-In Rules ---
        if displayName == nil || contextWindow == nil || rate == nil {
            let generalBuiltIns = s.builtInRules.filter {
                ($0.agentId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            }
            for rule in matchOverrideRules(generalBuiltIns, lower: lower, normalized: normalizedKey, agentKey: agentKey) {
                if displayName == nil, let dn = rule.displayName, !dn.isEmpty {
                    displayName = dn
                    displayNameSource = .builtInRule
                }
                if contextWindow == nil, let cw = rule.contextWindow, cw > 0 {
                    contextWindow = cw
                    contextWindowSource = .builtInRule
                }
                if rate == nil, let r = rule.rates {
                    rate = r
                    rateSource = .builtInRule
                }
            }
        }

        // --- Priority 6: Lightweight Family Fallback ---
        let finalDisplayName = displayName ?? (rawModel.isEmpty ? "Unknown" : rawModel)
        let finalContext = contextWindow ?? fallbackContextLimit(lower: lower, agentKey: agentKey)
        let finalRate = rate ?? fallbackRate(lower: lower, agentKey: agentKey)

        return ModelMetadata(
            displayName: finalDisplayName,
            contextWindow: finalContext,
            rate: finalRate,
            displayNameSource: displayNameSource,
            contextWindowSource: contextWindowSource,
            rateSource: rateSource
        )
    }

    private static func normalizeLookupKey(_ lower: String) -> String {
        lower
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: ")", with: "")
    }

    private static func lookupClientLocal(
        lower: String,
        normalized: String,
        agentKey: String,
        map: [String: [String: ClientCacheEntry]]
    ) -> ClientCacheEntry? {
        guard !lower.isEmpty else { return nil }
        // First check the requesting agent's own local cache
        if !agentKey.isEmpty, let agentMap = map[agentKey] {
            if let hit = agentMap[lower] ?? agentMap[normalized] {
                return hit
            }
        }
        // If agentKey is empty or not matched, allow exact slug hit from any client cache only when agentKey wasn't mismatched
        if agentKey.isEmpty {
            for agentMap in map.values {
                if let hit = agentMap[lower] ?? agentMap[normalized] {
                    return hit
                }
            }
        }
        return nil
    }

    private static func lookupLiteLLM(
        lower: String,
        normalized: String,
        entries: [String: CompactLiteLLMEntry]
    ) -> CompactLiteLLMEntry? {
        guard !lower.isEmpty, !entries.isEmpty else { return nil }
        if let direct = entries[lower] ?? entries[normalized] {
            return direct
        }
        // Strip provider prefix (e.g. "anthropic/claude-..." -> "claude-...")
        if let slash = lower.firstIndex(of: "/") {
            let stripped = String(lower[lower.index(after: slash)...])
            if let hit = entries[stripped] { return hit }
        }
        // Try common LiteLLM provider prefixes
        for prefix in ["openai/", "anthropic/", "gemini/", "vertex_ai/", "xai/"] {
            if let hit = entries[prefix + lower] ?? entries[prefix + normalized] {
                return hit
            }
        }
        return nil
    }

    private static func matchOverrideRules(
        _ rules: [ModelOverrideRule],
        lower: String,
        normalized: String,
        agentKey: String
    ) -> [ModelOverrideRule] {
        var scored: [(priority: Int, rule: ModelOverrideRule)] = []

        for rule in rules {
            // Check optional agentId filter
            let agentSpecific: Bool
            if let ruleAgent = rule.agentId?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !ruleAgent.isEmpty {
                guard ruleAgent == agentKey else { continue }
                agentSpecific = true
            } else {
                agentSpecific = false
            }

            if let exact = rule.model?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !exact.isEmpty {
                let exactNorm = normalizeLookupKey(exact)
                if lower == exact || normalized == exactNorm {
                    scored.append((10_000 + (agentSpecific ? 1_000 : 0), rule))
                    continue
                }
            }

            if let prefix = rule.matchPrefix?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !prefix.isEmpty {
                let prefixNorm = normalizeLookupKey(prefix)
                if lower.hasPrefix(prefix) || normalized.hasPrefix(prefixNorm) {
                    scored.append((prefix.count * 10 + (agentSpecific ? 1_000 : 0), rule))
                }
            }
        }

        return scored.sorted { $0.priority > $1.priority }.map(\.rule)
    }

    // MARK: - Layer 3 Built-In Default Rules (Overridable by User `model_overrides.json`)

    public static let defaultBuiltInRules: [ModelOverrideRule] = [
        // Antigravity platform caps Gemini 4 family at 512K context
        ModelOverrideRule(matchPrefix: "gemini-4", agentId: "antigravity", contextWindow: 512_000),
        ModelOverrideRule(matchPrefix: "gemini 4", agentId: "antigravity", contextWindow: 512_000),
        // Pretty display names for Gemini 4 Antigravity slugs
        ModelOverrideRule(model: "gemini-4-neon-high", displayName: "Gemini 4 Neon (High)"),
        ModelOverrideRule(model: "gemini-4-neon-xhigh", displayName: "Gemini 4 Neon (Extra)"),
        ModelOverrideRule(model: "gemini-4-neon-medium", displayName: "Gemini 4 Neon (Medium)"),
        ModelOverrideRule(model: "gemini-4-neon-low", displayName: "Gemini 4 Neon (Low)"),
        ModelOverrideRule(model: "gemini-4-carbon-high", displayName: "Gemini 4 Carbon (High)"),
        ModelOverrideRule(model: "gemini-4-carbon-medium", displayName: "Gemini 4 Carbon (Medium)"),
        ModelOverrideRule(model: "gemini-4-carbon-low", displayName: "Gemini 4 Carbon (Low)"),
        ModelOverrideRule(model: "gemini-4-hydrogen-high", displayName: "Gemini 4 Hydrogen (High)"),
        ModelOverrideRule(model: "gemini-4-hydrogen-medium", displayName: "Gemini 4 Hydrogen (Medium)"),
        ModelOverrideRule(model: "gemini-4-hydrogen-low", displayName: "Gemini 4 Hydrogen (Low)")
    ]

    // MARK: - Layer 4 Lightweight Family Fallback

    private static func fallbackRate(lower m: String, agentKey: String) -> ModelRate {
        if m.contains("neon") || m.contains("gemini-2.5-pro") || m.contains("gemini-3") || m.contains("pro") {
            return ModelRate(uncachedInputPer1M: 1.25, cacheReadPer1M: 0.31, cacheWritePer1M: 1.25, outputPer1M: 10.0)
        }
        if m.contains("carbon") {
            return ModelRate(uncachedInputPer1M: 1.00, cacheReadPer1M: 0.25, cacheWritePer1M: 1.00, outputPer1M: 8.0)
        }
        if m.contains("hydrogen") || m.contains("flash") {
            return ModelRate(uncachedInputPer1M: 0.30, cacheReadPer1M: 0.075, cacheWritePer1M: 0.30, outputPer1M: 2.50)
        }
        if m.contains("opus") {
            return ModelRate(uncachedInputPer1M: 15.0, cacheReadPer1M: 1.50, cacheWritePer1M: 18.75, outputPer1M: 75.0)
        }
        if m.contains("sonnet") || m.contains("claude") {
            return ModelRate(uncachedInputPer1M: 3.0, cacheReadPer1M: 0.30, cacheWritePer1M: 3.75, outputPer1M: 15.0)
        }
        if m.contains("haiku") {
            return ModelRate(uncachedInputPer1M: 0.80, cacheReadPer1M: 0.08, cacheWritePer1M: 1.00, outputPer1M: 4.0)
        }
        if m.contains("mini") || m.contains("nano") {
            return ModelRate(uncachedInputPer1M: 0.25, cacheReadPer1M: 0.025, cacheWritePer1M: 0.25, outputPer1M: 2.0)
        }
        if m.contains("gpt") || m.contains("codex") || m.contains("o1") || m.contains("o3") || m.contains("o4") {
            return ModelRate(uncachedInputPer1M: 2.0, cacheReadPer1M: 0.50, cacheWritePer1M: 2.0, outputPer1M: 10.0)
        }
        if m.contains("grok") || m.contains("composer") {
            return ModelRate(uncachedInputPer1M: 3.0, cacheReadPer1M: 0.75, cacheWritePer1M: 3.0, outputPer1M: 15.0)
        }
        switch agentKey {
        case "antigravity":
            return ModelRate(uncachedInputPer1M: 1.25, cacheReadPer1M: 0.31, cacheWritePer1M: 1.25, outputPer1M: 10.0)
        case "codex":
            return ModelRate(uncachedInputPer1M: 2.0, cacheReadPer1M: 0.50, cacheWritePer1M: 2.0, outputPer1M: 10.0)
        case "grokbuild":
            return ModelRate(uncachedInputPer1M: 3.0, cacheReadPer1M: 0.75, cacheWritePer1M: 3.0, outputPer1M: 15.0)
        default:
            return ModelRate(uncachedInputPer1M: 1.50, cacheReadPer1M: 0.375, cacheWritePer1M: 1.50, outputPer1M: 10.0)
        }
    }

    private static func fallbackContextLimit(lower m: String, agentKey: String) -> Int {
        if m.contains("claude") || m.contains("sonnet") || m.contains("opus") || m.contains("haiku") {
            return 200_000
        }
        if m.contains("grok") {
            return 256_000
        }
        if m.contains("gpt") || m.contains("codex") {
            return 258_400
        }
        if m.contains("neon") || m.contains("carbon") || m.contains("hydrogen") {
            return 512_000
        }
        if m.contains("gemini") {
            return agentKey == "antigravity" ? 512_000 : 1_000_000
        }
        switch agentKey {
        case "antigravity": return 512_000
        case "codex": return 258_400
        default: return 200_000
        }
    }

    // MARK: - File Parsers (Pure & Testable)

    /// Parses `~/.codex/models_cache.json`.
    /// Computes effective context window: `Int(Double(context_window) * Double(effective_context_window_percent) / 100.0)`.
    static func parseCodexModelsCache(data: Data) -> [String: ClientCacheEntry] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = root["models"] as? [[String: Any]] else {
            return [:]
        }

        var result: [String: ClientCacheEntry] = [:]
        for item in models {
            guard let slug = (item["slug"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !slug.isEmpty else { continue }

            let displayName = (item["display_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            var effectiveContext: Int?
            if let cw = (item["context_window"] as? NSNumber)?.intValue, cw > 0 {
                if let pct = (item["effective_context_window_percent"] as? NSNumber)?.doubleValue,
                   pct > 0, pct <= 100 {
                    effectiveContext = Int(Double(cw) * pct / 100.0)
                } else {
                    effectiveContext = cw
                }
            }

            let entry = ClientCacheEntry(
                displayName: (displayName?.isEmpty == false) ? displayName : nil,
                contextWindow: effectiveContext,
                rate: nil
            )
            result[slug.lowercased()] = entry
            result[normalizeLookupKey(slug.lowercased())] = entry
        }
        return result
    }

    /// Parses `~/.grok/build-desktop/model-catalog.json` (read-only non-credential model fields).
    /// Supports nested `accounts.<id>.slots.catalog.value.{options, names}` and flat `models[]` fallback.
    static func parseGrokModelCatalog(data: Data) -> [String: ClientCacheEntry] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }

        var result: [String: ClientCacheEntry] = [:]

        func ingestOption(_ opt: [String: Any]) {
            let id = (opt["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let serverName = (opt["serverModelName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let slug = (opt["slug"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = (opt["clientDisplayName"] as? String)
                ?? (opt["label"] as? String)
                ?? (opt["displayName"] as? String)
                ?? (opt["display_name"] as? String)

            var contextWindow: Int?
            if let cwDict = opt["contextWindow"] as? [String: Any] {
                if let std = (cwDict["standard"] as? NSNumber)?.intValue, std > 0 {
                    contextWindow = std
                } else if let mx = (cwDict["max"] as? NSNumber)?.intValue, mx > 0 {
                    contextWindow = mx
                }
            } else if let cwInt = (opt["contextWindow"] as? NSNumber)?.intValue ?? (opt["context_window"] as? NSNumber)?.intValue, cwInt > 0 {
                contextWindow = cwInt
            }

            // Skip auto/default placeholder entries with no useful context window
            var keys: [String] = []
            if let id, !id.isEmpty, id.lowercased() != "default" { keys.append(id) }
            if let serverName, !serverName.isEmpty, serverName.lowercased() != "default" { keys.append(serverName) }
            if let slug, !slug.isEmpty { keys.append(slug) }
            if let knownNames = opt["knownNames"] as? [String] {
                for kn in knownNames where !kn.isEmpty && kn.lowercased() != "default" && kn.lowercased() != "auto" {
                    keys.append(kn)
                }
            }

            let cleanDisplay = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keys.isEmpty, (contextWindow != nil || (cleanDisplay?.isEmpty == false)) else { return }

            let entry = ClientCacheEntry(
                displayName: (cleanDisplay?.isEmpty == false) ? cleanDisplay : nil,
                contextWindow: contextWindow,
                rate: nil
            )
            for k in keys {
                let lower = k.lowercased()
                if result[lower] == nil || (result[lower]?.contextWindow == nil && entry.contextWindow != nil) {
                    result[lower] = entry
                }
            }
        }

        func ingestNamesMap(_ names: [String: Any]) {
            for (rawKey, rawVal) in names {
                let lower = rawKey.lowercased()
                guard lower != "default", lower != "auto",
                      let pretty = rawVal as? String, !pretty.isEmpty else { continue }
                if var existing = result[lower] {
                    existing.displayName = pretty
                    result[lower] = existing
                } else {
                    result[lower] = ClientCacheEntry(displayName: pretty, contextWindow: nil, rate: nil)
                }
            }
        }

        if let accounts = root["accounts"] as? [String: Any] {
            for acctVal in accounts.values {
                guard let acct = acctVal as? [String: Any] else { continue }
                if let slots = acct["slots"] as? [String: Any],
                   let catalogSlot = slots["catalog"] as? [String: Any],
                   let value = catalogSlot["value"] as? [String: Any] {
                    if let options = value["options"] as? [[String: Any]] {
                        for opt in options { ingestOption(opt) }
                    }
                    if let names = value["names"] as? [String: Any] {
                        ingestNamesMap(names)
                    }
                }
                if let models = acct["models"] as? [[String: Any]] {
                    for opt in models { ingestOption(opt) }
                }
            }
        }

        if let models = root["models"] as? [[String: Any]] {
            for opt in models { ingestOption(opt) }
        }

        return result
    }

    /// Parses either our compact cached LiteLLM envelope OR raw LiteLLM `model_prices_and_context_window.json`.
    static func parseLiteLLMCatalog(data: Data) -> (entries: [String: CompactLiteLLMEntry], fetchedAt: Date?, etag: String?) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let envelope = try? decoder.decode(CompactLiteLLMCacheEnvelope.self, from: data),
           !envelope.models.isEmpty {
            return (envelope.models, envelope.fetchedAt, envelope.etag)
        }

        guard let rawDict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ([:], nil, nil)
        }

        let sourceModels: [String: Any]
        var fetchedAt: Date?
        var etag: String?
        if let nested = rawDict["models"] as? [String: Any] {
            sourceModels = nested
            fetchedAt = DateParsing.parseISO8601(rawDict["fetchedAt"] as? String)
            etag = rawDict["etag"] as? String
        } else {
            sourceModels = rawDict
        }

        var entries: [String: CompactLiteLLMEntry] = [:]
        entries.reserveCapacity(sourceModels.count)

        for (rawKey, val) in sourceModels {
            guard rawKey != "sample_spec", let obj = val as? [String: Any] else { continue }
            let inputPerTok = (obj["input_cost_per_token"] as? NSNumber)?.doubleValue
            let outputPerTok = (obj["output_cost_per_token"] as? NSNumber)?.doubleValue
            let cacheReadPerTok = (obj["cache_read_input_token_cost"] as? NSNumber)?.doubleValue
            let cacheWritePerTok = (obj["cache_creation_input_token_cost"] as? NSNumber)?.doubleValue
            let maxIn = (obj["max_input_tokens"] as? NSNumber)?.intValue
                ?? (obj["max_tokens"] as? NSNumber)?.intValue

            guard inputPerTok != nil || maxIn != nil else { continue }

            let entry = CompactLiteLLMEntry(
                inputPer1M: inputPerTok.map { $0 * 1_000_000.0 },
                cacheReadPer1M: cacheReadPerTok.map { $0 * 1_000_000.0 },
                cacheWritePer1M: cacheWritePerTok.map { $0 * 1_000_000.0 },
                outputPer1M: outputPerTok.map { $0 * 1_000_000.0 },
                maxInputTokens: (maxIn ?? 0) > 0 ? maxIn : nil
            )

            let lower = rawKey.lowercased()
            entries[lower] = entry

            // Also index provider-stripped alias if not already set (e.g. "anthropic/claude-..." -> "claude-...")
            if let slash = lower.firstIndex(of: "/") {
                let stripped = String(lower[lower.index(after: slash)...])
                if !stripped.isEmpty && entries[stripped] == nil {
                    entries[stripped] = entry
                }
            }
        }

        return (entries, fetchedAt, etag)
    }

    /// Parses user `model_overrides.json` (accepts either `{ "rules": [...] }` or top-level `[...]`).
    static func parseOverrideRules(data: Data) -> [ModelOverrideRule] {
        let decoder = JSONDecoder()
        if let file = try? decoder.decode(ModelOverrideFile.self, from: data) {
            return file.rules
        }
        if let array = try? decoder.decode([ModelOverrideRule].self, from: data) {
            return array
        }
        return []
    }

    private static func writeCompactLiteLLMCache(
        models: [String: CompactLiteLLMEntry],
        fetchedAt: Date,
        etag: String?,
        to url: URL
    ) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let envelope = CompactLiteLLMCacheEnvelope(
            schemaVersion: 1,
            fetchedAt: fetchedAt,
            etag: etag,
            models: models
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(envelope)
        try data.write(to: url, options: .atomic)
    }

    private static func fingerprint(at url: URL) -> FileFingerprint? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let mtime = attrs[.modificationDate] as? Date,
              let size = (attrs[.size] as? NSNumber)?.uint64Value else {
            return nil
        }
        return FileFingerprint(mtime: mtime, size: size)
    }
}
