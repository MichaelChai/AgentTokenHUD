import AgentTokenCore
import SwiftUI

public struct SettingsView: View {
    @Bindable var store: UsageStore

    public init(store: UsageStore) {
        self.store = store
    }

    public var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("通用与悬浮窗", systemImage: "macwindow")
                }

            agentsTab
                .tabItem {
                    Label("Agent 与额度", systemImage: "slider.horizontal.3")
                }
        }
        .frame(width: 490, height: 470)
        .padding(12)
    }

    // MARK: - General & HUD Tab

    private var generalTab: some View {
        Form {
            Section("悬浮窗（Floating HUD）") {
                Toggle("显示桌面悬浮窗", isOn: binding(\.showFloatingHUD))
                Text("如果不希望桌面有常驻遮挡，可随时在此或菜单栏右键关闭；关闭后所有数据仍可在菜单栏完整查看。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker("悬浮窗形态", selection: binding(\.hudDisplayMode)) {
                    ForEach(HUDDisplayMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("锁定悬浮窗（鼠标点击穿透）", isOn: binding(\.hudClickThrough))
            }

            Section("菜单栏与刷新") {
                Picker("菜单栏常驻显示", selection: binding(\.menuBarMetricMode)) {
                    ForEach(MenuBarMetricMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }

                HStack {
                    Text("轮询刷新间隔")
                    Slider(value: binding(\.refreshIntervalSeconds), in: 2...30, step: 1)
                    Text("\(Int(store.settings.refreshIntervalSeconds)) 秒")
                        .font(.system(.body, design: .monospaced))
                        .frame(width: 42, alignment: .trailing)
                }

                Toggle("默认包含子 Agent 对话", isOn: binding(\.showSubagentsByDefault))

                Toggle("开机自动启动", isOn: Binding(
                    get: { store.isLaunchAtLoginEnabled },
                    set: { store.setLaunchAtLogin($0) }
                ))
            }

            Section("额度预警通知") {
                Toggle("启用高消耗预警通知", isOn: binding(\.enableQuotaAlerts))
                HStack {
                    Text("预警阈值")
                    Slider(value: binding(\.alertThresholdPercent), in: 50...98, step: 1)
                    Text("\(Int(store.settings.alertThresholdPercent))%")
                        .font(.system(.body, design: .monospaced))
                        .frame(width: 42, alignment: .trailing)
                }
                .disabled(!store.settings.enableQuotaAlerts)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Agents & Quota Tab

    private var agentsTab: some View {
        Form {
            Section("Antigravity") {
                Toggle("启用官方 agy CLI 只读配额查询（方案 A）", isOn: binding(\.enableAgyCLIQuota))
                Text("检测到本机已安装 agy 时，自动低频执行只读命令 agy usage --json 获取官方 5h / 周剩余额度；未安装时自动降级为本地滚动统计。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("自定义 agy 路径（留空自动探测）", text: binding(\.customAgyCLIPath))
                budgetRow("本地 5h 预算上限（可选，0=关闭）", keyPath: \.antigravity5hBudgetTokens)
                budgetRow("本地周预算上限（可选，0=关闭）", keyPath: \.antigravityWeeklyBudgetTokens)
                budgetRow("本地月预算上限（可选，0=关闭）", keyPath: \.antigravityMonthlyBudgetTokens)
            }

            Section("Codex") {
                Text("自动解析 ~/.codex/sessions/**/rollout-*.jsonl 中的模型、独立思考 Token、毫秒级推算速率以及服务端回传的 5h/周额度。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                budgetRow("本地月预算上限（可选，0=关闭）", keyPath: \.codexMonthlyBudgetTokens)
            }

            Section("Grok Build（原 Cursor）") {
                Picker("账号计费模式", selection: binding(\.grokPlanMode)) {
                    ForEach(GrokPlanMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }

                if store.settings.grokPlanMode == .legacyCursorMonthly {
                    Stepper(
                        "每月账单重置日：每月 \(store.settings.grokBillingCycleDay) 日",
                        value: binding(\.grokBillingCycleDay),
                        in: 1...28
                    )
                    budgetRow("月度 Token 软预算（0=仅显示计数）", keyPath: \.grokMonthlyBudgetTokens)
                } else {
                    budgetRow("每周 Token 软预算（0=仅显示计数）", keyPath: \.grokWeeklyBudgetTokens)
                }

                SecureField("Teams Admin API Key（仅企业版可选）", text: binding(\.grokAdminAPIKey))
                Text("个人版严格只读本地 state.vscdb / updates.jsonl，不读取浏览器 Cookie 或非公开接口。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func budgetRow(_ title: String, keyPath: WritableKeyPath<MonitorSettings, Int>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("0", value: binding(keyPath), format: .number)
                .multilineTextAlignment(.trailing)
                .frame(width: 110)
        }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<MonitorSettings, T>) -> Binding<T> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: { newValue in
                store.updateSettings { $0[keyPath: keyPath] = newValue }
            }
        )
    }
}
