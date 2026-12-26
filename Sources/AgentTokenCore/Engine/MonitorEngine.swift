import Foundation

/// Background coordinator actor that polls and watches all configured AgentProviders
/// and publishes immutable `MonitorSnapshot` values.
public actor MonitorEngine {
    private let providers: [any AgentProvider]
    private var settings: MonitorSettings
    private var watcher: DirectoryWatcher?
    private var periodicTask: Task<Void, Never>?
    private var onUpdate: (@Sendable (MonitorSnapshot) -> Void)?

    public init(
        settings: MonitorSettings = .default,
        providers: [any AgentProvider]? = nil
    ) {
        self.settings = settings
        self.providers = providers ?? [
            AntigravityProvider(),
            CodexProvider(),
            GrokBuildProvider()
        ]
    }

    public func updateSettings(_ newSettings: MonitorSettings) async {
        self.settings = newSettings
        rebuildWatcher()
        await refreshNow()
    }

    public func start(onUpdate: @escaping @Sendable (MonitorSnapshot) -> Void) async {
        self.onUpdate = onUpdate
        rebuildWatcher()
        await refreshNow()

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

    private func rebuildWatcher() {
        watcher?.stop()
        let cursorDir = settings.resolvedCursorStateDB.deletingLastPathComponent().path
        let paths = [
            settings.resolvedAntigravityBrainDir.path,
            settings.resolvedCodexSessionsDir.path,
            settings.resolvedGrokRootDir.path,
            cursorDir
        ]
        watcher = DirectoryWatcher(paths: paths, debounceInterval: 0.45) { [weak self] in
            Task {
                await self?.refreshNow()
            }
        }
    }

    @discardableResult
    public func refreshNow(now: Date = Date()) async -> MonitorSnapshot {
        let currentSettings = self.settings
        let collected = await withTaskGroup(of: ProviderCollectResult.self) { group in
            for provider in self.providers {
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
