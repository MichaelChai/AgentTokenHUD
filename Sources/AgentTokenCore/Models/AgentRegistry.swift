import Foundation
import os

// MARK: - Open Agent Identifier

/// Open, extensible agent identifier replacing the closed v1 `AgentKind` enum.
/// Encodes and decodes as a single JSON string for 100% backward compatibility with v1 settings & snapshots.
public struct AgentID: RawRepresentable, Codable, Hashable, Sendable, ExpressibleByStringLiteral, Identifiable, CustomStringConvertible {
    public let rawValue: String

    public var id: String { rawValue }
    public var description: String { rawValue }

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        self.rawValue = value
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.rawValue = try container.decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static let antigravity: AgentID = "antigravity"
    public static let codex: AgentID = "codex"
    public static let grokBuild: AgentID = "grokBuild"
    public static let claudeCode: AgentID = "claudeCode"
    public static let geminiCLI: AgentID = "geminiCLI"
    public static let grokTUI: AgentID = "grokTUI"

    public static let builtInPrimaryIDs: [AgentID] = [.antigravity, .codex, .grokBuild]
}

// MARK: - Billing Cycle & Agent Descriptor

public enum BillingCycleKind: String, Codable, Sendable, Equatable {
    case calendarMonth
    case customMonthlyDay
    case weeklyRolling
}

/// Complete declarative metadata describing any built-in or plugin-provided Coding Agent.
public struct AgentDescriptor: Codable, Sendable, Identifiable, Equatable {
    public var id: AgentID
    public var displayName: String
    public var shortName: String
    public var subtitle: String
    public var symbolName: String
    /// Hex RGB string such as `"#478FFA"` parsed into SwiftUI `Color` by the UI layer.
    public var accentHex: String
    public var dashboardURL: URL?
    public var legacyDashboardURL: URL?
    public var supportsFiveHourWindow: Bool
    public var defaultBillingCycle: BillingCycleKind
    public var isBuiltIn: Bool
    public var hideWhenNotDetected: Bool

    public init(
        id: AgentID,
        displayName: String,
        shortName: String,
        subtitle: String = "",
        symbolName: String = "terminal.fill",
        accentHex: String = "#5E8BFF",
        dashboardURL: URL? = nil,
        legacyDashboardURL: URL? = nil,
        supportsFiveHourWindow: Bool = false,
        defaultBillingCycle: BillingCycleKind = .calendarMonth,
        isBuiltIn: Bool = false,
        hideWhenNotDetected: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.shortName = shortName
        self.subtitle = subtitle
        self.symbolName = symbolName
        self.accentHex = accentHex
        self.dashboardURL = dashboardURL
        self.legacyDashboardURL = legacyDashboardURL
        self.supportsFiveHourWindow = supportsFiveHourWindow
        self.defaultBillingCycle = defaultBillingCycle
        self.isBuiltIn = isBuiltIn
        self.hideWhenNotDetected = hideWhenNotDetected
    }

    enum CodingKeys: String, CodingKey {
        case id, displayName, shortName, subtitle, symbolName, accentHex
        case dashboardURL, legacyDashboardURL, supportsFiveHourWindow, defaultBillingCycle
        case isBuiltIn, hideWhenNotDetected
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(AgentID.self, forKey: .id)
        self.id = id
        let dn = try c.decodeIfPresent(String.self, forKey: .displayName) ?? id.rawValue
        self.displayName = dn
        self.shortName = try c.decodeIfPresent(String.self, forKey: .shortName) ?? String(dn.prefix(3)).uppercased()
        self.subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        self.symbolName = try c.decodeIfPresent(String.self, forKey: .symbolName) ?? "terminal.fill"
        self.accentHex = try c.decodeIfPresent(String.self, forKey: .accentHex) ?? "#5E8BFF"
        self.dashboardURL = try c.decodeIfPresent(URL.self, forKey: .dashboardURL)
        self.legacyDashboardURL = try c.decodeIfPresent(URL.self, forKey: .legacyDashboardURL)
        self.supportsFiveHourWindow = try c.decodeIfPresent(Bool.self, forKey: .supportsFiveHourWindow) ?? false
        self.defaultBillingCycle = try c.decodeIfPresent(BillingCycleKind.self, forKey: .defaultBillingCycle) ?? .calendarMonth
        self.isBuiltIn = try c.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
        self.hideWhenNotDetected = try c.decodeIfPresent(Bool.self, forKey: .hideWhenNotDetected) ?? false
    }

    // MARK: - Built-in Primary Descriptors

    public static let antigravity = AgentDescriptor(
        id: .antigravity,
        displayName: "Antigravity",
        shortName: "AGY",
        subtitle: "Google Antigravity",
        symbolName: "sparkles",
        accentHex: "#478FFA",
        dashboardURL: URL(string: "https://antigravity.google/docs/plans"),
        legacyDashboardURL: nil,
        supportsFiveHourWindow: true,
        defaultBillingCycle: .calendarMonth,
        isBuiltIn: true,
        hideWhenNotDetected: false
    )

    public static let codex = AgentDescriptor(
        id: .codex,
        displayName: "Codex",
        shortName: "CDX",
        subtitle: "OpenAI Codex",
        symbolName: "terminal.fill",
        accentHex: "#29BD85",
        dashboardURL: URL(string: "https://chatgpt.com/codex/settings/usage"),
        legacyDashboardURL: nil,
        supportsFiveHourWindow: true,
        defaultBillingCycle: .calendarMonth,
        isBuiltIn: true,
        hideWhenNotDetected: false
    )

    public static let grokBuild = AgentDescriptor(
        id: .grokBuild,
        displayName: "Grok Build",
        shortName: "GRK",
        subtitle: "原 Cursor",
        symbolName: "hammer.fill",
        accentHex: "#F28F38",
        dashboardURL: URL(string: "https://grok.com/dashboard/usage"),
        legacyDashboardURL: URL(string: "https://cursor.com/dashboard?tab=usage"),
        supportsFiveHourWindow: false,
        defaultBillingCycle: .customMonthlyDay,
        isBuiltIn: true,
        hideWhenNotDetected: false
    )

    public static let builtInPrimary: [AgentDescriptor] = [.antigravity, .codex, .grokBuild]

    public static func fallback(for id: AgentID) -> AgentDescriptor {
        let short = String(id.rawValue.prefix(3)).uppercased()
        return AgentDescriptor(
            id: id,
            displayName: id.rawValue,
            shortName: short.isEmpty ? "AGT" : short,
            subtitle: "Custom Agent",
            symbolName: "cpu",
            accentHex: "#7A869A",
            dashboardURL: nil,
            legacyDashboardURL: nil,
            supportsFiveHourWindow: false,
            defaultBillingCycle: .calendarMonth,
            isBuiltIn: false,
            hideWhenNotDetected: false
        )
    }
}

// MARK: - Dynamic Agent Registry

/// Thread-safe runtime registry of built-in and dynamically loaded Agent descriptors.
public final class AgentRegistry: Sendable {
    public static let shared = AgentRegistry()

    private struct State: Sendable {
        var builtIns: [AgentID: AgentDescriptor]
        var builtInOrder: [AgentID]
        var dynamic: [AgentID: AgentDescriptor] = [:]
        var dynamicOrder: [AgentID] = []
    }

    private let state: OSAllocatedUnfairLock<State>

    public init(builtInDescriptors: [AgentDescriptor] = AgentDescriptor.builtInPrimary) {
        var map: [AgentID: AgentDescriptor] = [:]
        var order: [AgentID] = []
        for desc in builtInDescriptors {
            map[desc.id] = desc
            order.append(desc.id)
        }
        self.state = OSAllocatedUnfairLock(initialState: State(builtIns: map, builtInOrder: order))
    }

    public func register(_ descriptor: AgentDescriptor) {
        state.withLock { s in
            if descriptor.isBuiltIn {
                s.builtIns[descriptor.id] = descriptor
                if !s.builtInOrder.contains(descriptor.id) {
                    s.builtInOrder.append(descriptor.id)
                }
            } else {
                s.dynamic[descriptor.id] = descriptor
                if !s.dynamicOrder.contains(descriptor.id) {
                    s.dynamicOrder.append(descriptor.id)
                }
            }
        }
    }

    public func register(_ descriptors: [AgentDescriptor]) {
        for d in descriptors { register(d) }
    }

    public func replaceDynamicDescriptors(_ descriptors: [AgentDescriptor]) {
        state.withLock { s in
            s.dynamic.removeAll()
            s.dynamicOrder.removeAll()
            for desc in descriptors {
                s.dynamic[desc.id] = desc
                if !s.dynamicOrder.contains(desc.id) {
                    s.dynamicOrder.append(desc.id)
                }
            }
        }
    }

    public func descriptor(for id: AgentID) -> AgentDescriptor {
        state.withLock { s in
            s.dynamic[id] ?? s.builtIns[id] ?? AgentDescriptor.fallback(for: id)
        }
    }

    public func allDescriptors() -> [AgentDescriptor] {
        state.withLock { s in
            var seen = Set<AgentID>()
            var out: [AgentDescriptor] = []
            for id in s.builtInOrder {
                if let d = s.dynamic[id] ?? s.builtIns[id], seen.insert(id).inserted {
                    out.append(d)
                }
            }
            for id in s.dynamicOrder {
                if let d = s.dynamic[id], seen.insert(id).inserted {
                    out.append(d)
                }
            }
            return out
        }
    }

    public func allIDs() -> [AgentID] {
        allDescriptors().map(\.id)
    }
}
