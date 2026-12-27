import Foundation

// MARK: - External Script Plugin Schema (`~/.config/agenttokenhud/providers/*.plugin.json`)

public struct ScriptPluginSpec: Codable, Sendable, Equatable {
    public var executablePath: String
    public var arguments: [String]
    public var pollIntervalSeconds: Double
    /// Clamped to 1...8 seconds for responsiveness & safety.
    public var timeoutSeconds: Double
    public var readOnlyDescription: String

    public init(
        executablePath: String,
        arguments: [String] = [],
        pollIntervalSeconds: Double = 60,
        timeoutSeconds: Double = 8,
        readOnlyDescription: String = ""
    ) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.pollIntervalSeconds = max(5, pollIntervalSeconds)
        self.timeoutSeconds = min(8, max(1, timeoutSeconds))
        self.readOnlyDescription = readOnlyDescription
    }

    enum CodingKeys: String, CodingKey {
        case executablePath, arguments, pollIntervalSeconds, timeoutSeconds, readOnlyDescription
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.executablePath = try c.decode(String.self, forKey: .executablePath)
        self.arguments = try c.decodeIfPresent([String].self, forKey: .arguments) ?? []
        self.pollIntervalSeconds = max(5, try c.decodeIfPresent(Double.self, forKey: .pollIntervalSeconds) ?? 60)
        self.timeoutSeconds = min(8, max(1, try c.decodeIfPresent(Double.self, forKey: .timeoutSeconds) ?? 8))
        self.readOnlyDescription = try c.decodeIfPresent(String.self, forKey: .readOnlyDescription) ?? ""
    }
}

public struct ScriptPluginManifest: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var kind: String
    public var agent: AgentDescriptor
    public var script: ScriptPluginSpec

    public init(
        schemaVersion: Int = 1,
        kind: String = "script",
        agent: AgentDescriptor,
        script: ScriptPluginSpec
    ) {
        self.schemaVersion = schemaVersion
        self.kind = kind
        self.agent = agent
        self.script = script
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion, kind, agent, script
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "script"
        self.agent = try c.decode(AgentDescriptor.self, forKey: .agent)
        self.script = try c.decode(ScriptPluginSpec.self, forKey: .script)
    }
}

// MARK: - Standard Plugin Output Contract (`stdout` JSON)

public struct ProviderPluginOutput: Codable, Sendable, Equatable {
    public var isDetected: Bool?
    public var planLabel: String?
    public var statusNote: String?
    public var sessions: [ConversationSession]?
    public var turns: [TurnUsageEvent]?
    public var quotas: [ProviderQuotaSignal]?

    public init(
        isDetected: Bool? = true,
        planLabel: String? = nil,
        statusNote: String? = nil,
        sessions: [ConversationSession]? = nil,
        turns: [TurnUsageEvent]? = nil,
        quotas: [ProviderQuotaSignal]? = nil
    ) {
        self.isDetected = isDetected
        self.planLabel = planLabel
        self.statusNote = statusNote
        self.sessions = sessions
        self.turns = turns
        self.quotas = quotas
    }
}

// MARK: - External Script Plugin Provider

/// Executes user-approved external read-only plugin scripts declared in `*.plugin.json`.
/// Security boundary: NEVER runs unless `settings.enableExternalScriptPlugins == true`.
public actor ScriptPluginProvider: AgentProvider {
    public nonisolated let manifest: ScriptPluginManifest
    public nonisolated var agentID: AgentID { manifest.agent.id }
    public nonisolated var descriptor: AgentDescriptor { manifest.agent }

    private struct CachedOutput {
        var fetchedAt: Date
        var result: ProviderCollectResult
    }

    private var cache: CachedOutput?

    public static let disabledStatusNote = "外部脚本插件已禁用（可在「设置 → 模型与插件」中手动开启）"

    public init(manifest: ScriptPluginManifest) {
        self.manifest = manifest
    }

    public func collect(settings: MonitorSettings, now: Date = Date()) async -> ProviderCollectResult {
        guard settings.enableExternalScriptPlugins else {
            return ProviderCollectResult(
                agent: descriptor.id,
                descriptor: descriptor,
                isDetected: false,
                statusNote: Self.disabledStatusNote
            )
        }

        if let cache, now.timeIntervalSince(cache.fetchedAt) < manifest.script.pollIntervalSeconds {
            return cache.result
        }

        let execPath = NSString(string: manifest.script.executablePath).expandingTildeInPath
        guard FileManager.default.isExecutableFile(atPath: execPath) else {
            let errResult = ProviderCollectResult(
                agent: descriptor.id,
                descriptor: descriptor,
                isDetected: false,
                statusNote: "脚本不可执行或不存在：\(manifest.script.executablePath)"
            )
            cache = CachedOutput(fetchedAt: now, result: errResult)
            return errResult
        }

        let rawData = await Self.runScript(
            executablePath: execPath,
            arguments: manifest.script.arguments,
            timeoutSeconds: manifest.script.timeoutSeconds
        )

        guard let rawData else {
            let errResult = ProviderCollectResult(
                agent: descriptor.id,
                descriptor: descriptor,
                isDetected: false,
                statusNote: "插件脚本执行失败或超时（上限 \(Int(manifest.script.timeoutSeconds))s）"
            )
            cache = CachedOutput(fetchedAt: now, result: errResult)
            return errResult
        }

        guard let parsed = Self.parsePluginOutput(rawData, descriptor: descriptor, now: now) else {
            let errResult = ProviderCollectResult(
                agent: descriptor.id,
                descriptor: descriptor,
                isDetected: true,
                statusNote: "插件脚本输出的 JSON 无法解析（请核对 ProviderPluginOutput 格式）"
            )
            cache = CachedOutput(fetchedAt: now, result: errResult)
            return errResult
        }

        cache = CachedOutput(fetchedAt: now, result: parsed)
        return parsed
    }

    public static func parsePluginOutput(
        _ data: Data,
        descriptor: AgentDescriptor,
        now: Date = Date()
    ) -> ProviderCollectResult? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let output = try? decoder.decode(ProviderPluginOutput.self, from: data) else {
            return nil
        }

        let sessions = (output.sessions ?? []).map { s -> ConversationSession in
            var copy = s
            copy.agent = descriptor.id
            copy.isActive = now.timeIntervalSince(copy.lastActivityAt) <= 180
            return copy
        }.sorted { $0.lastActivityAt > $1.lastActivityAt }

        let turns = (output.turns ?? []).map { t -> TurnUsageEvent in
            var copy = t
            copy.agent = descriptor.id
            return copy
        }

        return ProviderCollectResult(
            agent: descriptor.id,
            descriptor: descriptor,
            isDetected: output.isDetected ?? true,
            planLabel: output.planLabel,
            statusNote: output.statusNote,
            sessions: sessions,
            turns: turns,
            quotaSignals: output.quotas ?? []
        )
    }

    private static func runScript(
        executablePath: String,
        arguments: [String],
        timeoutSeconds: Double
    ) async -> Data? {
        let clampedTimeout = min(8.0, max(1.0, timeoutSeconds))
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executablePath)
                proc.arguments = arguments
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = FileHandle.nullDevice

                do {
                    try proc.run()
                } catch {
                    continuation.resume(returning: nil)
                    return
                }

                let sem = DispatchSemaphore(value: 0)
                proc.terminationHandler = { _ in sem.signal() }
                let deadline = DispatchTime.now() + .milliseconds(Int(clampedTimeout * 1000))

                if sem.wait(timeout: deadline) == .timedOut {
                    proc.terminate()
                    continuation.resume(returning: nil)
                    return
                }

                guard proc.terminationStatus == 0 else {
                    continuation.resume(returning: nil)
                    return
                }

                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                continuation.resume(returning: data)
            }
        }
    }
}
