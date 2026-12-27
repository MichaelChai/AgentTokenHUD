import Foundation

// MARK: - Declarative JSONL / JSON Provider Schema

public enum DeclarativeSessionIDStrategy: String, Codable, Sendable, Equatable {
    case filename
    case parentDirectory
    case jsonPath
}

public struct DeclarativeSourceSpec: Codable, Sendable, Equatable {
    public var rootPaths: [String]
    public var filePattern: String
    public var recursive: Bool
    /// Optional path substring filter (e.g. `"/chats/"` for Gemini CLI).
    public var filePathContains: String?

    public init(
        rootPaths: [String],
        filePattern: String = "*.jsonl",
        recursive: Bool = true,
        filePathContains: String? = nil
    ) {
        self.rootPaths = rootPaths
        self.filePattern = filePattern
        self.recursive = recursive
        self.filePathContains = filePathContains
    }

    enum CodingKeys: String, CodingKey {
        case rootPaths, filePattern, recursive, filePathContains
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.rootPaths = try c.decode([String].self, forKey: .rootPaths)
        self.filePattern = try c.decodeIfPresent(String.self, forKey: .filePattern) ?? "*.jsonl"
        self.recursive = try c.decodeIfPresent(Bool.self, forKey: .recursive) ?? true
        self.filePathContains = try c.decodeIfPresent(String.self, forKey: .filePathContains)
    }
}

public struct DeclarativeUsagePaths: Codable, Sendable, Equatable {
    public var input: [String]
    public var cacheRead: [String]
    public var cacheWrite: [String]
    public var output: [String]
    public var reasoning: [String]

    public init(
        input: [String] = [],
        cacheRead: [String] = [],
        cacheWrite: [String] = [],
        output: [String] = [],
        reasoning: [String] = []
    ) {
        self.input = input
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
        self.output = output
        self.reasoning = reasoning
    }

    enum CodingKeys: String, CodingKey {
        case input, cacheRead, cacheWrite, output, reasoning
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.input = try c.decodeIfPresent([String].self, forKey: .input) ?? []
        self.cacheRead = try c.decodeIfPresent([String].self, forKey: .cacheRead) ?? []
        self.cacheWrite = try c.decodeIfPresent([String].self, forKey: .cacheWrite) ?? []
        self.output = try c.decodeIfPresent([String].self, forKey: .output) ?? []
        self.reasoning = try c.decodeIfPresent([String].self, forKey: .reasoning) ?? []
    }
}

public struct DeclarativeMappingSpec: Codable, Sendable, Equatable {
    public var eventFilterKeywords: [String]
    public var timestampPaths: [String]
    public var modelPaths: [String]
    public var titlePaths: [String]
    public var sessionIdFrom: DeclarativeSessionIDStrategy
    public var sessionIdPath: String?
    public var usagePaths: DeclarativeUsagePaths
    public var inputIncludesCache: Bool
    public var durationMsPaths: [String]
    public var contextUsedPaths: [String]
    /// For non-JSONL single-file JSON transcripts containing a message array (e.g. `["messages"]`).
    public var messagesArrayPaths: [String]

    public init(
        eventFilterKeywords: [String] = [],
        timestampPaths: [String] = ["timestamp", "created_at"],
        modelPaths: [String] = ["model"],
        titlePaths: [String] = ["summary", "title"],
        sessionIdFrom: DeclarativeSessionIDStrategy = .filename,
        sessionIdPath: String? = nil,
        usagePaths: DeclarativeUsagePaths,
        inputIncludesCache: Bool = false,
        durationMsPaths: [String] = [],
        contextUsedPaths: [String] = [],
        messagesArrayPaths: [String] = []
    ) {
        self.eventFilterKeywords = eventFilterKeywords
        self.timestampPaths = timestampPaths
        self.modelPaths = modelPaths
        self.titlePaths = titlePaths
        self.sessionIdFrom = sessionIdFrom
        self.sessionIdPath = sessionIdPath
        self.usagePaths = usagePaths
        self.inputIncludesCache = inputIncludesCache
        self.durationMsPaths = durationMsPaths
        self.contextUsedPaths = contextUsedPaths
        self.messagesArrayPaths = messagesArrayPaths
    }

    enum CodingKeys: String, CodingKey {
        case eventFilterKeywords, timestampPaths, modelPaths, titlePaths
        case sessionIdFrom, sessionIdPath, usagePaths, inputIncludesCache
        case durationMsPaths, contextUsedPaths, messagesArrayPaths
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.eventFilterKeywords = try c.decodeIfPresent([String].self, forKey: .eventFilterKeywords) ?? []
        self.timestampPaths = try c.decodeIfPresent([String].self, forKey: .timestampPaths) ?? ["timestamp", "created_at"]
        self.modelPaths = try c.decodeIfPresent([String].self, forKey: .modelPaths) ?? ["model"]
        self.titlePaths = try c.decodeIfPresent([String].self, forKey: .titlePaths) ?? ["summary", "title"]
        self.sessionIdFrom = try c.decodeIfPresent(DeclarativeSessionIDStrategy.self, forKey: .sessionIdFrom) ?? .filename
        self.sessionIdPath = try c.decodeIfPresent(String.self, forKey: .sessionIdPath)
        self.usagePaths = try c.decode(DeclarativeUsagePaths.self, forKey: .usagePaths)
        self.inputIncludesCache = try c.decodeIfPresent(Bool.self, forKey: .inputIncludesCache) ?? false
        self.durationMsPaths = try c.decodeIfPresent([String].self, forKey: .durationMsPaths) ?? []
        self.contextUsedPaths = try c.decodeIfPresent([String].self, forKey: .contextUsedPaths) ?? []
        self.messagesArrayPaths = try c.decodeIfPresent([String].self, forKey: .messagesArrayPaths) ?? []
    }
}

public struct DeclarativeProviderConfig: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var kind: String
    public var agent: AgentDescriptor
    public var source: DeclarativeSourceSpec
    public var mapping: DeclarativeMappingSpec

    public init(
        schemaVersion: Int = 1,
        kind: String = "jsonl",
        agent: AgentDescriptor,
        source: DeclarativeSourceSpec,
        mapping: DeclarativeMappingSpec
    ) {
        self.schemaVersion = schemaVersion
        self.kind = kind
        self.agent = agent
        self.source = source
        self.mapping = mapping
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion, kind, agent, source, mapping
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "jsonl"
        self.agent = try c.decode(AgentDescriptor.self, forKey: .agent)
        self.source = try c.decode(DeclarativeSourceSpec.self, forKey: .source)
        self.mapping = try c.decode(DeclarativeMappingSpec.self, forKey: .mapping)
    }
}

// MARK: - Declarative JSONL / JSON Provider Implementation

/// Generic zero-code provider driven by a JSON rule specification (`DeclarativeProviderConfig`).
/// Features:
/// - Fast UTF-8 byte keyword pre-filtering & `autoreleasepool` per line
/// - File-level `(mtime, size)` caching
/// - Schema drift detection when recent non-empty logs yield 0 parsed turns
public actor DeclarativeJSONLProvider: AgentProvider {
    public nonisolated let config: DeclarativeProviderConfig
    public nonisolated var agentID: AgentID { config.agent.id }
    public nonisolated var descriptor: AgentDescriptor { config.agent }

    private let catalog: ModelCatalogService

    private struct CachedFileResult {
        var mtime: Date
        var size: UInt64
        var session: ConversationSession?
        var turns: [TurnUsageEvent]
    }

    private var fileCache: [String: CachedFileResult] = [:]

    public static let schemaDriftStatusNote = "检测到日志更新但未能解析出 Token，上游格式可能已变更"

    public init(config: DeclarativeProviderConfig, catalog: ModelCatalogService = .shared) {
        self.config = config
        self.catalog = catalog
    }

    public nonisolated func watchedPaths(for settings: MonitorSettings) -> [String] {
        config.source.rootPaths.map { NSString(string: $0).expandingTildeInPath }
    }

    public func collect(settings: MonitorSettings, now: Date = Date()) async -> ProviderCollectResult {
        let fm = FileManager.default
        let expandedRoots = config.source.rootPaths.map {
            URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath, isDirectory: true)
        }
        let existingRoots = expandedRoots.filter { fm.fileExists(atPath: $0.path) }

        guard !existingRoots.isEmpty else {
            return ProviderCollectResult(
                agent: descriptor.id,
                descriptor: descriptor,
                isDetected: false,
                statusNote: "未找到 \(descriptor.displayName) 日志目录"
            )
        }

        let matchedFiles = Self.discoverFiles(in: existingRoots, source: config.source)
        let sevenDaysAgo = now.addingTimeInterval(-7 * 86_400)

        var activePaths = Set<String>()
        var sessions: [ConversationSession] = []
        var allTurns: [TurnUsageEvent] = []
        var hasRecentNonEmptyLogFile = false

        for url in matchedFiles {
            let path = url.path
            activePaths.insert(path)
            let attrs = try? fm.attributesOfItem(atPath: path)
            let mtime = (attrs?[.modificationDate] as? Date) ?? Date.distantPast
            let size = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0

            if size > 0 && mtime >= sevenDaysAgo {
                hasRecentNonEmptyLogFile = true
            }

            let parsed: (session: ConversationSession?, turns: [TurnUsageEvent])
            if let cached = fileCache[path], cached.mtime == mtime, cached.size == size {
                parsed = (cached.session, cached.turns)
            } else {
                let raw = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                let fallbackSessionId = Self.defaultSessionID(for: url, strategy: config.mapping.sessionIdFrom)
                parsed = Self.parseFileContent(
                    raw,
                    fileURL: url,
                    fallbackSessionId: fallbackSessionId,
                    config: config,
                    catalog: catalog,
                    now: now
                )
                fileCache[path] = CachedFileResult(
                    mtime: mtime,
                    size: size,
                    session: parsed.session,
                    turns: parsed.turns
                )
            }

            allTurns.append(contentsOf: parsed.turns)
            if var s = parsed.session {
                s.isActive = now.timeIntervalSince(s.lastActivityAt) <= 180
                sessions.append(s)
            }
        }

        for key in fileCache.keys where !activePaths.contains(key) {
            fileCache.removeValue(forKey: key)
        }

        sessions.sort { $0.lastActivityAt > $1.lastActivityAt }

        var statusNote: String? = nil
        if allTurns.isEmpty && hasRecentNonEmptyLogFile {
            statusNote = Self.schemaDriftStatusNote
        }

        return ProviderCollectResult(
            agent: descriptor.id,
            descriptor: descriptor,
            isDetected: true,
            planLabel: nil,
            statusNote: statusNote,
            sessions: sessions,
            turns: allTurns,
            quotaSignals: []
        )
    }

    // MARK: - Pure Testable Parser

    public static func parseFileContent(
        _ content: String,
        fileURL: URL? = nil,
        fallbackSessionId: String,
        config: DeclarativeProviderConfig,
        catalog: ModelCatalogService = .shared,
        now: Date = Date()
    ) -> (session: ConversationSession?, turns: [TurnUsageEvent]) {
        // Support single-document JSON files (e.g. Gemini CLI `chats/*.json`) when `messagesArrayPaths` is set
        let isSingleJSONFile = (fileURL?.pathExtension.lowercased() == "json") || config.kind.lowercased() == "json"
        if isSingleJSONFile, !config.mapping.messagesArrayPaths.isEmpty,
           let data = content.data(using: .utf8),
           let rootObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return parseSingleJSONDocument(
                rootObj,
                fallbackSessionId: fallbackSessionId,
                config: config,
                catalog: catalog,
                now: now
            )
        }

        return parseJSONLContent(
            content,
            fallbackSessionId: fallbackSessionId,
            config: config,
            catalog: catalog,
            now: now
        )
    }

    public static func parseJSONLContent(
        _ content: String,
        fallbackSessionId: String,
        config: DeclarativeProviderConfig,
        catalog: ModelCatalogService = .shared,
        now: Date = Date()
    ) -> (session: ConversationSession?, turns: [TurnUsageEvent]) {
        let mapping = config.mapping
        let keywordByteArrays: [[UInt8]] = mapping.eventFilterKeywords.compactMap {
            $0.isEmpty ? nil : Array($0.utf8)
        }
        let titleRootKeyBytes: [[UInt8]] = mapping.titlePaths.compactMap { path -> [UInt8]? in
            guard let first = path.split(separator: ".").first, !first.isEmpty else { return nil }
            return Array("\"\(first)\"".utf8)
        }

        var sessionId = fallbackSessionId
        var title: String?
        var latestModelRaw = ""
        var startedAt: Date?
        var lastActivityAt: Date?
        var lastBoundaryTime: Date?
        var latestContextUsed: Int?

        var turns: [TurnUsageEvent] = []
        var totalTokens = TokenBreakdown.zero
        var totalCost = 0.0
        var speedSamples: [Double] = []
        var latestSpeed: Double?
        var latestConfidence: SpeedConfidence = .unavailable

        for (lineIdx, rawLine) in content.split(separator: "\n", omittingEmptySubsequences: true).enumerated() {
            // Fast UTF-8 byte pre-filter: skip lines that cannot match eventFilterKeywords (unless we still need a title)
            if !keywordByteArrays.isEmpty {
                let lineBytes = rawLine.utf8
                let matchesKeyword = containsAnyByteSequence(in: lineBytes, needles: keywordByteArrays)
                if !matchesKeyword {
                    // Opportunistically check prefix (~320B) for a title or timestamp without decoding huge tool lines
                    let prefixBytes = lineBytes.prefix(320)
                    let mightHaveTitle = (title == nil)
                        && (rawLine.utf8.count < 8192)
                        && containsAnyByteSequence(in: prefixBytes, needles: titleRootKeyBytes)

                    if !mightHaveTitle {
                        let head = String(decoding: prefixBytes, as: UTF8.self)
                        for key in mapping.timestampPaths {
                            if !key.contains("."), let ts = DateParsing.extractJSONDateField(key, from: head[...]) {
                                if startedAt == nil || ts < startedAt! { startedAt = ts }
                                if lastActivityAt == nil || ts > lastActivityAt! { lastActivityAt = ts }
                                lastBoundaryTime = ts
                                break
                            }
                        }
                        continue
                    }
                }
            }

            autoreleasepool {
                guard let data = rawLine.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    return
                }

                let ts = extractDate(from: obj, paths: mapping.timestampPaths)
                if let ts {
                    if startedAt == nil || ts < startedAt! { startedAt = ts }
                    if lastActivityAt == nil || ts > lastActivityAt! { lastActivityAt = ts }
                }

                if mapping.sessionIdFrom == .jsonPath, let sidPath = mapping.sessionIdPath,
                   let found = extractString(from: obj, path: sidPath), !found.isEmpty {
                    sessionId = found
                }

                if title == nil, let extractedTitle = extractTitle(from: obj, paths: mapping.titlePaths) {
                    title = extractedTitle
                }

                if let model = extractFirstString(from: obj, paths: mapping.modelPaths), !model.isEmpty {
                    latestModelRaw = model
                }

                guard let breakdown = extractUsage(from: obj, mapping: mapping) else {
                    if let ts { lastBoundaryTime = ts }
                    return
                }

                if let ctx = extractFirstInt(from: obj, paths: mapping.contextUsedPaths), ctx > 0 {
                    latestContextUsed = ctx
                } else {
                    let promptTokens = breakdown.uncachedInput + breakdown.cacheRead
                    if promptTokens > 0 {
                        latestContextUsed = promptTokens
                    }
                }

                var durationSec: Double?
                var confidence: SpeedConfidence = .unavailable
                if let durMs = extractFirstDouble(from: obj, paths: mapping.durationMsPaths), durMs >= 250 {
                    durationSec = durMs / 1000.0
                    confidence = .exact
                } else if let ts, let prev = lastBoundaryTime {
                    let delta = ts.timeIntervalSince(prev)
                    if delta >= 0.25 && delta <= 600 {
                        durationSec = delta
                        confidence = .timestampDerived
                    }
                }
                if let ts { lastBoundaryTime = ts }

                let rawModel = latestModelRaw.isEmpty ? config.agent.displayName : latestModelRaw
                let displayModel = catalog.displayName(for: rawModel, agentId: config.agent.id.rawValue)

                let turn = TurnUsageEvent(
                    id: "\(config.agent.id.rawValue):\(sessionId)#\(lineIdx)",
                    agent: config.agent.id,
                    sessionId: sessionId,
                    timestamp: ts ?? lastActivityAt ?? now,
                    modelName: displayModel,
                    tokens: breakdown,
                    durationSeconds: durationSec,
                    speedConfidence: confidence,
                    isCheckpoint: false
                )

                turns.append(turn)
                totalTokens = totalTokens + breakdown
                totalCost += catalog.estimateCostUSD(tokens: breakdown, modelName: rawModel, agentId: config.agent.id.rawValue)
                if let tps = turn.tokensPerSecond {
                    speedSamples.append(tps)
                    latestSpeed = tps
                    latestConfidence = confidence
                }
            }
        }

        guard !turns.isEmpty, let start = startedAt ?? turns.first?.timestamp, let last = lastActivityAt ?? turns.last?.timestamp else {
            return (nil, [])
        }

        let rawFinalModel = latestModelRaw.isEmpty ? config.agent.displayName : latestModelRaw
        let resolvedMeta = catalog.resolve(modelName: rawFinalModel, agentId: config.agent.id.rawValue)
        let avgSpeed = speedSamples.isEmpty ? nil : speedSamples.reduce(0, +) / Double(speedSamples.count)

        let session = ConversationSession(
            id: "\(config.agent.id.rawValue):\(sessionId)",
            agent: config.agent.id,
            title: title ?? "\(config.agent.displayName) \(String(sessionId.prefix(8)))",
            modelName: resolvedMeta.displayName,
            startedAt: start,
            lastActivityAt: last,
            tokens: totalTokens,
            estimatedCostUSD: totalCost,
            latestTokensPerSec: latestSpeed,
            averageTokensPerSec: avgSpeed,
            speedConfidence: latestConfidence,
            turnCount: turns.count,
            contextUsedTokens: latestContextUsed,
            contextWindowLimit: resolvedMeta.contextWindow,
            isActive: false,
            isSubagent: false
        )

        return (session, turns)
    }

    private static func parseSingleJSONDocument(
        _ root: [String: Any],
        fallbackSessionId: String,
        config: DeclarativeProviderConfig,
        catalog: ModelCatalogService,
        now: Date
    ) -> (session: ConversationSession?, turns: [TurnUsageEvent]) {
        let mapping = config.mapping
        var sessionId = fallbackSessionId
        if mapping.sessionIdFrom == .jsonPath, let sidPath = mapping.sessionIdPath,
           let found = extractString(from: root, path: sidPath), !found.isEmpty {
            sessionId = found
        }

        var title = extractTitle(from: root, paths: mapping.titlePaths)
        var latestModelRaw = extractFirstString(from: root, paths: mapping.modelPaths) ?? ""
        var startedAt = extractDate(from: root, paths: mapping.timestampPaths)
        var lastActivityAt = startedAt
        var lastBoundaryTime = startedAt
        var latestContextUsed: Int?

        var messages: [[String: Any]] = []
        for path in mapping.messagesArrayPaths {
            if let arr = value(at: path, in: root) as? [[String: Any]], !arr.isEmpty {
                messages = arr
                break
            }
        }

        var turns: [TurnUsageEvent] = []
        var totalTokens = TokenBreakdown.zero
        var totalCost = 0.0
        var speedSamples: [Double] = []
        var latestSpeed: Double?
        var latestConfidence: SpeedConfidence = .unavailable

        for (idx, msg) in messages.enumerated() {
            let ts = extractDate(from: msg, paths: mapping.timestampPaths)
            if let ts {
                if startedAt == nil || ts < startedAt! { startedAt = ts }
                if lastActivityAt == nil || ts > lastActivityAt! { lastActivityAt = ts }
            }
            if title == nil, let extracted = extractTitle(from: msg, paths: mapping.titlePaths) {
                title = extracted
            }
            if let model = extractFirstString(from: msg, paths: mapping.modelPaths), !model.isEmpty {
                latestModelRaw = model
            }

            guard let breakdown = extractUsage(from: msg, mapping: mapping) else {
                if let ts { lastBoundaryTime = ts }
                continue
            }

            let promptTokens = breakdown.uncachedInput + breakdown.cacheRead
            if promptTokens > 0 { latestContextUsed = promptTokens }

            var durationSec: Double?
            var confidence: SpeedConfidence = .unavailable
            if let durMs = extractFirstDouble(from: msg, paths: mapping.durationMsPaths), durMs >= 250 {
                durationSec = durMs / 1000.0
                confidence = .exact
            } else if let ts, let prev = lastBoundaryTime {
                let delta = ts.timeIntervalSince(prev)
                if delta >= 0.25 && delta <= 600 {
                    durationSec = delta
                    confidence = .timestampDerived
                }
            }
            if let ts { lastBoundaryTime = ts }

            let rawModel = latestModelRaw.isEmpty ? config.agent.displayName : latestModelRaw
            let displayModel = catalog.displayName(for: rawModel, agentId: config.agent.id.rawValue)

            let turn = TurnUsageEvent(
                id: "\(config.agent.id.rawValue):\(sessionId)#\(idx)",
                agent: config.agent.id,
                sessionId: sessionId,
                timestamp: ts ?? lastActivityAt ?? now,
                modelName: displayModel,
                tokens: breakdown,
                durationSeconds: durationSec,
                speedConfidence: confidence,
                isCheckpoint: false
            )
            turns.append(turn)
            totalTokens = totalTokens + breakdown
            totalCost += catalog.estimateCostUSD(tokens: breakdown, modelName: rawModel, agentId: config.agent.id.rawValue)
            if let tps = turn.tokensPerSecond {
                speedSamples.append(tps)
                latestSpeed = tps
                latestConfidence = confidence
            }
        }

        guard !turns.isEmpty, let start = startedAt ?? turns.first?.timestamp, let last = lastActivityAt ?? turns.last?.timestamp else {
            return (nil, [])
        }

        let rawFinalModel = latestModelRaw.isEmpty ? config.agent.displayName : latestModelRaw
        let resolvedMeta = catalog.resolve(modelName: rawFinalModel, agentId: config.agent.id.rawValue)
        let avgSpeed = speedSamples.isEmpty ? nil : speedSamples.reduce(0, +) / Double(speedSamples.count)

        let session = ConversationSession(
            id: "\(config.agent.id.rawValue):\(sessionId)",
            agent: config.agent.id,
            title: title ?? "\(config.agent.displayName) \(String(sessionId.prefix(8)))",
            modelName: resolvedMeta.displayName,
            startedAt: start,
            lastActivityAt: last,
            tokens: totalTokens,
            estimatedCostUSD: totalCost,
            latestTokensPerSec: latestSpeed,
            averageTokensPerSec: avgSpeed,
            speedConfidence: latestConfidence,
            turnCount: turns.count,
            contextUsedTokens: latestContextUsed,
            contextWindowLimit: resolvedMeta.contextWindow,
            isActive: false,
            isSubagent: false
        )
        return (session, turns)
    }

    // MARK: - File Discovery & Wildcard Matching

    static func discoverFiles(in roots: [URL], source: DeclarativeSourceSpec) -> [URL] {
        let fm = FileManager.default
        var found: [URL] = []

        for root in roots {
            if source.recursive {
                guard let enumerator = fm.enumerator(
                    at: root,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }
                for case let url as URL in enumerator {
                    guard matchesFile(url: url, source: source) else { continue }
                    found.append(url)
                }
            } else {
                let items = (try? fm.contentsOfDirectory(
                    at: root,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                )) ?? []
                for url in items where matchesFile(url: url, source: source) {
                    found.append(url)
                }
            }
        }
        return found
    }

    private static func matchesFile(url: URL, source: DeclarativeSourceSpec) -> Bool {
        if let contains = source.filePathContains, !contains.isEmpty {
            guard url.path.contains(contains) else { return false }
        }
        return wildcardMatch(string: url.lastPathComponent, pattern: source.filePattern)
    }

    static func wildcardMatch(string: String, pattern: String) -> Bool {
        if pattern == "*" || pattern.isEmpty { return true }
        let s = Array(string)
        let p = Array(pattern)
        var si = 0
        var pi = 0
        var starIdx = -1
        var matchIdx = 0

        while si < s.count {
            if pi < p.count && (p[pi] == "?" || p[pi] == s[si]) {
                si += 1
                pi += 1
            } else if pi < p.count && p[pi] == "*" {
                starIdx = pi
                matchIdx = si
                pi += 1
            } else if starIdx != -1 {
                pi = starIdx + 1
                matchIdx += 1
                si = matchIdx
            } else {
                return false
            }
        }
        while pi < p.count && p[pi] == "*" {
            pi += 1
        }
        return pi == p.count
    }

    private static func defaultSessionID(for url: URL, strategy: DeclarativeSessionIDStrategy) -> String {
        switch strategy {
        case .parentDirectory:
            return url.deletingLastPathComponent().lastPathComponent
        case .filename, .jsonPath:
            return url.deletingPathExtension().lastPathComponent
        }
    }

    // MARK: - JSON KeyPath Extraction Helpers

    private static func value(at path: String, in root: [String: Any]) -> Any? {
        guard !path.isEmpty else { return nil }
        if !path.contains(".") {
            return root[path]
        }
        var current: Any = root
        for segment in path.split(separator: ".") {
            guard let dict = current as? [String: Any], let next = dict[String(segment)] else {
                return nil
            }
            current = next
        }
        return current
    }

    private static func extractString(from obj: [String: Any], path: String) -> String? {
        guard let val = value(at: path, in: obj) else { return nil }
        if let str = val as? String { return str }
        // Handle Anthropic / OpenAI array-of-blocks content: [{"type":"text","text":"..."}]
        if let blocks = val as? [[String: Any]] {
            for block in blocks {
                if let text = block["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return text
                }
            }
        }
        return nil
    }

    private static func extractFirstString(from obj: [String: Any], paths: [String]) -> String? {
        for p in paths {
            if let s = extractString(from: obj, path: p), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return s
            }
        }
        return nil
    }

    private static func extractTitle(from obj: [String: Any], paths: [String]) -> String? {
        guard let raw = extractFirstString(from: obj, paths: paths) else { return nil }
        let cleaned = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !cleaned.hasPrefix("<") else { return nil }
        return cleaned.count <= 48 ? cleaned : String(cleaned.prefix(48)) + "…"
    }

    private static func extractFirstInt(from obj: [String: Any], paths: [String]) -> Int? {
        for p in paths {
            if let n = value(at: p, in: obj) as? NSNumber {
                return n.intValue
            }
        }
        return nil
    }

    private static func extractFirstDouble(from obj: [String: Any], paths: [String]) -> Double? {
        for p in paths {
            if let n = value(at: p, in: obj) as? NSNumber {
                return n.doubleValue
            }
        }
        return nil
    }

    private static func extractDate(from obj: [String: Any], paths: [String]) -> Date? {
        for p in paths {
            guard let val = value(at: p, in: obj) else { continue }
            if let s = val as? String, let d = DateParsing.parseISO8601(s) { return d }
            if let n = val as? NSNumber, let d = DateParsing.parseUnix(n.doubleValue) { return d }
        }
        return nil
    }

    private static func extractUsage(from obj: [String: Any], mapping: DeclarativeMappingSpec) -> TokenBreakdown? {
        let up = mapping.usagePaths
        let rawInput = extractFirstInt(from: obj, paths: up.input)
        let cacheRead = extractFirstInt(from: obj, paths: up.cacheRead) ?? 0
        let cacheWrite = extractFirstInt(from: obj, paths: up.cacheWrite) ?? 0
        let output = extractFirstInt(from: obj, paths: up.output)
        let reasoning = extractFirstInt(from: obj, paths: up.reasoning)

        guard rawInput != nil || output != nil || cacheRead > 0 || cacheWrite > 0 else {
            return nil
        }

        let inVal = rawInput ?? 0
        let outVal = output ?? 0
        guard inVal > 0 || cacheRead > 0 || cacheWrite > 0 || outVal > 0 else {
            return nil
        }

        let uncached: Int
        if mapping.inputIncludesCache {
            uncached = max(0, inVal - cacheRead)
        } else {
            uncached = max(0, inVal)
        }

        return TokenBreakdown(
            uncachedInput: uncached,
            cacheRead: cacheRead,
            cacheWrite: cacheWrite,
            output: outVal,
            reasoning: reasoning
        )
    }

    private static func containsAnyByteSequence<C: Collection>(in haystack: C, needles: [[UInt8]]) -> Bool where C.Element == UInt8 {
        guard !needles.isEmpty else { return true }
        let hay = Array(haystack)
        for needle in needles {
            let nCount = needle.count
            guard nCount > 0, hay.count >= nCount else { continue }
            let first = needle[0]
            let limit = hay.count - nCount
            for i in 0...limit where hay[i] == first {
                var matched = true
                for j in 1..<nCount where hay[i + j] != needle[j] {
                    matched = false
                    break
                }
                if matched { return true }
            }
        }
        return false
    }
}

// MARK: - Built-In Declarative Templates (Hidden Unless Local Log Dir Exists)

public enum DeclarativeProviderTemplates {
    /// 1. Claude Code (`~/.claude/projects/**/*.jsonl`, `~/.config/claude/projects/**/*.jsonl`)
    public static let claudeCode = DeclarativeProviderConfig(
        schemaVersion: 1,
        kind: "jsonl",
        agent: AgentDescriptor(
            id: .claudeCode,
            displayName: "Claude Code",
            shortName: "CLC",
            subtitle: "Anthropic Claude Code",
            symbolName: "bolt.horizontal.fill",
            accentHex: "#D97757",
            dashboardURL: URL(string: "https://console.anthropic.com/settings/usage"),
            supportsFiveHourWindow: true,
            defaultBillingCycle: .calendarMonth,
            isBuiltIn: false,
            hideWhenNotDetected: true
        ),
        source: DeclarativeSourceSpec(
            rootPaths: ["~/.claude/projects", "~/.config/claude/projects"],
            filePattern: "*.jsonl",
            recursive: true
        ),
        mapping: DeclarativeMappingSpec(
            eventFilterKeywords: ["\"usage\""],
            timestampPaths: ["timestamp", "created_at"],
            modelPaths: ["message.model", "model"],
            titlePaths: ["summary", "message.content"],
            sessionIdFrom: .filename,
            usagePaths: DeclarativeUsagePaths(
                input: ["message.usage.input_tokens", "usage.input_tokens"],
                cacheRead: ["message.usage.cache_read_input_tokens", "usage.cache_read_input_tokens"],
                cacheWrite: ["message.usage.cache_creation_input_tokens", "usage.cache_creation_input_tokens"],
                output: ["message.usage.output_tokens", "usage.output_tokens"],
                reasoning: ["message.usage.thinking_tokens", "usage.reasoning_tokens"]
            ),
            inputIncludesCache: false
        )
    )

    /// 2. Gemini CLI (`~/.gemini/tmp/**/chats/*.json*`)
    public static let geminiCLI = DeclarativeProviderConfig(
        schemaVersion: 1,
        kind: "json",
        agent: AgentDescriptor(
            id: .geminiCLI,
            displayName: "Gemini CLI",
            shortName: "GCL",
            subtitle: "Google Gemini CLI",
            symbolName: "diamond.fill",
            accentHex: "#4285F4",
            dashboardURL: URL(string: "https://aistudio.google.com/usage"),
            supportsFiveHourWindow: false,
            defaultBillingCycle: .calendarMonth,
            isBuiltIn: false,
            hideWhenNotDetected: true
        ),
        source: DeclarativeSourceSpec(
            rootPaths: ["~/.gemini/tmp"],
            filePattern: "*.json*",
            recursive: true,
            filePathContains: "/chats/"
        ),
        mapping: DeclarativeMappingSpec(
            eventFilterKeywords: ["\"tokens\"", "\"usageMetadata\""],
            timestampPaths: ["timestamp", "lastUpdated", "startTime"],
            modelPaths: ["model", "modelVersion"],
            titlePaths: ["content", "summary"],
            sessionIdFrom: .filename,
            usagePaths: DeclarativeUsagePaths(
                input: ["tokens.input", "usageMetadata.promptTokenCount"],
                cacheRead: ["tokens.cached", "usageMetadata.cachedContentTokenCount"],
                cacheWrite: [],
                output: ["tokens.output", "usageMetadata.candidatesTokenCount"],
                reasoning: ["tokens.thoughts", "usageMetadata.thoughtsTokenCount"]
            ),
            inputIncludesCache: true,
            messagesArrayPaths: ["messages"]
        )
    )

    /// 3. Grok Build TUI (`~/.grok/sessions/**/updates.jsonl`)
    public static let grokTUI = DeclarativeProviderConfig(
        schemaVersion: 1,
        kind: "jsonl",
        agent: AgentDescriptor(
            id: .grokTUI,
            displayName: "Grok TUI",
            shortName: "GTK",
            subtitle: "Grok Build Terminal",
            symbolName: "apple.terminal.fill",
            accentHex: "#F59E0B",
            dashboardURL: URL(string: "https://grok.com/dashboard/usage"),
            supportsFiveHourWindow: false,
            defaultBillingCycle: .calendarMonth,
            isBuiltIn: false,
            hideWhenNotDetected: true
        ),
        source: DeclarativeSourceSpec(
            rootPaths: ["~/.grok/sessions"],
            filePattern: "updates.jsonl",
            recursive: true
        ),
        mapping: DeclarativeMappingSpec(
            eventFilterKeywords: ["\"tokenUsage\"", "\"usage\"", "\"tokens\""],
            timestampPaths: ["timestamp", "createdAt", "timestampMs"],
            modelPaths: ["model", "modelName"],
            titlePaths: ["prompt", "userMessage", "title"],
            sessionIdFrom: .parentDirectory,
            usagePaths: DeclarativeUsagePaths(
                input: ["tokenUsage.inputTokens", "usage.input_tokens", "tokens.inputTokens"],
                cacheRead: ["tokenUsage.cacheReadTokens", "usage.cached_input_tokens", "tokenUsage.cacheRead"],
                cacheWrite: ["tokenUsage.cacheWriteTokens", "usage.cache_write_input_tokens", "tokenUsage.cacheWrite"],
                output: ["tokenUsage.outputTokens", "usage.output_tokens", "tokens.outputTokens"],
                reasoning: ["tokenUsage.reasoningTokens", "usage.reasoning_output_tokens"]
            ),
            inputIncludesCache: true,
            durationMsPaths: ["durationMs", "duration_ms"]
        )
    )

    public static let allBuiltInTemplates: [DeclarativeProviderConfig] = [
        claudeCode,
        geminiCLI,
        grokTUI
    ]
}
