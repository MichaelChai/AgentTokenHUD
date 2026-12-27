import Foundation

/// Discovers and instantiates built-in declarative templates plus user-defined
/// JSONL (`*.json`) and Script Plugin (`*.plugin.json`) providers from `~/.config/agenttokenhud/providers/`.
public enum ProviderLoader {

    public struct LoadedProviders: Sendable {
        public var providers: [any AgentProvider]
        public var dynamicDescriptors: [AgentDescriptor]
    }

    /// Computes a lightweight directory fingerprint so `MonitorEngine` only reloads providers when files change.
    public static func directoryFingerprint(at directory: URL) -> [String: (Date, UInt64)] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return [:]
        }
        var fp: [String: (Date, UInt64)] = [:]
        for url in items where url.pathExtension.lowercased() == "json" {
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            let mtime = (attrs?[.modificationDate] as? Date) ?? Date.distantPast
            let size = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
            fp[url.lastPathComponent] = (mtime, size)
        }
        return fp
    }

    public static func loadDynamicProviders(
        from directory: URL,
        includeBuiltInTemplates: Bool = true,
        catalog: ModelCatalogService = .shared,
        registry: AgentRegistry = .shared
    ) -> LoadedProviders {
        let fm = FileManager.default
        let decoder = JSONDecoder()

        var userProvidersByID: [AgentID: any AgentProvider] = [:]
        var userOrder: [AgentID] = []

        if let items = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            let sortedURLs = items.sorted { $0.lastPathComponent < $1.lastPathComponent }
            for url in sortedURLs {
                let name = url.lastPathComponent.lowercased()
                guard name.hasSuffix(".json") else { continue }
                guard let data = try? Data(contentsOf: url) else { continue }

                if name.hasSuffix(".plugin.json") {
                    if let manifest = try? decoder.decode(ScriptPluginManifest.self, from: data) {
                        let provider = ScriptPluginProvider(manifest: manifest)
                        if userProvidersByID[provider.agentID] == nil {
                            userOrder.append(provider.agentID)
                        }
                        userProvidersByID[provider.agentID] = provider
                    }
                } else {
                    if let config = try? decoder.decode(DeclarativeProviderConfig.self, from: data) {
                        let provider = DeclarativeJSONLProvider(config: config, catalog: catalog)
                        if userProvidersByID[provider.agentID] == nil {
                            userOrder.append(provider.agentID)
                        }
                        userProvidersByID[provider.agentID] = provider
                    }
                }
            }
        }

        var providers: [any AgentProvider] = []
        var descriptors: [AgentDescriptor] = []
        var registeredIDs = Set<AgentID>()

        // 1) Built-in declarative templates (overridden if user placed a file with the same agent.id)
        if includeBuiltInTemplates {
            for template in DeclarativeProviderTemplates.allBuiltInTemplates {
                if let userOverride = userProvidersByID[template.agent.id] {
                    providers.append(userOverride)
                    descriptors.append(userOverride.descriptor)
                    registeredIDs.insert(userOverride.agentID)
                } else {
                    let provider = DeclarativeJSONLProvider(config: template, catalog: catalog)
                    providers.append(provider)
                    descriptors.append(provider.descriptor)
                    registeredIDs.insert(provider.agentID)
                }
            }
        }

        // 2) Remaining user-defined providers in deterministic filename order
        for id in userOrder where !registeredIDs.contains(id) {
            if let provider = userProvidersByID[id] {
                providers.append(provider)
                descriptors.append(provider.descriptor)
                registeredIDs.insert(id)
            }
        }

        registry.replaceDynamicDescriptors(descriptors)
        return LoadedProviders(providers: providers, dynamicDescriptors: descriptors)
    }
}
