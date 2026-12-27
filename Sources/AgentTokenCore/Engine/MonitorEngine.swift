import Foundation

/// Background coordinator actor that polls and watches all configured AgentProviders
/// (built-in specialized adapters + hot-reloaded declarative JSONL & script plugins)
/// and publishes immutable `MonitorSnapshot` values with in-flight refresh coalescing.
public actor MonitorEngine {
    private let customProvidersOverride: [any AgentProvider]?
    private let primaryProviders: [any AgentProvider]
    private var dynamicProviders: [any AgentProvider] = []
    private var providersDirFingerprint: [String: (Date, UInt64)] = [:]
    private var settings: MonitorSettings
    private var watcher: DirectoryWatcher?
    private var periodicTask: Task<Void, Never>?
    private var onUpdate: (@Sendable (MonitorSnapshot) -> Void)?

    // Single-flight refresh coalescing to prevent out-of-order snapshots & launch flicker
    private var activeRefreshTask: Task<MonitorSnapshot, Never>?
    private var hasPendingRefresh = false
    private var asyncQuotaHookInstalled = false

    public init(
        settings: MonitorSettings = .default,
        providers: [any AgentProvider]? = nil
    ) {
        self.settings = settings
        self.customProvidersOverride = providers
        self.primaryProviders = providers ?? [
            AntigravityProvider(),
            CodexProvider(),
            GrokBuildProvider()
        ]
        ModelCatalogService.shared.updateConfiguration(settings.resolvedModelCatalogConfiguration, reload: true)
        if providers == nil {
            let dir = settings.resolvedProvidersDirectory
            self.providersDirFingerprint = ProviderLoader.directoryFingerprint(at: dir)
            let loaded = ProviderLoader.loadDynamicProviders(from: dir, includeBuiltInTemplates: true)
            self.dynamicProviders = loaded.providers
        }
    }

    private var activeProviders: [any AgentProvider] {
        if let custom = customProvidersOverride {
            return custom
        }
        return primaryProviders + dynamicProviders
    }

    private func installAsyncQuotaHooksIfNeeded() async {
        guard !asyncQuotaHookInstalled else { return }
        asyncQuotaHookInstalled = true
        for provider in activeProviders {
            if let agy = provider as? AntigravityProvider {
                await agy.setAsyncQuotaUpdateHandler { [weak self] in
                    Task {
                        await self?.refreshNow()
                    }
                }
            }
        }
    }

    public func updateSettings(_ newSettings: MonitorSettings) async {
        self.settings = newSettings
        ModelCatalogService.shared.updateConfiguration(newSettings.resolvedModelCatalogConfiguration, reload: true)
        reloadDynamicProvidersIfChanged(force: true)
        rebuildWatcher()
        await refreshNow()
        if newSettings.enableRemoteModelCatalog {
            Task.detached(priority: .utility) {
                await ModelCatalogService.shared.refreshRemoteCatalogIfNeeded()
            }
        }
    }

    public func start(onUpdate: @escaping @Sendable (MonitorSnapshot) -> Void) async {
        self.onUpdate = onUpdate
        await installAsyncQuotaHooksIfNeeded()
        // Complete the fast initial local scan first, then start FSEvents watcher so startup burst events don't race.
        await refreshNow()
        rebuildWatcher()

        if settings.enableRemoteModelCatalog {
            Task.detached(priority: .utility) {
                await ModelCatalogService.shared.refreshRemoteCatalogIfNeeded()
            }
        }

        periodicTask?.cancel()
        periodicTask = Task { [weak self] in
            while !Task.isCancelled {
                let interval = await self?.currentRefreshInterval() ?? 5.0
                try? await Task.sleep(for: .seconds(max(2.0, interval)))
                if Task.isCancelled { break }
                await self?.refreshNow()
            }
        }
    }

    public func stop() {
        periodicTask?.cancel()
        periodicTask = nil
        watcher?.stop()
        watcher = nil
    }

    private func currentRefreshInterval() -> Double {
        settings.refreshIntervalSeconds
    }

    @discardableResult
    private func reloadDynamicProvidersIfChanged(force: Bool = false) -> Bool {
        guard customProvidersOverride == nil else { return false }
        let dir = settings.resolvedProvidersDirectory
        let newFP = ProviderLoader.directoryFingerprint(at: dir)
        if !force && Self.fingerprintsEqual(providersDirFingerprint, newFP) {
            return false
        }
        providersDirFingerprint = newFP
        let loaded = ProviderLoader.loadDynamicProviders(from: dir, includeBuiltInTemplates: true)
        dynamicProviders = loaded.providers
        return true
    }

    private static func fingerprintsEqual(_ lhs: [String: (Date, UInt64)], _ rhs: [String: (Date, UInt64)]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (k, lv) in lhs {
            guard let rv = rhs[k], lv.0 == rv.0 && lv.1 == rv.1 else { return false }
        }
        return true
    }

    private func rebuildWatcher() {
        watcher?.stop()
        var pathSet = Set<String>()
        for provider in activeProviders {
            for p in provider.watchedPaths(for: settings) where !p.isEmpty {
                pathSet.insert(p)
            }
        }
        // Watch user providers directory and parent config dir so FSEvents triggers hot-reload even on new files
        let providersDir = settings.resolvedProvidersDirectory
        pathSet.insert(providersDir.path)
        let configDir = providersDir.deletingLastPathComponent()
        pathSet.insert(configDir.path)

        let paths = Array(pathSet)
        watcher = DirectoryWatcher(paths: paths, debounceInterval: 0.45) { [weak self] in
            Task {
                await self?.refreshNow()
            }
        }
    }

    /// Runs a single-flight coalesced refresh pass across all providers.
    /// - Parameter waitForAsyncQuotas: Set `true` only for one-shot headless CLI (`--snapshot`) so slow
    ///   external CLI calls (e.g. `agy usage --json`) complete before the command exits.
    @discardableResult
    public func refreshNow(now: Date = Date(), waitForAsyncQuotas: Bool = false) async -> MonitorSnapshot {
        await installAsyncQuotaHooksIfNeeded()

        if waitForAsyncQuotas {
            let currentSettings = self.settings
            for provider in activeProviders {
                if let agy = provider as? AntigravityProvider {
                    await agy.ensureFreshCLIQuota(settings: currentSettings, now: now)
                }
            }
        }

        // Coalesce overlapping refreshes: never run two parallel `withTaskGroup` sweeps,
        // and ensure waiting callers receive the real completed snapshot (never `.empty`).
        if let active = activeRefreshTask {
            hasPendingRefresh = true
            return await active.value
        }

        let task = Task<MonitorSnapshot, Never> {
            var snapshot = await self.executeSingleRefreshPass(now: now)
            while self.hasPendingRefresh {
                self.hasPendingRefresh = false
                snapshot = await self.executeSingleRefreshPass(now: Date())
            }
            self.activeRefreshTask = nil
            return snapshot
        }
        activeRefreshTask = task
        return await task.value
    }

    private func executeSingleRefreshPass(now: Date) async -> MonitorSnapshot {
        let currentSettings = self.settings
        ModelCatalogService.shared.reloadLocalSources()
        if reloadDynamicProvidersIfChanged() {
            rebuildWatcher()
        }

        let providersToPoll = activeProviders
        let collected = await withTaskGroup(of: ProviderCollectResult.self) { group in
            for provider in providersToPoll {
                group.addTask {
                    await provider.collect(settings: currentSettings, now: now)
                }
            }
            var out: [ProviderCollectResult] = []
            for await item in group {
                out.append(item)
            }
            return out
        }

        let snapshot = MetricsAggregator.buildSnapshot(
            from: collected,
            settings: currentSettings,
            now: now
        )
        onUpdate?(snapshot)
        return snapshot
    }
}
