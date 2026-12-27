import AgentTokenCore
import SwiftUI

/// Modern macOS 26 Settings window using `Tab` API (no soft-deprecated `.tabItem`)
/// and closure-free KeyPath subscript bindings (`$store[setting: ...]`).
public struct SettingsView: View {
    let store: UsageStore

    public init(store: UsageStore) {
        self.store = store
    }

    public var body: some View {
        TabView {
            Tab("通用与悬浮窗", systemImage: "macwindow") {
                GeneralSettingsTab(store: store)
            }

            Tab("Agent 与额度", systemImage: "slider.horizontal.3") {
                AgentsSettingsTab(store: store)
            }

            Tab("模型与插件", systemImage: "puzzlepiece.extension") {
                CatalogAndPluginsSettingsTab(store: store)
            }
        }
        .frame(width: 520, height: 500)
        .padding(12)
    }
}

private struct GeneralSettingsTab: View {
    @Bindable var store: UsageStore

    var body: some View {
        Form {
            Section("悬浮窗（Floating HUD）") {
                Toggle("显示桌面悬浮窗", isOn: $store[setting: \.showFloatingHUD])
                Text("如果不希望桌面有常驻遮挡，可随时在此、菜单栏右键或 Spotlight 快捷指令中关闭；关闭后所有数据仍可在菜单栏完整查看。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker("悬浮窗形态", selection: $store[setting: \.hudDisplayMode]) {
                    ForEach(HUDDisplayMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("锁定悬浮窗（鼠标点击穿透）", isOn: $store[setting: \.hudClickThrough])
            }

            Section("菜单栏与刷新") {
                Picker("菜单栏常驻显示", selection: $store[setting: \.menuBarMetricMode]) {
                    ForEach(MenuBarMetricMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }

                HStack {
                    Text("轮询刷新间隔")
                    Slider(value: $store[setting: \.refreshIntervalSeconds], in: 2...30, step: 1)
                    Text("\(Int(store.settings.refreshIntervalSeconds)) 秒")
                        .font(.body.monospacedDigit())
                        .frame(width: 44, alignment: .trailing)
                }

                Toggle("默认包含子 Agent 对话", isOn: $store[setting: \.showSubagentsByDefault])

                Toggle("开机自动启动", isOn: Binding(
                    get: { store.isLaunchAtLoginEnabled },
                    set: { store.setLaunchAtLogin($0) }
                ))
            }

            Section("额度预警通知") {
                Toggle("启用高消耗预警通知", isOn: $store[setting: \.enableQuotaAlerts])
                HStack {
                    Text("预警阈值")
                    Slider(value: $store[setting: \.alertThresholdPercent], in: 50...98, step: 1)
                    Text("\(Int(store.settings.alertThresholdPercent))%")
                        .font(.body.monospacedDigit())
                        .frame(width: 44, alignment: .trailing)
                }
                .disabled(!store.settings.enableQuotaAlerts)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AgentsSettingsTab: View {
    @Bindable var store: UsageStore

    var body: some View {
        Form {
            Section("Antigravity") {
                Toggle("启用官方 agy CLI 只读配额查询（方案 A）", isOn: $store[setting: \.enableAgyCLIQuota])
                Text("检测到本机已安装 agy 时，自动低频执行只读命令 agy usage --json 获取官方 5h / 周剩余额度；未安装时自动降级为本地滚动统计。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("自定义 agy 路径（留空自动探测）", text: $store[setting: \.customAgyCLIPath])
                BudgetInputRow(title: "本地 5h 预算上限（可选，0=关闭）", value: $store[setting: \.antigravity5hBudgetTokens])
                BudgetInputRow(title: "本地周预算上限（可选，0=关闭）", value: $store[setting: \.antigravityWeeklyBudgetTokens])
                BudgetInputRow(title: "本地月预算上限（可选，0=关闭）", value: $store[setting: \.antigravityMonthlyBudgetTokens])
            }

            Section("Codex") {
                Text("自动解析 ~/.codex/sessions/**/rollout-*.jsonl 中的模型、独立思考 Token、毫秒级推算速率以及服务端回传的 5h/周额度。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                BudgetInputRow(title: "本地月预算上限（可选，0=关闭）", value: $store[setting: \.codexMonthlyBudgetTokens])
            }

            Section("Grok Build（原 Cursor）") {
                Picker("账号计费模式", selection: $store[setting: \.grokPlanMode]) {
                    ForEach(GrokPlanMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }

                if store.settings.grokPlanMode == .legacyCursorMonthly {
                    Stepper(
                        "每月账单重置日：每月 \(store.settings.grokBillingCycleDay) 日",
                        value: $store[setting: \.grokBillingCycleDay],
                        in: 1...28
                    )
                    BudgetInputRow(title: "月度 Token 软预算（0=仅显示计数）", value: $store[setting: \.grokMonthlyBudgetTokens])
                } else {
                    BudgetInputRow(title: "每周 Token 软预算（0=仅显示计数）", value: $store[setting: \.grokWeeklyBudgetTokens])
                }

                SecureField("Teams Admin API Key（仅企业版可选）", text: $store[setting: \.grokAdminAPIKey])
                Text("个人版严格只读本地 state.vscdb / updates.jsonl，不读取浏览器 Cookie 或非公开接口。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct BudgetInputRow: View {
    let title: LocalizedStringKey
    @Binding var value: Int

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField("0", value: $value, format: .number)
                .multilineTextAlignment(.trailing)
                .frame(width: 110)
        }
    }
}

private struct CatalogAndPluginsSettingsTab: View {
    @Bindable var store: UsageStore
    @State private var isSyncingCatalog = false
    @State private var syncStatusText: String?

    var body: some View {
        let summary = ModelCatalogService.shared.catalogSummary()
        let dynamicDescriptors = AgentRegistry.shared.allDescriptors().filter { !$0.isBuiltIn }

        Form {
            Section("4 层动态模型目录（ModelCatalogService）") {
                Toggle("每日后台静默同步 LiteLLM 开源模型价格库", isOn: $store[setting: \.enableRemoteModelCatalog])
                TextField("自定义模型库 URL（留空使用 LiteLLM 官方源）", text: $store[setting: \.customModelCatalogURL])

                HStack(spacing: 12) {
                    Text("客户端缓存：\(summary.clientModelCount) 项")
                    Text("LiteLLM：\(summary.liteLLMModelCount) 项")
                    Text("用户覆写：\(summary.userOverrideCount) 项")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

                HStack {
                    Button {
                        isSyncingCatalog = true
                        syncStatusText = nil
                        Task { @MainActor in
                            let ok = await store.syncRemoteModelCatalogNow()
                            isSyncingCatalog = false
                            syncStatusText = ok ? "模型库已更新" : "同步失败（已保持本地离线兜底）"
                        }
                    } label: {
                        Text(isSyncingCatalog ? "正在同步…" : "立即同步模型库")
                    }
                    .disabled(isSyncingCatalog || !store.settings.enableRemoteModelCatalog)

                    Button("打开覆写目录") {
                        store.openModelOverridesDirectoryInFinder()
                    }

                    if let syncStatusText {
                        Text(syncStatusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("声明式 JSONL 与外部脚本插件") {
                Toggle("允许运行外部插件脚本（*.plugin.json）", isOn: $store[setting: \.enableExternalScriptPlugins])
                Text("安全边界：默认关闭。仅当您信任 ~/.config/agenttokenhud/providers/ 下的脚本时才开启；单次执行超时上限 8 秒。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Text("扩展目录：\(store.settings.resolvedProvidersDirectory.path)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("在访达中打开") {
                        store.openProvidersDirectoryInFinder()
                    }
                }

                if !dynamicDescriptors.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("已加载模板与扩展（未检测到本机日志的内置模板自动隐藏）：")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        ForEach(dynamicDescriptors) { desc in
                            HStack(spacing: 6) {
                                AgentPillBadge(descriptor: desc, compact: true)
                                Text(desc.displayName)
                                    .font(.caption)
                                Text("(\(desc.id.rawValue))")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
